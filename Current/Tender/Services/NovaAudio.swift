import AVFoundation
import Observation

@MainActor
protocol NovaRecognition: AnyObject {
    var text: String { get }
    var message: String? { get }
    var recording: Bool { get }
    var finishing: Bool { get }
    func startCapture() async
    func clearTranscript()
    func finish()
    func stop()
}

extension ShoppingSpeech: NovaRecognition {
    func startCapture() async { await start(singlePhrase: true) }
    func clearTranscript() { text = ""; message = nil }
}

enum NovaSpeechRate: String, CaseIterable, Identifiable {
    case slower = "Slower"
    case normal = "Normal"
    case faster = "Faster"

    var id: Self { self }

    var value: Float {
        switch self {
        case .slower: AVSpeechUtteranceDefaultSpeechRate * 0.8
        case .normal: AVSpeechUtteranceDefaultSpeechRate
        case .faster: AVSpeechUtteranceDefaultSpeechRate * 1.2
        }
    }
}

@MainActor
protocol NovaSpeaking: AnyObject {
    var isSpeaking: Bool { get }
    var message: String? { get }
    func play(_ text: String, rate: NovaSpeechRate, voice: String?)
    func stop()
}

/// Tracks which utterance owns playback when synthesizer callbacks arrive out of order.
@MainActor
final class NovaPlaybackLease {
    private var current: ObjectIdentifier?
    func begin(_ utterance: ObjectIdentifier) { current = utterance }
    func end() { current = nil }
    func end(ifCurrent utterance: ObjectIdentifier) -> Bool {
        guard current == utterance else { return false }
        end()
        return true
    }
}

@MainActor @Observable
final class NovaSpeaker: NSObject, NovaSpeaking, AVSpeechSynthesizerDelegate {
    private(set) var isSpeaking = false
    private(set) var message: String?
    private let synthesizer = AVSpeechSynthesizer()
    private let lease = NovaPlaybackLease()
    private var audioActive = false

    override init() {
        super.init()
        synthesizer.usesApplicationAudioSession = true
        synthesizer.delegate = self
    }

    func play(_ text: String, rate: NovaSpeechRate, voice: String?) {
        stop()
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try session.setActive(true)
            audioActive = true
            let utterance = AVSpeechUtterance(string: text)
            utterance.rate = rate.value
            if let voice { utterance.voice = AVSpeechSynthesisVoice(identifier: voice) }
            lease.begin(ObjectIdentifier(utterance))
            isSpeaking = true
            synthesizer.speak(utterance)
        } catch {
            message = "Audio couldn’t start. You can read the reply in the conversation."
        }
    }

    func stop() {
        lease.end()
        synthesizer.stopSpeaking(at: .immediate)
        message = nil
        releaseSession()
    }

    private func releaseSession() {
        isSpeaking = false
        guard audioActive else { return }
        audioActive = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        completed(utterance)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        completed(utterance)
    }

    nonisolated private func completed(_ utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, self.lease.end(ifCurrent: ObjectIdentifier(utterance)) else { return }
            self.releaseSession()
        }
    }
}

@MainActor @Observable
final class NovaAudio {
    private let recognition: any NovaRecognition
    private let speaker: any NovaSpeaking
    private var startupID: UUID?
    private(set) var isStarting = false
    var isListening: Bool { recognition.recording }
    var isCapturing: Bool { isStarting || isListening || recognition.finishing }
    var isSpeaking: Bool { speaker.isSpeaking }
    var transcript: String { recognition.text }
    var message: String? { isCapturing ? nil : recognition.message ?? speaker.message }

    init(recognition: any NovaRecognition, speaker: any NovaSpeaking) {
        self.recognition = recognition
        self.speaker = speaker
    }

    convenience init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-testing") {
            self.init(recognition: NovaFixtureRecognition(), speaker: NovaFixtureSpeaker())
            return
        }
        #endif
        self.init(recognition: ShoppingSpeech(), speaker: NovaSpeaker())
    }

    func startCapture() async {
        guard !isCapturing else { return }
        speaker.stop()
        let id = UUID()
        startupID = id
        isStarting = true
        await recognition.startCapture()
        guard startupID == id else { return }
        startupID = nil
        isStarting = false
    }

    func finishCapture() { recognition.finish() }

    func play(_ text: String, rate: NovaSpeechRate = .normal, voice: String? = nil) {
        guard !isCapturing, !text.isEmpty else { return }
        speaker.play(text, rate: rate, voice: voice)
    }

    func stopSpeaking() { speaker.stop() }
    func clearTranscript() { recognition.clearTranscript() }

    func stop() {
        startupID = nil
        isStarting = false
        recognition.stop()
        speaker.stop()
    }
}

#if DEBUG
@MainActor @Observable
private final class NovaFixtureRecognition: NovaRecognition {
    let text = ""
    let message: String? = nil
    var recording = false
    let finishing = false
    func startCapture() async { recording = true }
    func clearTranscript() {}
    func finish() { recording = false }
    func stop() { recording = false }
}

@MainActor @Observable
private final class NovaFixtureSpeaker: NovaSpeaking {
    var isSpeaking = false
    let message: String? = nil
    func play(_ text: String, rate: NovaSpeechRate, voice: String?) { isSpeaking = true }
    func stop() { isSpeaking = false }
}
#endif
