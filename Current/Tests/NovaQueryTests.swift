import XCTest
@testable import TenderCore

final class NovaQueryTests: XCTestCase {
    func testSpendingUsesDateIntervalAndExcludesPending() {
        let calendar = Calendar(identifier: .gregorian)
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 16))!
        var ledger = Ledger.empty()
        let category = ledger.categories[0]
        let account = Account(name: "Cash", available: 10000)
        ledger.accounts = [account]
        ledger.expenses = [Expense(merchant: "Today", amount: 1250, categoryID: category.id, accountID: account.id, date: now), Expense(merchant: "Pending", amount: 700, categoryID: category.id, accountID: account.id, date: now, bankPaymentPending: true), Expense(merchant: "Old", amount: 5000, categoryID: category.id, accountID: account.id, date: calendar.date(byAdding: .month, value: -1, to: now)!)]
        XCTAssertTrue(NovaQuery.answer("How much did I spend this month?", ledger: ledger, now: now, calendar: calendar)!.contains("$12.50"))
        XCTAssertTrue(NovaQuery.answer("How much did I spend last month?", ledger: ledger, now: now, calendar: calendar)!.contains("$50.00"))
        XCTAssertNotNil(NovaQuery.answer("How much did I spend on groceries this month?", ledger: ledger, now: now, calendar: calendar))
        XCTAssertNil(NovaQuery.answer("How much did I spend above $20 this month?", ledger: ledger, now: now, calendar: calendar))
    }

    func testEntityFiltersAndAmbiguity() {
        let now = Date()
        var ledger = Ledger.empty()
        let account = Account(name: "Cash", available: 10000)
        ledger.accounts = [account]
        ledger.expenses = [Expense(merchant: "Costco", amount: 1200, categoryID: ledger.categories[0].id, accountID: account.id, date: now), Expense(merchant: "Other", amount: 200, categoryID: ledger.categories[1].id, accountID: account.id, date: now)]
        XCTAssertTrue(NovaQuery.answer("spending at Costco this month", ledger: ledger, now: now)!.contains("$12.00"))
        XCTAssertTrue(NovaQuery.answer("spending on Groceries this month", ledger: ledger, now: now)!.contains("$12.00"))
        ledger.categories.append(BudgetCategory(name: "Groceries", symbol: "cart", limit: 0))
        XCTAssertTrue(NovaQuery.answer("spending on Groceries this month", ledger: ledger, now: now)!.contains("more than one"))
    }

    func testBatchCannotReplay() throws {
        var ledger = Ledger.empty()
        let change = try XCTUnwrap(NovaQuery.groceryBatch("add two apples and eggs to groceries"))
        try change.apply(to: &ledger)
        XCTAssertEqual(ledger.groceries.count, 2)
        XCTAssertEqual(ledger.groceries[0].quantity, 2)
        XCTAssertThrowsError(try change.apply(to: &ledger))
    }

    func testEmptyListsAndUnsupportedRequest() {
        let ledger = Ledger.empty()
        XCTAssertEqual(NovaQuery.answer("my groceries", ledger: ledger), "Your grocery list is empty.")
        XCTAssertNil(NovaQuery.answer("transfer money", ledger: ledger))
    }
}
