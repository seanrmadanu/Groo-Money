import Foundation

struct SubscriptionDraft {
    var name: String
    var amount: Int64?
    var dueDate: Date?
    var cycle: BillingCycle?
    var isTrial: Bool
}

enum SubscriptionQuickCapture {
    private static let dayWords = ["one": 1, "two": 2, "three": 3, "five": 5, "seven": 7, "fourteen": 14, "thirty": 30]
    private static let duration = #"\b(\d{1,3}|one|two|three|five|seven|fourteen|thirty)[\s-]+(days?|weeks?)\b"#
    private static let billingCue = #"\b(?:trial\s+ends?|renews?|expires?|next\s+(?:billing|payment|charge)|(?:bills?|charges?)\s+on)\b"#

    static func parse(_ input: String, now: Date = .now, calendar: Calendar = .current) -> SubscriptionDraft {
        let bounded = String(input.prefix(1_000))
        let reminder = bounded.range(of: #"(?i)\b(?:remind me|reminder)\b"#, options: .regularExpression)
        let text = (reminder.map { String(bounded[..<$0.lowerBound]) } ?? bounded)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let isTrial = text.range(of: #"(?i)\btrial\b"#, options: .regularExpression) != nil
        let pricePattern = #"(?:\$\s*|\bUSD\s+)(\d{1,6}(?:\.\d{1,2})?)(?!\d|[.,]\d)|\b(\d{1,6}(?:\.\d{1,2})?)\s+dollars?\b"#
        let prices = Set(matches(pricePattern, in: text).compactMap { match in
            (capture(match, 1, in: text) ?? capture(match, 2, in: text)).flatMap(Money.cents)
        }.filter { $0 > 0 })
        let cycles: [(BillingCycle, String)] = [
            (.weekly, #"\bweekly\b|(?:a|per|each|every|/)\s*week\b"#),
            (.monthly, #"\bmonthly\b|(?:a|per|each|every|/)\s*month\b"#),
            (.yearly, #"\b(?:yearly|annually|annual)\b|(?:a|per|each|every|/)\s*year\b"#),
        ]
        let possibleCycles = cycles.filter { !matches($0.1, in: text).isEmpty }
        return SubscriptionDraft(
            name: serviceName(from: text),
            amount: prices.count == 1 ? prices.first : nil,
            dueDate: dueDate(in: text, isTrial: isTrial, now: now, calendar: calendar),
            cycle: possibleCycles.count == 1 ? possibleCycles.first?.0 : nil,
            isTrial: isTrial
        )
    }

    private static func serviceName(from text: String) -> String {
        let prefix = #"(?i)^(?:(?:i\s+)?(?:just\s+)?(?:started|signed up for|subscribed to|got)\s+)(?:an?\s+)?"#
        let introduction = #"(?i)^(?:free\s+)?(?:\#(duration))[\s-]+(?:free\s+)?"#
        let detail = #"(?i)[,;\n]|\s+(?:(?:free\s+)?(?:trial|subscription|membership)\b|(?:renews?|expires?|costs?)\b|(?:for\s+|at\s+)?(?:\$\s*\d|\d+(?:\.\d+)?\s+dollars?\b)|\#(duration))"#
        let stripped = text.replacingOccurrences(of: prefix, with: "", options: .regularExpression)
            .replacingOccurrences(of: introduction, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)^(?:free\s+)?(?:trial|subscription|membership)\s+(?:of|to|for|with)\s+"#, with: "", options: .regularExpression)
        let name = stripped.range(of: detail, options: .regularExpression).map { String(stripped[..<$0.lowerBound]) } ?? stripped
        return String(name.trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: ".!?"))).prefix(120))
    }

    private static func dueDate(in text: String, isTrial: Bool, now: Date, calendar: Calendar) -> Date? {
        let today = calendar.startOfDay(for: now)
        if let cue = matches(billingCue, in: text).first, let range = Range(cue.range, in: text) {
            let timing = String(text[range.upperBound...])
            if let offset = durationDays(in: timing), timing.range(of: #"(?i)^\s+in\b"#, options: .regularExpression) != nil {
                return calendar.date(byAdding: .day, value: offset, to: today)
            }
            let relative = ["today": 0, "tomorrow": 1].filter { !matches(#"\b\#($0.key)\b"#, in: timing).isEmpty }
            if relative.count == 1, let offset = relative.first?.value {
                return calendar.date(byAdding: .day, value: offset, to: today)
            }
            let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
            let dates = Set((detector?.matches(in: timing, range: NSRange(timing.startIndex..., in: timing)) ?? [])
                .compactMap(\.date).map { calendar.startOfDay(for: $0) })
            return dates.count == 1 ? dates.first : nil
        }
        guard isTrial, let offset = durationDays(in: text) else { return nil }
        let beganYesterday = !matches(#"\byesterday\b"#, in: text).isEmpty
        return calendar.date(byAdding: .day, value: offset - (beganYesterday ? 1 : 0), to: today)
    }

    private static func durationDays(in text: String) -> Int? {
        let values = Set(matches(duration, in: text).compactMap { match -> Int? in
            guard let number = capture(match, 1, in: text)?.lowercased(),
                  let count = Int(number) ?? dayWords[number], count > 0,
                  let unit = capture(match, 2, in: text)?.lowercased() else { return nil }
            return unit.hasPrefix("week") ? count * 7 : count
        })
        return values.count == 1 ? values.first : nil
    }

    private static func matches(_ pattern: String, in text: String) -> [NSTextCheckingResult] {
        (try? NSRegularExpression(pattern: pattern, options: .caseInsensitive))?
            .matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
    }

    private static func capture(_ match: NSTextCheckingResult, _ group: Int, in text: String) -> String? {
        Range(match.range(at: group), in: text).map { String(text[$0]) }
    }
}
