import Foundation

/// One notification to hand to iOS. Kept apart from iOS so the timing can be tested.
public struct PlannedReminder: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case bill, shopping }
    public let id: String
    public let kind: Kind
    public let date: Date
    public let title: String
    public let body: String

    static let shoppingPrefix = "shopping-"
    /// Not a planned reminder, so a refresh leaves it alone.
    public static let testID = "notification-test"
    /// What a tapped notification is about, or nil for one that has no screen of its own.
    public static func kind(of id: String) -> Kind? {
        id == testID ? nil : id.hasPrefix(shoppingPrefix) ? .shopping : .bill
    }
}

extension RecurringBill {
    /// The next reminders after `now`. A due date that has passed moves on by its own cycle, so a bill
    /// nobody marked as paid keeps reminding. A few are planned ahead for people who don't open the app.
    func upcomingReminders(_ count: Int, after now: Date, calendar: Calendar) -> [(bill: RecurringBill, date: Date)] {
        guard remind, cancelledAt == nil else { return [] }
        var bill = self
        if bill.recurrenceAnchor == nil { bill.recurrenceAnchor = nextDue }
        var found: [(bill: RecurringBill, date: Date)] = []
        for _ in 0..<10_000 where found.count < count {
            if let date = bill.reminderDate(calendar: calendar), date > now { found.append((bill, date)) }
            if let trialEnd = bill.trialEndsAt {
                // The day a trial ends is also its first charge.
                bill.trialEndsAt = nil
                if bill.nextDue > trialEnd { continue }
            }
            let next = bill.advanced(calendar: calendar)
            guard next > bill.nextDue else { break }
            bill.nextDue = next
        }
        return found
    }
}

extension Ledger {
    /// iOS keeps at most 64 waiting notifications for an app.
    public static let reminderLimit = 60

    public func plannedReminders(after now: Date = Date(), calendar: Calendar = .current) -> [PlannedReminder] {
        guard appPreferences?.remindersEnabled != false else { return [] }
        var planned: [PlannedReminder] = []
        for bill in activeRecurring {
            for (index, next) in bill.upcomingReminders(3, after: now, calendar: calendar).enumerated() {
                let due = next.bill.trialEndsAt ?? next.bill.nextDue
                let price = next.bill.renewalAmountUnknown == true ? "Check renewal price" : Money.format(next.bill.amount)
                planned.append(PlannedReminder(
                    id: bill.id.uuidString + (index == 0 ? "" : "-\(index + 1)"), kind: .bill, date: next.date,
                    title: next.bill.trialEndsAt == nil ? "\(bill.name) renews soon" : "\(bill.name) trial ends soon",
                    body: "\(price) · \(Self.reminderDay(due, calendar: calendar))"))
            }
        }
        for item in groceries where item.remind == true && item.purchasedAt == nil {
            guard let trip = item.plannedAt, trip.addingTimeInterval(-3600) > now else { continue }
            planned.append(PlannedReminder(
                id: PlannedReminder.shoppingPrefix + item.id.uuidString, kind: .shopping, date: trip.addingTimeInterval(-3600),
                title: "Shopping in one hour", body: item.name + (item.storeName.flatMap { $0.isEmpty ? nil : " at " + $0 } ?? "")))
        }
        return Array(planned.sorted { ($0.date, $0.id) < ($1.date, $1.id) }.prefix(Self.reminderLimit))
    }

    private static func reminderDay(_ date: Date, calendar: Calendar) -> String {
        let style = DateFormatter()
        style.calendar = calendar; style.timeZone = calendar.timeZone
        style.setLocalizedDateFormatFromTemplate("EEEMMMd")
        return style.string(from: date)
    }

    /// Nothing of the person's own yet, so the app tour is worth showing without being asked for.
    public var isUntouched: Bool {
        accounts.isEmpty && expenses.isEmpty && recurring.isEmpty && groceries.isEmpty && (bankActivity ?? []).isEmpty
            && categories.allSatisfy { $0.limit == 0 }
    }
}
