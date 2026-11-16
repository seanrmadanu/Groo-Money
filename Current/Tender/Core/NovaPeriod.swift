import Foundation

/// Explicit half-open calendar periods. No unrecognized date silently defaults.
struct NovaPeriod: Equatable {
    let name: String
    let interval: DateInterval
    static let suffixPattern = #"(?:today|yesterday|this week|last week|last 7 days|this month|last month|this year|last year|all time|\d{4}-\d{2}(?:-\d{2})?(?: to \d{4}-\d{2}-\d{2})?)"#

    static func resolve(_ name: String, now: Date, calendar: Calendar) -> Self? {
        var anchor = now
        let component: Calendar.Component
        switch name {
        case "today": component = .day
        case "yesterday": component = .day; anchor = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        case "this week": component = .weekOfYear
        case "last week": component = .weekOfYear; anchor = calendar.date(byAdding: .weekOfYear, value: -1, to: now) ?? now
        case "this month": component = .month
        case "last month": component = .month; anchor = calendar.date(byAdding: .month, value: -1, to: now) ?? now
        case "this year": component = .year
        case "last year": component = .year; anchor = calendar.date(byAdding: .year, value: -1, to: now) ?? now
        case "last 7 days":
            guard let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)), let start = calendar.date(byAdding: .day, value: -7, to: end) else { return nil }
            return Self(name: name, interval: DateInterval(start: start, end: end))
        case "all time": return Self(name: name, interval: DateInterval(start: .distantPast, end: now.addingTimeInterval(1)))
        default:
            let bounds = name.components(separatedBy: " to ")
            guard let start = iso(bounds[0], calendar: calendar) else { return nil }
            let end: Date?
            if bounds.count == 2 {
                guard bounds[0].count == 10, bounds[1].count == 10, let last = iso(bounds[1], calendar: calendar), last >= start else { return nil }
                end = calendar.date(byAdding: .day, value: 1, to: last)
            } else if bounds.count == 1 { end = calendar.date(byAdding: bounds[0].count == 7 ? .month : .day, value: 1, to: start) }
            else { return nil }
            guard let end, end > start else { return nil }
            return Self(name: name, interval: DateInterval(start: start, end: end))
        }
        guard let interval = calendar.dateInterval(of: component, for: anchor) else { return nil }
        return Self(name: name, interval: interval)
    }

    private static func iso(_ text: String, calendar: Calendar) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard (text.count == 7 && parts.count == 2) || (text.count == 10 && parts.count == 3), (1...9999).contains(parts[0]), (1...12).contains(parts[1]) else { return nil }
        let day = parts.count == 3 ? parts[2] : 1
        guard let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: day)), calendar.component(.year, from: date) == parts[0], calendar.component(.month, from: date) == parts[1], calendar.component(.day, from: date) == day else { return nil }
        return date
    }

    static func splitSuffix(_ text: String, defaultPeriod: String, now: Date, calendar: Calendar) -> (String, NovaPeriod)? {
        if let parts = NovaQuery.capture("^(.*?) (" + suffixPattern + ")$", text) {
            guard let period = resolve(parts[1], now: now, calendar: calendar) else { return nil }
            return (parts[0], period)
        }
        guard let period = resolve(defaultPeriod, now: now, calendar: calendar) else { return nil }
        return (text, period)
    }
}
