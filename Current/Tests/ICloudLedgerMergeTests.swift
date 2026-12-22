import XCTest
@testable import TenderCore

final class ICloudLedgerMergeTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_790_000_000)
    private func shared() -> Ledger {
        var ledger = Ledger.empty()
        ledger.accounts = [Account(name: "Cash", available: 50_000, updated: start, isCash: true)]
        return ledger
    }
    private func buy(_ ledger: inout Ledger, _ merchant: String, _ amount: Int64, category: Int = 0) throws {
        try ledger.record(Expense(merchant: merchant, amount: amount, categoryID: ledger.categories[category].id, accountID: ledger.accounts[0].id, date: start))
    }
    private func bankLedger(accountID: UUID = UUID(), checked: TimeInterval, amount: Int64, transactions: [String]) -> Ledger {
        var ledger = Ledger.empty()
        ledger.accounts = [Account(id: accountID, name: "Checking", available: 0, updated: start, bankAccountKey: "production:checking")]
        ledger.bankRefresh(at: start.addingTimeInterval(checked), amount: amount, transactions: transactions)
        return ledger
    }

    func testPurchasesOnTwoPhonesBothCountAgainstTheSameCash() throws {
        let base = shared(); var phone = base, cloud = base
        try buy(&phone, "Bakery", 1_000); try buy(&cloud, "Books", 1_000)
        let merged = try ICloudLedger.merge(base: base, phone: phone, cloud: cloud)
        XCTAssertEqual(Set(merged.expenses.map(\.merchant)), ["Bakery", "Books"])
        XCTAssertEqual(merged.accounts[0].available, 48_000)
    }
    func testAPurchaseThatAlreadyReachedBothCopiesIsDeductedOnce() throws {
        let base = shared(); var phone = base
        try buy(&phone, "Bakery", 1_000)
        var cloud = phone
        try buy(&phone, "Books", 200); try buy(&cloud, "Bus", 300)
        let merged = try ICloudLedger.merge(base: base, phone: phone, cloud: cloud)
        XCTAssertEqual(merged.expenses.count, 3); XCTAssertEqual(merged.accounts[0].available, 48_500)
    }
    func testRemovingTheSamePurchaseOnBothPhonesRefundsItOnce() throws {
        var base = shared(); try buy(&base, "Bakery", 1_000)
        var phone = base, cloud = base
        phone.archiveExpense(base.expenses[0].id); cloud.archiveExpense(base.expenses[0].id)
        try buy(&cloud, "Bus", 300)
        XCTAssertEqual(try ICloudLedger.merge(base: base, phone: phone, cloud: cloud).accounts[0].available, 49_700)
    }
    func testEditedAndRemovedPurchaseAsksThenKeepsTheBalanceRightEitherWay() throws {
        var base = shared(); try buy(&base, "Bakery", 1_000)
        var phone = base, cloud = base
        phone.removeExpense(id: base.expenses[0].id)
        cloud.expenses[0].amount = 1_500; cloud.accounts[0].available -= 500
        try buy(&phone, "Bus", 300)
        XCTAssertThrowsError(try ICloudLedger.merge(base: base, phone: phone, cloud: cloud))
        let mine = try ICloudLedger.merge(base: base, phone: phone, cloud: cloud, preference: .phone)
        XCTAssertEqual(mine.expenses.map(\.merchant), ["Bus"]); XCTAssertEqual(mine.accounts[0].available, 49_700)
        let theirs = try ICloudLedger.merge(base: base, phone: phone, cloud: cloud, preference: .cloud)
        XCTAssertEqual(Set(theirs.expenses.map(\.amount)), [1_500, 300]); XCTAssertEqual(theirs.accounts[0].available, 48_200)
    }
    func testChoosingASideKeepsEveryEditThatDidNotConflict() throws {
        var base = shared(); try buy(&base, "Bakery", 1_000)
        var phone = base, cloud = base
        phone.expenses[0].note = "Phone note"; cloud.expenses[0].note = "Cloud note"
        phone.groceries = [GroceryItem(name: "Apples")]; cloud.groceries = [GroceryItem(name: "Juice")]
        XCTAssertThrowsError(try ICloudLedger.merge(base: base, phone: phone, cloud: cloud))
        let merged = try ICloudLedger.merge(base: base, phone: phone, cloud: cloud, preference: .cloud)
        XCTAssertEqual(merged.expenses[0].note, "Cloud note"); XCTAssertEqual(Set(merged.groceries.map(\.name)), ["Apples", "Juice"])
    }
    func testCorrectedBalanceAndAPurchaseElsewhereAskInsteadOfGuessing() throws {
        let base = shared(); var phone = base, cloud = base
        phone.setBalance(accountID: base.accounts[0].id, available: 20_000); try buy(&cloud, "Bus", 300)
        XCTAssertThrowsError(try ICloudLedger.merge(base: base, phone: phone, cloud: cloud))
        let merged = try ICloudLedger.merge(base: base, phone: phone, cloud: cloud, preference: .cloud)
        XCTAssertEqual(merged.accounts[0].available, 49_700); XCTAssertEqual(merged.accounts[0].balanceRevision, base.accounts[0].balanceRevision)
    }
    func testNewestBankCheckWinsWithoutAsking() throws {
        let base = bankLedger(checked: 0, amount: 100, transactions: ["a"])
        var phone = base, cloud = base
        phone.bankRefresh(at: start.addingTimeInterval(60), amount: 90, transactions: ["a", "b"])
        cloud.bankRefresh(at: start.addingTimeInterval(120), amount: 80, transactions: ["a", "b", "c"])
        for (one, two) in [(phone, cloud), (cloud, phone)] {
            let merged = try ICloudLedger.merge(base: base, phone: one, cloud: two)
            XCTAssertEqual(merged.accounts.map(\.available), [80]); XCTAssertEqual(merged.bankActivity?[0].transactions.count, 3)
            XCTAssertEqual(merged.bankSync?.balancesCheckedAt, start.addingTimeInterval(120))
        }
    }
    func testSameNewBankAndPurchaseFromTwoPhonesAreNotCountedTwice() throws {
        let base = Ledger.empty()
        func imported(_ amount: Int64, _ checked: TimeInterval) throws -> Ledger {
            var ledger = base
            ledger.accounts = [Account(name: "Checking", available: 0, updated: start, bankAccountKey: "production:checking")]
            ledger.bankRefresh(at: start.addingTimeInterval(checked), amount: amount, transactions: ["a"])
            try ledger.recordBankPurchase(ledger.bankActivity![0].transactions[0], categoryID: base.categories[0].id)
            return ledger
        }
        let merged = try ICloudLedger.merge(base: base, phone: imported(100, 0), cloud: imported(90, 60))
        XCTAssertEqual(merged.accounts.count, 1); XCTAssertEqual(merged.available, 90); XCTAssertEqual(merged.expenses.count, 1)
    }
    func testPurchaseInAnEnvelopeRemovedElsewhereMovesToUncategorized() throws {
        let base = shared(); var phone = base, cloud = base
        phone.archiveCategories([base.categories[2].id]); try buy(&cloud, "Books", 1_000, category: 2)
        let merged = try ICloudLedger.merge(base: base, phone: phone, cloud: cloud)
        XCTAssertEqual(merged.expenses.count, 1)
        XCTAssertEqual(merged.categories.first { $0.id == merged.expenses[0].categoryID }?.name, "Uncategorized")
    }
    func testCardPutAwayStaysAwayAfterARefreshElsewhere() throws {
        let base = bankLedger(checked: 0, amount: 100, transactions: ["a"])
        var phone = base, cloud = base
        phone.archiveCardAndHistory(base.accounts[0].id)
        cloud.bankRefresh(at: start.addingTimeInterval(60), amount: 90, transactions: ["a", "b"])
        let merged = try ICloudLedger.merge(base: base, phone: phone, cloud: cloud)
        XCTAssertTrue(merged.activeAccounts.isEmpty); XCTAssertEqual(merged.bankActivity?[0].transactions, [])
    }
    func testWipedBankIsNotBroughtBackSilently() throws {
        let base = bankLedger(checked: 0, amount: 100, transactions: ["a"]); var wiped = base
        wiped.accounts = []; wiped.bankActivity = nil; wiped.bankSync = nil
        XCTAssertTrue(try ICloudLedger.merge(base: base, phone: base, cloud: wiped).accounts.isEmpty)
    }
    func testOnePhoneSettingsStayOnThatPhone() {
        var ledger = shared()
        ledger.subscriptionMailboxes = [SubscriptionMailbox(id: "someone@example.invalid")]
        ledger.bankSync = BankSyncRecord(pendingImport: true)
        let copy = ICloudLedger.shared(ledger)
        XCTAssertNil(copy.subscriptionMailboxes); XCTAssertEqual(copy.bankSync?.pendingImport, false)
        XCTAssertEqual(ICloudLedger.personalize(copy, from: ledger), ledger)
    }
    func testOnlyThingsAPersonEnteredCountAsTheirOwn() {
        XCTAssertFalse(ICloudLedger.hasOwnRecords(.empty()))
        XCTAssertFalse(ICloudLedger.hasOwnRecords(bankLedger(checked: 0, amount: 100, transactions: ["a"])))
        XCTAssertTrue(ICloudLedger.hasOwnRecords(shared()))
        var groceries = Ledger.empty(); groceries.groceries = [GroceryItem(name: "Apples")]
        XCTAssertTrue(ICloudLedger.hasOwnRecords(groceries))
    }
    func testProfilePhotoTravelsAndChangingItTwiceNeverStopsSaving() throws {
        let base = shared(); var phone = base, cloud = base
        cloud.profilePhoto = ProfilePhoto(originalImage: "a.jpg", croppedImage: "b.jpg", crop: ProfilePhotoCrop())
        phone.groceries = [GroceryItem(name: "Apples")]
        XCTAssertEqual(try ICloudLedger.merge(base: base, phone: phone, cloud: cloud).profilePhoto, cloud.profilePhoto)
        phone.profilePhoto = ProfilePhoto(originalImage: "c.jpg", croppedImage: "d.jpg", crop: ProfilePhotoCrop())
        XCTAssertEqual(try ICloudLedger.merge(base: base, phone: phone, cloud: cloud).profilePhoto, phone.profilePhoto)
    }
}
private extension Ledger {
    mutating func bankRefresh(at date: Date, amount: Int64, transactions: [String]) {
        accounts[0].available = amount; accounts[0].updated = date; accounts[0].snapshotAt = date; accounts[0].balanceRevision = UUID()
        bankActivity = [BankActivityItem(id: "item", checkedAt: date, transactions: transactions.map {
            BankTransaction(id: "production:item:" + $0, accountKey: "production:checking", merchant: "Shop " + $0, amountCents: 500, currency: "USD", date: "2026-09-01", pending: false, category: "", isTransfer: false)
        })]
        bankSync = BankSyncRecord(balancesCheckedAt: date, activityCheckedAt: date)
    }
}
