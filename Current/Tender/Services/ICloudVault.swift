import CloudKit
import Foundation

/// What went wrong while talking to iCloud, in terms the app can act on.
enum ICloudProblem: LocalizedError, Equatable {
    case signedOut, restricted, offline, full, busy
    /// Another phone saved first. Read the copy again before saving.
    case changed
    case other(String)
    var errorDescription: String? {
        switch self {
        case .signedOut: "This iPhone isn’t signed in to iCloud."
        case .restricted: "iCloud isn’t allowed for this app on this iPhone."
        case .offline: "You’re offline, so iCloud can’t be reached."
        case .full: "Your iCloud storage is full."
        case .busy, .changed: "iCloud is busy. Try again in a minute."
        case .other(let message): message
        }
    }
}

struct ICloudCopy: Sendable {
    var payload: Data
    var format: Int
    /// Stays the same for the life of one copy. A new value means it was started over.
    var lineage: String
    var receipt: ICloudReceipt
}
/// Identifies exactly which saved copy a phone last saw.
struct ICloudReceipt: Codable, Equatable, Sendable {
    var version: String
    var savedAt: Date
    var record: Data
}

/// One private copy per app account. Each `scope` is a digest of the signed-in account,
/// so two people using one iPhone never share a copy.
protocol ICloudVault: Sendable {
    /// Identifies the iCloud account without revealing who it belongs to.
    func account() async throws -> String
    func holdsAnotherLedger(besides scope: String) async throws -> Bool
    func version(scope: String) async throws -> String?
    func copy(scope: String) async throws -> ICloudCopy?
    /// Saves only if the copy is still the one in `receipt`, or if none exists when it's nil.
    func save(_ payload: Data, format: Int, lineage: String, replacing receipt: ICloudReceipt?, scope: String) async throws -> ICloudReceipt
    func missingFiles(_ names: Set<String>, scope: String) async throws -> Set<String>
    func upload(_ file: URL, name: String, scope: String) async throws
    /// False when iCloud doesn't have the file.
    func download(_ name: String, to file: URL, scope: String) async throws -> Bool
    func deleteFiles(_ names: Set<String>, scope: String) async throws
    func erase(scope: String) async throws
}

/// The person's private CloudKit database. The app's developer can't read it.
/// CloudKit encrypts assets by default, so the ledger and photos are stored as assets.
struct CloudKitVault: ICloudVault {
    private static let copyType = "LedgerCopy", fileType = "LedgerFile", zonePrefix = "ledger-"
    private let container: CKContainer
    private var database: CKDatabase { container.privateCloudDatabase }

    /// Creating a container the app isn't signed for stops the app, so call this
    /// only when the build names one. See ICLOUD_CONTAINER in AppName.xcconfig.
    init(container identifier: String) { container = CKContainer(identifier: identifier) }

    private func zone(_ scope: String) -> CKRecordZone.ID { CKRecordZone.ID(zoneName: Self.zonePrefix + scope) }
    private func copyID(_ scope: String) -> CKRecord.ID { CKRecord.ID(recordName: "current", zoneID: zone(scope)) }
    private func fileID(_ name: String, _ scope: String) -> CKRecord.ID { CKRecord.ID(recordName: "file-" + name, zoneID: zone(scope)) }

    func account() async throws -> String {
        try await translating {
            switch try await container.accountStatus() {
            case .available: return try await container.userRecordID().recordName
            case .noAccount: throw ICloudProblem.signedOut
            case .restricted: throw ICloudProblem.restricted
            default: throw ICloudProblem.busy
            }
        }
    }
    func holdsAnotherLedger(besides scope: String) async throws -> Bool {
        try await translating {
            try await database.allRecordZones().contains { $0.zoneID.zoneName.hasPrefix(Self.zonePrefix) && $0.zoneID.zoneName != zone(scope).zoneName }
        }
    }
    func version(scope: String) async throws -> String? {
        try await translating { try await record(copyID(scope), keys: [])?.recordChangeTag }
    }
    func copy(scope: String) async throws -> ICloudCopy? {
        try await translating {
            guard let record = try await record(copyID(scope), keys: nil) else { return nil }
            guard let file = (record["payload"] as? CKAsset)?.fileURL, let format = record["format"] as? Int, let lineage = record["lineage"] as? String else {
                throw ICloudProblem.other("Your iCloud copy is incomplete.")
            }
            return ICloudCopy(payload: try Data(contentsOf: file), format: format, lineage: lineage, receipt: receipt(record))
        }
    }
    func save(_ payload: Data, format: Int, lineage: String, replacing receipt: ICloudReceipt?, scope: String) async throws -> ICloudReceipt {
        try await translating {
            let record: CKRecord
            if let receipt {
                let archive = try NSKeyedUnarchiver(forReadingFrom: receipt.record)
                archive.requiresSecureCoding = true
                guard let known = CKRecord(coder: archive) else { throw ICloudProblem.changed }
                record = known
            } else {
                _ = try await database.save(CKRecordZone(zoneID: zone(scope)))
                record = CKRecord(recordType: Self.copyType, recordID: copyID(scope))
            }
            let file = FileManager.default.temporaryDirectory.appending(path: "icloud-" + UUID().uuidString)
            try payload.write(to: file, options: [.atomic, .completeFileProtection])
            defer { try? FileManager.default.removeItem(at: file) }
            record["payload"] = CKAsset(fileURL: file); record["format"] = format; record["lineage"] = lineage
            return self.receipt(try await store(record, policy: .ifServerRecordUnchanged))
        }
    }
    func missingFiles(_ names: Set<String>, scope: String) async throws -> Set<String> {
        try await translating {
            var missing = names
            let all = names.sorted()
            for start in stride(from: 0, to: all.count, by: 200) {
                let batch = all[start..<min(start + 200, all.count)]
                let found = try await database.records(for: batch.map { fileID($0, scope) }, desiredKeys: [])
                for name in batch {
                    guard let result = found[fileID(name, scope)] else { continue }
                    do { _ = try result.get(); missing.remove(name) }
                    catch let error as CKError where Self.isMissing(error) {}
                }
            }
            return missing
        }
    }
    func upload(_ file: URL, name: String, scope: String) async throws {
        try await translating {
            _ = try await database.save(CKRecordZone(zoneID: zone(scope)))
            let record = CKRecord(recordType: Self.fileType, recordID: fileID(name, scope))
            record["payload"] = CKAsset(fileURL: file)
            // Attachment names are never reused, so saving one again is harmless.
            _ = try await store(record, policy: .allKeys)
        }
    }
    func download(_ name: String, to file: URL, scope: String) async throws -> Bool {
        try await translating {
            guard let source = (try await record(fileID(name, scope), keys: nil)?["payload"] as? CKAsset)?.fileURL else { return false }
            try Data(contentsOf: source).write(to: file, options: [.atomic, .completeFileProtection])
            return true
        }
    }
    func deleteFiles(_ names: Set<String>, scope: String) async throws {
        try await translating {
            let all = names.sorted()
            for start in stride(from: 0, to: all.count, by: 200) {
                let ids = all[start..<min(start + 200, all.count)].map { fileID($0, scope) }
                let result = try await database.modifyRecords(saving: [], deleting: ids, savePolicy: .ifServerRecordUnchanged, atomically: false)
                for outcome in result.deleteResults.values {
                    do { try outcome.get() } catch let error as CKError where Self.isMissing(error) {}
                }
            }
        }
    }
    func erase(scope: String) async throws {
        try await translating {
            do { _ = try await database.deleteRecordZone(withID: zone(scope)) }
            catch let error as CKError where Self.isMissing(error) {}
        }
    }

    private func record(_ id: CKRecord.ID, keys: [CKRecord.FieldKey]?) async throws -> CKRecord? {
        do {
            guard let result = try await database.records(for: [id], desiredKeys: keys)[id] else { return nil }
            return try result.get()
        } catch let error as CKError where Self.isMissing(error) { return nil }
    }
    private func store(_ record: CKRecord, policy: CKModifyRecordsOperation.RecordSavePolicy) async throws -> CKRecord {
        let result = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: policy, atomically: true)
        guard let saved = result.saveResults[record.recordID] else { throw ICloudProblem.busy }
        return try saved.get()
    }
    private func receipt(_ record: CKRecord) -> ICloudReceipt {
        let archive = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: archive)
        archive.finishEncoding()
        return ICloudReceipt(version: record.recordChangeTag ?? "", savedAt: record.modificationDate ?? Date(), record: archive.encodedData)
    }

    /// Never treat any other error as "nothing saved yet", or a phone could start over.
    private static func isMissing(_ error: CKError) -> Bool {
        switch error.code {
        case .unknownItem, .zoneNotFound, .userDeletedZone: return true
        case .partialFailure:
            let inner = (error.partialErrorsByItemID ?? [:]).values.compactMap { $0 as? CKError }
            return !inner.isEmpty && inner.allSatisfy(isMissing)
        default: return false
        }
    }
    private func translating<T>(_ work: () async throws -> T) async throws -> T {
        do { return try await work() }
        catch let error as CKError { throw Self.problem(error) }
    }
    static func problem(_ error: CKError) -> Error {
        switch error.code {
        case .operationCancelled: return CancellationError()
        case .notAuthenticated: return ICloudProblem.signedOut
        case .managedAccountRestricted, .permissionFailure: return ICloudProblem.restricted
        case .networkUnavailable, .networkFailure: return ICloudProblem.offline
        case .quotaExceeded: return ICloudProblem.full
        case .serverRecordChanged, .zoneNotFound, .userDeletedZone, .unknownItem: return ICloudProblem.changed
        case .serviceUnavailable, .requestRateLimited, .zoneBusy, .accountTemporarilyUnavailable, .serverResponseLost: return ICloudProblem.busy
        case .partialFailure:
            let inner = (error.partialErrorsByItemID ?? [:]).values.compactMap { $0 as? CKError }.filter { $0.code != .batchRequestFailed }
            return inner.first.map(problem) ?? ICloudProblem.busy
        default: return ICloudProblem.other("iCloud returned an error (\(error.code.rawValue)).")
        }
    }
}
