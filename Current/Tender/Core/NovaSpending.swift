import Foundation

struct NovaSpendingRequest {
    var period: NovaPeriod
    var merchant: String?
    var category: String?
    var account: String?
    var breakdown = false

    static func parse(_ text: String, now: Date, calendar: Calendar) -> Self? {
        guard let (body, period) = NovaPeriod.splitSuffix(text, defaultPeriod: "this month", now: now, calendar: calendar),
              let parts = NovaQuery.capture(#"^(?:how much (?:have i spent|did i spend|i spent)|(?:total )?spending|what did i spend)(.*)$"#, body) else { return nil }
        var tail = parts[0]
        var result = Self(period: period)
        if tail.hasPrefix(" by category") { result.breakdown = true; tail = String(tail.dropFirst(" by category".count)) }
        while !tail.isEmpty {
            guard let group = NovaQuery.capture(#"^ (at|on|in|from) (.+?)(?= (?:at|on|in|from) |$)(.*)$"#, tail) else { return nil }
            let name = group[1].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, name.count <= 200 else { return nil }
            switch group[0] {
            case "at": guard result.merchant == nil else { return nil }; result.merchant = name
            case "on", "in": guard result.category == nil else { return nil }; result.category = name
            case "from": guard result.account == nil else { return nil }; result.account = name
            default: return nil
            }
            tail = group[2]
        }
        return result
    }

    func entries(in ledger: Ledger, now: Date) throws -> [SpendingEntry] {
        var entries = ledger.spendingEntries(in: period.interval).filter { $0.date <= now }
        if let merchant {
            // Merchant identity is its normalized display name, independent of categories.
            let known = ledger.expenses.contains { VoiceCommand.key($0.merchant) == merchant } || ledger.reviewableBankPurchases.contains { VoiceCommand.key($0.merchant) == merchant }
            guard known else { throw VoiceCommandError.missing(merchant) }
            entries = entries.filter { VoiceCommand.key($0.merchant) == merchant }
        }
        if let category {
            let match = try VoiceCommand.match(category, in: ledger.categories, named: \.name)
            entries = entries.filter { $0.categoryID == match.id }
        }
        if let account {
            let match = try VoiceCommand.match(account, in: ledger.accounts, named: \.name)
            guard match.isArchived != true else { throw VoiceCommandError.missing("Active account " + account + "; open Archive to inspect archived history") }
            entries = entries.filter { $0.accountID == match.id }
        }
        return entries
    }
    var scope: String {
        (merchant.map { " at \($0)" } ?? "") + (category.map { " in \($0)" } ?? "") + (account.map { " from \($0)" } ?? "") + " " + period.name
    }
    func answer(ledger: Ledger, now: Date) -> String {
        do {
            let entries = try entries(in: ledger, now: now)
            let total = entries.reduce(Int64(0)) { $0 + $1.amount }
            var answer = "Recorded spending\(scope): \(Money.format(total)) across \(entries.count) purchases."
            if breakdown {
                let grouped = Dictionary(grouping: entries, by: { $0.categoryID })
                var lines: [(String, Int64)] = []
                for (id, values) in grouped {
                    let name = ledger.categories.first(where: { $0.id == id })?.name ?? "Unassigned"
                    let amount: Int64 = values.reduce(0) { $0 + $1.amount }
                    lines.append((name, amount))
                }
                lines.sort { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }
                answer += "\n" + lines.map { "\($0.0): \(Money.format($0.1))" }.joined(separator: "\n")
            } else if !entries.isEmpty {
                answer += "\n" + NovaQuery.sources(entries)
            }
            return answer + "\nPending bank transactions, transfers and credits are excluded. Totals reflect saved activity."
        } catch { return error.localizedDescription + " Use an exact merchant, category, or account name." }
    }
}
