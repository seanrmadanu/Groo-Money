import Foundation

enum VoiceChange {
    case addGroceries([GroceryItem])
    case addGrocery(GroceryItem)
    case editGrocery(GroceryItem, GroceryItem)
    case archiveGrocery(GroceryItem)
    case envelope(BudgetCategory, MonthlyBudgetPlan, Int64, Date)
    case monthlyBudget(MonthlyBudgetPlan, Int64, Date)
    case addFixed(FixedExpense, Date)
    case markFixedPaid(FixedExpense, Date)
    case linkFixedPayment(SpendingEntry, FixedExpense, Date)
    case offlineBalance(Account, Int64)
    case profile(String?, String)
    case reminders(Bool, Bool)

    var canSaveFromSiri: Bool {
        if case .reminders(_, true) = self { return false }
        return true
    }

    var title: String {
        switch self {
        case .addGrocery, .addGroceries: "Add to Groceries"
        case .editGrocery: "Edit Grocery Item"
        case .archiveGrocery: "Archive Grocery Item"
        case .envelope: "Update Envelope"
        case .monthlyBudget: "Update Monthly Budget"
        case .addFixed: "Add Fixed Expense"
        case .markFixedPaid: "Mark as Paid"
        case .linkFixedPayment: "Link Payment"
        case .offlineBalance: "Update Balance"
        case .profile: "Update Profile"
        case .reminders: "Update Reminders"
        }
    }

    var detail: String {
        switch self {
        case .addGrocery(let item): "\(item.quantity) × \(item.name)"
        case .addGroceries(let items): items.map { "\($0.quantity) × \($0.name)" }.joined(separator: ", ")
        case .editGrocery(let before, let after):
            before.name == after.name ? "\(after.name) · Quantity \(after.quantity)" : "\(before.name) → \(after.name)"
        case .archiveGrocery(let item): item.name
        case .envelope(let category, _, let cents, _): "\(category.name) · \(Money.format(cents))"
        case .monthlyBudget(_, let cents, _): Money.format(cents)
        case .addFixed(let bill, _): "\(bill.name) · \(Money.format(bill.amount))"
        case .markFixedPaid(let bill, _): bill.name
        case .linkFixedPayment(let payment, let bill, _): "\(payment.merchant) · \(Money.format(payment.amount)) → \(bill.name)"
        case .offlineBalance(let account, let cents): "\(account.name) · \(Money.format(cents))"
        case .profile(_, let name): name
        case .reminders(_, let on): on ? "Reminders on" : "Reminders off"
        }
    }

    func apply(to ledger: inout Ledger, now: Date = Date()) throws {
        var next = ledger
        switch self {
        case .addGroceries(let items):
            guard !items.isEmpty, Set(items.map(\.id)).count == items.count, !next.groceries.contains(where: { item in items.contains { $0.id == item.id } }) else { throw VoiceCommandError.changed }
            next.groceries.append(contentsOf: items)
        case .addGrocery(let item):
            guard !next.groceries.contains(where: { $0.id == item.id }) else { throw VoiceCommandError.changed }
            next.groceries.append(item)
        case .editGrocery(let original, let edited):
            guard let index = next.groceries.firstIndex(of: original) else { throw VoiceCommandError.changed }
            next.groceries[index] = edited
        case .archiveGrocery(let item):
            guard next.groceries.contains(item) else { throw VoiceCommandError.changed }
            next.archiveGrocery(item.id)
        case .envelope(var category, let plan, let amount, let month):
            guard next.categories.contains(category), next.budgetPlan(at: month, now: now) == plan,
                  MonthlyBudgetPlan.key(for: month) == MonthlyBudgetPlan.key(for: now) else { throw VoiceCommandError.changed }
            category.limit = amount
            try next.setCategoryAllocation(category, for: month, now: now)
        case .monthlyBudget(let plan, let amount, let month):
            guard next.budgetPlan(at: month, now: now) == plan,
                  MonthlyBudgetPlan.key(for: month) == MonthlyBudgetPlan.key(for: now) else { throw VoiceCommandError.changed }
            let allocations = Dictionary(uniqueKeysWithValues: next.categories.map { ($0.id, plan.allocation(for: $0.id)) })
            try next.setMonthlyAllocations(allocations, total: amount, for: month, now: now)
        case .addFixed(let fixed, let month):
            guard MonthlyBudgetPlan.key(for: month) == MonthlyBudgetPlan.key(for: now),
                  !next.fixedExpenses(at: month, includeArchived: true).contains(where: { VoiceCommand.key($0.name) == VoiceCommand.key(fixed.name) }) else { throw VoiceCommandError.changed }
            try next.saveFixedExpense(fixed, for: month)
        case .markFixedPaid(let fixed, let month):
            guard next.fixedExpenses(at: month).contains(fixed), next.fixedOutstanding(fixed, at: month) > 0,
                  MonthlyBudgetPlan.key(for: month) == MonthlyBudgetPlan.key(for: now) else { throw VoiceCommandError.changed }
            try next.setFixedExpensePaid(fixed.id, paid: true, in: month)
        case .linkFixedPayment(let payment, let fixed, let month):
            guard MonthlyBudgetPlan.key(for: month) == MonthlyBudgetPlan.key(for: now),
                  next.fixedExpenses(at: month).contains(fixed) else { throw VoiceCommandError.changed }
            try next.linkFixedExpensePayment(payment, to: fixed.id, in: month)
        case .offlineBalance(let account, let amount):
            guard next.activeAccounts.contains(account), account.bankAccountKey == nil else { throw VoiceCommandError.changed }
            next.setBalance(accountID: account.id, available: amount)
        case .profile(let prior, let name):
            guard next.profileName == prior else { throw VoiceCommandError.changed }
            next.profileName = name
        case .reminders(let prior, let enabled):
            guard (next.appPreferences?.remindersEnabled ?? true) == prior else { throw VoiceCommandError.changed }
            var preferences = next.appPreferences ?? AppPreferences()
            preferences.remindersEnabled = enabled
            next.appPreferences = preferences
        }
        ledger = try next.validated()
    }
}

extension VoiceCommand {
    func change(in ledger: Ledger, now: Date = Date()) throws -> VoiceChange {
        func grocery(_ name: String) throws -> GroceryItem {
            try Self.match(name, in: ledger.groceries.filter { !$0.checked && $0.purchasedAt == nil }, named: \.name)
        }
        let result: VoiceChange
        switch self {
        case .addGrocery(let name, let quantity):
            return .addGrocery(GroceryItem(name: name, quantity: quantity, plannedAt: now))
        case .renameGrocery(let name, let newName):
            let item = try grocery(name)
            var edited = item
            edited.name = newName
            return .editGrocery(item, edited)
        case .groceryQuantity(let name, let quantity):
            let item = try grocery(name)
            var edited = item
            edited.quantity = quantity
            return .editGrocery(item, edited)
        case .archiveGrocery(let name):
            return .archiveGrocery(try grocery(name))
        case .envelope(let name, let amount):
            let category = try Self.match(name, in: ledger.categories, named: \.name)
            result = .envelope(category, ledger.budgetPlan(at: now), amount, now)
        case .monthlyBudget(let amount):
            result = .monthlyBudget(ledger.budgetPlan(at: now), amount, now)
        case .addFixed(let name, let amount):
            result = .addFixed(FixedExpense(name: name, amount: amount), now)
        case .markFixedPaid(let name):
            let bill = try Self.match(name, in: ledger.fixedExpenses(at: now), named: \.name)
            guard ledger.fixedOutstanding(bill, at: now) > 0 else { throw VoiceCommandError.alreadyPaid }
            return .markFixedPaid(bill, now)
        case .linkFixedPayment(let merchant, let name):
            let bill = try Self.match(name, in: ledger.fixedExpenses(at: now), named: \.name)
            let accounts = ledger.activeAccounts.filter { bill.paymentAccountID == nil || $0.id == bill.paymentAccountID }
            let candidates = accounts.flatMap { ledger.fixedExpensePaymentCandidates(accountID: $0.id, in: now, now: now).values }
            let payment: SpendingEntry
            do {
                payment = try Self.match(merchant, in: candidates, named: \.merchant)
            } catch VoiceCommandError.missing {
                let prefix = Self.key(merchant) + " "
                let matches = candidates.filter { Self.key($0.merchant).hasPrefix(prefix) }
                guard let first = matches.first else { throw VoiceCommandError.missing(merchant) }
                guard matches.count == 1 else { throw VoiceCommandError.ambiguous(merchant) }
                payment = first
            }
            return .linkFixedPayment(payment, bill, now)
        case .offlineBalance(let name, let amount):
            return .offlineBalance(try Self.match(name, in: ledger.activeAccounts.filter { $0.bankAccountKey == nil }, named: \.name), amount)
        case .renameProfile(let name):
            return .profile(ledger.profileName, name)
        case .reminders(let enabled):
            return .reminders(ledger.appPreferences?.remindersEnabled ?? true, enabled)
        case .open, .purchase, .subscription, .editSubscription, .editPurchase:
            throw VoiceCommandError.unsupported
        }
        var draft = ledger
        try result.apply(to: &draft, now: now)
        return result
    }
}
