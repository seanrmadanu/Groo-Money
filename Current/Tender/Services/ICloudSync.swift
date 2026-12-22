import Foundation
import Observation
import UIKit

/// The ledger that is being saved. `LedgerStore` in the app, a small stand-in in tests.
@MainActor
protocol ICloudLedgerHost: AnyObject {
    var ledger: Ledger { get }
    var root: URL { get }
    /// Nil unless the ledger's owner is signed in and it holds real data.
    var iCloudScope: String? { get }
    /// False while data is being deleted.
    var allowsICloudChanges: Bool { get }
    /// False when the ledger file on this phone couldn't be opened.
    var ledgerIsReadable: Bool { get }
    func attachmentURL(_ name: String) -> URL
    func saveFromICloud(_ ledger: Ledger) throws
}

struct ICloudQuestion: Equatable {
    enum Kind: Equatable {
        /// This phone and iCloud each have records and have never been matched up.
        case bothHaveData
        /// Someone deleted the iCloud copy and began a new one on another phone.
        case startedOver
        /// The same detail was changed on two phones.
        case conflict
        /// The iCloud copy this phone used is gone.
        case copyDeleted
        /// The iPhone is signed in to a different iCloud account than before.
        case otherICloudAccount
        /// This iCloud already keeps a ledger for someone else's app account.
        case someoneElsesICloud
        /// The ledger on this phone can't be opened, but iCloud has a copy.
        case phoneCopyDamaged
    }
    var kind: Kind
    var version: String?
    var savedAt: Date?
    var purchases: Int?
}

/// Keeps one copy of the ledger, receipts and photos in the person's private iCloud.
/// See docs/icloud.md for which copy wins and when it asks.
@MainActor @Observable
final class ICloudSync {
    enum Status: Equatable {
        case idle, working, saved, waitingForInternet, signedOut, restricted, full, busy, needsAppUpdate, failed(String)
    }
    enum Choice: String, Codable {
        case automatic, on, off
        /// The phone was cleared and the person chose to keep the iCloud copy.
        case kept
    }
    private struct Pending: Codable, Equatable { var ledger: Ledger; var lineage: String }
    private struct State: Codable {
        var choice = Choice.automatic
        var account: String?
        var lineage: String?
        /// The last ledger this phone and iCloud agreed on, for telling edits apart.
        var base: Ledger?
        var receipt: ICloudReceipt?
        /// Sent, but not confirmed. If iCloud turns out to hold it, it was saved.
        var pending: Pending?
        var files: Set<String> = []
        mutating func forgetCopy() { lineage = nil; base = nil; receipt = nil; pending = nil; files = [] }
    }

    let vault: (any ICloudVault)?
    private(set) var status = Status.idle
    private(set) var question: ICloudQuestion?
    private(set) var choice = Choice.automatic
    private(set) var lastSaved: Date?
    private(set) var filesLeft = 0
    @ObservationIgnored private var state = State()
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var answer: (question: ICloudQuestion, side: CloudMergePreference)?
    @ObservationIgnored private var running = false
    @ObservationIgnored private var runAgain = false
    @ObservationIgnored private var waiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var scheduled: Task<Void, Never>?
    @ObservationIgnored private var notBefore = Date.distantPast
    @ObservationIgnored private var unavailableFiles: Set<String> = []
    @ObservationIgnored private var launchFinished = false
    @ObservationIgnored private var lastSnapshot: (ledger: Ledger, shared: Ledger)?

    init(vault: (any ICloudVault)? = ICloudSync.defaultVault()) { self.vault = vault }

    nonisolated static func defaultVault() -> (any ICloudVault)? {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-testing") { return nil }
        #endif
        #if DEBUG && targetEnvironment(simulator)
        if TestAccounts.isOn { return TestICloud.shared }
        #endif
        guard let identifier = Bundle.main.object(forInfoDictionaryKey: "GrooICloudContainer") as? String, identifier.hasPrefix("iCloud.") else { return nil }
        return CloudKitVault(container: identifier)
    }

    var isAvailable: Bool { vault != nil }
    var isOn: Bool { isAvailable && (choice == .automatic || choice == .on) }
    var hasSavedCopy: Bool { isAvailable && lastSaved != nil }
    func isUpToDate(_ host: any ICloudLedgerHost) -> Bool { isOn && state.base != nil && state.base == snapshot(host) }

    /// The phone's ledger exactly as iCloud would hand it back. Saving drops fractions
    /// of a second from dates, so comparing without this would always find a difference.
    private func snapshot(_ host: any ICloudLedgerHost) -> Ledger {
        if let last = lastSnapshot, last.ledger == host.ledger { return last.shared }
        let shared = ICloudLedger.shared(host.ledger)
        guard let data = try? JSONEncoder.tender.encode(shared), let saved = try? JSONDecoder.tender.decode(Ledger.self, from: data) else { return shared }
        lastSnapshot = (host.ledger, saved)
        return saved
    }

    // MARK: When to save

    /// Called after every edit. Waits a moment so a burst of edits is saved once.
    func ledgerChanged(_ host: any ICloudLedgerHost) {
        guard isOn, question == nil, host.iCloudScope != nil else { return }
        scheduled?.cancel()
        scheduled = Task { [weak self, weak host] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard let self, let host else { return }
            self.scheduled = nil
            await self.sync(host)
        }
    }
    /// Reading iCloud first lets a new phone show saved data instead of an empty ledger.
    /// A slow connection never holds the app closed: saving carries on behind Home.
    func syncAtLaunch(_ host: any ICloudLedgerHost) async {
        load(host)
        guard isOn, host.iCloudScope != nil else { return }
        let limit = Duration.seconds(state.base == nil ? 12 : 3)
        let started = ContinuousClock.now
        launchFinished = false
        Task { await sync(host); launchFinished = true }
        while !launchFinished, started.duration(to: .now) < limit, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
    }
    /// iOS gives an app a few seconds after it closes. Use them for the last edits.
    func finishInBackground(_ host: any ICloudLedgerHost) {
        guard isOn, question == nil, host.iCloudScope != nil, !isUpToDate(host) else { return }
        scheduled?.cancel(); scheduled = nil
        var token = UIBackgroundTaskIdentifier.invalid
        let work = Task {
            await sync(host)
            UIApplication.shared.endBackgroundTask(token); token = .invalid
        }
        token = UIApplication.shared.beginBackgroundTask(withName: "Save to iCloud") {
            work.cancel()
            UIApplication.shared.endBackgroundTask(token); token = .invalid
        }
    }

    // MARK: What the person can do

    func turnOn(_ host: any ICloudLedgerHost) async { await choose(.on, host) }
    /// Leaves the iCloud copy where it is, so turning it back on carries on from there.
    func turnOff(_ host: any ICloudLedgerHost) async {
        await choose(.off, host)
    }
    private func choose(_ next: Choice, _ host: any ICloudLedgerHost) async {
        load(host)
        scheduled?.cancel(); scheduled = nil
        question = nil; answer = nil
        state.choice = next; choice = next
        do { try persist(host) } catch { status = .failed("Your choice couldn’t be saved on this iPhone."); return }
        if isOn { await sync(host, now: true) } else if !running { status = .idle }
    }
    func resolve(_ side: CloudMergePreference, _ host: any ICloudLedgerHost) async {
        guard let asked = question else { return }
        answer = (asked, side)
        if asked.kind == .someoneElsesICloud { state.choice = .on; choice = .on }
        question = nil
        await sync(host, now: true)
        answer = nil
    }
    /// Removes the copy from iCloud for good. The phone's own ledger is untouched.
    func eraseCopy(_ host: any ICloudLedgerHost) async throws {
        guard let vault, let scope = host.iCloudScope else { throw ICloudProblem.other("Sign in again to delete your iCloud copy.") }
        load(host)
        await finishCurrentWork()
        let account = try await vault.account()
        // A copy in another iCloud account can't be reached from here. Say so.
        if let known = state.account, known != account { throw ICloudProblem.other("Your copy is in a different iCloud account. Sign in to that one to delete it.") }
        try await vault.erase(scope: scope)
        state.forgetCopy(); lastSaved = nil; question = nil
        try persist(host)
    }
    /// Local deletion clears saved files, so write the choice again afterwards.
    func phoneWasCleared(keepingCopy: Bool, _ host: any ICloudLedgerHost) throws {
        let choice = keepingCopy ? Choice.kept : (state.choice == .kept ? .automatic : state.choice)
        state = State(choice: choice, account: state.account)
        self.choice = choice; question = nil; status = .idle; unavailableFiles = []
        if !keepingCopy { lastSaved = nil }
        try persist(host)
    }
    func bankWasWiped(_ host: any ICloudLedgerHost) async throws {
        try persist(host)
        await sync(host, now: true)
    }
    func finishCurrentWork() async {
        scheduled?.cancel(); scheduled = nil
        if running { await withCheckedContinuation { waiters.append($0) } }
    }

    // MARK: Saving

    func sync(_ host: any ICloudLedgerHost, now: Bool = false) async {
        load(host)
        guard let vault, isOn, let scope = host.iCloudScope, host.allowsICloudChanges else { return }
        if running {
            runAgain = true
            await withCheckedContinuation { waiters.append($0) }
            return
        }
        if now { question = nil; notBefore = .distantPast; unavailableFiles = [] }
        guard question == nil, Date() >= notBefore else { return }
        running = true
        if !isUpToDate(host) || status != .saved { status = .working }
        repeat {
            runAgain = false
            do { status = try await pass(host, scope: scope, vault: vault) }
            catch is CancellationError { status = .idle }
            catch { status = describe(error) }
        } while runAgain && question == nil && isOn && (status == .saved || status == .idle)
        running = false; filesLeft = 0
        waiters.forEach { $0.resume() }; waiters.removeAll()
    }
    private func describe(_ error: Error) -> Status {
        switch error as? ICloudProblem {
        case .signedOut: return .signedOut
        case .restricted: return .restricted
        case .offline: return .waitingForInternet
        case .full: notBefore = Date().addingTimeInterval(600); return .full
        case .busy, .changed: notBefore = Date().addingTimeInterval(60); return .busy
        case .other(let message): notBefore = Date().addingTimeInterval(300); return .failed(message)
        case nil: return .failed("Your data couldn’t be prepared for iCloud.")
        }
    }
    /// The account, the switch or the ledger's owner can change while iCloud answers.
    private func stillWanted(_ host: any ICloudLedgerHost, _ scope: String) throws {
        try Task.checkCancellation()
        guard host.iCloudScope == scope, host.allowsICloudChanges, isOn else { throw CancellationError() }
    }
    private func ask(_ kind: ICloudQuestion.Kind, version: String? = nil, savedAt: Date? = nil, cloud: Ledger? = nil) -> Status {
        question = ICloudQuestion(kind: kind, version: version, savedAt: savedAt, purchases: cloud?.expenses.count)
        return .idle
    }
    /// An answer counts only for the exact copy the person was asked about.
    private func answered(_ kind: ICloudQuestion.Kind, version: String? = nil) -> CloudMergePreference? {
        guard let answer, answer.question.kind == kind, answer.question.version == version else { return nil }
        return answer.side
    }

    private func pass(_ host: any ICloudLedgerHost, scope: String, vault: any ICloudVault) async throws -> Status {
        let account = try await vault.account()
        try stillWanted(host, scope)
        if let known = state.account, known != account {
            guard answered(.otherICloudAccount) != nil else { return ask(.otherICloudAccount) }
            state.forgetCopy(); lastSaved = nil
        }
        if state.account != account { state.account = account; try persist(host) }

        for _ in 0..<5 {
            let version = try await vault.version(scope: scope)
            try stillWanted(host, scope)
            guard let version else {
                if !host.ledgerIsReadable { return .idle }
                if state.receipt != nil {
                    guard answered(.copyDeleted) != nil else { return ask(.copyDeleted) }
                    state.forgetCopy()
                }
                if state.choice == .automatic {
                    let shared = try await vault.holdsAnotherLedger(besides: scope)
                    try stillWanted(host, scope)
                    if shared { return ask(.someoneElsesICloud) }
                }
                if try await upload(host, scope: scope, vault: vault, lineage: UUID().uuidString) { return try await finish(host, scope: scope, vault: vault) }
                continue
            }
            if version == state.receipt?.version, let base = state.base, let lineage = state.lineage, host.ledgerIsReadable {
                // iCloud hasn't changed since this phone last saw it.
                if snapshot(host) == base { return try await finish(host, scope: scope, vault: vault) }
                if try await upload(host, scope: scope, vault: vault, lineage: lineage) { return try await finish(host, scope: scope, vault: vault) }
                continue
            }
            guard let copy = try await vault.copy(scope: scope) else { continue }
            try stillWanted(host, scope)
            guard copy.format <= ICloudLedger.format else { return .needsAppUpdate }
            guard let cloud = Self.unpack(copy.payload) else { return .failed("The copy in iCloud couldn’t be read. It hasn’t been changed.") }
            if let pending = state.pending, pending.lineage == copy.lineage, pending.ledger == cloud { state.base = cloud; state.lineage = copy.lineage }

            // Nothing below waits, so the ledger can't change between reading and saving it.
            let copyVersion = copy.receipt.version
            guard host.ledgerIsReadable else {
                guard answered(.phoneCopyDamaged, version: copyVersion) == .cloud else { return ask(.phoneCopyDamaged, version: copyVersion, savedAt: copy.receipt.savedAt, cloud: cloud) }
                try adopt(cloud, copy, host)
                return try await finish(host, scope: scope, vault: vault)
            }
            let phone = snapshot(host)
            let merged: Ledger
            if phone == cloud { merged = phone }
            else if let base = state.base, state.lineage == copy.lineage {
                do { merged = try ICloudLedger.merge(base: base, phone: phone, cloud: cloud) }
                catch {
                    guard let side = answered(.conflict, version: copyVersion) else { return ask(.conflict, version: copyVersion, savedAt: copy.receipt.savedAt, cloud: cloud) }
                    try keepCopy(phone, host); try keepCopy(cloud, host)
                    // Keep every edit that didn't conflict. If that can't add up, use one side whole.
                    merged = (try? ICloudLedger.merge(base: base, phone: phone, cloud: cloud, preference: side)) ?? (side == .phone ? phone : cloud)
                }
            } else if !ICloudLedger.hasOwnRecords(host.ledger) { merged = cloud }
            else {
                let kind: ICloudQuestion.Kind = state.base == nil ? .bothHaveData : .startedOver
                guard let side = answered(kind, version: copyVersion) else { return ask(kind, version: copyVersion, savedAt: copy.receipt.savedAt, cloud: cloud) }
                try keepCopy(side == .phone ? cloud : phone, host)
                merged = side == .phone ? phone : cloud
            }
            try adopt(merged, copy, host, cloud: cloud)
            if merged == cloud { return try await finish(host, scope: scope, vault: vault) }
            if try await upload(host, scope: scope, vault: vault, lineage: copy.lineage) { return try await finish(host, scope: scope, vault: vault) }
        }
        throw ICloudProblem.busy
    }

    /// Saves the ledger before the record of what was agreed. If the app stops in
    /// between, the merge simply runs again. The other order could undo an edit.
    private func adopt(_ merged: Ledger, _ copy: ICloudCopy, _ host: any ICloudLedgerHost, cloud: Ledger? = nil) throws {
        if !host.ledgerIsReadable || merged != snapshot(host) { try host.saveFromICloud(ICloudLedger.personalize(merged, from: host.ledger)) }
        // Check photos again if this phone still uses one that iCloud's ledger had dropped.
        state.files.formIntersection((cloud ?? merged).attachmentNames)
        state.base = cloud ?? merged; state.lineage = copy.lineage; state.receipt = copy.receipt; state.pending = nil
        lastSaved = copy.receipt.savedAt
        try persist(host)
    }

    /// Photos go first, so iCloud never holds a ledger that points to a missing photo.
    /// Returns false when there is more to do.
    private func upload(_ host: any ICloudLedgerHost, scope: String, vault: any ICloudVault, lineage: String) async throws -> Bool {
        let outgoing = snapshot(host)
        let names = outgoing.attachmentNames
        if !names.isSubset(of: state.files) {
            let missing = try await vault.missingFiles(names, scope: scope).filter { FileManager.default.fileExists(atPath: host.attachmentURL($0).path) }.sorted()
            for (index, name) in missing.enumerated() {
                try stillWanted(host, scope)
                filesLeft = missing.count - index
                try await vault.upload(host.attachmentURL(name), name: name, scope: scope)
            }
            filesLeft = 0
            try stillWanted(host, scope)
            state.files.formUnion(names)
        }
        state.pending = Pending(ledger: outgoing, lineage: lineage)
        try persist(host)
        let receipt: ICloudReceipt
        do { receipt = try await vault.save(try Self.pack(outgoing), format: ICloudLedger.format, lineage: lineage, replacing: state.receipt, scope: scope) }
        catch ICloudProblem.changed { return false }
        // Record what iCloud holds even if saving was switched off meanwhile.
        state.base = outgoing; state.lineage = lineage; state.receipt = receipt; state.pending = nil
        lastSaved = receipt.savedAt
        if host.allowsICloudChanges, host.iCloudScope == scope { try persist(host) }
        try stillWanted(host, scope)
        return snapshot(host) == outgoing
    }

    /// Tidies up photos nobody uses any more and fetches ones this phone doesn't have.
    private func finish(_ host: any ICloudLedgerHost, scope: String, vault: any ICloudVault) async throws -> Status {
        let names = snapshot(host).attachmentNames
        let unused = state.files.subtracting(names)
        if !unused.isEmpty {
            try await vault.deleteFiles(unused, scope: scope)
            try stillWanted(host, scope)
            state.files.subtract(unused); try persist(host)
        }
        let wanted = names.subtracting(unavailableFiles).filter { !FileManager.default.fileExists(atPath: host.attachmentURL($0).path) }.sorted()
        for (index, name) in wanted.enumerated() {
            filesLeft = wanted.count - index
            if try await !vault.download(name, to: host.attachmentURL(name), scope: scope) { unavailableFiles.insert(name) }
            try stillWanted(host, scope)
        }
        filesLeft = 0
        return .saved
    }

    // MARK: Files on this phone

    private func stateURL(_ host: any ICloudLedgerHost) -> URL { host.root.appending(path: "icloud-sync.json") }
    func load(_ host: any ICloudLedgerHost) {
        guard !loaded else { return }
        loaded = true
        // An unreadable file means asking before anything is replaced, never guessing.
        if let data = try? Data(contentsOf: stateURL(host)), let saved = try? JSONDecoder.tender.decode(State.self, from: data) { state = saved }
        choice = state.choice; lastSaved = state.receipt?.savedAt
    }
    private func persist(_ host: any ICloudLedgerHost) throws {
        try JSONEncoder.tender.encode(state).write(to: stateURL(host), options: [.atomic, .completeFileProtection])
    }
    static let keptCopyPrefix = "before-icloud-"
    private func keepCopy(_ ledger: Ledger, _ host: any ICloudLedgerHost) throws {
        try JSONEncoder.tender.encode(ledger).write(to: host.root.appending(path: Self.keptCopyPrefix + UUID().uuidString + ".json"), options: [.atomic, .completeFileProtection])
    }
    static func pack(_ ledger: Ledger) throws -> Data { try (JSONEncoder.tender.encode(ledger) as NSData).compressed(using: .zlib) as Data }
    static func unpack(_ data: Data) -> Ledger? {
        guard let json = try? (data as NSData).decompressed(using: .zlib) as Data else { return nil }
        return try? JSONDecoder.tender.decode(Ledger.self, from: json).validated()
    }
}

extension LedgerStore: ICloudLedgerHost {
    var iCloudScope: String? { hasLoaded && isAccountLedger && isSignedInAccount && !ledger.isDemo ? accountScope : nil }
    var allowsICloudChanges: Bool { !bankMaintenance }
    var ledgerIsReadable: Bool { storageHealthy }
    func saveFromICloud(_ next: Ledger) throws {
        let next = try next.validated()
        let file = root.appending(path: "ledger.json")
        if !storageHealthy, FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.copyItem(at: file, to: root.appending(path: "unreadable-\(UUID().uuidString).json"))
        }
        try JSONEncoder.tender.encode(next).write(to: file, options: [.atomic, .completeFileProtection])
        ledger = next; storageHealthy = true
        scheduleCloudSync()
        Task { await refreshReminders() }
    }
}
