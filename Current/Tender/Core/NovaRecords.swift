import Foundation

extension NovaQuery {
    static func groceryAnswer(_ text: String, ledger: Ledger) -> String? {
        if let parts = capture(#"^(?:price history for|prices for|price of) (.+)$"#, text) {
            do {
                let item = try VoiceCommand.match(parts[0], in: ledger.groceries, named: \.name)
                guard !item.observations.isEmpty else { return "No saved prices for \(item.name). Open Groceries to record a price." }
                return "Saved prices for \(item.name):\n" + item.observations.sorted { $0.date > $1.date }.prefix(10).map {
                    "\(Money.format($0.price)) at \($0.store.isEmpty ? "unknown store" : $0.store), \($0.date.formatted(date: .abbreviated, time: .omitted))"
                }.joined(separator: "\n") + "\nPrices are historical observations, not live store prices."
            } catch { return error.localizedDescription }
        }
        guard ["my groceries", "grocery list", "what is on my grocery list", "what's on my grocery list", "shopping list", "grocery estimate", "how much will my groceries cost"].contains(text) else { return nil }
        let items = ledger.groceries.filter { !$0.checked && $0.purchasedAt == nil }
        guard !items.isEmpty else { return "Your grocery list is empty." }
        let known = items.reduce(Int64(0)) { $0 + ($1.estimatedUnitPrice ?? 0) * Int64($1.quantity) }
        let unknown = items.filter { $0.estimatedUnitPrice == nil }.count
        let rows = items.prefix(30).map { item in
            "\(item.quantity) × \(item.name)" + (item.storeName.map { " at \($0)" } ?? "") + (item.plannedAt.map { " · \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "") + (item.estimatedUnitPrice.map { " · estimated \(Money.format($0)) each" } ?? " · price unknown")
        }
        return "Your grocery list:\n" + rows.joined(separator: "\n") + "\nKnown-price subtotal: \(Money.format(known)); \(unknown) items have unknown prices. Estimates use saved observations and exclude unknown prices, taxes and fees." + (items.count > 30 ? " Showing 30 of \(items.count) items." : "")
    }
    static func billAnswer(_ text: String, ledger: Ledger, now: Date) -> String? {
        let supported = ["my bills", "my subscriptions", "upcoming bills", "upcoming subscriptions", "my trials", "fixed expenses", "my fixed expenses", "cancelled subscriptions", "my cancelled subscriptions"]
        guard supported.contains(text) else { return nil }
        let cancelled = text.contains("cancelled")
        let includeFixed = ["my bills", "upcoming bills", "fixed expenses", "my fixed expenses"].contains(text)
        var lines: [String] = []
        if includeFixed {
            let fixed = ledger.fixedExpenses(at: now)
            if !fixed.isEmpty {
                lines.append("Fixed expenses for \(MonthlyBudgetPlan.key(for: now)):")
                lines += fixed.prefix(20).map { bill in
                    let outstanding = ledger.fixedOutstanding(bill, at: now)
                    return "\(bill.name): \(Money.format(bill.amount)) · \(outstanding == 0 ? "paid" : Money.format(outstanding) + " outstanding")"
                }
            }
        }
        if !["fixed expenses", "my fixed expenses"].contains(text) {
            let bills = ledger.recurring.filter { bill in
                (cancelled ? bill.cancelledAt != nil : bill.cancelledAt == nil) && (text != "my trials" || bill.trialEndsAt != nil)
            }.sorted { ($0.trialEndsAt ?? $0.nextDue) < ($1.trialEndsAt ?? $1.nextDue) }
            if !bills.isEmpty { lines.append(cancelled ? "Cancelled tracking:" : "Recurring bills and trials:") }
            lines += bills.prefix(20).map { bill in
                let due = bill.trialEndsAt ?? bill.nextDue
                let past = due < Calendar.current.startOfDay(for: now)
                let status = cancelled ? "cancelled in \(AppName.text)" : (bill.trialEndsAt != nil ? (past ? "trial end recorded" : "trial ends") : (past ? "overdue" : "due"))
                return "\(bill.name): \(bill.renewalAmountUnknown == true ? "renewal amount unknown" : Money.format(bill.amount)) · \(status) \(due.formatted(date: .abbreviated, time: .omitted)) · reminder \(bill.remind ? "on" : "off")"
            }
            if bills.count > 20 { lines.append("Showing 20 of \(bills.count). Open Subscriptions for all records.") }
        }
        guard !lines.isEmpty else { return "There are no matching recorded bills or trials." }
        if text.hasPrefix("upcoming") { lines.append("Overdue items are included and labeled; these are recorded obligations, not a bank payment confirmation.") }
        return lines.joined(separator: "\n")
    }
    static func purchaseAnswer(_ text: String, ledger: Ledger, now: Date, calendar: Calendar) -> String? {
        if let captures = capture(#"^(?:find|search) (?:receipt item|receipts for) (.+)$"#, text) {
            let target = captures[0]
            let matches = ledger.expenses.filter { $0.date <= now }.sorted { $0.date > $1.date }.flatMap { expense in
                (expense.receipt?.items ?? []).filter { normalized($0.name).contains(target) }.map {
                    "\($0.quantity) × \($0.name): \(Money.format($0.total)) at \(expense.merchant), \(expense.date.formatted(date: .abbreviated, time: .omitted))"
                }
            }
            return matches.isEmpty ? "No saved receipt lines match ‘\(target)’." : "\(matches.count) saved receipt lines:\n" + matches.prefix(20).joined(separator: "\n") + "\nOpen Activity and select a purchase to view its receipt."
        }
        guard let (body, period) = NovaPeriod.splitSuffix(text, defaultPeriod: "all time", now: now, calendar: calendar) else { return nil }
        if ["recent receipts", "my receipts"].contains(body) {
            let expenses = ledger.expenses.filter { ($0.receipt != nil || $0.attachment != nil) && $0.date >= period.interval.start && $0.date < period.interval.end && $0.date <= now }.sorted { $0.date > $1.date }
            guard !expenses.isEmpty else { return "There are no saved receipts \(period.name)." }
            return "\(expenses.count) saved receipts \(period.name):\n" + expenses.prefix(10).map { "\($0.merchant) · \(Money.format($0.amount)) · \($0.date.formatted(date: .abbreviated, time: .omitted))\($0.bankPaymentPending == true ? " · pending" : "")" }.joined(separator: "\n") + "\nOpen Activity to view the original receipt or edit its details."
        }
        let isList = ["recent purchases", "my purchases", "purchases"].contains(body)
        let searchGroups = capture(#"^(?:find|search) purchases (at|for|with note) (.+)$"#, body)
        guard isList || searchGroups != nil else { return nil }
        var entries = ledger.spendingEntries(in: period.interval).filter { $0.date <= now }
        if !["recent purchases", "my purchases", "purchases"].contains(body) {
            guard let groups = searchGroups else { return nil }
            let target = groups[1]
            if groups[0] == "at" { entries = entries.filter { normalized($0.merchant) == target } }
            else {
                let expenseIDs = Set(ledger.expenses.filter { expense in
                    normalized(expense.note).contains(target) || (groups[0] == "for" && (normalized(expense.merchant).contains(target) || (expense.receipt?.items ?? []).contains { normalized($0.name).contains(target) }))
                }.map(\.id))
                entries = entries.filter { entry in (entry.expenseID.map { expenseIDs.contains($0) } ?? false) || (groups[0] == "for" && normalized(entry.merchant).contains(target)) }
            }
        }
        guard !entries.isEmpty else { return "No matching posted purchases \(period.name). Pending purchases are excluded." }
        return "\(entries.count) posted purchases \(period.name):\n" + sources(entries) + "\nSaved bank activity and manual purchases are matched by \(AppName.text)’s spending rules."
    }
}
