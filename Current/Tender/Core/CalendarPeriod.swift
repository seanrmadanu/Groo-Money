import Foundation

enum CalendarPeriod: String {
    case day, week, month

    func label(for date: Date, relativeTo reference: Date = Date(), calendar: Calendar = .current) -> String {
        let component: Calendar.Component
        switch self {
        case .day: component = .day
        case .week: component = .weekOfYear
        case .month: component = .month
        }
        let from = calendar.dateInterval(of: component, for: reference)?.start ?? reference
        let to = calendar.dateInterval(of: component, for: date)?.start ?? date
        return label(offset: calendar.dateComponents([component], from: from, to: to).value(for: component) ?? 0)
    }

    func label(offset: Int) -> String {
        switch (self, offset) {
        case (.day, -1): "Yesterday"
        case (.day, 0): "Today"
        case (.day, 1): "Tomorrow"
        case (.week, -1): "Last week"
        case (.week, 0): "Last 7 days"
        case (.week, 1): "Next week"
        case (.month, -1): "Last month"
        case (.month, 0): "This month"
        case (.month, 1): "Next month"
        default: offset < 0 ? "\(offset.magnitude) \(rawValue)s ago" : "In \(offset) \(rawValue)s"
        }
    }

    static func weekInterval(offset: Int, endingOn date: Date, calendar: Calendar) -> DateInterval {
        let today = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: offset * 7 + 1, to: today)!
        let start = calendar.date(byAdding: .day, value: -7, to: end)!
        return DateInterval(start: start, end: end)
    }
}
