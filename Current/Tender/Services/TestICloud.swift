#if DEBUG && targetEnvironment(simulator)
import Foundation

/// A made-up iCloud for test accounts: a folder in the simulator. Never contacts Apple.
/// It outlives Reset App and sign-out, as the real one does, so restoring can be tried.
/// Options: --test-icloud-signed-out, --test-icloud-full, --test-icloud-off.
actor TestICloud: ICloudVault {
    static var shared: TestICloud? {
        ProcessInfo.processInfo.arguments.contains("--test-icloud-off") ? nil : instance
    }
    private static let folder = URL.documentsDirectory.appending(path: "TenderTestICloud", directoryHint: .isDirectory)
    static func holdsCopy(scope: String) -> Bool {
        shared != nil && FileManager.default.fileExists(atPath: folder.appending(path: scope).appending(path: "copy.json").path)
    }
    private static let instance = TestICloud(root: folder,
                                             startsFresh: ProcessInfo.processInfo.arguments.contains("--test-accounts-reset"))
    private struct Saved: Codable { var payload: Data; var format: Int; var lineage: String; var receipt: ICloudReceipt }
    private let root: URL
    init(root: URL, startsFresh: Bool) {
        self.root = root
        if startsFresh { try? FileManager.default.removeItem(at: root) }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    private func has(_ option: String) -> Bool { ProcessInfo.processInfo.arguments.contains(option) }
    private func reach() async throws {
        try await Task.sleep(for: .milliseconds(150))
        if has("--test-accounts-offline") { throw ICloudProblem.offline }
        if has("--test-icloud-signed-out") { throw ICloudProblem.signedOut }
    }
    private func folder(_ scope: String) -> URL { root.appending(path: scope, directoryHint: .isDirectory) }
    private func ledger(_ scope: String) -> URL { folder(scope).appending(path: "copy.json") }
    private func file(_ name: String, _ scope: String) -> URL { folder(scope).appending(path: "file-" + name) }
    private func saved(_ scope: String) throws -> Saved? {
        guard FileManager.default.fileExists(atPath: ledger(scope).path) else { return nil }
        return try JSONDecoder().decode(Saved.self, from: Data(contentsOf: ledger(scope)))
    }

    func account() async throws -> String { try await reach(); return "test-icloud" }
    func holdsAnotherLedger(besides scope: String) async throws -> Bool {
        try await reach()
        return try FileManager.default.contentsOfDirectory(atPath: root.path).contains { $0 != scope && !$0.hasPrefix(".") }
    }
    func version(scope: String) async throws -> String? { try await reach(); return try saved(scope)?.receipt.version }
    func copy(scope: String) async throws -> ICloudCopy? {
        try await reach()
        return try saved(scope).map { ICloudCopy(payload: $0.payload, format: $0.format, lineage: $0.lineage, receipt: $0.receipt) }
    }
    func save(_ payload: Data, format: Int, lineage: String, replacing receipt: ICloudReceipt?, scope: String) async throws -> ICloudReceipt {
        try await reach()
        if has("--test-icloud-full") { throw ICloudProblem.full }
        guard try saved(scope)?.receipt.version == receipt?.version else { throw ICloudProblem.changed }
        try FileManager.default.createDirectory(at: folder(scope), withIntermediateDirectories: true)
        let next = ICloudReceipt(version: UUID().uuidString, savedAt: Date(), record: Data())
        try JSONEncoder().encode(Saved(payload: payload, format: format, lineage: lineage, receipt: next)).write(to: ledger(scope), options: .atomic)
        return next
    }
    func missingFiles(_ names: Set<String>, scope: String) async throws -> Set<String> {
        try await reach()
        return names.filter { !FileManager.default.fileExists(atPath: file($0, scope).path) }
    }
    func upload(_ source: URL, name: String, scope: String) async throws {
        try await reach()
        if has("--test-icloud-full") { throw ICloudProblem.full }
        try FileManager.default.createDirectory(at: folder(scope), withIntermediateDirectories: true)
        try Data(contentsOf: source).write(to: file(name, scope), options: .atomic)
    }
    func download(_ name: String, to destination: URL, scope: String) async throws -> Bool {
        try await reach()
        guard let data = try? Data(contentsOf: file(name, scope)) else { return false }
        try data.write(to: destination, options: .atomic)
        return true
    }
    func deleteFiles(_ names: Set<String>, scope: String) async throws {
        try await reach()
        for name in names { try? FileManager.default.removeItem(at: file(name, scope)) }
    }
    func erase(scope: String) async throws {
        try await reach()
        if FileManager.default.fileExists(atPath: folder(scope).path) { try FileManager.default.removeItem(at: folder(scope)) }
    }
}
#endif
