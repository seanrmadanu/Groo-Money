import XCTest
@testable import Tender

/// Exercises in-memory guards without opening a ledger, Keychain, permissions, or browser.
@MainActor
final class ServiceStateTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        guard ProcessInfo.processInfo.arguments.contains("--ui-testing") else {
            throw XCTSkip("Service state tests require isolated test storage.")
        }
        #if !targetEnvironment(simulator)
        throw XCTSkip("Service state tests run only in the simulator.")
        #endif
    }

    func testAccountStoreInitializationDoesNotPretendStorageIsLoaded() {
        let store = LedgerStore(accountKey: "synthetic-service-scope")
        XCTAssertTrue(store.isAccountLedger)
        XCTAssertEqual(store.accountScope, "synthetic-service-scope")
        XCTAssertEqual(store.root.lastPathComponent, "TenderUITestsAuth")
        XCTAssertFalse(store.storageHealthy); XCTAssertFalse(store.hasLoaded); XCTAssertFalse(store.startupReady)
        XCTAssertTrue(store.ledger.accounts.isEmpty)
        XCTAssertFalse(store.canConnectAI)
    }

    func testUnhealthyStoreRejectsMutationWithoutExecutingClosure() {
        let store = LedgerStore(accountKey: "synthetic-service-scope")
        let before = store.ledger
        var changed = false
        XCTAssertFalse(store.update { _ in changed = true })
        XCTAssertFalse(changed); XCTAssertEqual(store.ledger, before)
        XCTAssertEqual(store.error, "Restore a valid backup before editing this ledger.")
    }

    func testWalletBalanceAnimationCannotBeClaimedRepeatedly() {
        let store = LedgerStore(accountKey: "synthetic-service-scope")
        XCTAssertTrue(store.claimWalletBalanceRoll())
        XCTAssertFalse(store.claimWalletBalanceRoll())
        XCTAssertFalse(store.claimWalletBalanceRoll())
    }

    func testRestoreDefersWhileCloudOrProviderOperationIsRunning() {
        let store = LedgerStore(accountKey: "synthetic-service-scope")
        let before = store.ledger
        store.cloudBusy = true
        store.restore(Data())
        XCTAssertEqual(store.error, "Disconnect AI Connections in Settings before restoring a backup, so cloud changes cannot replace the restored ledger.")
        store.cloudBusy = false; store.bankUpdating = true
        store.restore(Data())
        XCTAssertEqual(store.error, "Wait for bank and email updates to finish before restoring.")
        store.bankUpdating = false; store.gmail.busy = true
        store.restore(Data())
        XCTAssertEqual(store.error, "Wait for bank and email updates to finish before restoring.")
        XCTAssertEqual(store.ledger, before)
        XCTAssertFalse(store.storageHealthy)
    }

    func testGmailConnectRejectsUnloadedLedgerWithoutOpeningAuthentication() async {
        let store = LedgerStore(accountKey: "synthetic-service-scope")
        let gmail = store.gmail
        XCTAssertFalse(gmail.busy); XCTAssertNil(gmail.message)
        await gmail.connect(store: store)
        XCTAssertFalse(gmail.busy)
        XCTAssertEqual(gmail.message, "Gmail setup is not configured in this build yet.")
        XCTAssertNil(store.ledger.subscriptionMailboxes)
    }

    func testGmailRefreshIsDisabledBeforeAnyCredentialAccessInTestMode() async {
        let store = LedgerStore(accountKey: "synthetic-service-scope")
        store.gmail.message = "Existing status"
        let before = store.ledger
        await store.gmail.refresh(store: store, force: true)
        XCTAssertEqual(store.gmail.message, "Existing status")
        XCTAssertFalse(store.gmail.busy)
        XCTAssertEqual(store.ledger, before)
    }

    func testSignedOutCloudSyncLeavesLedgerAndSyncStateUnchanged() async {
        let store = LedgerStore(accountKey: "synthetic-service-scope")
        let before = store.ledger
        await store.synchronizeCloud(enabling: true)
        XCTAssertEqual(store.ledger, before)
        XCTAssertFalse(store.cloudBusy); XCTAssertFalse(store.cloudState.enabled)
        XCTAssertEqual(store.cloudState.revision, 0)
        XCTAssertNil(store.cloudMessage); XCTAssertNil(store.cloudConflict)
    }
}
