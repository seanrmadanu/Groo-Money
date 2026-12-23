import Foundation

public struct BankTransaction: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var accountKey: String
    public var pendingID: String?
    public var merchant: String
    public var amountCents: Int64
    public var currency: String?
    public var date: String
    public var pending: Bool
    public var category: String
    public var isTransfer: Bool
    public var merchantLogoURL: String? = nil
    var logoURL: URL? { MerchantBrand.logoURL(merchantLogoURL) }
    public var purchaseDate: Date? {
        let parts = date.split(separator: "-")
        guard parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1900...9999).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        let calendar = Calendar(identifier: .gregorian)
        guard let parsed = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              calendar.component(.year, from: parsed) == year,
              calendar.component(.month, from: parsed) == month,
              calendar.component(.day, from: parsed) == day else { return nil }
        return parsed
    }
    var canLinkAsFixedPayment: Bool { currency == "USD" && amountCents > 0 && purchaseDate != nil }
    public var canRecord: Bool { !pending && !isTransfer && canLinkAsFixedPayment }
}
public struct BankTransactionDetails: Codable, Equatable, Sendable {
    public var note: String = ""
    public var attachments: [String] = []
    public var assistantLastEdit: AssistantOrigin? = nil
    public init(note: String = "", attachments: [String] = []) {
        self.note = note; self.attachments = attachments
    }
}
public struct BankActivityItem: Codable, Equatable, Sendable {
    public var id: String
    public var checkedAt: Date?
    public var transactions: [BankTransaction]
}
public struct SubscriptionSuggestion: Identifiable, Sendable {
    public var id: String
    public var merchant: String
    public var amount: Int64
    public var cycle: BillingCycle
    public var nextDue: Date
    public var occurrences: Int
    var logoURL: URL? = nil
}
extension Ledger {
    public func currentBankTransactionID(_ id: String) -> String {
        (bankActivity ?? []).flatMap(\.transactions).first { $0.pendingID == id }?.id ?? id
    }
    public mutating func saveBankTransactionDetails(_ details: BankTransactionDetails, for id: String) throws {
        let currentID = currentBankTransactionID(id)
        guard (bankActivity ?? []).flatMap(\.transactions).contains(where: { $0.id == currentID }) else { throw LedgerError.invalidExpense }
        var next = self
        if next.bankTransactionDetails == nil { next.bankTransactionDetails = [:] }
        var preserved = details
        if preserved.assistantLastEdit == nil { preserved.assistantLastEdit = bankTransactionDetails?[currentID]?.assistantLastEdit }
        next.bankTransactionDetails?[currentID] = preserved
        self = try next.validated()
    }
    public mutating func receiveBankActivity(_ items: [BankActivityItem]) throws {
        var next = self
        try next.applyBankActivity(items)
        self = try next.validated()
    }
    private mutating func applyBankActivity(_ items: [BankActivityItem]) throws {
        let deletedCardIDs = Set((archivedCards ?? []).map(\.id))
        let archivedKeys = Set(accounts.filter { deletedCardIDs.contains($0.id) }.compactMap(\.bankAccountKey))
        let items = items.map { BankActivityItem(id: $0.id, checkedAt: $0.checkedAt, transactions: $0.transactions.filter { !archivedKeys.contains($0.accountKey) }) }
        let incoming = items.flatMap(\.transactions)
        guard incoming.count <= 100_000, Set(incoming.map(\.id)).count == incoming.count,
              incoming.allSatisfy({ $0.amountCents.magnitude <= 99_999_999_999 && $0.purchaseDate != nil }) else { throw LedgerError.invalidBackup }
        // Personal annotations live outside provider data and survive refreshes.
        // Plaid explicitly links a posted transaction to its pending predecessor.
        for transaction in incoming {
            if let pendingID = transaction.pendingID, pendingID != transaction.id,
               let previous = bankTransactionDetails?[pendingID] {
                var merged = bankTransactionDetails?[transaction.id] ?? BankTransactionDetails()
                if merged.note.isEmpty { merged.note = previous.note }
                else if !previous.note.isEmpty && merged.note != previous.note { merged.note += "\n" + previous.note }
                merged.attachments = Array(Set(merged.attachments + previous.attachments)).sorted()
                if merged.assistantLastEdit == nil { merged.assistantLastEdit = previous.assistantLastEdit }
                bankTransactionDetails?[transaction.id] = merged
                bankTransactionDetails?.removeValue(forKey: pendingID)
            }
        }
        let refreshedPrefixes = items.flatMap { ["production:" + $0.id + ":", "sandbox:" + $0.id + ":"] }
        let byID = Dictionary(uniqueKeysWithValues: incoming.map { ($0.id, $0) })
        let replacements = Dictionary(grouping: incoming.filter { !$0.pending && $0.pendingID != nil }, by: { $0.pendingID! })
        var linkedIDs = Set(expenses.compactMap(\.bankTransactionID) + (archivedItems?.expenses ?? []).compactMap { $0.expense.bankTransactionID })
        let accountKeys = Dictionary(uniqueKeysWithValues: accounts.compactMap { account in account.bankAccountKey.map { (account.id, $0) } })
        // Only entries explicitly created from bank imports follow bank corrections.
        // User-entered expenses matched to imports retain the user's reviewed values.
        for i in expenses.indices.reversed() where expenses[i].importedFromBank == true || expenses[i].bankPaymentPending == true {
            guard let id = expenses[i].bankTransactionID, refreshedPrefixes.contains(where: { id.hasPrefix($0) }) else { continue }
            let key = accountKeys[expenses[i].accountID]
            if expenses[i].bankPaymentPending == true {
                let posted = (replacements[id] ?? []).filter { $0.accountKey == key && $0.canLinkAsFixedPayment }
                if posted.count == 1, linkedIDs.insert(posted[0].id).inserted {
                    expenses[i].bankTransactionID = posted[0].id
                }
            }
            let t = byID[expenses[i].bankTransactionID ?? id]
            guard expenses[i].importedFromBank == true else {
                if let t, t.accountKey == key, t.canLinkAsFixedPayment {
                    if !t.pending { expenses[i].bankPaymentPending = nil }
                } else {
                    expenses[i].bankPaymentPending = nil
                    expenses[i].bankTransactionID = nil
                }
                continue
            }
            let fixedPayment = expenses[i].fixedExpenseID != nil
            guard let t, t.accountKey == key, t.canRecord || (fixedPayment && t.canLinkAsFixedPayment), let date = t.purchaseDate else {
                // Keep a linked grocery plan consistent when a bank correction
                // removes the purchase. Imported expenses never deducted cash.
                removeExpense(id: expenses[i].id); continue
            }
            let changedMonth = MonthlyBudgetPlan.key(for: expenses[i].date) != MonthlyBudgetPlan.key(for: date)
            let keepLinkedMonth = fixedPayment && (expenses[i].bankPaymentPending != nil || t.pending)
            if !changedMonth || !keepLinkedMonth {
                if let fixedID = expenses[i].fixedExpenseID, changedMonth,
                   !fixedExpenses(at: date).contains(where: { $0.id == fixedID }) {
                    expenses[i].fixedExpenseID = nil
                }
                expenses[i].date = date
            }
            if t.pending || expenses[i].bankPaymentPending != nil { expenses[i].bankPaymentPending = t.pending }
            expenses[i].amount = t.amountCents
            expenses[i].merchant = t.merchant
        }
        let incomingIDs = Set(items.map(\.id))
        if groceries.contains(where: { $0.bankPurchaseID != nil }) {
            let previousIDs = Set((bankActivity ?? []).filter { incomingIDs.contains($0.id) }.flatMap(\.transactions).map(\.id))
            reconcileGroceryBankPurchases(incoming: byID, previousIDs: previousIDs)
        }
        bankActivity = (bankActivity ?? []).filter { !incomingIDs.contains($0.id) } + items
    }
    public mutating func recordBankPurchase(_ transaction: BankTransaction, categoryID: UUID, matching expenseID: UUID? = nil) throws {
        try recordBankDebit(transaction, categoryID: categoryID, matching: expenseID)
    }
    mutating func recordBankDebit(_ transaction: BankTransaction, categoryID: UUID, matching expenseID: UUID? = nil, fixedExpenseID: UUID? = nil) throws {
        guard (fixedExpenseID == nil ? transaction.canRecord : transaction.canLinkAsFixedPayment),
              categories.contains(where: { $0.id == categoryID }),
              !(expenses.contains { $0.bankTransactionID == transaction.id }),
              let account = accounts.first(where: { $0.bankAccountKey == transaction.accountKey }),
              let current = bankActivity?.lazy.flatMap(\.transactions).first(where: { $0.id == transaction.id }) else { throw LedgerError.invalidExpense }
        var requested = transaction
        requested.merchantLogoURL = current.merchantLogoURL
        guard requested == current else { throw LedgerError.invalidExpense }
        if let expenseID {
            guard let i = expenses.firstIndex(where: { $0.id == expenseID }), expenses[i].bankTransactionID == nil,
                  expenses[i].accountID == account.id, expenses[i].amount == transaction.amountCents else { throw LedgerError.invalidExpense }
            expenses[i].bankTransactionID = transaction.id
            expenses[i].categoryID = categoryID
            if let fixedExpenseID { expenses[i].fixedExpenseID = fixedExpenseID }
            if transaction.pending { expenses[i].bankPaymentPending = true }
        } else {
            try record(Expense(merchant: transaction.merchant, amount: transaction.amountCents, categoryID: categoryID,
                accountID: account.id, date: transaction.purchaseDate!, bankTransactionID: transaction.id, importedFromBank: true,
                bankPaymentPending: transaction.pending ? true : nil, fixedExpenseID: fixedExpenseID), deductFromBalance: false)
        }
    }
    public var subscriptionSuggestions: [SubscriptionSuggestion] {
        var transactions = (bankActivity ?? []).flatMap(\.transactions).filter(\.canRecord)
        let bankIDs = Set(transactions.map(\.id))
        let bankCharges = Dictionary(grouping: transactions) { $0.accountKey + ":" + normalizedMerchant($0.merchant) + ":" + String($0.amountCents) }
        let dateFormatter = DateFormatter()
        dateFormatter.calendar = Calendar(identifier: .gregorian)
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "yyyy-MM-dd"
        for expense in expenses where expense.bankPaymentPending != true && (expense.bankTransactionID.map({ !bankIDs.contains($0) }) ?? true) {
            guard let account = accounts.first(where: { $0.id == expense.accountID }) else { continue }
            let key = account.bankAccountKey ?? account.id.uuidString
            // An unlinked manual receipt may already represent the same bank charge.
            let matchingCharges = bankCharges[key + ":" + normalizedMerchant(expense.merchant) + ":" + String(expense.amount)] ?? []
            guard !matchingCharges.contains(where: {
                abs(($0.purchaseDate ?? .distantPast).timeIntervalSince(expense.date)) < 4 * 86400
            }) else { continue }
            transactions.append(BankTransaction(id: expense.id.uuidString, accountKey: key,
                merchant: expense.merchant, amountCents: expense.amount, currency: "USD",
                date: dateFormatter.string(from: expense.date), pending: false, category: "", isTransfer: false))
        }
        let groups = Dictionary(grouping: transactions) { $0.accountKey + ":" + normalizedMerchant($0.merchant) }
        return groups.compactMap { (key, values) -> SubscriptionSuggestion? in
            let ordered = values.sorted { $0.date < $1.date }
            guard !(ignoredSubscriptionIDs ?? []).contains(key), ordered.count >= 2, let last = ordered.last, let lastDate = last.purchaseDate,
                  !normalizedMerchant(last.merchant).isEmpty,
                  !recurring.contains(where: { normalizedMerchant($0.name) == normalizedMerchant(last.merchant) }) else { return nil }
            let recent = Array(ordered.suffix(4))
            let amounts = recent.map(\.amountCents)
            guard let low = amounts.min(), let high = amounts.max(), high - low <= max(100, high / 10) else { return nil }
            let gaps = zip(recent, recent.dropFirst()).map { Calendar.current.dateComponents([.day], from: $0.purchaseDate!, to: $1.purchaseDate!).day ?? 0 }
            let cycle: BillingCycle
            if gaps.allSatisfy({ (6...8).contains($0) }) { cycle = .weekly }
            else if gaps.allSatisfy({ (26...35).contains($0) }) { cycle = .monthly }
            else if gaps.allSatisfy({ (350...380).contains($0) }) { cycle = .yearly }
            else { return nil }
            var bill = RecurringBill(name: last.merchant, amount: last.amountCents, categoryID: UUID(), nextDue: lastDate, cycle: cycle, recurrenceAnchor: lastDate)
            bill.nextDue = bill.advanced()
            for _ in 0..<10_000 {
                guard bill.nextDue < Calendar.current.startOfDay(for: Date()) else { break }
                let next = bill.advanced()
                guard next > bill.nextDue else { break }
                bill.nextDue = next
            }
            let logo = MerchantBrand.index(ordered)[normalizedMerchant(last.merchant)]
            return SubscriptionSuggestion(id: key, merchant: last.merchant, amount: last.amountCents, cycle: cycle, nextDue: bill.nextDue, occurrences: recent.count, logoURL: logo)
        }.sorted { $0.nextDue < $1.nextDue }
    }
}

private func normalizedMerchant(_ name: String) -> String {
    MerchantBrand.key(name)
}

// A matching merchant is evidence to review, not proof of a subscription or cancellation failure.
extension Ledger {
    public func possibleChargeAfterCancellation(_ bill: RecurringBill) -> BankTransaction? {
        guard let cancelled = bill.cancelledAt else { return nil }
        let merchant = normalizedMerchant(bill.name)
        guard !merchant.isEmpty else { return nil }
        return (bankActivity ?? []).flatMap(\.transactions).filter {
            $0.canRecord && normalizedMerchant($0.merchant) == merchant &&
            ($0.purchaseDate ?? .distantPast) > Calendar.current.startOfDay(for: cancelled)
        }.sorted { $0.date > $1.date }.first
    }
}
