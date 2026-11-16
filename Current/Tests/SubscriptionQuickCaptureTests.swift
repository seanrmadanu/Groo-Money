import XCTest
@testable import TenderCore

final class SubscriptionQuickCaptureTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func date(_ day: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour))!
    }

    func testTrialDictationExtractsServiceDurationAndRenewalPrice() {
        let draft = SubscriptionQuickCapture.parse(
            "I started a 7-day Canva trial today, then $15 a month.", now: date(12), calendar: calendar
        )

        XCTAssertEqual(draft.name, "Canva")
        XCTAssertTrue(draft.isTrial)
        XCTAssertEqual(draft.dueDate, date(19))
        XCTAssertEqual(draft.amount, 1500)
        XCTAssertEqual(draft.cycle, .monthly)
    }

    func testPaidSubscriptionDictationAcceptsDollarsWithoutCurrencySymbol() {
        let draft = SubscriptionQuickCapture.parse(
            "Spotify, 7 dollars a month, renews on November 22, 2026", now: date(12), calendar: calendar
        )

        XCTAssertEqual(draft.name, "Spotify")
        XCTAssertFalse(draft.isTrial)
        XCTAssertEqual(draft.dueDate, date(22))
        XCTAssertEqual(draft.amount, 700)
        XCTAssertEqual(draft.cycle, .monthly)
    }

    func testUnknownTrialPriceAndDateStayBlank() {
        let draft = SubscriptionQuickCapture.parse("Canva free trial", now: date(12), calendar: calendar)

        XCTAssertEqual(draft.name, "Canva")
        XCTAssertTrue(draft.isTrial)
        XCTAssertNil(draft.amount)
        XCTAssertNil(draft.dueDate)
    }

    func testTrialDurationIsIndependentOfADictatedReminderLeadTime() {
        let draft = SubscriptionQuickCapture.parse(
            "I started a seven-day free trial of Canva, then $15 a month, remind me three days before.",
            now: date(12), calendar: calendar
        )

        XCTAssertEqual(draft.name, "Canva")
        XCTAssertEqual(draft.dueDate, date(19))
    }

    func testConflictingRenewalDatesStayBlankForReview() {
        let draft = SubscriptionQuickCapture.parse(
            "Canva, $15 a month, renews November 18, 2026 or November 19, 2026", now: date(12), calendar: calendar
        )

        XCTAssertNil(draft.dueDate)
    }

    func testCustomReminderUsesChosenLeadTimeAndSurvivesEncoding() throws {
        var bill = RecurringBill(name: "Canva", amount: 1500, categoryID: UUID(), nextDue: date(19), remind: true)
        bill.reminderLeadDays = 7
        let restored = try JSONDecoder().decode(RecurringBill.self, from: JSONEncoder().encode(bill))

        XCTAssertEqual(restored.reminderDate(calendar: calendar), date(12, hour: 9))
    }

    func testExistingBillDefaultsStillDependOnWhetherItIsATrial() {
        var bill = RecurringBill(name: "Canva", amount: 1500, categoryID: UUID(), nextDue: date(19), remind: true)

        XCTAssertEqual(bill.reminderDate(calendar: calendar), date(18, hour: 9))
        bill.trialEndsAt = date(19)
        XCTAssertEqual(bill.reminderDate(calendar: calendar), date(16, hour: 9))
    }
}
