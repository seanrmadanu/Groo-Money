import Foundation

/// Validation boundary between a language model and the deterministic engine.
/// Read interpretation must account for every non-conversational source word.
struct NovaModelRequest {
    var kind: String
    var period: String = "none"
    var merchant: String = ""
    var category: String = ""
    var account: String = ""
    var search: String = ""
    var command: String = ""

    func canonical(source: String) -> String? {
        let fields = [merchant, category, account, search]
        guard source.count <= 500, fields.allSatisfy({ $0.count <= 100 && $0.rangeOfCharacter(from: .controlCharacters) == nil }), command.count <= 500 else { return nil }
        let source = NovaQuery.normalized(source).replacingOccurrences(of: "previous month", with: "last month").replacingOccurrences(of: "previous week", with: "last week")
        if kind == "command" {
            guard fields.allSatisfy(\.isEmpty), period == "none",
                  NovaQuery.capture(#"\b(add|record|log|set|change|update|rename|archive|remove|mark|link|track|edit|open|show|enable|disable|turn|cancel|spent)\b"#, source) != nil,
                  let requested = try? VoiceCommand.parse(source),
                  let proposed = try? VoiceCommand.parse(command), requested == proposed else { return nil }
            // This is a proposal only. The caller must show the canonical action
            // and use the normal confirmation/native form path, never execute it.
            return command
        }
        guard command.isEmpty else { return nil }
        // Never serialize an entity containing grammar delimiters into another slot.
        guard fields.allSatisfy({ $0.range(of: #"\b(at|on|in|from)\b"#, options: [.regularExpression, .caseInsensitive]) == nil }) else { return nil }
        if kind == "accounts", source.range(of: #"\bin\s+"#, options: .regularExpression) != nil, account.isEmpty { return nil }
        if kind == "spending" {
            if source.range(of: #"\bon\s+"#, options: .regularExpression) != nil && category.isEmpty { return nil }
            if source.range(of: #"\bfrom\s+"#, options: .regularExpression) != nil && account.isEmpty { return nil }
            if source.range(of: #"\bat\s+"#, options: .regularExpression) != nil && merchant.isEmpty { return nil }
            for (prefix, value) in [("from", account), ("at", merchant)] where !value.isEmpty {
                guard source.contains(prefix + " " + NovaQuery.normalized(value)) else { return nil }
            }
            if !category.isEmpty {
                let name = NovaQuery.normalized(category)
                guard source.contains("on " + name) || source.contains("in " + name) else { return nil }
            }
        }
        var remaining = source
        for field in fields where !field.isEmpty {
            let value = NovaQuery.normalized(field)
            guard !value.isEmpty,
                  let range = remaining.range(of: #"(?<![\p{L}\p{N}])"# + NSRegularExpression.escapedPattern(for: value) + #"(?![\p{L}\p{N}])"#, options: .regularExpression) else { return nil }
            remaining.replaceSubrange(range, with: " ")
        }
        if period != "none" {
            guard NovaPeriod.resolve(period, now: Date(), calendar: .current) != nil else { return nil }
            if let range = remaining.range(of: period) { remaining.replaceSubrange(range, with: " ") }
            else if period != "this month" { return nil }
        }
        let common = "how what is are was were has have had do does did i me my the a an please tell show give see about of for at on in from total amount much can could would you we our currently now"
        let vocabulary: String
        switch kind {
        case "spending": vocabulary = "spend spent spending paid purchases outgoings expenses money"
        case "accounts": vocabulary = "account accounts balance balances available money"
        case "budget": vocabulary = "budget budgets monthly allocation allocations remaining left"
        case "groceries": vocabulary = "grocery groceries shopping list items cost estimate"
        case "bills": vocabulary = "bill bills subscriptions subscription recurring due upcoming payments"
        case "trials": vocabulary = "trial trials subscriptions ends ending"
        case "purchases": vocabulary = "purchases purchase transactions transaction recent find search"
        case "receipts": vocabulary = "receipts receipt saved recent find search item items"
        case "prices": vocabulary = "prices price history grocery groceries item"
        case "archive": vocabulary = "archive archived items"
        case "help": vocabulary = "help capabilities ask capable support supported features nova"
        default: return nil
        }
        let allowed = Set((common + " " + vocabulary).split(separator: " ").map(String.init))
        let words = remaining.split(whereSeparator: { $0.isWhitespace || "?!.,’'".contains($0) }).map(String.init)
        guard words.allSatisfy({ allowed.contains($0) }) else { return nil }
        switch kind {
        case "spending":
            guard search.isEmpty else { return nil }
            return "spending" + (merchant.isEmpty ? "" : " at " + merchant) + (category.isEmpty ? "" : " on " + category) + (account.isEmpty ? "" : " from " + account) + " " + (period == "none" ? "this month" : period)
        case "accounts":
            guard merchant.isEmpty, category.isEmpty, search.isEmpty, period == "none" else { return nil }
            return account.isEmpty ? "accounts" : "balance for " + account
        case "budget":
            guard fields.allSatisfy(\.isEmpty), period == "none" || period == "this month" || period == "last month" || MonthlyBudgetPlan.validKey(period) else { return nil }
            return "my budget" + (period == "none" ? "" : " " + period)
        case "receipts", "purchases":
            guard category.isEmpty, account.isEmpty, merchant.isEmpty else { return nil }
            if !search.isEmpty {
                guard period == "none" else { return nil }
                return kind == "receipts" ? "find receipts for " + search : "find purchases for " + search
            }
            return "my " + kind + (period == "none" ? "" : " " + period)
        case "prices":
            guard !search.isEmpty, merchant.isEmpty, category.isEmpty, account.isEmpty, period == "none" else { return nil }
            return "price history for " + search
        default:
            guard fields.allSatisfy(\.isEmpty), period == "none" else { return nil }
            return ["groceries": "my groceries", "bills": "my bills", "trials": "my trials", "archive": "my archive", "help": "help"][kind]
        }
    }
}
