import XCTest
@testable import TenderCore

final class GroceryBankPurchaseTests: XCTestCase {
    func testOnePostedPurchaseCanVerifySeveralItemsWithoutRecordingAnotherExpense() throws {
        var ledger = Ledger.empty()
        let purchase = transaction()
        ledger.accounts = [Account(name: "Checking", available: 5_000, bankAccountKey: purchase.accountKey)]
        ledger.groceries = [GroceryItem(name: "Eggs"), GroceryItem(name: "Milk"), GroceryItem(name: "Cake")]
        try ledger.receiveBankActivity([BankActivityItem(id: "store", transactions: [purchase])])
        let before = ledger

        try ledger.linkGroceryPurchase(ledger.groceries[0].id, to: purchase.id)
        try ledger.linkGroceryPurchase(ledger.groceries[1].id, to: purchase.id)

        XCTAssertEqual(ledger.groceries.filter { $0.bankPurchaseID == purchase.id }.map(\.name), ["Eggs", "Milk"])
        XCTAssertEqual(ledger.groceries[1].purchasedAt, purchase.purchaseDate)
        XCTAssertNil(ledger.groceries[2].purchasedAt)
        XCTAssertEqual(ledger.accounts, before.accounts)
        XCTAssertEqual(ledger.expenses, before.expenses)
        let restored = try JSONDecoder.tender.decode(Ledger.self, from: JSONEncoder.tender.encode(ledger))
        XCTAssertEqual(restored.groceries, ledger.groceries)
    }

    func testPendingAndRemovedPurchasesCannotVerifyAnItem() throws {
        var ledger = Ledger.empty()
        let purchase = transaction()
        var pending = transaction(id: "pending"); pending.pending = true
        ledger.accounts = [Account(name: "Checking", available: 5_000, bankAccountKey: purchase.accountKey)]
        let item = GroceryItem(name: "Eggs")
        ledger.groceries = [item]
        try ledger.receiveBankActivity([BankActivityItem(id: "store", transactions: [purchase, pending])])
        XCTAssertThrowsError(try ledger.linkGroceryPurchase(item.id, to: pending.id))
        XCTAssertEqual(ledger.groceries, [item])

        try ledger.linkGroceryPurchase(item.id, to: purchase.id)
        try ledger.receiveBankActivity([BankActivityItem(id: "store", transactions: [])])
        XCTAssertEqual(ledger.groceries, [item])
    }

    func testUnlinkingPreservesAnExistingManualPurchase() throws {
        var ledger = Ledger.empty()
        let purchase = transaction()
        let account = Account(name: "Checking", available: 5_000, bankAccountKey: purchase.accountKey)
        ledger.accounts = [account]
        let manual = Expense(merchant: "Market", amount: 450, categoryID: ledger.categories[0].id, accountID: account.id, date: Date(timeIntervalSince1970: 1_760_000_000))
        try ledger.record(manual, deductFromBalance: false)
        var item = GroceryItem(name: "Eggs")
        item.expenseID = manual.id; item.purchasedAt = manual.date; item.checked = true
        ledger.groceries = [item]
        try ledger.receiveBankActivity([BankActivityItem(id: "store", transactions: [purchase])])

        try ledger.linkGroceryPurchase(item.id, to: purchase.id)
        try ledger.unlinkGroceryPurchase(item.id, from: purchase.id)

        XCTAssertEqual(ledger.groceries, [item])
        XCTAssertEqual(ledger.expenses.map(\.id), [manual.id])
    }

    private func transaction(id: String = "checkout") -> BankTransaction {
        BankTransaction(id: "production:store:" + id, accountKey: "production:checking", merchant: "Market", amountCents: 2400,
                        currency: "USD", date: "2026-01-08", pending: false, category: "GROCERIES", isTransfer: false)
    }
}
