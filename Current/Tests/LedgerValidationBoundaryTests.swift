import XCTest
@testable import TenderCore

final class LedgerValidationBoundaryTests: XCTestCase {
    private let maximum: Int64 = 99_999_999_999
    private func fixture() -> Ledger {
        var ledger = Ledger.empty()
        ledger.accounts = [Account(name: "Synthetic cash", available: 10_000)]
        ledger.expenses = [Expense(merchant: "Synthetic purchase", amount: 100, categoryID: ledger.categories[0].id, accountID: ledger.accounts[0].id)]
        ledger.recurring = [RecurringBill(name: "Synthetic renewal", amount: 100, categoryID: ledger.categories[0].id, nextDue: Date(timeIntervalSince1970: 1_700_000_000))]
        ledger.groceries = [GroceryItem(name: "Synthetic grocery", observations: [PriceObservation(price: 100, store: "Synthetic store")])]
        return ledger
    }

    func testLargestSupportedAmountsAndNegativeAccountBalanceAreAccepted() throws {
        var ledger = fixture()
        ledger.accounts[0].available = -maximum
        ledger.categories[0].limit = maximum
        ledger.expenses[0].amount = maximum
        ledger.recurring[0].amount = maximum
        ledger.groceries[0].observations[0].price = maximum
        ledger.groceries[0].quantity = 999
        ledger.monthlyAllocation = 9_999_999_999_900
        XCTAssertNoThrow(try ledger.validated())
    }

    func testOutOfRangeAmountsAreRejectedWithoutIntegerOverflow() {
        let cases: [(String, (inout Ledger) -> Void)] = [
            ("minimum signed balance", { $0.accounts[0].available = .min }),
            ("oversized positive balance", { $0.accounts[0].available = 100_000_000_000 }),
            ("negative allocation", { $0.categories[0].limit = -1 }),
            ("oversized allocation", { $0.categories[0].limit = 100_000_000_000 }),
            ("zero expense", { $0.expenses[0].amount = 0 }),
            ("oversized expense", { $0.expenses[0].amount = 100_000_000_000 }),
            ("negative recurring", { $0.recurring[0].amount = -1 }),
            ("zero observed price", { $0.groceries[0].observations[0].price = 0 }),
            ("oversized observed price", { $0.groceries[0].observations[0].price = 100_000_000_000 }),
            ("zero quantity", { $0.groceries[0].quantity = 0 }),
            ("oversized quantity", { $0.groceries[0].quantity = 1000 }),
            ("negative total budget", { $0.monthlyAllocation = -1 }),
            ("oversized total budget", { $0.monthlyAllocation = 9_999_999_999_901 })
        ]
        for (name, mutate) in cases {
            var ledger = fixture(); mutate(&ledger)
            XCTAssertThrowsError(try ledger.validated(), name)
        }
    }

    func testDuplicateStableIdentitiesCannotEnterBackup() {
        let cases: [(String, (inout Ledger) -> Void)] = [
            ("category", { $0.categories.append($0.categories[0]) }),
            ("account", { $0.accounts.append($0.accounts[0]) }),
            ("expense", { $0.expenses.append($0.expenses[0]) }),
            ("recurring", { $0.recurring.append($0.recurring[0]) }),
            ("grocery", { $0.groceries.append($0.groceries[0]) }),
            ("mailbox", { $0.subscriptionMailboxes = [SubscriptionMailbox(id: "synthetic@example.test"), SubscriptionMailbox(id: "synthetic@example.test")] })
        ]
        for (name, mutate) in cases {
            var ledger = fixture(); mutate(&ledger)
            XCTAssertThrowsError(try ledger.validated(), name)
        }
    }

    func testBrokenExpenseAndRecurringReferencesAreRejected() {
        let cases: [(String, (inout Ledger) -> Void)] = [
            ("expense category", { $0.expenses[0].categoryID = UUID() }),
            ("expense account", { $0.expenses[0].accountID = UUID() }),
            ("recurring category", { $0.recurring[0].categoryID = UUID() })
        ]
        for (name, mutate) in cases {
            var ledger = fixture(); mutate(&ledger)
            XCTAssertThrowsError(try ledger.validated(), name)
        }
    }

    func testZeroRenewalAmountRequiresBothUnknownAmountAndTrialEvidence() throws {
        var ledger = fixture(); ledger.recurring[0].amount = 0
        XCTAssertThrowsError(try ledger.validated())
        ledger.recurring[0].renewalAmountUnknown = true
        XCTAssertThrowsError(try ledger.validated())
        ledger.recurring[0].trialEndsAt = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertNoThrow(try ledger.validated())
        ledger.recurring[0].renewalAmountUnknown = false
        XCTAssertThrowsError(try ledger.validated())
    }

    func testReceiptLineBoundariesAreValidatedEvenWhenExpenseTotalIsValid() throws {
        var ledger = fixture()
        ledger.expenses[0].receipt = ReceiptDetails(items: [ReceiptLine(name: "Synthetic item", quantity: 999, total: maximum)])
        XCTAssertNoThrow(try ledger.validated())
        for (quantity, total) in [(0, Int64(100)), (1000, 100), (1, 0), (1, maximum + 1)] {
            ledger.expenses[0].receipt?.items = [ReceiptLine(name: "Synthetic item", quantity: quantity, total: total)]
            XCTAssertThrowsError(try ledger.validated(), "quantity=\(quantity), total=\(total)")
        }
    }

    func testUnsafeAttachmentPathsAreRejectedAcrossActiveAndArchivedRecords() {
        for path in ["", "../receipt.jpg", "/tmp/receipt.jpg", "folder/receipt.jpg", "receipt..jpg"] {
            var ledger = fixture(); ledger.expenses[0].attachment = path
            XCTAssertThrowsError(try ledger.validated(), path)
            ledger = fixture(); ledger.groceries[0].observations[0].photo = path
            XCTAssertThrowsError(try ledger.validated(), path)
            ledger = fixture(); ledger.archiveExpense(ledger.expenses[0].id)
            ledger.archivedItems?.expenses[0].expense.attachment = path
            XCTAssertThrowsError(try ledger.validated(), path)
            ledger = fixture(); ledger.archiveGrocery(ledger.groceries[0].id)
            ledger.archivedItems?.groceries[0].observations[0].photo = path
            XCTAssertThrowsError(try ledger.validated(), path)
        }
    }

    func testProfileFrameRequiresFiniteSupportedSize() throws {
        var ledger = fixture()
        for size in [40.0, 160.0] { ledger.profileFrameSize = size; XCTAssertNoThrow(try ledger.validated()) }
        for size in [39.999, 160.001, .nan, .infinity, -.infinity] {
            ledger.profileFrameSize = size
            XCTAssertThrowsError(try ledger.validated(), String(describing: size))
        }
    }

    func testArchivedCardHistoryMustBelongToAnArchivedAccount() throws {
        var ledger = fixture(); let accountID = ledger.accounts[0].id
        ledger.archiveCardAndHistory(accountID)
        XCTAssertNoThrow(try ledger.validated())
        ledger.accounts[0].isArchived = false
        XCTAssertThrowsError(try ledger.validated())
        ledger.accounts[0].isArchived = true
        ledger.archivedCards?[0].expenses[0].accountID = UUID()
        XCTAssertThrowsError(try ledger.validated())
    }

    func testDuplicateArchivedRecordsCannotBeRestoredTwice() {
        var ledger = fixture()
        ledger.archiveGrocery(ledger.groceries[0].id)
        let duplicate = ledger.archivedItems!.groceries[0]
        ledger.archivedItems?.groceries.append(duplicate)
        XCTAssertThrowsError(try ledger.validated())
    }

    func testUnknownSchemaAndExcessMailboxCountAreRejected() {
        var ledger = fixture(); ledger.schemaVersion = 2
        XCTAssertThrowsError(try ledger.validated())
        ledger = fixture()
        ledger.subscriptionMailboxes = (0..<21).map { SubscriptionMailbox(id: "synthetic\($0)@example.test") }
        XCTAssertThrowsError(try ledger.validated())
    }
}

final class CoreMetadataBoundaryTests: XCTestCase {
    func testFirebaseMembershipTimestampAllowsOnlyFiveMinutesOfClockSkew() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let accepted = AccountProfileMetadata(firebaseUser: ["createdAt": "1700000300000"], now: now)
        XCTAssertEqual(accepted.memberSince, Date(timeIntervalSince1970: 1_700_000_300))
        for raw in ["1700000300001", "0", "-1000", "nan", "inf"] {
            XCTAssertNil(AccountProfileMetadata(firebaseUser: ["createdAt": raw], now: now).memberSince, raw)
        }
        XCTAssertNil(AccountProfileMetadata(firebaseUser: ["createdAt": 1_700_000_000_000], now: now).memberSince)
    }

    func testFirebaseDisplayNameHasUnicodeAwareLengthAndControlBoundaries() {
        let valid = String(repeating: "é", count: 80)
        XCTAssertEqual(AccountProfileMetadata(firebaseUser: ["displayName": "  " + valid + "  "]).displayName, valid)
        for name in [String(repeating: "é", count: 81), "Member\u{0000}Name", "Member\tName"] {
            XCTAssertNil(AccountProfileMetadata(firebaseUser: ["displayName": name]).displayName, name)
        }
        XCTAssertNil(AccountProfileMetadata(firebaseUser: ["displayName": 123]).displayName)
    }

    func testAssistantOriginAndCloudEventsKeepIdentityAcrossPortableEncoding() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let origin = AssistantOrigin(provider: .assistant, actionID: "synthetic-action", createdAt: date)
        var preferences = AppPreferences(remindersEnabled: false); preferences.assistantLastEdit = origin
        let event = CloudChangeEvent(id: "synthetic-event", provider: .claude, createdAt: date, kind: "grocery.updated", title: "Updated synthetic grocery", entityID: "synthetic-grocery")
        let snapshot = CloudLedgerSnapshot(revision: 7, epoch: 2, connected: true, events: [event])
        let decoded = try JSONDecoder.tender.decode(CloudLedgerSnapshot.self, from: JSONEncoder.tender.encode(snapshot))
        XCTAssertEqual(decoded.events, [event])
        XCTAssertEqual(decoded.revision, 7)
        XCTAssertEqual(decoded.epoch, 2)
        let restored = try JSONDecoder.tender.decode(AppPreferences.self, from: JSONEncoder.tender.encode(preferences))
        XCTAssertFalse(restored.remindersEnabled)
        XCTAssertEqual(restored.assistantLastEdit, origin)
    }
}
