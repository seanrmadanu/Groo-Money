import Foundation
import OSLog

enum TenderTraceOperation: String, Codable, Sendable {
    case launch = "app.launch", active = "app.active", inactive = "app.inactive", background = "app.background"
    case screen = "ui.screen", touch = "ui.touch", primaryAction = "ui.primary_action", alert = "ui.error_alert"
    case mainDelay = "performance.main_loop_delay"
    case accountRestore = "auth.restore", accountRefresh = "auth.refresh", accountRetry = "auth.retry"
    case authHTTP = "http.firebase", googleHTTP = "http.google_oauth", bankHTTP = "http.bank"
    case cloudHTTP = "http.cloud", gmailHTTP = "http.gmail"
    case ledgerLoad = "ledger.load", homeReady = "ledger.prepare_home", ledgerWrite = "ledger.save"
    case validation = "ledger.validate", diskWrite = "ledger.disk_write"
    case bankSync = "bank.sync", bankLink = "bank.link"
    case cloudSync = "cloud.sync", cloudMerge = "cloud.merge", cloudRetry = "cloud.retry"
    case gmailConnect = "gmail.connect", gmailScan = "gmail.scan"
    case receiptOCR = "receipt.ocr", attachmentWrite = "attachment.save", photoPrepare = "photo.prepare", photoCrop = "photo.crop"
    case backupExport = "backup.export", backupRestore = "backup.restore", dataErase = "ledger.erase"
    case reminders = "reminders.refresh", speech = "shopping.speech", report = "report.calculate"
}

enum TenderTraceOutcome: String, Codable, Sendable {
    case success, failed, cancelled, skipped, offline, conflict, rejected
}

struct TenderTraceEvent: Codable, Sendable {
    enum Phase: String, Codable, Sendable { case point, start, end }
    var timestampMs: Int64
    var launchID: UUID
    var operation: TenderTraceOperation
    var phase: Phase
    var spanID: UUID? = nil
    var outcome: TenderTraceOutcome? = nil
    var durationMs: Double? = nil
    var httpStatus: Int? = nil
    var networkError: Int? = nil
    var source: String? = nil
    var line: UInt? = nil
}

enum TenderTrace {
    #if DEBUG
    static let enabled = !ProcessInfo.processInfo.arguments.contains("--ui-testing")
    private static let streamLive = ProcessInfo.processInfo.arguments.contains("--tender-live-trace")
    private static let launchID = UUID()
    private static let queue = DispatchQueue(label: "com.sean.tender.trace", qos: .utility)
    private static let log = Logger(subsystem: "com.sean.tender", category: "Trace")
    private static let liveEncoder = JSONEncoder()
    private static let writer = TenderTraceWriter(directory: .cachesDirectory.appending(path: "TenderTrace"))
    #else
    static let enabled = false
    #endif

    struct Span: Sendable {
        fileprivate var operation: TenderTraceOperation
        fileprivate var id: UUID? = nil
        fileprivate var started: DispatchTime? = nil
        fileprivate var source: String? = nil
        fileprivate var line: UInt? = nil

        func end(_ outcome: TenderTraceOutcome = .success, httpStatus: Int? = nil, networkError: Int? = nil) {
            #if DEBUG
            guard let id, let started else { return }
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000
            TenderTrace.record(operation, .end, spanID: id, outcome: outcome, durationMs: elapsed,
                               httpStatus: httpStatus, networkError: networkError, source: source, line: line)
            #endif
        }
    }

    static func begin(_ operation: TenderTraceOperation, source: StaticString = #fileID, line: UInt = #line) -> Span {
        #if DEBUG
        if enabled {
            let started = DispatchTime.now(), id = UUID(), file = String(describing: source)
            record(operation, .start, spanID: id, source: file, line: line)
            return Span(operation: operation, id: id, started: started, source: file, line: line)
        }
        #endif
        return Span(operation: operation)
    }

    static func point(_ operation: TenderTraceOperation, outcome: TenderTraceOutcome? = nil,
                      durationMs: Double? = nil, source: StaticString = #fileID, line: UInt = #line) {
        #if DEBUG
        guard enabled else { return }
        record(operation, .point, outcome: outcome, durationMs: durationMs, source: String(describing: source), line: line)
        #endif
    }

    static func measure<T>(_ operation: TenderTraceOperation, source: StaticString = #fileID, line: UInt = #line,
                           _ perform: () throws -> T) rethrows -> T {
        guard enabled else { return try perform() }
        let span = begin(operation, source: source, line: line)
        do {
            let result = try perform()
            span.end()
            return result
        } catch {
            span.end(.failed)
            throw error
        }
    }

    static func data(for request: URLRequest, in session: URLSession, operation: TenderTraceOperation,
                     source: StaticString = #fileID, line: UInt = #line) async throws -> (Data, URLResponse) {
        guard enabled else { return try await session.data(for: request) }
        let span = begin(operation, source: source, line: line)
        do {
            let result = try await session.data(for: request)
            let status = (result.1 as? HTTPURLResponse)?.statusCode
            span.end(status.map { (200..<300).contains($0) } == true ? .success : .failed, httpStatus: status)
            return result
        } catch {
            let code = (error as? URLError)?.code
            let outcome: TenderTraceOutcome
            if Task.isCancelled || error is CancellationError || code == .cancelled { outcome = .cancelled }
            else if code == .notConnectedToInternet || code == .networkConnectionLost { outcome = .offline }
            else { outcome = .failed }
            span.end(outcome, networkError: code?.rawValue)
            throw error
        }
    }

    #if DEBUG
    private static func record(_ operation: TenderTraceOperation, _ phase: TenderTraceEvent.Phase, spanID: UUID? = nil,
                               outcome: TenderTraceOutcome? = nil, durationMs: Double? = nil, httpStatus: Int? = nil,
                               networkError: Int? = nil, source: String? = nil, line: UInt? = nil) {
        let event = TenderTraceEvent(timestampMs: Int64(Date().timeIntervalSince1970 * 1_000), launchID: launchID,
                                     operation: operation, phase: phase, spanID: spanID, outcome: outcome,
                                     durationMs: durationMs, httpStatus: httpStatus, networkError: networkError,
                                     source: source, line: line)
        queue.async {
            do { try writer.append(event) }
            catch { log.error("Could not write the local Tender trace.") }
            if streamLive {
                do {
                    var line = Data("TENDER_TRACE ".utf8)
                    line.append(try liveEncoder.encode(event))
                    line.append(10)
                    try FileHandle.standardOutput.write(contentsOf: line)
                } catch { log.error("Could not send a live Tender trace event.") }
            }
        }
    }
    #endif
}

/// The recorder calls this writer exclusively on its serial queue.
final class TenderTraceWriter: @unchecked Sendable {
    private let directory: URL
    private let byteLimit: Int
    private let encoder = JSONEncoder()
    private var handle: FileHandle?
    private var bytes = 0

    init(directory: URL, byteLimit: Int = 4 * 1024 * 1024) {
        self.directory = directory
        self.byteLimit = byteLimit
    }

    deinit { try? handle?.close() }

    func append(_ event: TenderTraceEvent) throws {
        var record = try encoder.encode(event)
        record.append(10)
        let current = directory.appending(path: "events.jsonl")
        let previous = directory.appending(path: "previous.jsonl")
        let files = FileManager.default
        if handle == nil { try open(current) }
        if bytes > 0 && bytes + record.count > byteLimit {
            try handle?.close()
            handle = nil
            if files.fileExists(atPath: previous.path) { try files.removeItem(at: previous) }
            try files.moveItem(at: current, to: previous)
            try open(current)
        }
        guard let handle else { throw CocoaError(.fileWriteUnknown) }
        do {
            try handle.write(contentsOf: record)
            bytes += record.count
        } catch {
            try? handle.close()
            self.handle = nil
            throw error
        }
    }

    private func open(_ file: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        if !files.fileExists(atPath: file.path) {
            try Data().write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        let newHandle = try FileHandle(forUpdating: file)
        let size = try newHandle.seekToEnd()
        // A process killed mid-write may leave an incomplete final record.
        if size > 0 {
            try newHandle.seek(toOffset: size - 1)
            if try newHandle.read(upToCount: 1)?.first != 10 { try newHandle.write(contentsOf: Data([10])) }
        }
        bytes = Int(try newHandle.seekToEnd())
        handle = newHandle
    }
}
