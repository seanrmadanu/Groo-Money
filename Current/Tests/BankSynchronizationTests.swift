import XCTest
@testable import TenderCore

final class BankSynchronizationTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_790_000_000)
    private func snapshot(_ amount: Int64? = 10_000) -> BankSnapshot {
        BankSnapshot(id: "checking", name: "Checking", institutionName: "Example Bank", mask: "1234", currency: "USD", availableCents: amount, currentCents: 12_000, retrievedAt: date, itemID: "item")
    }
    func testAutomaticUpdatesPersistAndNeverDuplicateOrTouchManualCash() throws {
        var ledger = Ledger.empty()
        let manual = Account(name: "Checking", available: 900, updated: date), cash = Account(name: "Cash", available: 500, updated: date, isCash: true)
        ledger.accounts = [manual, cash]
        XCTAssertEqual(try ledger.synchronizeBankAccounts([snapshot()], environment: "production", now: date).added, 1)
        let id = ledger.accounts[2].id
        var newer = snapshot(7_500); newer.retrievedAt = date.addingTimeInterval(60); newer.name = "New bank name"
        _ = try ledger.synchronizeBankAccounts([newer], environment: "production", now: newer.retrievedAt)
        XCTAssertEqual(ledger.accounts.count, 3); XCTAssertEqual(ledger.accounts[2].id, id)
        XCTAssertEqual(ledger.accounts[2].available, 7_500)
        XCTAssertEqual(ledger.accounts[2].bankDetails?.bankName, "New bank name")
        XCTAssertEqual(ledger.accounts[0], manual); XCTAssertEqual(ledger.accounts[1], cash)
        ledger.bankSync = BankSyncRecord(balancesCheckedAt: newer.retrievedAt, activityCheckedAt: date)
        let restored = try JSONDecoder.tender.decode(Ledger.self, from: JSONEncoder.tender.encode(ledger))
        XCTAssertEqual(restored, ledger); XCTAssertEqual(restored.accounts[2].bankDetails?.itemID, "item")
    }
    func testMissingUnsupportedAndOlderBalancesKeepLastSavedValueAndDate() throws {
        var ledger = Ledger.empty()
        _ = try ledger.synchronizeBankAccounts([snapshot()], environment: "production", now: date)
        let saved = ledger.accounts[0]
        for value in [snapshot(nil), { var s = snapshot(20_000); s.currency = "EUR"; return s }(), { var s = snapshot(30_000); s.retrievedAt = date.addingTimeInterval(-60); return s }()] {
            XCTAssertEqual(try ledger.synchronizeBankAccounts([value], environment: "production", now: date).unavailable, 1)
            XCTAssertEqual(ledger.accounts[0], saved)
        }
    }
    func testBankColorBackfillsExistingLinksAndSurvivesUnavailableBranding() throws {
        var ledger = Ledger.empty()
        _ = try ledger.synchronizeBankAccounts([snapshot()], environment: "production", now: date)
        let linkedAccountID = ledger.accounts[0].id
        func colorSnapshot(_ color: String) throws -> BankSnapshot {
            let json = """
            {"id":"checking","name":"Checking","institutionName":"Example Bank","currency":"USD", "availableCents":12000,"retrievedAt":"2026-01-01T00:00:00Z","institutionPrimaryColor":"\(color)"}
            """
            var snapshot = try JSONDecoder.tender.decode(BankSnapshot.self, from: Data(json.utf8))
            snapshot.retrievedAt = date.addingTimeInterval(60)
            return snapshot
        }
        func savedColor() throws -> String? {
            let data = try JSONEncoder.tender.encode(ledger.accounts[0].bankDetails)
            let details = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            return details["institutionPrimaryColor"] as? String
        }
        let invalid = try colorSnapshot("#1ABCFE00")
        _ = try ledger.synchronizeBankAccounts([invalid], environment: "production", now: invalid.retrievedAt)
        XCTAssertNil(try savedColor())
        let branded = try colorSnapshot("#1abCfe")
        _ = try ledger.synchronizeBankAccounts([branded], environment: "production", now: branded.retrievedAt)
        XCTAssertEqual(ledger.accounts[0].id, linkedAccountID)
        XCTAssertEqual(try savedColor(), "#1ABCFE")
        let roundTrip = try JSONDecoder.tender.decode(Ledger.self, from: JSONEncoder.tender.encode(ledger))
        XCTAssertEqual(roundTrip, ledger)
        _ = try ledger.synchronizeBankAccounts([invalid], environment: "production", now: invalid.retrievedAt)
        XCTAssertEqual(try savedColor(), "#1ABCFE")
        XCTAssertEqual(ledger.accounts[0].available, 12000)
        var omitted = branded
        omitted.institutionPrimaryColor = nil
        omitted.retrievedAt = branded.retrievedAt.addingTimeInterval(60)
        _ = try ledger.synchronizeBankAccounts([omitted], environment: "production", now: omitted.retrievedAt)
        XCTAssertEqual(try savedColor(), "#1ABCFE")
        omitted.institutionPrimaryColor = "#123456"
        _ = try ledger.synchronizeBankAccounts([omitted], environment: "production", now: omitted.retrievedAt)
        XCTAssertEqual(try savedColor(), "#123456")
    }
    func testAppliedSnapshotKeepsSavedColorOnlyForTheSameLink() throws {
        var ledger = Ledger.empty()
        var branded = snapshot()
        branded.institutionPrimaryColor = "#123456"
        try ledger.applyBankSnapshot(branded, environment: "production")
        let id = ledger.accounts[0].id
        try ledger.applyBankSnapshot(snapshot(8_000), environment: "production")
        XCTAssertEqual(ledger.accounts[0].bankDetails?.institutionPrimaryColor, "#123456")

        var replacement = snapshot(9_000)
        replacement.id = "replacement"
        replacement.itemID = "new-item"
        ledger.accounts[0].needsReconnection = true
        try ledger.applyBankSnapshot(replacement, environment: "production", matching: id)
        XCTAssertEqual(ledger.accounts[0].id, id)
        XCTAssertNil(ledger.accounts[0].bankDetails?.institutionPrimaryColor)
    }
    func testAutomaticRefreshPreservesRemovedCardsAndRequiresReauthorizationAfterRestore() throws {
        var ledger = Ledger.empty()
        _ = try ledger.synchronizeBankAccounts([snapshot()], environment: "production", now: date)
        ledger.accounts[0].isArchived = true; ledger.accounts[0].needsReconnection = true
        XCTAssertEqual(try ledger.synchronizeBankAccounts([snapshot(8_000)], environment: "production", now: date).unavailable, 1)
        XCTAssertEqual(ledger.accounts[0].available, 10_000)
        _ = try ledger.synchronizeBankAccounts([snapshot(8_000)], environment: "production", reauthorized: true, now: date)
        XCTAssertEqual(ledger.accounts[0].available, 8_000); XCTAssertEqual(ledger.accounts[0].isArchived, true)
        XCTAssertEqual(ledger.accounts[0].needsReconnection, false); XCTAssertEqual(ledger.available, 0)
    }
    func testRefreshedBalanceIsNotRefundedWhenDeletingAnOldExpense() throws {
        var ledger = Ledger.empty()
        _ = try ledger.synchronizeBankAccounts([snapshot()], environment: "production", now: date)
        let expense = Expense(merchant: "Store", amount: 1_000, categoryID: ledger.categories[0].id, accountID: ledger.accounts[0].id)
        try ledger.record(expense, deductFromBalance: true)
        _ = try ledger.synchronizeBankAccounts([snapshot(8_000)], environment: "production", now: date)
        ledger.removeExpense(id: expense.id)
        XCTAssertEqual(ledger.accounts[0].available, 8_000)
    }
    func testTestLoginsAcceptOnlyTheTestBank() throws {
        var ledger = Ledger.empty()
        XCTAssertThrowsError(try ledger.synchronizeBankAccounts([snapshot()], environment: "production", allowingTestBank: true, now: date))
        XCTAssertTrue(ledger.accounts.isEmpty)
        let result = try ledger.synchronizeBankAccounts([snapshot()], environment: "sandbox", allowingTestBank: true, now: date)
        XCTAssertEqual(result.added, 1)
        XCTAssertEqual(ledger.accounts[0].bankAccountKey?.hasPrefix("sandbox:"), true)
    }
    func testOnlyTheReservedTestDomainIsATestLogin() {
        XCTAssertTrue(TestLogin.matches("friend1@friends.groomoney.example"))
        XCTAssertTrue(TestLogin.matches("Friend1@Friends.GrooMoney.Example"))
        for email in ["", "friend1@gmail.com", "friends.groomoney.example", "a@friends.groomoney.example.com", "a@notfriends.groomoney.example"] {
            XCTAssertFalse(TestLogin.matches(email), email)
        }
    }
    func testInvalidProviderDataIsRejectedBeforeAnyMutation() throws {
        var ledger = Ledger.empty()
        XCTAssertThrowsError(try ledger.synchronizeBankAccounts([snapshot(), snapshot()], environment: "production", now: date))
        XCTAssertThrowsError(try ledger.synchronizeBankAccounts([snapshot()], environment: "sandbox", now: date))
        var invalid = snapshot(); invalid.retrievedAt = date.addingTimeInterval(600)
        XCTAssertThrowsError(try ledger.synchronizeBankAccounts([invalid], environment: "production", now: date))
        XCTAssertTrue(ledger.accounts.isEmpty)
    }
}
