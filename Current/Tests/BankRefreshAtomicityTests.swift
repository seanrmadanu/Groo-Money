import XCTest
@testable import TenderCore

final class BankRefreshAtomicityTests: XCTestCase {
    private func transaction(_ id: String, pending: Bool = false, pendingID: String? = nil) -> BankTransaction {
        BankTransaction(id: id, accountKey: "production:account", pendingID: pendingID, merchant: "Synthetic", amountCents: 100,
                        currency: "USD", date: "2026-11-01", pending: pending, category: "GROCERIES", isTransfer: false)
    }

    func testDuplicateItemIDsRejectRefreshWithoutReplacingSavedHistory() throws {
        var ledger = Ledger.empty()
        try ledger.receiveBankActivity([BankActivityItem(id: "item", transactions: [transaction("old")])])
        let before = ledger
        XCTAssertThrowsError(try ledger.receiveBankActivity([
            BankActivityItem(id: "item", transactions: [transaction("one")]),
            BankActivityItem(id: "item", transactions: [transaction("two")])]))
        XCTAssertEqual(ledger, before)
    }

    func testPendingAnnotationMergeCannotCommitOverLimitAttachments() throws {
        var ledger = Ledger.empty()
        let pending = transaction("pending", pending: true)
        let posted = transaction("posted", pendingID: "pending")
        try ledger.receiveBankActivity([BankActivityItem(id: "item", transactions: [pending, transaction("posted")])])
        try ledger.saveBankTransactionDetails(BankTransactionDetails(attachments: (0..<20).map { "pending\($0).jpg" }), for: pending.id)
        try ledger.saveBankTransactionDetails(BankTransactionDetails(attachments: ["posted.jpg"]), for: posted.id)
        let before = ledger
        XCTAssertThrowsError(try ledger.receiveBankActivity([BankActivityItem(id: "item", transactions: [posted])]))
        XCTAssertEqual(ledger, before)
    }
}
