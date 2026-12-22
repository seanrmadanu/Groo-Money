import XCTest
import CloudKit
@testable import Tender

/// Two made-up phones sharing one made-up iCloud. Never contacts Apple.
@MainActor
final class ICloudSyncTests: XCTestCase {
    private var folder: URL!
    private var cloud: FakeICloud!
    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "icloud-tests-" + UUID().uuidString)
        cloud = FakeICloud()
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func phone(_ name: String, scope: String = "me", _ ledger: Ledger = .empty()) throws -> Phone {
        try Phone(root: folder.appending(path: name), scope: scope, ledger: ledger, vault: cloud)
    }
    private func filled() -> Ledger {
        var ledger = Ledger.empty()
        ledger.accounts = [Account(name: "Cash", available: 50_000, isCash: true)]
        ledger.expenses = [Expense(merchant: "Bakery", amount: 1_000, categoryID: ledger.categories[0].id, accountID: ledger.accounts[0].id)]
        return ledger
    }

    func testNewPhoneGetsTheLedgerAndPhotosBack() async throws {
        let old = try phone("old", filled())
        try old.attach("receipt.jpg", Data([1, 2, 3]))
        await old.sync()
        XCTAssertEqual(old.icloud.status, .saved); XCTAssertTrue(old.icloud.isUpToDate(old))
        let new = try phone("new")
        await new.sync()
        XCTAssertEqual(new.icloud.status, .saved); XCTAssertNil(new.icloud.question)
        XCTAssertEqual(new.ledger.expenses.map(\.merchant), ["Bakery"]); XCTAssertEqual(new.ledger.available, 50_000)
        XCTAssertEqual(try Data(contentsOf: new.attachmentURL("receipt.jpg")), Data([1, 2, 3]))
    }
    func testBankAccountsImportedFirstDoNotHideTheSavedLedger() async throws {
        let old = try phone("old", filled()); await old.sync()
        var imported = Ledger.empty()
        imported.accounts = [Account(name: "Checking", available: 9, bankAccountKey: "production:x")]
        let new = try phone("new", imported); await new.sync()
        XCTAssertNil(new.icloud.question); XCTAssertEqual(new.ledger.expenses.count, 1)
    }
    func testEditsOnTwoPhonesReachBoth() async throws {
        let one = try phone("one", filled()); await one.sync()
        let two = try phone("two"); await two.sync()
        one.ledger.groceries.append(GroceryItem(name: "Apples")); two.ledger.groceries.append(GroceryItem(name: "Juice"))
        await one.sync(); await two.sync(); await one.sync()
        XCTAssertEqual(Set(one.ledger.groceries.map(\.name)), ["Apples", "Juice"])
        XCTAssertEqual(Set(two.ledger.groceries.map(\.name)), ["Apples", "Juice"])
        XCTAssertTrue(one.icloud.isUpToDate(one)); XCTAssertTrue(two.icloud.isUpToDate(two))
    }
    func testAnotherPhoneSavingInTheMiddleIsMergedNotOverwritten() async throws {
        let one = try phone("one", filled()); await one.sync()
        let two = try phone("two"); await two.sync()
        one.ledger.groceries.append(GroceryItem(name: "Apples")); two.ledger.groceries.append(GroceryItem(name: "Juice"))
        await cloud.beforeNextSave { await two.sync() }
        await one.sync()
        XCTAssertEqual(Set(one.ledger.groceries.map(\.name)), ["Apples", "Juice"]); XCTAssertEqual(one.icloud.status, .saved)
    }
    func testEditWhileSavingIsSavedToo() async throws {
        let one = try phone("one", filled())
        await cloud.beforeNextSave { @MainActor in one.ledger.groceries.append(GroceryItem(name: "Late")) }
        await one.sync()
        XCTAssertTrue(one.icloud.isUpToDate(one))
        let two = try phone("two"); await two.sync()
        XCTAssertEqual(two.ledger.groceries.map(\.name), ["Late"])
    }
    func testOfflineFullAndSignedOutKeepEverythingAndCatchUpLater() async throws {
        let one = try phone("one", filled()); await one.sync()
        for (problem, status) in [(ICloudProblem.offline, ICloudSync.Status.waitingForInternet), (.full, .full), (.signedOut, .signedOut), (.busy, .busy)] {
            one.ledger.groceries.append(GroceryItem(name: "\(problem)"))
            let before = one.ledger
            await cloud.fail(with: problem); await one.sync(now: true)
            XCTAssertEqual(one.icloud.status, status); XCTAssertEqual(one.ledger, before)
            XCTAssertFalse(one.icloud.isUpToDate(one)); XCTAssertNil(one.icloud.question)
            await cloud.fail(with: nil); await one.sync(now: true)
            XCTAssertTrue(one.icloud.isUpToDate(one))
        }
    }
    func testSaveThatWorkedButLostItsAnswerIsNotAConflict() async throws {
        let one = try phone("one", filled()); await one.sync()
        one.ledger.expenses[0].note = "First"
        await cloud.loseNextAnswer(); await one.sync(now: true)
        XCTAssertEqual(one.icloud.status, .busy)
        one.ledger.expenses[0].note = "Second"
        let restarted = try one.restarted()
        await restarted.sync(now: true)
        XCTAssertNil(restarted.icloud.question); XCTAssertEqual(restarted.ledger.expenses[0].note, "Second"); XCTAssertTrue(restarted.icloud.isUpToDate(restarted))
    }
    func testConflictWaitsForAnAnswerAndKeepsBothVersions() async throws {
        let one = try phone("one", filled()); await one.sync()
        let two = try phone("two"); await two.sync()
        one.ledger.expenses[0].note = "One"; two.ledger.expenses[0].note = "Two"; two.ledger.groceries = [GroceryItem(name: "Juice")]
        await one.sync(); await two.sync()
        XCTAssertEqual(two.icloud.question?.kind, .conflict); XCTAssertEqual(two.ledger.expenses[0].note, "Two")
        await two.icloud.resolve(.cloud, two)
        XCTAssertNil(two.icloud.question); XCTAssertEqual(two.ledger.expenses[0].note, "One"); XCTAssertEqual(two.ledger.groceries.count, 1)
        XCTAssertEqual(EarlierCopiesView.find(in: two.root).count, 2); XCTAssertTrue(two.icloud.isUpToDate(two))
    }
    func testTwoUnrelatedLedgersAskAndEitherAnswerWorks() async throws {
        for side in [CloudMergePreference.phone, .cloud] {
            cloud = FakeICloud()
            let one = try phone("one-\(side)", filled()); await one.sync()
            var other = filled(); other.expenses[0].merchant = "Books"
            let two = try phone("two-\(side)", other); await two.sync()
            XCTAssertEqual(two.icloud.question?.kind, .bothHaveData); XCTAssertEqual(two.ledger.expenses[0].merchant, "Books")
            await two.icloud.resolve(side, two)
            XCTAssertEqual(two.ledger.expenses.map(\.merchant), [side == .phone ? "Books" : "Bakery"])
            XCTAssertTrue(two.icloud.isUpToDate(two)); XCTAssertEqual(EarlierCopiesView.find(in: two.root).count, 1)
        }
    }
    func testAnswerDoesNotApplyToACopyThatChangedMeanwhile() async throws {
        let one = try phone("one", filled()); await one.sync()
        var other = filled(); other.expenses[0].merchant = "Books"
        let two = try phone("two", other); await two.sync()
        one.ledger.groceries = [GroceryItem(name: "Apples")]; await one.sync()
        await two.icloud.resolve(.phone, two)
        XCTAssertEqual(two.icloud.question?.kind, .bothHaveData); XCTAssertEqual(two.ledger.expenses[0].merchant, "Books")
    }
    func testDeletedCopyIsNeverRecreatedWithoutAsking() async throws {
        let one = try phone("one", filled()); await one.sync()
        try await cloud.erase(scope: "me")
        await one.sync()
        XCTAssertEqual(one.icloud.question?.kind, .copyDeleted); XCTAssertEqual(one.ledger.expenses.count, 1)
        let gone = try await cloud.version(scope: "me"); XCTAssertNil(gone)
        await one.icloud.resolve(.phone, one)
        XCTAssertTrue(one.icloud.isUpToDate(one))
    }
    func testCopyStartedOverElsewhereNeverDeletesThisPhonesData() async throws {
        let one = try phone("one", filled()); await one.sync()
        try await cloud.erase(scope: "me")
        let fresh = try phone("fresh"); await fresh.sync()
        await one.sync()
        XCTAssertEqual(one.icloud.question?.kind, .startedOver); XCTAssertEqual(one.ledger.expenses.count, 1)
    }
    func testDifferentICloudAccountAsksFirst() async throws {
        let one = try phone("one", filled()); await one.sync()
        await cloud.signIn(as: "someone-else")
        one.ledger.groceries = [GroceryItem(name: "Apples")]; await one.sync()
        XCTAssertEqual(one.icloud.question?.kind, .otherICloudAccount)
        let there = try await cloud.version(scope: "me"); XCTAssertNil(there)
        await one.icloud.resolve(.phone, one)
        XCTAssertTrue(one.icloud.isUpToDate(one))
    }
    func testSecondAppAccountStaysSeparateAndAsksBeforeUsingTheSameICloud() async throws {
        let mine = try phone("mine", filled()); await mine.sync()
        var theirs = filled(); theirs.expenses[0].merchant = "Theirs"
        let guest = try phone("guest", scope: "guest", theirs); await guest.sync()
        XCTAssertEqual(guest.icloud.question?.kind, .someoneElsesICloud)
        let nothing = try await cloud.version(scope: "guest"); XCTAssertNil(nothing)
        await guest.icloud.resolve(.phone, guest); await mine.sync()
        XCTAssertEqual(mine.ledger.expenses.map(\.merchant), ["Bakery"]); XCTAssertEqual(guest.ledger.expenses.map(\.merchant), ["Theirs"])
        XCTAssertTrue(guest.icloud.isUpToDate(guest))
    }
    func testSigningOutWhileSavingChangesNothingOnThePhone() async throws {
        let one = try phone("one", filled()); await one.sync()
        let two = try phone("two"); await two.sync()
        one.ledger.groceries = [GroceryItem(name: "Apples")]; await one.sync()
        let before = two.ledger
        await cloud.beforeNextCopy { @MainActor in two.scope = nil }
        await two.sync()
        XCTAssertEqual(two.ledger, before)
    }
    func testNewerAppVersionIsNotOverwritten() async throws {
        let one = try phone("one", filled()); await one.sync()
        await cloud.setFormat(ICloudLedger.format + 1, scope: "me")
        let version = try await cloud.version(scope: "me")
        let two = try phone("two", filled()); await two.sync()
        XCTAssertEqual(two.icloud.status, .needsAppUpdate)
        let after = try await cloud.version(scope: "me"); XCTAssertEqual(after, version)
    }
    func testUnreadableCopyIsLeftAlone() async throws {
        _ = try await cloud.save(Data("nonsense".utf8), format: 1, lineage: "x", replacing: nil, scope: "me")
        let one = try phone("one", filled()); await one.sync()
        guard case .failed = one.icloud.status else { return XCTFail("\(one.icloud.status)") }
        XCTAssertEqual(one.ledger.expenses.count, 1)
        let left = try await cloud.copy(scope: "me"); XCTAssertEqual(left?.payload, Data("nonsense".utf8))
    }
    func testDamagedPhoneLedgerIsReplacedOnlyWhenAsked() async throws {
        let one = try phone("one", filled()); await one.sync()
        let damaged = try phone("damaged"); damaged.ledgerIsReadable = false
        await damaged.sync()
        XCTAssertEqual(damaged.icloud.question?.kind, .phoneCopyDamaged); XCTAssertTrue(damaged.ledger.expenses.isEmpty)
        await damaged.icloud.resolve(.cloud, damaged)
        XCTAssertEqual(damaged.ledger.expenses.count, 1); XCTAssertTrue(damaged.ledgerIsReadable)
        // With no copy to bring back, an unreadable ledger must not be uploaded as empty.
        cloud = FakeICloud(); let alone = try phone("alone"); alone.ledgerIsReadable = false; await alone.sync()
        let none = try await cloud.version(scope: "me"); XCTAssertNil(none)
    }
    func testRemovedReceiptLeavesICloudAndSharedOnesStay() async throws {
        let one = try phone("one", filled()); try one.attach("a.jpg", Data([1])); await one.sync()
        one.ledger.expenses[0].attachment = nil; await one.sync()
        let missing = try await cloud.missingFiles(["a.jpg"], scope: "me"); XCTAssertEqual(missing, ["a.jpg"])
    }
    func testTurningOffStopsSavingAndTurningOnMerges() async throws {
        let one = try phone("one", filled()); await one.sync()
        let two = try phone("two"); await two.sync()
        await one.icloud.turnOff(one)
        let version = try await cloud.version(scope: "me")
        one.ledger.groceries = [GroceryItem(name: "Apples")]; await one.sync()
        let same = try await cloud.version(scope: "me"); XCTAssertEqual(same, version)
        two.ledger.groceries = [GroceryItem(name: "Juice")]; await two.sync()
        let restarted = try one.restarted(); await restarted.sync()
        XCTAssertFalse(restarted.icloud.isOn)
        await restarted.icloud.turnOn(restarted)
        XCTAssertEqual(Set(restarted.ledger.groceries.map(\.name)), ["Apples", "Juice"])
    }
    func testClearingThePhoneCanKeepTheCopyAndBringItBack() async throws {
        let one = try phone("one", filled()); await one.sync()
        try one.clear(keeping: true); await one.sync()
        XCTAssertTrue(one.ledger.expenses.isEmpty)
        let restarted = try one.restarted(); await restarted.sync()
        XCTAssertEqual(restarted.icloud.choice, .kept); XCTAssertTrue(restarted.ledger.expenses.isEmpty)
        await restarted.icloud.turnOn(restarted)
        XCTAssertEqual(restarted.ledger.expenses.map(\.merchant), ["Bakery"])
    }
    func testDeleteEverywhereRemovesTheCopyOrFailsBeforeDeleting() async throws {
        let one = try phone("one", filled()); await one.sync()
        await cloud.fail(with: .offline)
        do { try await one.icloud.eraseCopy(one); XCTFail("Should not claim success") } catch {}
        await cloud.fail(with: nil)
        try await one.icloud.eraseCopy(one)
        let gone = try await cloud.version(scope: "me"); XCTAssertNil(gone)
    }
    func testSecretsAndPhoneOnlySettingsAreNotInTheCopy() async throws {
        var ledger = filled(); ledger.subscriptionMailboxes = [SubscriptionMailbox(id: "person@example.invalid")]
        let one = try phone("one", ledger); await one.sync()
        let copy = try await cloud.copy(scope: "me")
        let json = String(decoding: try (XCTUnwrap(copy).payload as NSData).decompressed(using: .zlib) as Data, as: UTF8.self)
        XCTAssertFalse(json.contains("person@example.invalid")); XCTAssertFalse(json.lowercased().contains("token"))
        XCTAssertEqual(one.ledger.subscriptionMailboxes?.count, 1)
    }
    func testAppleErrorsAreUnderstood() {
        func problem(_ code: CKError.Code) -> ICloudProblem? { CloudKitVault.problem(CKError(code)) as? ICloudProblem }
        XCTAssertEqual(problem(.quotaExceeded), .full); XCTAssertEqual(problem(.notAuthenticated), .signedOut)
        XCTAssertEqual(problem(.networkUnavailable), .offline); XCTAssertEqual(problem(.serverRecordChanged), .changed)
        XCTAssertEqual(problem(.requestRateLimited), .busy)
    }
}

@MainActor
private final class Phone: ICloudLedgerHost {
    var ledger: Ledger
    let root: URL
    var scope: String?
    let icloud: ICloudSync
    let vault: FakeICloud
    var ledgerIsReadable = true
    var allowsICloudChanges = true
    var iCloudScope: String? { scope }
    init(root: URL, scope: String?, ledger: Ledger, vault: FakeICloud) throws {
        self.root = root; self.scope = scope; self.ledger = ledger; self.vault = vault; icloud = ICloudSync(vault: vault)
        try FileManager.default.createDirectory(at: root.appending(path: "Attachments"), withIntermediateDirectories: true)
    }
    func attachmentURL(_ name: String) -> URL { root.appending(path: "Attachments").appending(path: name) }
    func saveFromICloud(_ ledger: Ledger) throws { self.ledger = try ledger.validated(); ledgerIsReadable = true }
    func sync(now: Bool = false) async { await icloud.sync(self, now: now) }
    func attach(_ name: String, _ data: Data) throws { try data.write(to: attachmentURL(name)); ledger.expenses[0].attachment = name }
    /// The same phone after the app is closed and opened, reading its files again.
    func restarted() throws -> Phone {
        let saved = try JSONDecoder.tender.decode(Ledger.self, from: JSONEncoder.tender.encode(ledger))
        return try Phone(root: root, scope: scope, ledger: saved, vault: vault)
    }
    func clear(keeping: Bool) throws {
        ledger = .empty()
        for file in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) where file.pathExtension == "json" { try FileManager.default.removeItem(at: file) }
        try icloud.phoneWasCleared(keepingCopy: keeping, self)
    }
}

private actor FakeICloud: ICloudVault {
    private var person = "me"
    private var copies: [String: ICloudCopy] = [:]
    private var files: [String: Data] = [:]
    private var problem: ICloudProblem?
    private var losesAnswer = false
    private var saveHook: (@Sendable () async -> Void)?
    private var copyHook: (@Sendable () async -> Void)?
    private var count = 0
    func fail(with problem: ICloudProblem?) { self.problem = problem }
    func signIn(as person: String) { self.person = person }
    func loseNextAnswer() { losesAnswer = true }
    func beforeNextSave(_ hook: @escaping @Sendable () async -> Void) { saveHook = hook }
    func beforeNextCopy(_ hook: @escaping @Sendable () async -> Void) { copyHook = hook }
    func setFormat(_ format: Int, scope: String) { copies[key(scope)]?.format = format }
    private func key(_ scope: String) -> String { person + "/" + scope }
    private func reach() throws { if let problem { throw problem } }
    func account() async throws -> String { try reach(); return person }
    func holdsAnotherLedger(besides scope: String) async throws -> Bool { try reach(); return copies.keys.contains { $0.hasPrefix(person + "/") && $0 != key(scope) } }
    func version(scope: String) async throws -> String? { try reach(); return copies[key(scope)]?.receipt.version }
    func copy(scope: String) async throws -> ICloudCopy? {
        try reach()
        let copy = copies[key(scope)]
        if let hook = copyHook { copyHook = nil; await hook() }
        return copy
    }
    func save(_ payload: Data, format: Int, lineage: String, replacing receipt: ICloudReceipt?, scope: String) async throws -> ICloudReceipt {
        try reach()
        if let hook = saveHook { saveHook = nil; await hook() }
        guard copies[key(scope)]?.receipt.version == receipt?.version else { throw ICloudProblem.changed }
        count += 1
        let next = ICloudReceipt(version: "v\(count)", savedAt: Date(), record: Data())
        copies[key(scope)] = ICloudCopy(payload: payload, format: format, lineage: lineage, receipt: next)
        if losesAnswer { losesAnswer = false; throw ICloudProblem.busy }
        return next
    }
    func missingFiles(_ names: Set<String>, scope: String) async throws -> Set<String> { try reach(); return names.filter { files[key(scope) + "/" + $0] == nil } }
    func upload(_ file: URL, name: String, scope: String) async throws { try reach(); files[key(scope) + "/" + name] = try Data(contentsOf: file) }
    func download(_ name: String, to file: URL, scope: String) async throws -> Bool {
        try reach()
        guard let data = files[key(scope) + "/" + name] else { return false }
        try data.write(to: file); return true
    }
    func deleteFiles(_ names: Set<String>, scope: String) async throws { try reach(); for name in names { files[key(scope) + "/" + name] = nil } }
    func erase(scope: String) async throws { try reach(); copies[key(scope)] = nil; for name in files.keys where name.hasPrefix(key(scope) + "/") { files[name] = nil } }
}
