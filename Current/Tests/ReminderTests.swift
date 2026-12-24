import XCTest
@testable import TenderCore

final class ReminderTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }()
    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }
    private func ledger(_ bill: RecurringBill) -> Ledger { var ledger = Ledger.empty(); ledger.recurring = [bill]; return ledger }
    private func bill(due: Date, cycle: BillingCycle = .monthly) -> RecurringBill {
        RecurringBill(name: "Canva", amount: 1500, categoryID: UUID(), nextDue: due, cycle: cycle, remind: true)
    }

    func testABillRemindsTheMorningBeforeAndAheadForLaterMonths() {
        let bill = bill(due: date(2026, 12, 26))
        let planned = ledger(bill).plannedReminders(after: date(2026, 12, 23), calendar: calendar)
        XCTAssertEqual(planned.map(\.date), [date(2026, 12, 25, hour: 9), date(2027, 1, 25, hour: 9), date(2027, 2, 25, hour: 9)])
        XCTAssertEqual(planned.map(\.id), [bill.id.uuidString, bill.id.uuidString + "-2", bill.id.uuidString + "-3"])
        XCTAssertEqual(planned[0].title, "Canva renews soon")
        XCTAssertTrue(planned[0].body.contains("$15"))
    }
    func testABillNobodyMarkedPaidKeepsReminding() {
        let planned = ledger(bill(due: date(2026, 9, 10))).plannedReminders(after: date(2026, 12, 23), calendar: calendar)
        XCTAssertEqual(planned.first?.date, date(2027, 1, 9, hour: 9))
    }
    func testMonthEndBillReturnsToItsOwnDayAfterAShortMonth() {
        let planned = ledger(bill(due: date(2027, 1, 31))).plannedReminders(after: date(2027, 1, 1), calendar: calendar)
        XCTAssertEqual(planned.map(\.date), [date(2027, 1, 30, hour: 9), date(2027, 2, 27, hour: 9), date(2027, 3, 30, hour: 9)])
    }
    func testATrialRemindsBeforeItEndsThenBeforeTheNextCharge() {
        var trial = bill(due: date(2027, 1, 10)); trial.trialEndsAt = date(2027, 1, 10); trial.renewalAmountUnknown = true
        let planned = ledger(trial).plannedReminders(after: date(2026, 12, 23), calendar: calendar)
        XCTAssertEqual(planned.map(\.date), [date(2027, 1, 7, hour: 9), date(2027, 2, 9, hour: 9), date(2027, 3, 9, hour: 9)])
        XCTAssertEqual(planned.map(\.title), ["Canva trial ends soon", "Canva renews soon", "Canva renews soon"])
        XCTAssertTrue(planned[0].body.contains("Check renewal price"))
    }
    func testOffCancelledAndPausedRemindersPlanNothing() {
        var off = bill(due: date(2026, 12, 26)); off.remind = false
        var cancelled = bill(due: date(2026, 12, 26)); cancelled.cancelledAt = date(2026, 12, 1)
        var paused = ledger(bill(due: date(2026, 12, 26))); paused.appPreferences = AppPreferences(remindersEnabled: false)
        for ledger in [ledger(off), ledger(cancelled), paused] {
            XCTAssertTrue(ledger.plannedReminders(after: date(2026, 12, 23), calendar: calendar).isEmpty)
        }
    }
    func testShoppingRemindsAnHourBeforeUntilBoughtOrPassed() {
        let now = date(2026, 12, 23)
        func item(_ hour: Int, bought: Bool = false) -> GroceryItem {
            var item = GroceryItem(name: "Milk"); item.remind = true; item.storeName = "Costco"
            item.plannedAt = date(2026, 12, 23, hour: hour); item.purchasedAt = bought ? now : nil
            return item
        }
        var ledger = Ledger.empty(); ledger.groceries = [item(15), item(13), item(16, bought: true)]
        let planned = ledger.plannedReminders(after: now, calendar: calendar)
        XCTAssertEqual(planned.map(\.date), [date(2026, 12, 23, hour: 14)])
        XCTAssertEqual(planned[0].body, "Milk at Costco")
        XCTAssertEqual(PlannedReminder.kind(of: planned[0].id), .shopping)
    }
    func testOnlyTheNearestRemindersAreHandedToThePhone() {
        var ledger = Ledger.empty()
        ledger.recurring = (0..<40).map { bill(due: date(2027, 1, 2 + $0 % 25), cycle: $0 % 2 == 0 ? .monthly : .weekly) }
        let planned = ledger.plannedReminders(after: date(2026, 12, 23), calendar: calendar)
        XCTAssertEqual(planned.count, Ledger.reminderLimit)
        XCTAssertEqual(planned.map(\.date), planned.map(\.date).sorted())
        XCTAssertEqual(Set(planned.map(\.id)).count, planned.count)
    }
    func testATappedNotificationKnowsWhatItIsAbout() {
        XCTAssertEqual(PlannedReminder.kind(of: UUID().uuidString + "-2"), .bill)
        XCTAssertNil(PlannedReminder.kind(of: PlannedReminder.testID))
    }
    func testOnlyAnEmptyLedgerCountsAsUntouched() {
        XCTAssertTrue(Ledger.empty().isUntouched)
        XCTAssertFalse(ledger(bill(due: date(2026, 12, 26))).isUntouched)
        var budgeted = Ledger.empty(); budgeted.categories[0].limit = 100
        XCTAssertFalse(budgeted.isUntouched)
    }
}
