import XCTest
@testable import TenderCore

final class ArchivePayloadRegressionTests: XCTestCase {
    private func archivedCard() -> Ledger {
        var ledger = Ledger.empty()
        ledger.accounts = [Account(name: "Synthetic", available: 1000, bankAccountKey: "production:account")]
        let expense = Expense(merchant: "Synthetic", amount: 100, categoryID: ledger.categories[0].id, accountID: ledger.accounts[0].id)
        ledger.expenses = [expense]
        ledger.groceries = [GroceryItem(name: "Milk", expenseID: expense.id)]
        ledger.recurring = [RecurringBill(name: "Bill", amount: 100, categoryID: ledger.categories[0].id, nextDue: Date(), bankSuggestionID: "production:account:bill")]
        ledger.bankActivity = [BankActivityItem(id: "item", transactions: [BankTransaction(id: "transaction", accountKey: "production:account", merchant: "Synthetic", amountCents: 100, currency: "USD", date: "2026-11-01", pending: false, category: "GROCERIES", isTransfer: false)])]
        ledger.archiveCardAndHistory(ledger.accounts[0].id)
        return ledger
    }

    func testArchivedCardRejectsInvalidNestedRecordsBeforeRestore() throws {
        XCTAssertNoThrow(try archivedCard().validated())
        let mutations: [(inout ArchivedCardHistory) -> Void] = [
            { $0.expenses.append($0.expenses[0]) },
            { $0.expenses[0].receipt = ReceiptDetails(items: [ReceiptLine(name: "Milk", quantity: 0, total: 100)]) },
            { $0.groceries[0].quantity = 0 },
            { $0.groceries[0].observations = [PriceObservation(price: .max, store: "Synthetic")] },
            { $0.recurring[0].amount = .max },
            { $0.recurring.append($0.recurring[0]) },
            { $0.bankItems[0].transactions[0].amountCents = .min },
            { $0.bankItems[0].transactions[0].date = "invalid" },
            { $0.bankItems[0].transactions.append($0.bankItems[0].transactions[0]) }
        ]
        for (index, mutate) in mutations.enumerated() {
            var ledger = archivedCard()
            mutate(&ledger.archivedCards![0])
            XCTAssertThrowsError(try ledger.validated(), "Mutation \(index)")
        }
    }

    func testRestoringCardCannotExceedActiveRecordLimitsOrPartiallyMutate() throws {
        var ledger = archivedCard()
        ledger.groceries = (0..<10_000).map { GroceryItem(name: "Synthetic \($0)") }
        _ = try ledger.validated()
        let before = ledger
        XCTAssertThrowsError(try ledger.restoreCardAndHistory(ledger.accounts[0].id))
        XCTAssertTrue(ledger == before, "Rejected restore must preserve the entire ledger")
    }

    func testIndividuallyArchivedExpenseRetainsReceiptValidation() {
        var ledger = archivedCard()
        let expense = ledger.archivedCards![0].expenses[0]
        ledger.archivedItems = LedgerArchiveItems()
        ledger.archivedItems?.expenses = [ArchivedExpense(expense: expense, reversedBalance: false, groceryLinks: [])]
        ledger.archivedItems?.expenses[0].expense.receipt = ReceiptDetails(items: [ReceiptLine(name: "Milk", quantity: 0, total: 100)])
        XCTAssertThrowsError(try ledger.validated())
    }
}
