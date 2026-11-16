import XCTest
@testable import TenderCore

final class SubscriptionEmailBoundaryTests: XCTestCase {
    private let received = Date(timeIntervalSince1970: 1_799_964_000)

    private func parse(subject: String = "Your subscription", body: String, sender: String = "Example <billing@example.test>") -> SubscriptionEmail? {
        SubscriptionEmailParser.parse(id: "mailbox:message-1", mailbox: "member@example.test", sender: sender,
                                      subject: subject, body: body, received: received)
    }

    func testOrdinaryReceiptsAndKeywordFragmentsAreNotSubscriptions() {
        for subject in ["Your receipt", "A subscriptional offer", "Memberships directory"] {
            XCTAssertNil(parse(subject: subject, body: "Total $49.99. Thank you for shopping."), subject)
        }
    }

    func testCancellationTakesPriorityOverTrialAndRenewalLanguage() throws {
        let email = try XCTUnwrap(parse(subject: "Trial subscription cancellation confirmed", body: "Your membership will not renew."))
        XCTAssertEqual(email.kind, "cancellation")
        XCTAssertEqual(email.id, "mailbox:message-1")
        XCTAssertEqual(email.mailbox, "member@example.test")
        XCTAssertFalse(email.reviewed)
    }

    func testBothCancellationSpellingsAndNegativeRenewalAreRecognized() throws {
        for body in ["Your subscription is canceled", "Your subscription is cancelled", "Your subscription won't renew"] {
            XCTAssertEqual(try XCTUnwrap(parse(body: body)).kind, "cancellation", body)
        }
    }

    func testTrialAmountComesFromFutureChargeRatherThanReceiptTotal() throws {
        let email = try XCTUnwrap(parse(subject: "Your free trial", body: "Today's total $0.00\nThen $12.99 per month"))
        XCTAssertEqual(email.kind, "trial")
        XCTAssertEqual(email.amount, 1299)
        XCTAssertEqual(email.cycle, .monthly)
    }

    func testAmountsWithoutRenewalOrChargeContextRemainUnknown() throws {
        let email = try XCTUnwrap(parse(body: "Receipt total $49.99\nYou have an active membership."))
        XCTAssertNil(email.amount)
        XCTAssertNil(email.cycle)
        XCTAssertNil(email.date)
    }

    func testRenewalAmountsAndBillingCyclesUseExplicitEvidence() throws {
        let fixtures: [(String, BillingCycle, Int64)] = [
            ("Renews at $3.25 per week", .weekly, 325),
            ("Renewal price $10.00 /month", .monthly, 1000),
            ("Charged $99.99 annually", .yearly, 9999)
        ]
        for (body, cycle, amount) in fixtures {
            let email = try XCTUnwrap(parse(body: body))
            XCTAssertEqual(email.cycle, cycle, body)
            XCTAssertEqual(email.amount, amount, body)
        }
    }

    func testUnrelatedInvoiceDateDoesNotReplaceExplicitRenewalDate() throws {
        let email = try XCTUnwrap(parse(body: "Invoice issued May 1, 2030\nYour subscription renews June 15, 2030."))
        let date = try XCTUnwrap(email.date)
        let components = Calendar.current.dateComponents([.year, .month, .day], from: date)
        XCTAssertEqual(components.year, 2030)
        XCTAssertEqual(components.month, 6)
        XCTAssertEqual(components.day, 15)
    }

    func testConflictingRenewalDatesRequireReviewInsteadOfGuessing() throws {
        let email = try XCTUnwrap(parse(body: "Your subscription renews June 15, 2030 or July 15, 2030."))
        XCTAssertNil(email.date)
    }

    func testRepeatedSameRenewalDayStillProducesOneDate() throws {
        let email = try XCTUnwrap(parse(body: "Renews June 15, 2030\nNext charge June 15, 2030"))
        XCTAssertNotNil(email.date)
    }

    func testSenderDisplayNameIsCleanedAndBounded() throws {
        let email = try XCTUnwrap(parse(body: "Monthly renewal", sender: "  \"Example Service\" <billing@example.test>"))
        XCTAssertEqual(email.merchant, "Example Service")
        let long = try XCTUnwrap(parse(body: "Monthly renewal", sender: String(repeating: "A", count: 150) + " <billing@example.test>"))
        XCTAssertEqual(long.merchant, String(repeating: "A", count: 120))
    }

    func testUnboundedEmailInputCannotContributeEvidenceAfterLimit() throws {
        let email = try XCTUnwrap(parse(subject: "Your subscription", body: String(repeating: "x", count: 20_000) + "\nCancelled; then $99.99 per year"))
        XCTAssertEqual(email.kind, "renewal")
        XCTAssertNil(email.amount)
        XCTAssertNil(email.cycle)
        let bounded = try XCTUnwrap(parse(subject: "Subscription " + String(repeating: "s", count: 300), body: ""))
        XCTAssertEqual(bounded.subject.count, 250)
    }
}

final class ShoppingPlanBoundaryTests: XCTestCase {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        value.locale = Locale(identifier: "en_US_POSIX")
        return value
    }
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 12, minute: 34, second: 56))! }

    func testUnscheduledRequestKeepsReferenceTimeWithoutClaimingDateEvidence() {
        let result = ShoppingPlanParser.parse("  Remind me to buy apples  ", now: now, calendar: calendar)
        XCTAssertEqual(result.item, "apples")
        XCTAssertEqual(result.date, now)
        XCTAssertEqual(result.store, "")
        XCTAssertFalse(result.hasExplicitDate)
        XCTAssertFalse(result.hasExplicitTime)
    }

    func testMidnightAndNoonAreNotInterchanged() {
        for (text, hour) in [("Milk tomorrow at 12 AM", 0), ("Milk tomorrow at 12 PM", 12)] {
            let result = ShoppingPlanParser.parse(text, now: now, calendar: calendar)
            XCTAssertEqual(result.date, calendar.date(from: DateComponents(year: 2026, month: 11, day: 10, hour: hour)))
            XCTAssertTrue(result.hasExplicitDate)
            XCTAssertTrue(result.hasExplicitTime)
        }
    }

    func testWeekdayOnCurrentDayMeansNextOccurrence() {
        let result = ShoppingPlanParser.parse("Buy bread on Monday at 5:20 PM", now: now, calendar: calendar)
        XCTAssertEqual(result.item, "Buy bread")
        XCTAssertEqual(result.date, calendar.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: 17, minute: 20)))
        XCTAssertTrue(result.hasExplicitDate)
        XCTAssertTrue(result.hasExplicitTime)
    }

    func testTimeWithoutDateDoesNotClaimExplicitDay() {
        let result = ShoppingPlanParser.parse("Need to pick up rice at 6:05 a.m.", now: now, calendar: calendar)
        XCTAssertEqual(result.item, "rice")
        XCTAssertEqual(result.date, calendar.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 6, minute: 5)))
        XCTAssertFalse(result.hasExplicitDate)
        XCTAssertTrue(result.hasExplicitTime)
    }

    func testInvalidClockValuesDoNotCreateReminderTime() {
        for value in ["0 PM", "13 PM", "9:60 PM", "5:99 a.m."] {
            let result = ShoppingPlanParser.parse("Apples today at " + value, now: now, calendar: calendar)
            XCTAssertEqual(result.date, now, value)
            XCTAssertTrue(result.hasExplicitDate)
            XCTAssertFalse(result.hasExplicitTime, value)
        }
    }

    func testStoreAndItemRemainSeparateFromReminderClauses() {
        let result = ShoppingPlanParser.parse("I need to buy milk at Trader Joe's tomorrow at 7 PM", now: now, calendar: calendar)
        XCTAssertEqual(result.item, "milk")
        XCTAssertEqual(result.store, "Trader Joe's")
        XCTAssertEqual(result.date, calendar.date(from: DateComponents(year: 2026, month: 11, day: 10, hour: 19)))
    }

    func testTomorrowAdvancesCalendarDayAcrossDaylightSavingChange() {
        var calendar = calendar
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let before = calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 12))!
        let result = ShoppingPlanParser.parse("Apples tomorrow", now: before, calendar: calendar)
        XCTAssertEqual(result.date, calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 12)))
        XCTAssertEqual(result.date.timeIntervalSince(before), 23 * 3600)
    }

    func testEmptyInputDoesNotInventItemStoreOrSchedule() {
        let result = ShoppingPlanParser.parse(" \n\t", now: now, calendar: calendar)
        XCTAssertEqual(result.item, "")
        XCTAssertEqual(result.store, "")
        XCTAssertEqual(result.date, now)
        XCTAssertFalse(result.hasExplicitDate)
        XCTAssertFalse(result.hasExplicitTime)
    }
}
