import XCTest
@testable import Tender

@MainActor
final class NovaAudioTests: XCTestCase {
    func testPermissionStartupStopsSpeechAndBlocksReplay() async {
        let recognition = Recognition()
        let speaker = Speaker()
        let audio = NovaAudio(recognition: recognition, speaker: speaker)
        audio.play("First")
        let capture = Task { await audio.startCapture() }
        while !recognition.isStarting { await Task.yield() }

        XCTAssertFalse(speaker.isSpeaking)
        XCTAssertTrue(audio.isStarting)
        audio.play("Skip this")
        XCTAssertEqual(speaker.played, ["First"])

        recognition.completePermission()
        await capture.value
        XCTAssertTrue(audio.isListening)
        audio.play("Also skip this")
        XCTAssertEqual(speaker.played, ["First"])
        audio.finishCapture()
        audio.play("After finishing")
        XCTAssertEqual(speaker.played, ["First", "After finishing"])
    }

    func testStoppingInvalidatesPendingPermissionAndRecognitionCallbacks() async {
        let recognition = Recognition()
        let speaker = Speaker()
        let audio = NovaAudio(recognition: recognition, speaker: speaker)
        let capture = Task { await audio.startCapture() }
        while !recognition.isStarting { await Task.yield() }

        audio.stop()
        recognition.completePermission()
        await capture.value
        XCTAssertFalse(audio.isStarting)
        XCTAssertFalse(audio.isListening)
        audio.play("New request")
        XCTAssertEqual(speaker.played, ["New request"])
    }

    func testFinalRecognitionStillBlocksPlaybackAndSecondCapture() async {
        let recognition = Recognition()
        let speaker = Speaker()
        let audio = NovaAudio(recognition: recognition, speaker: speaker)
        recognition.finishing = true
        recognition.text = "Partial request"
        XCTAssertTrue(audio.isCapturing)
        audio.play("Do not interrupt final recognition")
        await audio.startCapture()
        XCTAssertFalse(recognition.isStarting)
        XCTAssertTrue(speaker.played.isEmpty)
        audio.stop()
        XCTAssertFalse(audio.isCapturing)
        XCTAssertEqual(audio.transcript, "Partial request")
    }

    func testRecognitionErrorRemainsAvailableWithPartialTranscript() {
        let recognition = Recognition()
        let audio = NovaAudio(recognition: recognition, speaker: Speaker())
        recognition.text = "Add two"
        recognition.message = "Recognition failed"
        XCTAssertEqual(audio.transcript, "Add two")
        XCTAssertEqual(audio.message, "Recognition failed")
        audio.clearTranscript()
        XCTAssertTrue(audio.transcript.isEmpty)
        XCTAssertNil(audio.message)
    }

    func testOldUtteranceCannotReleaseNewPlayback() {
        let lease = NovaPlaybackLease()
        let old = NSObject()
        lease.begin(ObjectIdentifier(old))
        lease.end()
        let new = NSObject()
        lease.begin(ObjectIdentifier(new))
        XCTAssertFalse(lease.end(ifCurrent: ObjectIdentifier(old)))
        XCTAssertTrue(lease.end(ifCurrent: ObjectIdentifier(new)))
    }

    private final class Recognition: NovaRecognition {
        var text = ""
        var message: String?
        var recording = false
        var finishing = false
        var isStarting: Bool { permission != nil }
        private var permission: CheckedContinuation<Void, Never>?
        private var cancelled = false

        func startCapture() async {
            cancelled = false
            await withCheckedContinuation { permission = $0 }
            if !cancelled { recording = true }
        }
        func completePermission() {
            permission?.resume()
            permission = nil
        }
        func clearTranscript() { text = ""; message = nil }
        func finish() { recording = false }
        func stop() { cancelled = true; recording = false; finishing = false }
    }

    private final class Speaker: NovaSpeaking {
        var isSpeaking = false
        var played: [String] = []
        var message: String?
        func play(_ text: String, rate: NovaSpeechRate, voice: String?) {
            played.append(text)
            isSpeaking = true
        }
        func stop() { isSpeaking = false }
    }
}
