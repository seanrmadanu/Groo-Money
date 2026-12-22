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
    @ObservationIgnored private lazy var synthesizer: AVSpeechSynthesizer = {
        let speaker = AVSpeechSynthesizer()
        speaker.usesApplicationAudioSession = true
        speaker.delegate = self
        return speaker
    }()
    private let lease = NovaPlaybackLease()
    private var playbackID: UUID?

    nonisolated private static let defaultVoice: AVSpeechSynthesisVoice? = {
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "en-US" }
        return voices.first { $0.quality == .premium }
            ?? voices.first { $0.quality == .enhanced }
            ?? AVSpeechSynthesisVoice(language: "en-US")
    }()

    func play(_ text: String, rate: NovaSpeechRate, voice: String?) {
        stop()
        let id = UUID()
        playbackID = id
        isSpeaking = true
        // Queue behind any microphone teardown. A stop during setup invalidates
        // this request before it can enqueue an utterance.
        SpeechHardware.queue.async { [weak self] in
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
                try session.setActive(true)
                let selected = voice.flatMap { AVSpeechSynthesisVoice(identifier: $0) }
                    ?? Self.defaultVoice
                Task { @MainActor [weak self] in
                    guard let self, self.playbackID == id else { return }
                    let utterance = AVSpeechUtterance(string: text)
                    utterance.rate = rate.value
                    utterance.voice = selected
                    self.lease.begin(ObjectIdentifier(utterance))
                    self.synthesizer.speak(utterance)
                }
            } catch {
                Task { @MainActor [weak self] in
                    guard let self, self.playbackID == id else { return }
                    self.releaseSession()
                    self.message = "Audio couldn’t start. You can read the reply in the conversation."
                }
            }
        }
    }

    func stop() {
        lease.end()
        if isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        message = nil
        releaseSession()
    }

    private func releaseSession() {
        isSpeaking = false
        guard playbackID != nil else { return }
        playbackID = nil
        SpeechHardware.queue.async {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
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
    var text = ""
    var message: String?
    var recording = false
    let finishing = false
    func startCapture() async { recording = true }
    func clearTranscript() { text = ""; message = nil }
    func finish() {
        if ProcessInfo.processInfo.arguments.contains("--nova-partial-error-test") {
            text = "Add two oat milks to groceries"
            message = "Dictation paused. Review your words before sending."
        }
        recording = false
    }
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
