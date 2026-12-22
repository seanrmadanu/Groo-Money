import Foundation

/// Read-only local retrieval and calculations. No model-generated amount enters an answer.
enum NovaQuery {
    static func answer(_ request: String, ledger: Ledger, now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard request.count <= 1000, !request.contains("\0") else { return nil }
        let text = normalized(request)
        if ["hi", "hello", "hey", "hi nova", "hello nova", "hey nova"].contains(text) {
            return "Hi, I’m Nova. Ask about your money, check a purchase, or tell me what to add. I’ll show you any change before saving it."
        }
        if ["help", "what can you do", "what can i ask", "nova help"].contains(text) {
            return "I can look up balances, spending, budgets, groceries and prices, bills, trials, purchases and receipt items. Try ‘Spending at Costco from Cash this month’, ‘Compare spending this month and last month’, ‘Can I afford $20 in Groceries’, or ‘Find receipts for milk’.\nI can prepare purchases, grocery lists, budgets, fixed bills, balance updates and reminders for review. For matching bank purchases, receipt capture, detailed edits, restoring items, exports or privacy controls, I open \(AppName.text)’s existing screens. I can’t move money or cancel a service with its provider."
        }
        if let comparison = comparison(text, ledger: ledger, now: now, calendar: calendar) { return comparison }
        if let spending = NovaSpendingRequest.parse(text, now: now, calendar: calendar) { return spending.answer(ledger: ledger, now: now) }
        if let result = accountAnswer(text, ledger: ledger) { return result }
        if let result = budgetAnswer(text, ledger: ledger, now: now) { return result }
        if let result = shoppingAnswer(text, ledger: ledger, now: now) { return result }
        if let result = groceryAnswer(text, ledger: ledger) { return result }
        if let result = billAnswer(text, ledger: ledger, now: now) { return result }
        if let result = purchaseAnswer(text, ledger: ledger, now: now, calendar: calendar) { return result }
        if ["what is archived", "my archive", "archived items", "archive summary"].contains(text) {
            let a = ledger.archivedItems
            let names = (a?.groceries.map(\.name) ?? []) + (a?.recurring.map(\.name) ?? []) + (a?.expenses.map { $0.expense.merchant } ?? [])
            return "Archive: \(a?.expenses.count ?? 0) purchases, \(a?.recurring.count ?? 0) recurring bills, \(a?.groceries.count ?? 0) grocery items, and \(a?.envelopes.count ?? 0) envelopes.\n" + names.prefix(10).joined(separator: ", ") + "\nSay ‘Open Archive’ to review and restore items."
        }
        if ["my reminders", "reminder status", "are reminders on"].contains(text) {
            let enabled = ledger.appPreferences?.remindersEnabled ?? true
            return "\(AppName.text)’s reminders are \(enabled ? "enabled" : "disabled"). System notification permission also needs to be enabled. Say ‘Open reminders’ to review settings, or ‘Edit subscription [name]’ to change a bill’s reminder."
        }
        return nil
    }

    static func normalized(_ text: String) -> String {
        VoiceCommand.key(text).trimmingCharacters(in: CharacterSet(charactersIn: " ?!."))
    }
    static func capture(_ pattern: String, _ text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive), let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).map { index in Range(match.range(at: index), in: text).map { String(text[$0]) } ?? "" }
    }
    static func sources(_ entries: [SpendingEntry]) -> String {
        let rows = entries.prefix(8).map { "• \($0.merchant) · \(Money.format($0.amount)) · \($0.date.formatted(date: .abbreviated, time: .omitted))" }
        return rows.joined(separator: "\n") + (entries.count > 8 ? "\nShowing 8 of \(entries.count). Open Activity for all records." : "")
    }
    static func followUp(_ request: String, previous: String?) -> String? {
        guard let previous, NovaSpendingRequest.parse(normalized(previous), now: Date(), calendar: .current) != nil,
              let parts = capture("^(?:what about|and|how about) (" + NovaPeriod.suffixPattern + ")$", normalized(request)) else { return nil }
        let base = normalized(previous).replacingOccurrences(of: " (" + NovaPeriod.suffixPattern + ")$", with: "", options: .regularExpression)
        return base + " " + parts[0]
    }
    private static func comparison(_ text: String, ledger: Ledger, now: Date, calendar: Calendar) -> String? {
        guard let parts = capture("^compare spending(.*?) (" + NovaPeriod.suffixPattern + ") (?:and|vs|versus|with) (" + NovaPeriod.suffixPattern + ")$", text),
              let first = NovaSpendingRequest.parse("spending" + parts[0] + " " + parts[1], now: now, calendar: calendar),
              let second = NovaSpendingRequest.parse("spending" + parts[0] + " " + parts[2], now: now, calendar: calendar) else { return nil }
        do {
            let a = try first.entries(in: ledger, now: now).reduce(Int64(0)) { $0 + $1.amount }
            let b = try second.entries(in: ledger, now: now).reduce(Int64(0)) { $0 + $1.amount }
            return "Recorded spending\(first.scope): \(Money.format(a)).\nRecorded spending\(second.scope): \(Money.format(b)).\n\(Money.format(abs(a - b))) \(a >= b ? "more" : "less") in the first period. A current period is incomplete; this compares recorded totals, not projected spending."
        } catch { return error.localizedDescription }
    }
    private static func accountAnswer(_ text: String, ledger: Ledger) -> String? {
        var accounts: [Account]
        if ["accounts", "show my accounts", "what are my balances", "account balances", "my balances", "how much money do i have"].contains(text) { accounts = ledger.activeAccounts }
        else if let parts = capture(#"^(?:balance (?:of|for)|how much (?:money )?(?:is |do i have )?in) (.+)$"#, text) {
            do { accounts = [try VoiceCommand.match(parts[0], in: ledger.accounts, named: \.name)] }
            catch { return error.localizedDescription }
        } else { return nil }
        guard !accounts.isEmpty else { return "There are no active accounts." }
        return accounts.prefix(20).map { account in
            "\(account.name): \(Money.format(account.available))\(account.isArchived == true ? " (archived)" : ""), updated \((account.snapshotAt ?? account.updated).formatted(date: .abbreviated, time: .shortened))\(account.needsReconnection == true ? ", needs reconnection" : "")"
        }.joined(separator: "\n") + "\nSaved balances may differ from your bank’s current balance." + (accounts.count > 20 ? " Showing 20 of \(accounts.count) accounts." : "")
    }
    private static func budgetAnswer(_ text: String, ledger: Ledger, now: Date) -> String? {
        // Monthly allocations use the ledger's Gregorian local calendar, including for tests.
        let calendar = MonthlyBudgetPlan.calendar
        guard let (body, period) = NovaPeriod.splitSuffix(text, defaultPeriod: "this month", now: now, calendar: calendar),
              ["my budget", "budget", "monthly budget", "what is my budget", "how much is my budget", "budget remaining"].contains(body),
              ["this month", "last month"].contains(period.name) || MonthlyBudgetPlan.validKey(period.name) else { return nil }
        let anchor = period.interval.start
        let plan = ledger.budgetPlan(at: anchor, now: now)
        let summary = SpendingSummary(entries: ledger.spendingEntries(in: period.interval).filter { $0.date <= now }, calendar: calendar)
        let rows = ledger.categories.map { category in
            let allocation = plan.allocation(for: category.id), spent = summary.categories[category.id] ?? 0
            return "\(category.name): \(Money.format(allocation)) allocated · \(Money.format(spent)) spent · \(Money.format(allocation - spent)) remaining"
        }
        let explicit = ledger.monthlyBudgetPlans?[MonthlyBudgetPlan.key(for: anchor)] != nil
        return "Budget \(period.name): \(Money.format(plan.total)).\n" + rows.joined(separator: "\n") + "\nUnpaid fixed-expense reserve: \(Money.format(ledger.fixedReserve(at: anchor)))." + (!explicit ? " No separate plan was saved for this month; \(AppName.text)’s default allocations are shown." : "")
    }
    private static func shoppingAnswer(_ text: String, ledger: Ledger, now: Date) -> String? {
        guard let captures = capture(#"^(?:can i afford|check) \$?(\d+(?:\.\d{1,2})?) (?:for|in) (.+)$"#, text), let amount = Money.cents(captures[0]) else { return nil }
        guard amount > 0 else { return "Enter an amount greater than zero for a shopping check." }
        do {
            let category = try VoiceCommand.match(captures[1], in: ledger.categories, named: \.name)
            let result = ledger.shopping(amount: amount, category: category, at: now)
            guard result.hasAccount else { return "Add an account before using the shopping estimate." }
            return "Recorded shopping estimate for \(Money.format(amount)) in \(category.name): \(result.fits ? "fits" : "does not fit") \(AppName.text)’s shopping calculation.\nCategory afterward: \(Money.format(result.categoryAfter)). Saved balances after recurring reserves and this purchase: \(Money.format(result.cashAfter)).\nFixed-expense reserve tracked separately: \(Money.format(ledger.fixedReserve(at: now))). This is an estimate, not a guarantee of affordability; unknown obligations and stale balances can change the result. Open Shopping to review."
        } catch { return error.localizedDescription }
    }
    static func groceryBatch(_ request: String, now: Date = Date()) throws -> VoiceChange? {
        guard request.count <= 1000, !request.contains("\0") else { throw VoiceCommandError.invalidValue }
        let text = request.trimmingCharacters(in: CharacterSet(charactersIn: " ?!."))
        guard let groups = capture(#"^add (.+) to (?:my )?(?:groceries|grocery list|shopping list|cart)$"#, text), groups[0].contains(",") || groups[0].range(of: " and ", options: .caseInsensitive) != nil else { return nil }
        // Commas are explicit separators. Spoken conjunctions are also supported,
        // with the complete item breakdown always shown before confirmation.
        let raw = groups[0].replacingOccurrences(of: #",\s*and\s+"#, with: ",", options: [.regularExpression, .caseInsensitive])
        let pieces = raw.contains(",") ? raw.components(separatedBy: ",") : raw.components(separatedBy: " and ")
        guard (2...20).contains(pieces.count), pieces.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { throw VoiceCommandError.invalidValue }
        let items = try pieces.map { piece -> GroceryItem in
            guard case .addGrocery(let name, let quantity) = try VoiceCommand.parse("add \(piece.trimmingCharacters(in: .whitespaces)) to groceries") else { throw VoiceCommandError.unsupported }
            return GroceryItem(name: name, quantity: quantity, plannedAt: now)
        }
        return .addGroceries(items)
    }
}
