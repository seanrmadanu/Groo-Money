import Foundation

enum VoiceDestination: String, CaseIterable, Sendable {
    case home, budgets, groceries, activity, settings, accounts, shopping, transactions
    case purchase, subscription, subscriptions, subscriptionEmails, fixedExpenses, archive, backup, reminders, profile, privacy, aiConnections

    static func named(_ value: String) -> Self? {
        switch VoiceCommand.key(value) {
        case "home", "wallet", "balance": .home
        case "budget", "budgets", "monthly budget", "envelopes": .budgets
        case "groceries", "grocery list", "shopping list": .groceries
        case "activity", "spending", "reports", "spending report": .activity
        case "settings": .settings
        case "accounts", "cash wallet", "bank accounts", "link a bank": .accounts
        case "shopping", "shopping mode", "cart": .shopping
        case "transactions", "bank transactions", "bank activity", "monthly payments": .transactions
        case "purchase", "record purchase", "record a purchase", "receipt", "scan receipt", "scan a receipt": .purchase
        case "track subscription", "track a subscription", "new subscription": .subscription
        case "subscriptions", "bills", "recurring bills": .subscriptions
        case "subscription emails": .subscriptionEmails
        case "fixed expenses", "fixed bills", "rent": .fixedExpenses
        case "archive": .archive
        case "backup", "backup and restore": .backup
        case "reminders", "bank updates": .reminders
        case "profile": .profile
        case "privacy": .privacy
        case "ai connections": .aiConnections
        default: nil
        }
    }
}

enum VoiceCommandError: LocalizedError {
    case unsupported, invalidValue, missing(String), ambiguous(String), alreadyPaid, changed
    var errorDescription: String? {
        switch self {
        case .unsupported: "\(AppName.text) couldn’t read that command. Try an example or open the relevant screen."
        case .invalidValue: "Check the amount, quantity, or name and try again."
        case .missing(let name): "Couldn’t find “\(name)”. Check the name and try again."
        case .ambiguous(let name): "There’s more than one match for “\(name)”. Open the list to choose one."
        case .alreadyPaid: "That fixed expense is already paid."
        case .changed: "This item changed. Review the command again."
        }
    }
}

enum VoiceCommand: Equatable {
    case open(VoiceDestination)
    case purchase(Int64, String, String?, String?)
    case subscription(String)
    case editSubscription(String)
    case editPurchase(String)
    case addGrocery(String, Int)
    case renameGrocery(String, String)
    case groceryQuantity(String, Int)
    case archiveGrocery(String)
    case envelope(String, Int64)
    case monthlyBudget(Int64)
    case addFixed(String, Int64)
    case markFixedPaid(String)
    case linkFixedPayment(String, String)
    case offlineBalance(String, Int64)
    case renameProfile(String)
    case reminders(Bool)

    static func parse(_ input: String) throws -> Self {
        guard input.count <= 1000 else { throw VoiceCommandError.invalidValue }
        let text = input.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " .!?"))
        let nativeWorkflows: [String: VoiceDestination] = [
            "scan a receipt": .purchase, "scan receipt": .purchase, "attach a receipt": .purchase,
            "match a bank purchase": .transactions, "match bank purchases": .transactions,
            "categorize transactions": .transactions, "review subscription suggestions": .subscriptions,
            "review subscription emails": .subscriptionEmails, "record a subscription payment": .subscriptions,
            "plan my groceries": .groceries, "record grocery prices": .groceries,
            "mark groceries purchased": .groceries, "restore archived items": .archive,
            "export my data": .backup, "export a backup": .backup, "restore a backup": .backup,
            "manage my privacy": .privacy, "delete my account": .privacy,
            "manage reminders": .reminders, "connect a bank": .accounts
        ]
        if let destination = nativeWorkflows[key(text)] { return .open(destination) }
        if let parts = capture(#"^(?:open|show|go to) (.+)$"#, text), let destination = VoiceDestination.named(parts[0]) {
            return .open(destination)
        }
        if let destination = VoiceDestination.named(text) { return .open(destination) }
        if let parts = capture(#"^(?:edit|review|cancel) (?:the )?subscription (.+)$"#, text) {
            return try .editSubscription(name(parts[0]))
        }
        if let parts = capture(#"^(?:edit|review) (?:the )?purchase (?:at )?(.+)$"#, text) {
            return try .editPurchase(name(parts[0], max: 200))
        }
        if let parts = capture(#"^(?:i spent|spent|(?:record|log|add)(?: a)? purchase(?: of)?) (.+?) at (.+?)(?: for (.+?))?(?: from (.+))?$"#, text) {
            guard capture(#"\band (?:\$?\d|spent\b|paid\b)"#, parts[1]) == nil else { throw VoiceCommandError.unsupported }
            return try .purchase(amount(parts[0]), name(parts[1], max: 200), optional(parts[2]), optional(parts[3]))
        }
        if let parts = capture(#"^(?:track|add)(?: a)? (?:subscription|trial)(?: for)? (.+)$"#, text) {
            return .subscription(parts[0])
        }
        if let parts = capture(#"^add (.+?) to (?:my )?(?:groceries|grocery list|shopping list|cart)$"#, text) {
            if let quantity = capture(#"^([0-9]{1,3}) (.+)$"#, parts[0]) {
                return try .addGrocery(name(quantity[1]), count(quantity[0]))
            }
            let words = parts[0].split(separator: " ", maxSplits: 2).map(String.init)
            for length in stride(from: words.count - 1, through: 1, by: -1) {
                if let quantity = spokenNumber(words.prefix(length).joined(separator: " ").lowercased()), (1...99).contains(quantity) {
                    return try .addGrocery(name(words.dropFirst(length).joined(separator: " ")), quantity)
                }
            }
            return try .addGrocery(name(parts[0]), 1)
        }
        if let parts = capture(#"^rename (?:grocery item )?(.+?) to (.+)$"#, text) {
            if key(parts[0]) == "my profile" || key(parts[0]) == "profile" { return try .renameProfile(name(parts[1], max: 80)) }
            return try .renameGrocery(name(parts[0]), name(parts[1]))
        }
        if let parts = capture(#"^(?:change|set) (.+?) quantity to (.+)$"#, text) {
            return try .groceryQuantity(name(parts[0]), count(parts[1]))
        }
        if let parts = capture(#"^(?:archive|remove) (.+?)(?: from (?:my )?(?:groceries|grocery list|shopping list|cart))?$"#, text) {
            return try .archiveGrocery(name(parts[0]))
        }
        if let parts = capture(#"^set (?:my )?(?:monthly )?budget to (.+)$"#, text) {
            return try .monthlyBudget(amount(parts[0], allowZero: true))
        }
        if let parts = capture(#"^set (.+?) (?:budget|allocation) to (.+)$"#, text) {
            return try .envelope(name(parts[0]), amount(parts[1], allowZero: true))
        }
        if let parts = capture(#"^add (?:a )?fixed expense (.+?) for (.+)$"#, text) {
            return try .addFixed(name(parts[0], max: 80), amount(parts[1]))
        }
        if let parts = capture(#"^link (?:the )?(?:transaction |payment )?(.+) to (.+)$"#, text) {
            return try .linkFixedPayment(name(parts[0], max: 200), name(parts[1], max: 80))
        }
        if let parts = capture(#"^mark (.+?) (?:as )?paid$"#, text) {
            if let subscription = capture(#"^(?:subscription|bill) (.+)$"#, parts[0]) {
                return try .editSubscription(name(subscription[0]))
            }
            return try .markFixedPaid(name(parts[0]))
        }
        if let parts = capture(#"^set (.+?) balance to (.+)$"#, text) {
            return try .offlineBalance(name(parts[0]), amount(parts[1], allowZero: true))
        }
        if let parts = capture(#"^(?:turn (on|off)|(?:enable|disable)) reminders$"#, text) {
            return .reminders(parts[0].lowercased() == "on" || text.lowercased().hasPrefix("enable"))
        }
        throw VoiceCommandError.unsupported
    }

    static func key(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func match<T>(_ name: String, in records: [T], named: (T) -> String) throws -> T {
        let target = key(name)
        var match: T?
        for record in records {
            guard key(named(record)) == target else { continue }
            guard match == nil else { throw VoiceCommandError.ambiguous(name) }
            match = record
        }
        guard let match else { throw VoiceCommandError.missing(name) }
        return match
    }

    private static func capture(_ pattern: String, _ value: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let result = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) else { return nil }
        return (1..<result.numberOfRanges).map { index in
            Range(result.range(at: index), in: value).map { String(value[$0]) } ?? ""
        }
    }

    private static func optional(_ value: String) -> String? { value.isEmpty ? nil : value }

    private static func name(_ value: String, max: Int = 120) throws -> String {
        guard !value.isEmpty, value.count <= max, value.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw VoiceCommandError.invalidValue
        }
        return value
    }

    private static func count(_ value: String) throws -> Int {
        guard let count = Int(value) ?? spokenNumber(value.lowercased()), (1...99).contains(count) else {
            throw VoiceCommandError.invalidValue
        }
        return count
    }

    private static func amount(_ value: String, allowZero: Bool = false) throws -> Int64 {
        let value = value.lowercased().trimmingCharacters(in: .whitespaces)
        let groups = capture(#"^(.*?) dollars?(?: (?:and )?(.+?) cents?)?$"#, value)
        let whole = groups?[0] ?? value
        let number = whole.hasPrefix("$") ? String(whole.dropFirst()).trimmingCharacters(in: .whitespaces) : whole
        let numeric = capture(#"^\d{1,3}(?:,\d{3})+(?:\.\d{1,2})?$"#, number) != nil ? number.replacingOccurrences(of: ",", with: "") : number
        var total = Money.cents(numeric) ?? spokenNumber(number).map { Int64($0) * 100 }
        if let centsText = groups?[1], !centsText.isEmpty {
            guard let base = total, base.isMultiple(of: 100),
                  let cents = Int(centsText) ?? spokenNumber(centsText), (0...99).contains(cents) else { throw VoiceCommandError.invalidValue }
            total = base + Int64(cents)
        }
        guard let total, (allowZero ? 0 : 1)...99_999_999_999 ~= total else { throw VoiceCommandError.invalidValue }
        return total
    }

    private static func spokenNumber(_ value: String) -> Int? {
        let small = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven",
                     "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
        let tens = ["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
        var words = value.replacingOccurrences(of: "-", with: " ").split(separator: " ").map(String.init)
        guard !words.isEmpty else { return nil }
        var hundreds = 0
        if words.count >= 2, words[1] == "hundred", let digit = small.firstIndex(of: words[0]), (1...9).contains(digit) {
            hundreds = digit * 100
            words.removeFirst(2)
            if words.first == "and" { words.removeFirst() }
            if words.isEmpty { return hundreds }
        }
        if words.count == 1, let digit = small.firstIndex(of: words[0]) { return hundreds + digit }
        guard (1...2).contains(words.count), let ten = tens.firstIndex(of: words[0]) else { return nil }
        let base = hundreds + (ten + 2) * 10
        if words.count == 1 { return base }
        guard let digit = small.firstIndex(of: words[1]), (1...9).contains(digit) else { return nil }
        return base + digit
    }
}
