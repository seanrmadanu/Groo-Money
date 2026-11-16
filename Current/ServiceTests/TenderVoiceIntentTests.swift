import AppIntents
import XCTest
@testable import Tender

@MainActor
final class TenderVoiceIntentTests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        TenderVoiceRequest.shared.clear()
    }

    override func tearDown() async throws {
        TenderVoiceRequest.shared.clear()
        try await super.tearDown()
    }

    func testOpenVoiceIntentQueuesAnEmptyCaptureOnce() async throws {
        _ = try await OpenTenderVoiceIntent().perform()
        let request = try XCTUnwrap(TenderVoiceRequest.shared.take())
        XCTAssertEqual(request.text, "")
        XCTAssertFalse(request.startsListening)
        XCTAssertNil(TenderVoiceRequest.shared.take())
    }

    func testWakeNovaQueuesListeningWithoutACommand() async throws {
        _ = try await WakeNovaIntent().perform()
        let request = try XCTUnwrap(TenderVoiceRequest.shared.take())
        XCTAssertTrue(request.startsListening)
        XCTAssertTrue(request.text.isEmpty)
        XCTAssertNil(TenderVoiceRequest.shared.take())
    }

    func testColdCommandSendsTranscriptForReview() async throws {
        // The host app can finish loading its fixture ledger after test setup.
        // Use a fresh handoff to exercise cold startup deterministically.
        let intent = RunTenderCommandIntent()
        intent.command = "Add two oat milks to groceries"
        let request = TenderVoiceRequest()
        _ = try await intent.run(using: request)
        XCTAssertEqual(request.take()?.text, intent.command)
        XCTAssertNil(request.pending)
    }

    func testScreenIntentRoutesThroughVoiceNavigation() async throws {
        let intent = OpenTenderScreenIntent()
        intent.screen = .groceries
        _ = try await intent.perform()
        let text = try XCTUnwrap(TenderVoiceRequest.shared.take()?.text)
        XCTAssertEqual(try VoiceCommand.parse(text), .open(.groceries))
    }
}
