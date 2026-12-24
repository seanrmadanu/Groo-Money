import Foundation

/// A natural question after a language model has sorted it into a fixed form.
/// The form says what to look up. Every amount below comes from the ledger.
/// The server's copy of this form is `planSchema` in backend/nova-plan.mjs.
struct NovaPlan: Codable, Equatable {
    enum Topic: String, Codable {
        case spending, accounts, budget, afford, bills, trials, groceries, prices, receipts, purchases, change, help, chat, care, urgent
        case offTopic = "off_topic", unclear
    }
    enum Show: String, Codable {
        case total, largest
        case byCategory = "by_category", byMerchant = "by_merchant", averagePerDay = "average_per_day"
    }
    struct Answer: Equatable {
        var text: String
        /// How Nova read the question, shown so a wrong reading is easy to spot.
        var reading: String?
    }

    var topic: Topic
    var period = "none"
    var compareTo = "none"
    var show = Show.total
    var merchant = ""
    var category = ""
    var account = ""
    var search = ""
    var amount = ""
    /// Only for `chat`: the one text the model writes. The server checks it first.
    var reply = ""

    /// Nil means the plan doesn't fit this ledger, so Nova should ask for a clearer question.
    func answer(ledger: Ledger, now: Date = Date(), calendar: Calendar = .current) -> Answer? {
        func saved(_ request: String, _ reading: String) -> Answer? {
            NovaQuery.answer(request, ledger: ledger, now: now, calendar: calendar).map { Answer(text: $0, reading: reading) }
        }
        let when = period == "none" ? "" : " " + period
        switch topic {
        case .spending: return spendingAnswer(ledger: ledger, now: now, calendar: calendar)
        case .accounts:
            guard !account.isEmpty else { return saved("account balances", "Account balances") }
            let matches = ledger.activeAccounts.filter { Self.name($0.name, contains: account) }
            guard matches.count < 2 else { return Answer(text: "More than one account matches ‘\(account)’: \(matches.map(\.name).joined(separator: ", ")). Which one do you mean?") }
            guard let match = matches.first else { return Answer(text: "I can’t find an account called ‘\(account)’.") }
            return saved("balance for " + match.name, "Balance for " + match.name)
        case .budget:
            guard !category.isEmpty else { return saved("my budget" + when, "Budget" + when) }
            return categoryBudgetAnswer(ledger: ledger, now: now)
        case .afford: return saved("can i afford $\(amount) in \(category)", "Can I afford $\(amount) in \(category)")
        case .bills: return saved("my bills", "Bills and subscriptions")
        case .trials: return saved("my trials", "Trials")
        case .groceries: return saved("my groceries", "Grocery list")
        case .prices:
            guard !search.isEmpty else { return nil }
            let matches = ledger.groceries.filter { Self.name($0.name, contains: search) }
            guard matches.count < 2 else { return Answer(text: "More than one item matches ‘\(search)’: \(matches.prefix(10).map(\.name).joined(separator: ", ")). Which one do you mean?") }
            return saved("price history for " + (matches.first?.name ?? search), "Saved prices for " + (matches.first?.name ?? search))
        case .receipts:
            guard !search.isEmpty else { return nil }
            return saved("find receipts for " + search, "Receipt items matching " + search)
        case .purchases:
            let target = merchant.isEmpty ? search : merchant
            // The saved lookup can't filter by these, and dropping them would change the question.
            guard category.isEmpty, account.isEmpty else { return nil }
            return target.isEmpty ? saved("my purchases" + when, "Purchases" + when) : saved("find purchases for " + target + when, "Purchases matching " + target + when)
        case .change:
            return Answer(text: "I only change things when you say exactly what to change. Try ‘Add two oat milks to groceries’ or ‘I spent $12 at Costco for Groceries’, and I’ll show it to you before saving.")
        case .offTopic:
            return Answer(text: "I’ll leave that one alone. I can help with your money, bills and shopping, or share a quick fact or a clean joke.")
        case .help:
            return Answer(text: "I can look up your spending, balances, budget, bills, trials, grocery list, receipts and past prices. Try ‘Where is my money going?’ or ‘Can I spend $60 on shopping?’ To change something, say exactly what, like ‘Add two oat milks to groceries’, and I’ll show it to you before saving.")
        case .urgent:
            return Answer(text: "This could be an emergency, and I can’t help with it. Please call 911 or your local emergency number now.")
        case .chat:
            let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty || text.count > 300 ? nil : Answer(text: text)
        case .care:
            return Answer(text: "I’m really sorry you’re going through this. I’m not the right help, but someone is there right now: in the US, call or text 988 at any hour. If you’re in danger, call 911 or your local emergency number.")
        case .unclear: return nil
        }
    }

    private func spendingAnswer(ledger: Ledger, now: Date, calendar: Calendar) -> Answer? {
        let first = period == "none" ? "this month" : period
        guard let current = spending(in: first, ledger: ledger, now: now, calendar: calendar) else { return nil }
        let scope = (merchant.isEmpty ? "" : " at " + merchant) + (category.isEmpty ? "" : " in " + category) + (account.isEmpty ? "" : " from " + account)
        let total = Self.total(current.entries)
        let note = "\nPending bank transactions, transfers and credits are excluded."
        if compareTo != "none" {
            guard let earlier = spending(in: compareTo, ledger: ledger, now: now, calendar: calendar) else { return nil }
            let before = Self.total(earlier.entries), change = total - before
            var text = "You spent \(Money.format(total)) \(first) and \(Money.format(before)) \(compareTo)\(scope). That’s " + (change == 0 ? "the same." : "\(Money.format(abs(change))) \(change > 0 ? "more" : "less").")
            if show == .byCategory || show == .byMerchant {
                let now = groups(current.entries, ledger: ledger), then = groups(earlier.entries, ledger: ledger)
                let changes = Set(now.keys).union(then.keys).map { ($0, (now[$0] ?? 0) - (then[$0] ?? 0)) }.filter { $0.1 != 0 }
                text += Self.lines(changes.sorted { abs($0.1) == abs($1.1) ? $0.0 < $1.0 : abs($0.1) > abs($1.1) }) { "\(Money.format(abs($0))) \($0 > 0 ? "more" : "less")" }
            }
            return Answer(text: text + note, reading: "Spending\(scope), \(first) compared with \(compareTo)")
        }
        let reading = "Spending\(scope), \(first)"
        guard !current.entries.isEmpty else { return Answer(text: "No recorded spending\(scope) \(first)." + note, reading: reading) }
        let opening = "You spent \(Money.format(total))\(scope) \(first), across \(current.entries.count) \(current.entries.count == 1 ? "purchase" : "purchases")."
        switch show {
        case .total: return Answer(text: opening + "\n" + NovaQuery.sources(current.entries) + note, reading: reading)
        case .largest: return Answer(text: opening + " The biggest:\n" + NovaQuery.sources(current.entries.sorted { $0.amount == $1.amount ? $0.date > $1.date : $0.amount > $1.amount }) + note, reading: reading + ", biggest first")
        case .byCategory, .byMerchant:
            let sorted = groups(current.entries, ledger: ledger).sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map { ($0.key, $0.value) }
            return Answer(text: opening + Self.lines(sorted) { Money.format($0) } + note, reading: reading + (show == .byCategory ? ", by category" : ", by store"))
        case .averagePerDay:
            // Counts from the first purchase for “all time”, and stops at today for a period still running.
            let start = first == "all time" ? current.entries.map(\.date).min() ?? now : current.interval.start
            let end = min(current.interval.end, calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now)
            let days = max(1, calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: end).day ?? 1)
            return Answer(text: opening + " That’s about \(Money.format(Int64((Double(total) / Double(days)).rounded()))) a day over \(days) \(days == 1 ? "day" : "days")." + note, reading: reading + ", average per day")
        }
    }

    private func spending(in name: String, ledger: Ledger, now: Date, calendar: Calendar) -> (entries: [SpendingEntry], interval: DateInterval)? {
        guard let period = NovaPeriod.resolve(name, now: now, calendar: calendar) else { return nil }
        var request = NovaSpendingRequest(period: period)
        request.category = category.isEmpty ? nil : category
        if !account.isEmpty {
            let matches = ledger.activeAccounts.filter { Self.name($0.name, contains: account) }
            guard matches.count == 1 else { return nil }
            request.account = matches[0].name
        }
        guard var entries = try? request.entries(in: ledger, now: now) else { return nil }
        if !merchant.isEmpty { entries = entries.filter { Self.name($0.merchant, contains: merchant) } }
        return (entries, period.interval)
    }

    private func categoryBudgetAnswer(ledger: Ledger, now: Date) -> Answer? {
        let calendar = MonthlyBudgetPlan.calendar, name = period == "none" ? "this month" : period
        guard name == "this month" || name == "last month" || MonthlyBudgetPlan.validKey(name),
              let month = NovaPeriod.resolve(name, now: now, calendar: calendar),
              let match = try? VoiceCommand.match(category, in: ledger.categories, named: \.name),
              let spent = spending(in: name, ledger: ledger, now: now, calendar: calendar) else { return nil }
        let allocated = ledger.budgetPlan(at: month.interval.start, now: now).allocation(for: match.id), used = Self.total(spent.entries), left = allocated - used
        return Answer(text: "\(match.name) \(name): \(Money.format(used)) spent of \(Money.format(allocated)). " + (left < 0 ? "That’s \(Money.format(-left)) over." : "\(Money.format(left)) left."), reading: "\(match.name) budget, \(name)")
    }

    private func groups(_ entries: [SpendingEntry], ledger: Ledger) -> [String: Int64] {
        entries.reduce(into: [:]) { result, entry in
            let name = show == .byMerchant ? entry.merchant : ledger.categories.first { $0.id == entry.categoryID }?.name ?? "Unassigned"
            result[name, default: 0] += entry.amount
        }
    }
    private static func total(_ entries: [SpendingEntry]) -> Int64 { entries.reduce(0) { $0 + $1.amount } }
    private static func lines(_ rows: [(String, Int64)], amount: (Int64) -> String) -> String {
        rows.prefix(8).map { "\n• \($0.0): \(amount($0.1))" }.joined() + (rows.count > 8 ? "\nShowing 8 of \(rows.count)." : "")
    }
    /// Whole words only, so “chase” finds “Chase Checking” and “art” doesn’t find “Walmart”.
    static func name(_ name: String, contains words: String) -> Bool {
        func plain(_ text: String) -> String {
            VoiceCommand.key(text).replacingOccurrences(of: "'", with: "").split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
        }
        let target = plain(words)
        return !target.isEmpty && " \(plain(name)) ".contains(" \(target) ")
    }
}
