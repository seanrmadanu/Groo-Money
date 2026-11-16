import XCTest
@testable import TenderCore

final class BudgetAndReceiptWorkflowTests: XCTestCase {
    func testExternalPaymentReleasesOnlySelectedMonthAndDoesNotChangeBalance() throws {
        let now = Date()
        let nextMonth = Calendar.current.date(byAdding: .month, value: 1, to: now)!
        var ledger = Ledger.empty()
        let cash = Account(name: "Cash", available: 20_000, isCash: true)
        ledger.accounts = [cash]
        let rent = FixedExpense(name: "Rent", amount: 10_000)
        ledger.fixedExpenses = [rent]
        try ledger.setFixedExpensePaid(rent.id, paid: true, in: now)
        XCTAssertEqual(ledger.fixedReserve(at: now), 0)
        XCTAssertEqual(ledger.fixedReserve(at: nextMonth), 10_000)
        XCTAssertEqual(ledger.available, 20_000)
        XCTAssertTrue(ledger.expenses.isEmpty)
        try ledger.setFixedExpensePaid(rent.id, paid: false, in: now)
        XCTAssertEqual(ledger.fixedReserve(at: now), 10_000)
    }

    func testPostedPaymentLinksOnceWithoutDeductingTheBankBalance() throws {
        let now = Date()
        var ledger = Ledger.empty()
        let checking = Account(name: "Checking", available: 50_000, bankAccountKey: "production:checking")
        ledger.accounts = [checking]
        let bill = FixedExpense(name: "Wi-Fi", amount: 5000)
        try ledger.saveFixedExpense(bill, for: now)
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let transaction = BankTransaction(id: "posted-wifi", accountKey: "production:checking", merchant: "Internet", amountCents: 5000,
                                          currency: "USD", date: formatter.string(from: now), pending: false, category: "RENT_AND_UTILITIES", isTransfer: false)
        ledger.bankActivity = [BankActivityItem(id: "bank", transactions: [transaction])]
        let interval = ledger.month(at: now, calendar: MonthlyBudgetPlan.calendar)
        let entry = try XCTUnwrap(ledger.spendingEntries(in: interval).first)
        try ledger.linkFixedExpensePayment(entry, to: bill.id, in: now)
        XCTAssertEqual(ledger.fixedPaid(bill, at: now), 5000)
        XCTAssertEqual(ledger.available, 50_000)
        XCTAssertEqual(ledger.spendingEntries(in: interval).count, 1)
        XCTAssertThrowsError(try ledger.linkFixedExpensePayment(entry, to: bill.id, in: now))
    }

    func testReceiptChecksPlanAndPrependsExtrasOnlyOnce() throws {
        let date = Date()
        var ledger = Ledger.empty()
        let milk = GroceryItem(name: "Whole Milk", plannedAt: date)
        let apples = GroceryItem(name: "Apples", plannedAt: date)
        ledger.groceries = [milk, apples]
        let lines = [ReceiptLine(name: "WHOLE MILK", total: 499), ReceiptLine(name: "Eggs", total: 649)]
        try ledger.applyGroceryReceipt(lines, key: "test-receipt", on: date)
        XCTAssertEqual(ledger.groceries.map(\.name), ["Eggs", "Whole Milk", "Apples"])
        XCTAssertEqual(ledger.groceries[1].id, milk.id)
        XCTAssertTrue(ledger.groceries[1].checked)
        XCTAssertNotNil(ledger.groceries[1].purchasedAt)
        XCTAssertFalse(ledger.groceries[2].checked)
        XCTAssertTrue(ledger.expenses.isEmpty)
        try ledger.applyGroceryReceipt(lines, key: "test-receipt", on: date)
        XCTAssertEqual(ledger.groceries.count, 3)
    }
}
