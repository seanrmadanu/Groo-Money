import XCTest
@testable import TenderCore

final class NovaPlanTests: XCTestCase {
    private var calendar: Calendar { MonthlyBudgetPlan.calendar }
    private func fixture() throws -> (Ledger, Date) {
        let calendar = calendar
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 12)))
        func day(_ month: Int, _ day: Int) throws -> Date { try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 9))) }
        var ledger = Ledger.empty()
        let checking = Account(name: "Chase Checking", available: 100_000), cash = Account(name: "Cash", available: 5_000)
        ledger.accounts = [checking, cash]
        let food = ledger.categories[0].id, other = ledger.categories[1].id
        ledger.expenses = [
            Expense(merchant: "Trader Joe’s #552", amount: 4_000, categoryID: food, accountID: checking.id, date: try day(3, 2)),
            Expense(merchant: "Walmart", amount: 6_000, categoryID: other, accountID: cash.id, date: try day(3, 5)),
            Expense(merchant: "Trader Joe’s #552", amount: 1_000, categoryID: food, accountID: checking.id, date: try day(2, 5))
        ]
        return (ledger, now)
    }
    private func text(_ plan: NovaPlan) throws -> String? {
        let (ledger, now) = try fixture()
        return plan.answer(ledger: ledger, now: now, calendar: calendar)?.text
    }

    func testDecodesTheServerForm() throws {
        let json = #"{"topic":"spending","period":"this month","compareTo":"none","show":"by_category","merchant":"","category":"","account":"","search":"","amount":"","reply":""}"#
        XCTAssertEqual(try JSONDecoder().decode(NovaPlan.self, from: Data(json.utf8)), NovaPlan(topic: .spending, period: "this month", show: .byCategory))
        XCTAssertThrowsError(try JSONDecoder().decode(NovaPlan.self, from: Data(json.replacingOccurrences(of: "spending", with: "transfer").utf8)))
    }
    func testSpendingAnswersUseLedgerAmounts() throws {
        XCTAssertTrue(try XCTUnwrap(text(NovaPlan(topic: .spending))).hasPrefix("You spent $100.00 this month, across 2 purchases."))
        XCTAssertTrue(try XCTUnwrap(text(NovaPlan(topic: .spending, merchant: "trader joes"))).contains("$40.00"))
        XCTAssertTrue(try XCTUnwrap(text(NovaPlan(topic: .spending, account: "chase"))).contains("$40.00"))
        XCTAssertTrue(try XCTUnwrap(text(NovaPlan(topic: .spending, show: .averagePerDay))).contains("$10.00 a day over 10 days"))
        XCTAssertTrue(try XCTUnwrap(text(NovaPlan(topic: .spending, period: "last month", show: .averagePerDay))).contains("over 28 days"))
        let largest = try XCTUnwrap(text(NovaPlan(topic: .spending, show: .largest)))
        XCTAssertLessThan(try XCTUnwrap(largest.range(of: "Walmart")).lowerBound, try XCTUnwrap(largest.range(of: "Trader")).lowerBound)
        XCTAssertTrue(try XCTUnwrap(text(NovaPlan(topic: .spending, period: "yesterday"))).hasPrefix("No recorded spending yesterday."))
    }
    func testComparisonExplainsWhatChanged() throws {
        let answer = try XCTUnwrap(text(NovaPlan(topic: .spending, period: "this month", compareTo: "last month", show: .byMerchant)))
        XCTAssertTrue(answer.hasPrefix("You spent $100.00 this month and $10.00 last month. That’s $90.00 more."))
        XCTAssertTrue(answer.contains("• Walmart: $60.00 more"))
        XCTAssertTrue(answer.contains("• Trader Joe’s #552: $30.00 more"))
    }
    func testCategoryBudgetShowsOverspending() throws {
        var (ledger, now) = try fixture()
        let category = ledger.categories[0]
        ledger.monthlyBudgetPlans = [MonthlyBudgetPlan.key(for: now): MonthlyBudgetPlan(total: 3_000, envelopeAllocations: [category.id.uuidString: 3_000])]
        XCTAssertEqual(NovaPlan(topic: .budget, category: category.name).answer(ledger: ledger, now: now)?.text, "\(category.name) this month: $40.00 spent of $30.00. That’s $10.00 over.")
    }
    func testNamesMatchWholeWordsAndUnknownNamesAreNotGuessed() throws {
        XCTAssertTrue(NovaPlan.name("Chase Checking", contains: "CHASE"))
        XCTAssertFalse(NovaPlan.name("Walmart", contains: "art"))
        XCTAssertFalse(NovaPlan.name("Walmart", contains: "#"))
        XCTAssertNil(try text(NovaPlan(topic: .spending, account: "Savings")))
        XCTAssertNil(try text(NovaPlan(topic: .spending, category: "Made up")))
        XCTAssertNil(try text(NovaPlan(topic: .spending, period: "last decade")))
        XCTAssertTrue(try XCTUnwrap(text(NovaPlan(topic: .accounts, account: "Savings"))).contains("can’t find"))
    }
    func testChangesAndOtherTopicsNeverReadTheLedger() throws {
        for topic in [NovaPlan.Topic.change, .offTopic] {
            XCTAssertFalse(try XCTUnwrap(text(NovaPlan(topic: topic, merchant: "Walmart"))).contains("Walmart"))
        }
        XCTAssertNil(try text(NovaPlan(topic: .unclear)))
        XCTAssertNil(try text(NovaPlan(topic: .purchases, category: "Groceries")))
    }
    func testChatShowsOnlyAShortReplyAndCareShowsWhereToGetHelp() throws {
        XCTAssertEqual(try text(NovaPlan(topic: .chat, reply: " Tokyo. ")), "Tokyo.")
        XCTAssertNil(try text(NovaPlan(topic: .chat)))
        XCTAssertNil(try text(NovaPlan(topic: .chat, reply: String(repeating: "x", count: 301))))
        XCTAssertFalse(try XCTUnwrap(text(NovaPlan(topic: .offTopic, reply: "An opinion"))).contains("opinion"))
        XCTAssertTrue(try XCTUnwrap(text(NovaPlan(topic: .care))).contains("988"))
        XCTAssertTrue(try XCTUnwrap(text(NovaPlan(topic: .urgent))).contains("911"))
        XCTAssertNotNil(try text(NovaPlan(topic: .help)))
    }
    func testSimpleTopicsReachTheirSavedAnswers() throws {
        let (ledger, now) = try fixture()
        for plan in [NovaPlan(topic: .accounts), NovaPlan(topic: .accounts, account: "chase"), NovaPlan(topic: .budget, period: "last month"), NovaPlan(topic: .afford, category: ledger.categories[0].name, amount: "20"), NovaPlan(topic: .bills), NovaPlan(topic: .trials), NovaPlan(topic: .groceries), NovaPlan(topic: .prices, search: "milk"), NovaPlan(topic: .receipts, search: "milk"), NovaPlan(topic: .purchases, period: "this month"), NovaPlan(topic: .purchases, merchant: "Walmart")] {
            XCTAssertNotNil(plan.answer(ledger: ledger, now: now, calendar: calendar), "\(plan.topic)")
        }
    }
}
