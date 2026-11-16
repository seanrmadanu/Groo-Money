import XCTest
@testable import Tender

@MainActor
final class ShoppingSpeechTests: XCTestCase {
    func testStartWhileRecordingPreservesStateWithoutRequestingPermissions() async {
        let speech = ShoppingSpeech()
        speech.text = "Two cartons of milk"
        speech.message = "Existing status"
        speech.recording = true
        await speech.start(appendingTo: "This must not replace the transcript")
        XCTAssertTrue(speech.recording)
        XCTAssertEqual(speech.text, "Two cartons of milk")
        XCTAssertEqual(speech.message, "Existing status")
    }

    func testStopIsIdempotentAndPreservesTranscript() {
        let speech = ShoppingSpeech()
        speech.text = "Eggs and yogurt"
        speech.message = "Existing status"
        speech.recording = true
        speech.stop()
        XCTAssertFalse(speech.recording)
        speech.stop()
        XCTAssertFalse(speech.recording)
        XCTAssertEqual(speech.text, "Eggs and yogurt")
        XCTAssertEqual(speech.message, "Existing status")
    }
}
