import XCTest
@testable import TenderCore

/// Regressions found by the entity audit. Each fixture uses synthetic data only.
final class CoreDataIntegrityRegressionTests: XCTestCase {
    private func funded() -> Ledger {
        var ledger = Ledger.empty()
        ledger.accounts = [Account(name: "Synthetic checking", available: 10_000, bankAccountKey: "production:checking")]
        return ledger
    }
    private var transaction: BankTransaction {
        BankTransaction(id: "production:item:purchase", accountKey: "production:checking", merchant: "Synthetic shop",
                        amountCents: 100, currency: "USD", date: "2026-01-10", pending: false, category: "GROCERIES", isTransfer: false)
    }

    func testIdenticalInvalidCloudSnapshotsCannotBypassValidation() {
        var invalid = Ledger.empty()
        invalid.categories[0].limit = -1
        XCTAssertThrowsError(try CloudLedgerMerge.merge(base: nil, local: invalid, remote: invalid))
    }

    func testFirstCloudConnectionCannotDiscardArchivedGroceryHistory() throws {
        var local = Ledger.empty()
        let grocery = GroceryItem(name: "Saved grocery", observations: [PriceObservation(price: 250, store: "Synthetic store")])
        local.groceries = [grocery]
        local.archiveGrocery(grocery.id)
        _ = try local.validated()
        XCTAssertThrowsError(try CloudLedgerMerge.merge(base: nil, local: local, remote: funded()))
    }

    func testFirstCloudConnectionCannotDiscardReviewedSubscriptionEvidence() throws {
        var local = Ledger.empty()
        local.subscriptionMailboxes = [SubscriptionMailbox(id: "member@example.test", checkedAt: Date(timeIntervalSince1970: 1_700_000_000))]
        local.subscriptionEmails = [SubscriptionEmail(id: "mailbox:message", mailbox: "member@example.test", merchant: "Synthetic service",
            subject: "Subscription cancellation", received: Date(timeIntervalSince1970: 1_700_000_000), kind: "cancellation", reviewed: true)]
        _ = try local.validated()
        XCTAssertThrowsError(try CloudLedgerMerge.merge(base: nil, local: local, remote: funded()))
    }

    func testRejectedBankAnnotationDoesNotLeaveUnsafeFileInLedger() throws {
        var ledger = funded()
        try ledger.receiveBankActivity([BankActivityItem(id: "item", transactions: [transaction])])
        try ledger.saveBankTransactionDetails(BankTransactionDetails(note: "Keep me", attachments: ["safe.jpg"]), for: transaction.id)
        let original = ledger
        XCTAssertThrowsError(try ledger.saveBankTransactionDetails(BankTransactionDetails(note: "Rejected", attachments: ["../outside.jpg"]), for: transaction.id))
        XCTAssertEqual(ledger, original)
        XCTAssertNoThrow(try ledger.validated())
    }

    func testRejectedBankMatchCategoryDoesNotCorruptExistingManualExpense() throws {
        var ledger = funded()
        try ledger.receiveBankActivity([BankActivityItem(id: "item", transactions: [transaction])])
        let expense = Expense(merchant: "Synthetic shop", amount: 100, categoryID: ledger.categories[0].id,
                              accountID: ledger.accounts[0].id, date: transaction.purchaseDate!)
        try ledger.record(expense, deductFromBalance: false)
        let original = ledger
        XCTAssertThrowsError(try ledger.recordBankPurchase(transaction, categoryID: UUID(), matching: expense.id))
        XCTAssertEqual(ledger, original)
        XCTAssertNoThrow(try ledger.validated())
    }

    func testRecordingSameManualExpenseTwiceCannotDoubleDeductBalance() throws {
        var ledger = funded()
        let expense = Expense(merchant: "Synthetic shop", amount: 100, categoryID: ledger.categories[0].id, accountID: ledger.accounts[0].id)
        try ledger.record(expense)
        let original = ledger
        XCTAssertThrowsError(try ledger.record(expense))
        XCTAssertEqual(ledger, original)
        XCTAssertNoThrow(try ledger.validated())
    }

    func testPhoneReorderingDoesNotDropNewCloudRecords() throws {
        let base = Ledger.empty()
        var local = base, remote = base
        local.categories.reverse()
        let added = BudgetCategory(name: "Cloud addition", symbol: "tag", limit: 0)
        remote.categories.append(added)
        let merged = try CloudLedgerMerge.merge(base: base, local: local, remote: remote)
        XCTAssertEqual(merged.categories.map(\.id), local.categories.map(\.id) + [added.id])
    }

    func testRejectedNewExpenseDoesNotDeductBalanceOrRetainUnsafeAttachment() {
        var ledger = funded()
        let original = ledger
        let expense = Expense(merchant: "Synthetic shop", amount: 100, categoryID: ledger.categories[0].id,
                              accountID: ledger.accounts[0].id, attachment: "../outside.jpg")
        XCTAssertThrowsError(try ledger.record(expense))
        XCTAssertEqual(ledger, original)
        XCTAssertNoThrow(try ledger.validated())
    }

    func testRejectedNewExpenseDoesNotRetainInvalidReceiptQuantity() {
        var ledger = funded()
        let original = ledger
        let expense = Expense(merchant: "Synthetic shop", amount: 100, categoryID: ledger.categories[0].id,
                              accountID: ledger.accounts[0].id, receipt: ReceiptDetails(items: [ReceiptLine(name: "Invalid item", quantity: 0, total: 100)]))
        XCTAssertThrowsError(try ledger.record(expense))
        XCTAssertEqual(ledger, original)
        XCTAssertNoThrow(try ledger.validated())
    }

    func testFirstCloudConnectionCannotDiscardArchivedFixedReserve() throws {
        var local = Ledger.empty()
        var fixed = FixedExpense(name: "Archived synthetic reserve", amount: 500)
        fixed.archivedAt = Date(timeIntervalSince1970: 1_700_000_000)
        local.fixedExpenses = [fixed]
        _ = try local.validated()
        XCTAssertThrowsError(try CloudLedgerMerge.merge(base: nil, local: local, remote: funded()))
    }

    func testFirstCloudConnectionCannotSilentlyResetExplicitReminderPreference() throws {
        var local = Ledger.empty()
        local.appPreferences = AppPreferences(remindersEnabled: false)
        _ = try local.validated()
        XCTAssertThrowsError(try CloudLedgerMerge.merge(base: nil, local: local, remote: funded()))
    }

    func testFirstCloudConnectionCannotDiscardCustomizedDefaultEnvelopeIcon() throws {
        var local = Ledger.empty()
        local.categories[0].symbol = "cart.fill"
        _ = try local.validated()
        XCTAssertThrowsError(try CloudLedgerMerge.merge(base: nil, local: local, remote: funded()))
    }
}
