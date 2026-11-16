import XCTest
@testable import TenderCore

final class BackupBoundaryTests: XCTestCase {
    func testBackupFormatAndVersionMustBeRecognized() throws {
        let ledger = Ledger.empty()
        var archive = LedgerArchive(ledger: ledger, attachments: [:])
        archive.format = "UnrelatedArchive"
        XCTAssertThrowsError(try archive.validated())
        archive.format = "TenderBackup"
        for version in [0, 2, -1] {
            archive.version = version
            XCTAssertThrowsError(try archive.validated())
        }
        archive.version = 1
        XCTAssertNoThrow(try archive.validated())
    }

    func testEmptyAndUnreferencedAttachmentFilesAreRejected() {
        var ledger = Ledger.empty()
        ledger.groceries = [GroceryItem(name: "Synthetic item", observations: [PriceObservation(price: 200, store: "Synthetic store", photo: "photo.jpg")])]
        XCTAssertThrowsError(try LedgerArchive(ledger: ledger, attachments: ["photo.jpg": Data()]).validated())
        XCTAssertThrowsError(try LedgerArchive(ledger: ledger, attachments: ["photo.jpg": Data([1]), "extra.jpg": Data([2])]).validated())
        XCTAssertNoThrow(try LedgerArchive(ledger: ledger, attachments: ["photo.jpg": Data([1])]).validated())
    }

    func testArchivedCardBackupRenamesExpenseGroceryAndBankFilesTogether() throws {
        var ledger = Ledger.empty()
        let account = Account(name: "Synthetic checking", available: 10_000, bankAccountKey: "production:checking")
        ledger.accounts = [account]
        let expense = Expense(merchant: "Synthetic purchase", amount: 200, categoryID: ledger.categories[0].id, accountID: account.id, attachment: "receipt.jpg")
        try ledger.record(expense)
        ledger.groceries = [GroceryItem(name: "Synthetic grocery", observations: [PriceObservation(price: 200, store: "Synthetic store", photo: "shelf.jpg")], expenseID: expense.id)]
        let transaction = BankTransaction(id: "production:synthetic:one", accountKey: "production:checking", merchant: "Synthetic purchase", amountCents: 200,
            currency: "USD", date: "2026-01-10", pending: false, category: "GROCERIES", isTransfer: false)
        try ledger.receiveBankActivity([BankActivityItem(id: "synthetic", transactions: [transaction])])
        try ledger.saveBankTransactionDetails(BankTransactionDetails(attachments: ["bank.pdf"]), for: transaction.id)
        ledger.archiveCardAndHistory(account.id)
        XCTAssertEqual(ledger.attachmentNames, ["receipt.jpg", "shelf.jpg", "bank.pdf"])
        ledger.renameAttachments(["receipt.jpg": "new-receipt.jpg", "shelf.jpg": "new-shelf.jpg", "bank.pdf": "new-bank.pdf"])
        XCTAssertEqual(ledger.attachmentNames, ["new-receipt.jpg", "new-shelf.jpg", "new-bank.pdf"])
        let files = ["new-receipt.jpg": Data([1]), "new-shelf.jpg": Data([2]), "new-bank.pdf": Data([3])]
        let archive = try LedgerArchive(ledger: ledger, attachments: files).validated()
        var restored = try JSONDecoder.tender.decode(LedgerArchive.self, from: JSONEncoder.tender.encode(archive)).validated().ledger
        try restored.restoreCardAndHistory(account.id)
        XCTAssertEqual(restored.expenses[0].attachment, "new-receipt.jpg")
        XCTAssertEqual(restored.groceries[0].observations[0].photo, "new-shelf.jpg")
        XCTAssertEqual(restored.bankTransactionDetails?[transaction.id]?.attachments, ["new-bank.pdf"])
        XCTAssertEqual(restored.accounts[0].available, 9800)
        XCTAssertNoThrow(try restored.validated())
    }
}
