import XCTest
@testable import Tender

final class TenderTraceTests: XCTestCase {
    func testTraceRotatesAndKeepsEachRetainedRecordReadable() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let writer = TenderTraceWriter(directory: directory, byteLimit: 350)
        for timestamp in 1...6 {
            try writer.append(TenderTraceEvent(timestampMs: Int64(timestamp), launchID: UUID(), operation: .ledgerWrite,
                                               phase: .end, outcome: .success, durationMs: 12))
        }
        let decoder = JSONDecoder()
        let records = try ["previous.jsonl", "events.jsonl"].flatMap { name in
            try Data(contentsOf: directory.appending(path: name)).split(separator: 10).map {
                try decoder.decode(TenderTraceEvent.self, from: Data($0))
            }
        }
        XCTAssertEqual(records.last?.timestampMs, 6)
        XCTAssertLessThan(records.count, 6)
        XCTAssertGreaterThan(records.count, 1)
        XCTAssertTrue(records.allSatisfy { $0.operation == .ledgerWrite && $0.durationMs == 12 })
    }
}
