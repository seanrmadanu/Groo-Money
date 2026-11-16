import Foundation

public struct FixedExpense: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID = UUID()
    public var name: String
    public var amount: Int64
    public var archivedAt: Date? = nil
    public var paymentAccountID: UUID? = nil
    public var paidExternally: Bool? = nil
    public var assistantOrigin: AssistantOrigin? = nil
    public var assistantLastEdit: AssistantOrigin? = nil
    public init(id: UUID = UUID(), name: String, amount: Int64) { self.id = id; self.name = name; self.amount = amount }
}

public struct MonthlyBudgetPlan: Codable, Equatable, Sendable {
    public var total: Int64
    // String UUIDs keep allocations keyed by category in the synced JSON.
    var envelopeAllocations: [String: Int64] = [:]

    public func allocation(for categoryID: UUID) -> Int64 {
        envelopeAllocations[categoryID.uuidString] ?? 0
    }

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    static func key(for date: Date) -> String {
        let components = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", components.year ?? 0, components.month ?? 0)
    }

    static func validKey(_ key: String) -> Bool {
        key.utf8.count == 7 && key.range(of: #"^(?!0000)[0-9]{4}-(0[1-9]|1[0-2])$"#, options: .regularExpression) != nil
    }
}

public struct SpendingEntry: Identifiable, Equatable, Sendable {
    public var id: String
    public var merchant: String
    public var amount: Int64
    public var date: Date
    public var accountID: UUID
    public var categoryID: UUID?
    public var fixedExpenseID: UUID?
    public var expenseID: UUID?
    public var bankTransactionID: String?
    public var assistantOrigin: AssistantOrigin? = nil
    public var assistantLastEdit: AssistantOrigin? = nil
}

public struct SpendingSummary: Sendable {
    public var entries: [SpendingEntry]
    public var total: Int64 = 0
    public var unassigned: Int64 = 0
    public var fixed: Int64 = 0
    public var categories: [UUID: Int64] = [:]
    public var days: [Date: Int64] = [:]
    public var fixedByDay: [Date: Int64] = [:]
    public var unassignedByDay: [Date: Int64] = [:]
    public var envelopeTotal: Int64 { total - fixed }
    public init(entries: [SpendingEntry], calendar: Calendar = .current) {
        self.entries = entries
        for entry in entries {
            let day = calendar.startOfDay(for: entry.date)
            total += entry.amount
            days[day, default: 0] += entry.amount
            if entry.fixedExpenseID != nil {
                fixed += entry.amount
                fixedByDay[day, default: 0] += entry.amount
            } else if let category = entry.categoryID {
                categories[category, default: 0] += entry.amount
            } else {
                unassigned += entry.amount
                unassignedByDay[day, default: 0] += entry.amount
            }
        }
    }
}

extension Ledger {
    public func fixedExpenses(at date: Date, includeArchived: Bool = false) -> [FixedExpense] {
        let scoped = monthlyFixedExpenses?[MonthlyBudgetPlan.key(for: date)] ?? []
        let overrides = Set(scoped.map(\.id))
        let shared = (fixedExpenses ?? []).filter { !overrides.contains($0.id) }
        return (shared + scoped).filter { includeArchived || $0.archivedAt == nil }
    }
    static func validFixedExpenses(_ records: [FixedExpense]) -> Bool {
        records.count <= 1000 && Set(records.map(\.id)).count == records.count && records.allSatisfy {
            !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.name.count <= 80 &&
                $0.name.rangeOfCharacter(from: .controlCharacters) == nil && (1...99_999_999_999).contains($0.amount)
        }
    }
    public func fixedPaid(_ fixed: FixedExpense, at date: Date = Date()) -> Int64 {
        let interval = month(at: date, calendar: MonthlyBudgetPlan.calendar)
        return expenses.filter { $0.bankPaymentPending != true && $0.fixedExpenseID == fixed.id && $0.date >= interval.start && $0.date < interval.end }.reduce(0) { $0 + $1.amount }
    }
    public func fixedPending(_ fixed: FixedExpense, at date: Date) -> Int64 {
        let interval = month(at: date, calendar: MonthlyBudgetPlan.calendar)
        return expenses.filter { $0.bankPaymentPending == true && $0.fixedExpenseID == fixed.id && $0.date >= interval.start && $0.date < interval.end }.reduce(0) { $0 + $1.amount }
    }
    public func fixedOutstanding(_ fixed: FixedExpense, at date: Date = Date()) -> Int64 {
        fixed.paidExternally == true ? 0 : max(0, fixed.amount - fixedPaid(fixed, at: date))
    }
    public mutating func setFixedExpensePaid(_ id: UUID, paid: Bool, in month: Date) throws {
        guard month <= Date(), var fixed = fixedExpenses(at: month).first(where: { $0.id == id }) else {
            throw LedgerError.staleEdit
        }
        fixed.paidExternally = paid ? true : nil
        try saveFixedExpense(fixed, for: month)
    }
    public func fixedExpensePaymentCandidates(accountID: UUID, in date: Date, now: Date = Date()) -> [String: SpendingEntry] {
        guard let account = activeAccounts.first(where: { $0.id == accountID }) else { return [:] }
        let interval = month(at: date, calendar: MonthlyBudgetPlan.calendar)
        let transactions = bankTransactions(for: account)
        let archived = Set((archivedItems?.expenses ?? []).compactMap { $0.expense.bankTransactionID })
        let bank = Dictionary(uniqueKeysWithValues: transactions.filter {
            $0.canLinkAsFixedPayment && !archived.contains($0.id)
        }.map { ($0.id, $0) })
        let linked = Set(expenses.compactMap(\.bankTransactionID))
        var result: [String: SpendingEntry] = [:]
        for entry in spendingEntries(in: interval) where entry.accountID == accountID && entry.fixedExpenseID == nil && entry.date <= now {
            if let id = entry.bankTransactionID, bank[id] != nil {
                result["bank:" + id] = entry
            } else if let id = entry.expenseID {
                result["manual:" + id.uuidString] = entry
            }
        }
        let unrecorded = bank.values.filter { !linked.contains($0.id) && !$0.canRecord }
        guard !unrecorded.isEmpty else { return result }
        let debitsByIdentity = Dictionary(grouping: bank.values) { paymentMatchKey(amount: $0.amountCents, day: $0.purchaseDate!, merchant: $0.merchant) }
        let manualByIdentity = Dictionary(grouping: expenses.filter { $0.accountID == accountID && $0.bankTransactionID == nil }) {
            paymentMatchKey(amount: $0.amount, day: $0.date, merchant: $0.merchant)
        }
        for transaction in unrecorded {
            guard let date = transaction.purchaseDate, date >= interval.start, date < interval.end, date <= now else { continue }
            let key = paymentMatchKey(amount: transaction.amountCents, day: date, merchant: transaction.merchant)
            let matches = manualByIdentity[key] ?? []
            let match = matches.count == 1 && debitsByIdentity[key]?.count == 1 ? matches[0] : nil
            if let match {
                guard match.fixedExpenseID == nil, match.date <= now else { continue }
                result.removeValue(forKey: "manual:" + match.id.uuidString)
            }
            let rowID = "bank:" + transaction.id
            result[rowID] = SpendingEntry(id: rowID, merchant: transaction.merchant, amount: transaction.amountCents,
                date: date, accountID: accountID, categoryID: match?.categoryID ?? suggestedCategory(for: transaction)?.id,
                fixedExpenseID: nil, expenseID: match?.id, bankTransactionID: transaction.id)
        }
        return result
    }

    public mutating func linkFixedExpensePayment(_ entry: SpendingEntry, to id: UUID, in date: Date) throws {
        let rowID = entry.bankTransactionID.map { "bank:" + $0 } ?? entry.expenseID.map { "manual:" + $0.uuidString }
        guard fixedExpenses(at: date).contains(where: { $0.id == id }), let rowID,
              fixedExpensePaymentCandidates(accountID: entry.accountID, in: date)[rowID] == entry else { throw LedgerError.staleEdit }
        if let expenseID = entry.expenseID, let index = expenses.firstIndex(where: { $0.id == expenseID }) {
            if expenses[index].bankTransactionID == nil, let bankID = entry.bankTransactionID,
               let transaction = (bankActivity ?? []).lazy.flatMap(\.transactions).first(where: { $0.id == bankID }) {
                try recordBankDebit(transaction, categoryID: expenses[index].categoryID, matching: expenseID, fixedExpenseID: id)
            }
            expenses[index].fixedExpenseID = id
        } else {
            guard let transaction = (bankActivity ?? []).lazy.flatMap(\.transactions).first(where: { $0.id == entry.bankTransactionID }),
                  let categoryID = entry.categoryID ?? categories.first?.id else { throw LedgerError.invalidExpense }
            try recordBankDebit(transaction, categoryID: categoryID, fixedExpenseID: id)
        }
    }

    public mutating func unlinkFixedBankPayment(expenseID: UUID, transactionID: String) throws {
        guard let index = expenses.firstIndex(where: { $0.id == expenseID && $0.bankTransactionID == transactionID && $0.fixedExpenseID != nil }),
              let transaction = (bankActivity ?? []).lazy.flatMap(\.transactions).first(where: { $0.id == transactionID }),
              !transaction.canRecord else { throw LedgerError.staleEdit }
        if expenses[index].importedFromBank == true {
            removeExpense(id: expenseID)
        } else {
            expenses[index].bankTransactionID = nil
            expenses[index].bankPaymentPending = nil
            expenses[index].fixedExpenseID = nil
        }
    }
    public func fixedReserve(at date: Date = Date()) -> Int64 {
        let interval = month(at: date, calendar: MonthlyBudgetPlan.calendar)
        var paid: [UUID: Int64] = [:]
        for expense in expenses where expense.bankPaymentPending != true && expense.date >= interval.start && expense.date < interval.end {
            if let id = expense.fixedExpenseID { paid[id, default: 0] += expense.amount }
        }
        return fixedExpenses(at: date).reduce(0) { $0 + ($1.paidExternally == true ? 0 : max(0, $1.amount - (paid[$1.id] ?? 0))) }
    }
    public func budgetCapacity(at date: Date = Date()) -> Int64 { max(0, available - fixedReserve(at: date)) }
    public mutating func saveFixedExpense(_ fixed: FixedExpense, for month: Date = Date()) throws {
        var next = self
        let key = MonthlyBudgetPlan.key(for: month)
        var records = next.monthlyFixedExpenses?[key] ?? []
        if let index = records.firstIndex(where: { $0.id == fixed.id }) { records[index] = fixed }
        else { records.append(fixed) }
        if next.monthlyFixedExpenses == nil { next.monthlyFixedExpenses = [:] }
        next.monthlyFixedExpenses?[key] = records
        self = try next.validated()
    }
    public mutating func setCategoryAllocation(_ category: BudgetCategory) throws {
        let now = Date()
        if monthlyBudgetPlans?[MonthlyBudgetPlan.key(for: now)] != nil {
            try setCategoryAllocation(category, for: now, now: now)
            return
        }
        guard category.limit >= 0, category.limit <= 99_999_999_999 else { throw LedgerError.invalidBackup }
        let assigned = allocatedToEnvelopes - (categories.first { $0.id == category.id }?.limit ?? 0) + category.limit
        guard assigned <= min(monthlyBudget, budgetCapacity()) else { throw LedgerError.budgetUnavailable }
        if let index = categories.firstIndex(where: { $0.id == category.id }) { categories[index] = category }
        else { categories.append(category) }
    }

    public mutating func setCategoryAllocation(_ category: BudgetCategory, for month: Date, now: Date = Date()) throws {
        guard (0...99_999_999_999).contains(category.limit) else { throw LedgerError.invalidBackup }
        var next = self
        var updated = category
        var plan = budgetPlan(at: month, now: now)
        if let index = next.categories.firstIndex(where: { $0.id == category.id }) {
            updated.limit = next.categories[index].limit
            next.categories[index] = updated
        } else {
            updated.limit = 0
            next.categories.append(updated)
        }
        plan.envelopeAllocations[category.id.uuidString] = category.limit == 0 ? nil : category.limit
        let limit = min(plan.total, budgetPlanFundingLimit(for: month, now: now) ?? plan.total)
        guard next.allocatedToEnvelopes(in: plan) <= limit else { throw LedgerError.budgetUnavailable }
        if next.monthlyBudgetPlans == nil { next.monthlyBudgetPlans = [:] }
        next.monthlyBudgetPlans?[MonthlyBudgetPlan.key(for: month)] = plan
        self = next
    }

    public var reviewableBankPurchases: [BankTransaction] {
        let keys = Set(activeAccounts.compactMap(\.bankAccountKey))
        let archived = Set((archivedItems?.expenses ?? []).compactMap { $0.expense.bankTransactionID })
        return (bankActivity ?? []).flatMap(\.transactions).filter { $0.canRecord && keys.contains($0.accountKey) && !archived.contains($0.id) }
    }
    public func manualCandidates(for transaction: BankTransaction) -> [Expense] {
        guard let account = accounts.first(where: { $0.bankAccountKey == transaction.accountKey }), let date = transaction.purchaseDate else { return [] }
        return expenses.filter { $0.accountID == account.id && $0.bankTransactionID == nil && $0.amount == transaction.amountCents && abs($0.date.timeIntervalSince(date)) < 4 * 86400 }
    }
    public func exactManualMatch(for transaction: BankTransaction) -> Expense? {
        guard transaction.canRecord, let date = transaction.purchaseDate else { return nil }
        let candidates = manualCandidates(for: transaction).filter {
            Calendar.current.isDate($0.date, inSameDayAs: date) && budgetMerchantKey($0.merchant) == budgetMerchantKey(transaction.merchant)
        }
        let identicalBank = reviewableBankPurchases.filter {
            $0.accountKey == transaction.accountKey && $0.amountCents == transaction.amountCents && $0.date == transaction.date && budgetMerchantKey($0.merchant) == budgetMerchantKey(transaction.merchant)
        }
        return candidates.count == 1 && identicalBank.count == 1 ? candidates[0] : nil
    }
    /// One spend fact per posted debit. Exact, unambiguous same-day manual
    /// receipts stand in for the bank debit until the match is reviewed.
    public func spendingEntries(in interval: DateInterval) -> [SpendingEntry] {
        let bank = reviewableBankPurchases.filter { $0.purchaseDate! >= interval.start && $0.purchaseDate! < interval.end }
        let accountsByKey = Dictionary(uniqueKeysWithValues: accounts.compactMap { account in account.bankAccountKey.map { ($0, account.id) } })
        let linked = Set(expenses.compactMap(\.bankTransactionID))
        func key(_ account: UUID, _ amount: Int64, _ date: Date, _ merchant: String) -> String {
            account.uuidString + ":" + String(amount) + ":" + String(Calendar.current.startOfDay(for: date).timeIntervalSinceReferenceDate) + ":" + budgetMerchantKey(merchant)
        }
        let manualReceipts = expenses.filter { $0.bankTransactionID == nil }
        let manual = Dictionary(grouping: manualReceipts.filter { $0.date >= interval.start && $0.date < interval.end }) { key($0.accountID, $0.amount, $0.date, $0.merchant) }
        let receiptAmounts = Dictionary(grouping: manualReceipts) { ReceiptAmount(account: $0.accountID, amount: $0.amount) }
        let unlinked = bank.filter { !linked.contains($0.id) }
        let bankGroups = Dictionary(grouping: unlinked) { key(accountsByKey[$0.accountKey]!, $0.amountCents, $0.purchaseDate!, $0.merchant) }
        var inferred: [UUID: String] = [:]
        for (group, transactions) in bankGroups where transactions.count == 1 {
            if let candidates = manual[group], candidates.count == 1 { inferred[candidates[0].id] = transactions[0].id }
        }
        let covered = linked.union(inferred.values)
        var result = expenses.filter { $0.bankPaymentPending != true && $0.date >= interval.start && $0.date < interval.end }.map {
            SpendingEntry(id: "expense:" + $0.id.uuidString, merchant: $0.merchant, amount: $0.amount, date: $0.date, accountID: $0.accountID,
                categoryID: $0.categoryID, fixedExpenseID: $0.fixedExpenseID, expenseID: $0.id, bankTransactionID: $0.bankTransactionID ?? inferred[$0.id], assistantOrigin: $0.assistantOrigin, assistantLastEdit: $0.assistantLastEdit)
        }
        result += bank.filter { !covered.contains($0.id) }.map {
            let account = accountsByKey[$0.accountKey]!
            let date = $0.purchaseDate!
            let candidates = receiptAmounts[ReceiptAmount(account: account, amount: $0.amountCents)] ?? []
            let ambiguous = candidates.contains { abs($0.date.timeIntervalSince(date)) < 4 * 86400 }
            return SpendingEntry(id: "bank:" + $0.id, merchant: $0.merchant, amount: $0.amountCents, date: date, accountID: account,
                categoryID: ambiguous ? nil : suggestedCategory(for: $0)?.id, fixedExpenseID: nil, expenseID: nil, bankTransactionID: $0.id, assistantLastEdit: bankTransactionDetails?[$0.id]?.assistantLastEdit)
        }
        return result.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
    }
    public func envelopeSpent(category: UUID? = nil, in interval: DateInterval) -> Int64 {
        spendingEntries(in: interval).filter { $0.fixedExpenseID == nil && (category == nil || $0.categoryID == category) }.reduce(0) { $0 + $1.amount }
    }
    public func suggestedCategory(for transaction: BankTransaction) -> BudgetCategory? {
        let source = transaction.category.uppercased()
        let symbol: String?
        if source.contains("GROCERIES") { symbol = "carrot" }
        else if source.hasPrefix("FOOD_AND_DRINK") { symbol = "cup.and.saucer" }
        else if source.hasPrefix("TRANSPORTATION") || source.hasPrefix("TRAVEL") { symbol = "tram" }
        else if source.hasPrefix("RENT_AND_UTILITIES") { symbol = "house" }
        else if source.hasPrefix("MEDICAL") || source.hasPrefix("PERSONAL_CARE") { symbol = "heart" }
        else if source.hasPrefix("GENERAL_MERCHANDISE") { symbol = "bag" }
        else { symbol = nil }
        guard let symbol else { return nil }
        let matches = categories.filter { $0.symbol == symbol }
        return matches.count == 1 ? matches[0] : nil
    }
    public func suggestedPurchases(in interval: DateInterval) -> [BankTransaction] {
        let linked = Set(expenses.compactMap(\.bankTransactionID))
        return reviewableBankPurchases.filter {
            $0.purchaseDate! >= interval.start && $0.purchaseDate! < interval.end && !linked.contains($0.id) && suggestedCategory(for: $0) != nil && (manualCandidates(for: $0).isEmpty || exactManualMatch(for: $0) != nil)
        }
    }
    @discardableResult public mutating func categorizeSuggestedPurchases(in interval: DateInterval) throws -> Int {
        let suggestions = suggestedPurchases(in: interval)
        var next = self
        for transaction in suggestions {
            guard let category = next.suggestedCategory(for: transaction) else { continue }
            let receipt = next.exactManualMatch(for: transaction)
            try next.recordBankPurchase(transaction, categoryID: receipt?.categoryID ?? category.id, matching: receipt?.id)
        }
        self = try next.validated()
        return suggestions.count
    }
}

private struct ReceiptAmount: Hashable {
    let account: UUID
    let amount: Int64
}

private func paymentMatchKey(amount: Int64, day: Date, merchant: String) -> String {
    "\(amount):\(Calendar.current.startOfDay(for: day).timeIntervalSinceReferenceDate):\(budgetMerchantKey(merchant))"
}

private func budgetMerchantKey(_ name: String) -> String {
    name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX")).components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
}
