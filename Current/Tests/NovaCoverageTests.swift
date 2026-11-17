import XCTest
@testable import TenderCore

final class NovaCoverageTests: XCTestCase {
    func fixture() -> (Ledger, Date) {
        let now = Date()
        var ledger = Ledger.empty()
        let account = Account(name: "Cash", available: 100_000)
        let other = Account(name: "Checking", available: 100_000)
        ledger.accounts = [account, other]
        ledger.expenses = [Expense(merchant: "Groceries", amount: 100, categoryID: ledger.categories[1].id, accountID: account.id, date: now), Expense(merchant: "Costco", amount: 200, categoryID: ledger.categories[0].id, accountID: account.id, date: now), Expense(merchant: "Costco", amount: 300, categoryID: ledger.categories[0].id, accountID: other.id, date: now)]
        return (ledger, now)
    }
    func testMerchantAndCategoryNamespacesStaySeparate() throws {
        let (ledger, now) = fixture()
        XCTAssertTrue(try XCTUnwrap(NovaQuery.answer("spending at Groceries this month", ledger: ledger, now: now)).contains("$1.00"))
        XCTAssertTrue(try XCTUnwrap(NovaQuery.answer("spending on Groceries this month", ledger: ledger, now: now)).contains("$5.00"))
    }
    func testCombinedFiltersAndComparison() throws {
        let (ledger, now) = fixture()
        XCTAssertTrue(try XCTUnwrap(NovaQuery.answer("spending at Costco on Groceries from Cash this month", ledger: ledger, now: now)).contains("$2.00"))
        XCTAssertTrue(try XCTUnwrap(NovaQuery.answer("compare spending this month and last month", ledger: ledger, now: now)).contains("$6.00"))
    }
    func testReceiptOnlyAndBankSource() throws {
        var (ledger, now) = fixture()
        ledger.expenses[1].receipt = ReceiptDetails(items: [ReceiptLine(name: "Oat Milk", total: 200)])
        let answer = try XCTUnwrap(NovaQuery.answer("my receipts", ledger: ledger, now: now))
        XCTAssertTrue(answer.contains("Costco")); XCTAssertFalse(answer.contains("Groceries"))
        XCTAssertTrue(try XCTUnwrap(NovaQuery.answer("find receipts for oat milk", ledger: ledger, now: now)).contains("Oat Milk"))
    }
    func testZeroShoppingAndGreeting() throws {
        let (ledger, now) = fixture()
        XCTAssertTrue(try XCTUnwrap(NovaQuery.answer("can i afford $0 in Groceries", ledger: ledger, now: now)).contains("greater than zero"))
        XCTAssertNotNil(NovaQuery.answer("Hi Nova", ledger: ledger))
    }
    func testMalformedBatchIsRejectedAndNameCasePreserved() throws {
        XCTAssertThrowsError(try NovaQuery.groceryBatch("add Apples,,Milk to groceries"))
        var ledger = Ledger.empty()
        let change = try XCTUnwrap(NovaQuery.groceryBatch("add Apples, Oat Milk to groceries"))
        try change.apply(to: &ledger)
        XCTAssertEqual(ledger.groceries.map(\.name), ["Apples", "Oat Milk"])
    }
}

extension NovaCoverageTests {
    func testCalendarPeriodsAndExplicitRangeRejectInvalidDates() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: 12))!
        let previous = try XCTUnwrap(NovaPeriod.resolve("last month", now: now, calendar: calendar))
        XCTAssertEqual(calendar.component(.day, from: previous.interval.start), 1)
        XCTAssertEqual(calendar.component(.month, from: previous.interval.start), 2)
        XCTAssertEqual(calendar.component(.month, from: previous.interval.end), 3)
        let range = try XCTUnwrap(NovaPeriod.resolve("2026-02-27 to 2026-03-01", now: now, calendar: calendar))
        XCTAssertEqual(calendar.component(.day, from: range.interval.end), 2)
        XCTAssertNil(NovaPeriod.resolve("2026-02-30", now: now, calendar: calendar))
        XCTAssertNil(NovaPeriod.resolve("2026-03-01 to 2026-02-01", now: now, calendar: calendar))
        XCTAssertEqual(NovaPeriod.resolve("last 7 days", now: now, calendar: calendar)?.interval.duration, 7 * 86400)
    }
    func testKnownMerchantHasZeroInOtherPeriodAndCaseVariantsCombine() throws {
        var (ledger, now) = fixture()
        ledger.expenses[1].merchant = "COSTCO"
        let answer = try XCTUnwrap(NovaQuery.answer("spending at Costco this month", ledger: ledger, now: now))
        XCTAssertTrue(answer.contains("$5.00"))
        XCTAssertTrue(try XCTUnwrap(NovaQuery.answer("spending at Costco last month", ledger: ledger, now: now)).contains("$0.00"))
        XCTAssertFalse(try XCTUnwrap(NovaQuery.answer("spending at Missing this month", ledger: ledger, now: now)).contains("$6.00"))
    }
    func testPostedBankOnlyPurchasesIncludedAndPendingExcluded() throws {
        var (ledger, now) = fixture()
        ledger.accounts[0].bankAccountKey = "test:cash"
        let formatter = DateFormatter(); formatter.dateFormat = "yyyy-MM-dd"
        let day = formatter.string(from: now)
        ledger.bankActivity = [BankActivityItem(id: "fixture", checkedAt: now, transactions: [
            BankTransaction(id: "bank-only", accountKey: "test:cash", merchant: "BankOnly", amountCents: 700, currency: "USD", date: day, pending: false, category: "GENERAL_MERCHANDISE", isTransfer: false),
            BankTransaction(id: "pending", accountKey: "test:cash", merchant: "PendingBank", amountCents: 900, currency: "USD", date: day, pending: true, category: "GENERAL_MERCHANDISE", isTransfer: false)
        ])]
        let answer = try XCTUnwrap(NovaQuery.answer("my purchases", ledger: ledger, now: now))
        XCTAssertTrue(answer.contains("BankOnly")); XCTAssertFalse(answer.contains("PendingBank"))
    }
    func testFixedBillsUnknownPricesAndInvalidSourceQualifiers() throws {
        var (ledger, now) = fixture()
        try ledger.saveFixedExpense(FixedExpense(name: "Rent", amount: 10000), for: now)
        ledger.groceries = [GroceryItem(name: "Milk", quantity: 2, observations: [PriceObservation(price: 300, store: "Costco")]), GroceryItem(name: "Eggs")]
        XCTAssertTrue(try XCTUnwrap(NovaQuery.answer("my bills", ledger: ledger, now: now)).contains("Rent"))
        let groceries = try XCTUnwrap(NovaQuery.answer("my groceries", ledger: ledger))
        XCTAssertTrue(groceries.contains("$6.00")); XCTAssertTrue(groceries.contains("1 items have unknown prices"))
        XCTAssertNil(NovaQuery.answer("spending above $10 this month", ledger: ledger, now: now))
    }
    func testFollowupPreservesAllFilters() {
        XCTAssertEqual(NovaQuery.followUp("what about last week", previous: "spending at Costco on Groceries from Cash this month"), "spending at costco on groceries from cash last week")
        XCTAssertNil(NovaQuery.followUp("what about February", previous: "spending at Costco this month"))
    }
    func testModelValidationRejectsDroppedOrInventedConstraints() {
        XCTAssertNil(NovaModelRequest(kind: "spending").canonical(source: "Please tell me all spending"))
        XCTAssertNil(NovaModelRequest(kind: "spending").canonical(source: "Tell me spending on Expenses"))
        XCTAssertNil(NovaModelRequest(kind: "accounts").canonical(source: "What is my available balance in Cash"))
        XCTAssertNil(NovaModelRequest(kind: "spending", period: "this month").canonical(source: "Tell me spending at Costco this month"))
        XCTAssertNil(NovaModelRequest(kind: "spending", period: "this month", merchant: "Costco").canonical(source: "Tell me spending at Target this month"))
        XCTAssertNil(NovaModelRequest(kind: "spending", period: "this month", merchant: "Costco").canonical(source: "Tell me spending at Costco over $20 this month"))
        XCTAssertEqual(NovaModelRequest(kind: "spending", period: "this month", merchant: "Costco", account: "Cash").canonical(source: "Tell me my spending at Costco from Cash this month"), "spending at Costco from Cash this month")
        XCTAssertNil(NovaModelRequest(kind: "command", command: "Set Cash balance to 100").canonical(source: "What is my cash balance"))
        XCTAssertNil(NovaModelRequest(kind: "command", command: "Set Cash balance to 900").canonical(source: "Please update Cash balance to $100"))
        XCTAssertNil(NovaModelRequest(kind: "spending", account: "Cash on Groceries").canonical(source: "Tell me spending from Cash on Groceries"))
        XCTAssertNil(NovaModelRequest(kind: "spending", merchant: "Cash").canonical(source: "Tell me what I spent from Cash"))
    }
}
