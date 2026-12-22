import XCTest
import UIKit
@testable import Tender

/// Each case owns only TenderUITestsAuth in the disposable simulator. The running
/// app uses TenderUITests, so these tests cannot replace its active ledger.
@MainActor
final class LedgerStorePersistenceTests: XCTestCase {
    private let scope = "synthetic-service-persistence"
    private var ownedRoot: URL?

    override func setUpWithError() throws {
        try super.setUpWithError()
        guard ProcessInfo.processInfo.arguments.contains("--ui-testing") else {
            throw XCTSkip("Persistence tests require --ui-testing isolation.")
        }
        #if !targetEnvironment(simulator)
        throw XCTSkip("Persistence tests run only in the disposable simulator.")
        #endif
        let root = LedgerStore(accountKey: scope).root
        guard root.lastPathComponent == "TenderUITestsAuth" else {
            throw XCTSkip("Refusing to use a non-test ledger directory.")
        }
        ownedRoot = root
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
        UserDefaults.standard.removeObject(forKey: "bankAccessPaused." + scope)
    }

    override func tearDownWithError() throws {
        if let ownedRoot, FileManager.default.fileExists(atPath: ownedRoot.path) {
            try FileManager.default.removeItem(at: ownedRoot)
        }
        ownedRoot = nil
        UserDefaults.standard.removeObject(forKey: "bankAccessPaused." + scope)
        try super.tearDownWithError()
    }

    func testLoadCreatesIsolatedAttachmentDirectoryAndHealthyLedgerOnce() async throws {
        let store = try await loadedStore()
        XCTAssertTrue(store.hasLoaded); XCTAssertTrue(store.storageHealthy)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.root.appending(path: "Attachments").path))
        _ = try store.ledger.validated()
        XCTAssertTrue(store.update { $0.profileName = "Kept between calls" })
        let before = try savedBytes(store)
        await store.loadIfNeeded()
        XCTAssertEqual(store.ledger.profileName, "Kept between calls")
        XCTAssertEqual(try savedBytes(store), before)
    }

    func testUpdateCommitsValidatedLedgerToDiskAndMemoryTogether() async throws {
        let store = try await loadedStore()
        XCTAssertTrue(store.update { $0.profileName = "Synthetic Member" })
        let persisted = try JSONDecoder.tender.decode(Ledger.self, from: savedBytes(store))
        XCTAssertEqual(persisted, store.ledger)
        XCTAssertEqual(persisted.profileName, "Synthetic Member")
        XCTAssertNil(store.cloudSyncTask)
    }

    func testThrowingUpdatePreservesMemoryAndDiskAndReportsStaleEdit() async throws {
        let store = try await loadedStore()
        let before = store.ledger; let bytes = try savedBytes(store)
        XCTAssertFalse(store.update { ledger in ledger.profileName = "Must not commit"; throw LedgerError.staleEdit })
        XCTAssertEqual(store.ledger, before); XCTAssertEqual(try savedBytes(store), bytes)
        XCTAssertEqual(store.error, "This item changed while you were editing. Reopen it to review the newest version.")
    }

    func testInvalidUpdatePreservesPreviouslySavedLedger() async throws {
        let store = try await loadedStore()
        XCTAssertTrue(store.update { $0.profileName = "Saved Member" })
        let before = store.ledger; let bytes = try savedBytes(store)
        XCTAssertFalse(store.update { $0.profileName = "\u{0000}" })
        XCTAssertEqual(store.ledger, before); XCTAssertEqual(try savedBytes(store), bytes)
        XCTAssertEqual(store.error, "Couldn’t save this change. Check the values and available storage, then try again.")
    }

    func testFailedAtomicWriteDoesNotPublishUnsavedMutation() async throws {
        let store = try await loadedStore()
        let before = store.ledger; let bytes = try savedBytes(store)
        let file = store.root.appending(path: "ledger.json")
        let preserved = store.root.appending(path: "preserved-ledger.json")
        try FileManager.default.moveItem(at: file, to: preserved)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        XCTAssertFalse(store.update { $0.profileName = "Must not publish" })
        XCTAssertEqual(store.ledger, before)
        XCTAssertEqual(try Data(contentsOf: preserved), bytes)
        XCTAssertNotNil(store.error)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: preserved, to: file)
        XCTAssertEqual(try savedBytes(store), bytes)
    }

    func testAttachmentWritesRoundTripAndOversizedInputCreatesNoFile() async throws {
        let store = try await loadedStore()
        let bytes = Data("synthetic receipt bytes".utf8)
        let name = try store.attach(bytes, extension: "jpg")
        XCTAssertEqual(try Data(contentsOf: store.attachmentURL(name)), bytes)
        XCTAssertEqual(store.attachmentURL("../../outside.jpg").deletingLastPathComponent().path, store.root.appending(path: "Attachments").path)
        XCTAssertEqual(store.attachmentURL("../../outside.jpg").lastPathComponent, "outside.jpg")
        let before = try attachmentNames(store)
        XCTAssertThrowsError(try store.attach(Data(repeating: 0, count: 20_000_001), extension: "jpg"))
        XCTAssertEqual(try attachmentNames(store), before)
    }

    func testBackupIncludesReferencedPhotoBytesAndExcludesUnreferencedFiles() async throws {
        let store = try await loadedStore()
        XCTAssertTrue(store.saveProfilePhoto(Self.photo(), crop: ProfilePhotoCrop(), reusingOriginal: nil))
        let unused = try store.attach(Data("unreferenced".utf8), extension: "txt")
        let data = try store.completeBackup()
        let archive = try JSONDecoder.tender.decode(LedgerArchive.self, from: data).validated()
        XCTAssertEqual(Set(archive.attachments.keys), store.ledger.attachmentNames)
        XCTAssertEqual(archive.attachments.count, 2)
        XCTAssertNil(archive.attachments[unused])
        for (name, bytes) in archive.attachments {
            XCTAssertEqual(bytes, try Data(contentsOf: store.attachmentURL(name)))
            XCTAssertNotNil(UIImage(data: bytes))
        }
    }

    func testBackupFailsWhenReferencedAttachmentIsMissingOrEmpty() async throws {
        let store = try await loadedStore()
        XCTAssertTrue(store.saveProfilePhoto(Self.photo(), crop: ProfilePhotoCrop(), reusingOriginal: nil))
        let name = try XCTUnwrap(store.ledger.profilePhoto?.originalImage)
        let file = store.attachmentURL(name)
        let bytes = try Data(contentsOf: file)
        try FileManager.default.removeItem(at: file)
        XCTAssertThrowsError(try store.completeBackup())
        try Data().write(to: file)
        XCTAssertThrowsError(try store.completeBackup())
        try bytes.write(to: file)
        XCTAssertNoThrow(try store.completeBackup())
    }

    func testRestoreRenamesAttachmentFilesPreservesRecoveryAndRequiresBankReconnection() async throws {
        let store = try await loadedStore()
        XCTAssertTrue(store.saveProfilePhoto(Self.photo(), crop: ProfilePhotoCrop(), reusingOriginal: nil))
        XCTAssertTrue(store.update { ledger in
            ledger.profileName = "From backup"
            ledger.accounts = [Account(name: "Synthetic Checking", available: 50_000, bankAccountKey: "production:synthetic-account")]
            ledger.subscriptionMailboxes = [SubscriptionMailbox(id: "synthetic@example.invalid")]
            ledger.bankSync = BankSyncRecord(balancesCheckedAt: Date(), activityCheckedAt: Date(), pendingImport: true)
        })
        let backup = try store.completeBackup()
        let archive = try JSONDecoder.tender.decode(LedgerArchive.self, from: backup)
        let oldPhoto = try XCTUnwrap(archive.ledger.profilePhoto)
        XCTAssertTrue(store.update { $0.profileName = "Newer phone state" })
        let recoveryBytes = try savedBytes(store)
        store.restore(backup)
        XCTAssertNil(store.error)
        XCTAssertEqual(store.ledger.profileName, "From backup")
        XCTAssertEqual(store.ledger.subscriptionMailboxes, [])
        XCTAssertNil(store.ledger.bankSync)
        XCTAssertEqual(store.ledger.accounts.first?.needsReconnection, true)
        XCTAssertTrue(store.bankAccessPaused)
        let restoredPhoto = try XCTUnwrap(store.ledger.profilePhoto)
        XCTAssertNotEqual(restoredPhoto.originalImage, oldPhoto.originalImage)
        XCTAssertNotEqual(restoredPhoto.croppedImage, oldPhoto.croppedImage)
        XCTAssertEqual(try Data(contentsOf: store.attachmentURL(restoredPhoto.originalImage)), archive.attachments[oldPhoto.originalImage])
        XCTAssertEqual(try Data(contentsOf: store.attachmentURL(restoredPhoto.croppedImage)), archive.attachments[oldPhoto.croppedImage])
        let recovery = try FileManager.default.contentsOfDirectory(at: store.root, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasPrefix("before-restore-") }
        XCTAssertEqual(recovery.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(recovery.first)), recoveryBytes)
        XCTAssertEqual(try JSONDecoder.tender.decode(Ledger.self, from: savedBytes(store)), store.ledger)
    }

    func testInvalidBackupLeavesExistingLedgerAndAttachmentsUnchanged() async throws {
        let store = try await loadedStore()
        XCTAssertTrue(store.saveProfilePhoto(Self.photo(), crop: ProfilePhotoCrop(), reusingOriginal: nil))
        let before = store.ledger; let bytes = try savedBytes(store); let files = try attachmentNames(store)
        store.restore(Data("invalid backup".utf8))
        XCTAssertEqual(store.ledger, before); XCTAssertEqual(try savedBytes(store), bytes)
        XCTAssertEqual(try attachmentNames(store), files)
        XCTAssertEqual(store.error, "This isn’t a supported \(AppName.text) backup, or it couldn’t be saved. Your current ledger is unchanged.")
    }

    func testFailedRestoreRemovesNewlyStagedAttachments() async throws {
        let store = try await loadedStore()
        var incoming = Ledger.empty()
        incoming.profilePhoto = ProfilePhoto(originalImage: "incoming-original.jpg", croppedImage: "incoming-cropped.jpg", crop: ProfilePhotoCrop())
        let archive = try LedgerArchive(ledger: incoming, attachments: ["incoming-original.jpg": Data([1, 2]), "incoming-cropped.jpg": Data([3, 4])]).validated()
        let backup = try JSONEncoder.tender.encode(archive)
        let before = store.ledger; let files = try attachmentNames(store)
        let file = store.root.appending(path: "ledger.json")
        let preserved = store.root.appending(path: "preserved-ledger.json")
        let bytes = try savedBytes(store)
        try FileManager.default.moveItem(at: file, to: preserved)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        store.restore(backup)
        XCTAssertEqual(store.ledger, before); XCTAssertEqual(try attachmentNames(store), files)
        XCTAssertEqual(try Data(contentsOf: preserved), bytes)
        XCTAssertNotNil(store.error)
    }

    func testProfilePhotoSaveCanReuseOriginalWhileChangingCrop() async throws {
        let store = try await loadedStore()
        XCTAssertTrue(store.saveProfilePhoto(Self.photo(), crop: ProfilePhotoCrop(), reusingOriginal: nil))
        let old = try XCTUnwrap(store.ledger.profilePhoto)
        let original = try Data(contentsOf: store.attachmentURL(old.originalImage))
        let crop = ProfilePhotoCrop(zoom: 2, centerX: 0.25, centerY: 0.5)
        XCTAssertTrue(store.saveProfilePhoto(Self.photo(), crop: crop, reusingOriginal: old.originalImage))
        let photo = try XCTUnwrap(store.ledger.profilePhoto)
        XCTAssertEqual(photo.originalImage, old.originalImage)
        XCTAssertNotEqual(photo.croppedImage, old.croppedImage)
        XCTAssertEqual(photo.crop, crop)
        XCTAssertEqual(try Data(contentsOf: store.attachmentURL(photo.originalImage)), original)
        XCTAssertEqual(UIImage(data: try Data(contentsOf: store.attachmentURL(photo.croppedImage)))?.size, CGSize(width: 512, height: 512))
    }

    func testProfilePhotoFailedCommitCleansStagedFilesAndKeepsOldPhoto() async throws {
        let store = try await loadedStore()
        XCTAssertTrue(store.saveProfilePhoto(Self.photo(), crop: ProfilePhotoCrop(), reusingOriginal: nil))
        let before = store.ledger; let files = try attachmentNames(store); let bytes = try savedBytes(store)
        store.storageHealthy = false
        XCTAssertFalse(store.saveProfilePhoto(Self.photo(), crop: ProfilePhotoCrop(zoom: 2), reusingOriginal: before.profilePhoto?.originalImage))
        XCTAssertEqual(store.ledger, before); XCTAssertEqual(try attachmentNames(store), files)
        XCTAssertEqual(try savedBytes(store), bytes)
        XCTAssertEqual(store.error, "Restore a valid backup before editing this ledger.")
    }

    func testMissingReusableOriginalIsReplacedByFreshImageData() async throws {
        let store = try await loadedStore()
        XCTAssertTrue(store.saveProfilePhoto(Self.photo(), crop: ProfilePhotoCrop(), reusingOriginal: "not-present.jpg"))
        let photo = try XCTUnwrap(store.ledger.profilePhoto)
        XCTAssertNotEqual(photo.originalImage, "not-present.jpg")
        XCTAssertNotNil(UIImage(data: try Data(contentsOf: store.attachmentURL(photo.originalImage))))
    }

    func testUnconfirmedCloudDisconnectPreservesLocalSyncState() async throws {
        let store = try await loadedStore()
        store.cloudState.enabled = true; store.cloudState.revision = 9
        let bytes = try savedBytes(store); let before = store.ledger
        await store.disconnectAllAI()
        XCTAssertTrue(store.cloudState.enabled); XCTAssertEqual(store.cloudState.revision, 9)
        XCTAssertFalse(store.cloudBusy)
        XCTAssertEqual(store.ledger, before); XCTAssertEqual(try savedBytes(store), bytes)
        XCTAssertTrue(store.cloudMessage?.contains("Disconnection could not be confirmed") == true)
        XCTAssertNil(store.cloudSyncTask)
    }

    private func loadedStore() async throws -> LedgerStore {
        let store = LedgerStore(accountKey: scope)
        await store.loadIfNeeded()
        XCTAssertTrue(store.storageHealthy, store.error ?? "Ledger should load")
        return store
    }
    private func savedBytes(_ store: LedgerStore) throws -> Data {
        try Data(contentsOf: store.root.appending(path: "ledger.json"))
    }
    private func attachmentNames(_ store: LedgerStore) throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: store.root.appending(path: "Attachments").path))
    }
    private static func photo() -> UIImage {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 120, height: 60), format: format).image { context in
            UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 60, height: 60))
            UIColor.blue.setFill(); context.fill(CGRect(x: 60, y: 0, width: 60, height: 60))
        }
    }
}
