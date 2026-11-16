import SwiftUI
import Speech
import AVFoundation

@MainActor @Observable
final class ShoppingSpeech {
    var text = ""
    private(set) var alternatives: [String] = []
    var message: String?
    var recording = false
    private(set) var finishing = false
    private var engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var hasTap = false
    private var audioActive = false
    private var generation = UUID()
    private var startingID: UUID?
    private var finishTimeout: Task<Void, Never>?
    func start(appendingTo existingText: String = "", context: [String] = [], singlePhrase: Bool = false) async {
        guard !recording, startingID == nil, !finishing else { return }
        let trace = TenderTrace.begin(.speech)
        defer { trace.end(recording ? .success : .failed) }
        let permissionGeneration = generation
        startingID = permissionGeneration
        defer { if startingID == permissionGeneration { startingID = nil } }
        let permission = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard generation == permissionGeneration else { return }
        let microphoneAllowed = permission == .authorized ? await AVCaptureDevice.requestAccess(for: .audio) : false
        guard generation == permissionGeneration else { return }
        guard microphoneAllowed else {
            message = "Enable microphone and speech access in iPhone Settings, or type your details."; return
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            message = "On-device speech is unavailable. Type your details or use keyboard dictation."; return
        }
        stop()
        text = existingText.trimmingCharacters(in: .whitespacesAndNewlines)
        alternatives = []
        message = nil
        begin(recognizer, context: Array(context.prefix(100)), singlePhrase: singlePhrase)
    }
    private func begin(_ recognizer: SFSpeechRecognizer, context: [String], singlePhrase: Bool) {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .measurement, options: .duckOthers)
            try AVAudioSession.sharedInstance().setActive(true)
            audioActive = true
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = true; request.shouldReportPartialResults = true
            request.taskHint = singlePhrase ? .search : .dictation
            request.contextualStrings = context
            request.addsPunctuation = false
            self.request = request
            let node = engine.inputNode
            let format = node.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw CocoaError(.featureUnsupported) }
            node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
            hasTap = true; engine.prepare(); try engine.start(); recording = true
            let generation = self.generation
            // New recognition tasks and post-pause utterances append to the
            // committed transcript. Revisions within an utterance replace only it.
            var committed = text
            var partial = ""
            var firstTimestamp: TimeInterval?
            var previousEnd: TimeInterval = 0
            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                Task { @MainActor in
                    guard let self, self.generation == generation else { return }
                    if let result {
                        let transcription = result.bestTranscription
                        if let first = transcription.segments.first?.timestamp {
                            if !singlePhrase, let previous = firstTimestamp, first > previous + 0.1, first >= previousEnd - 0.05, !partial.isEmpty {
                                committed = [committed, partial].filter { !$0.isEmpty }.joined(separator: " ")
                            }
                            firstTimestamp = first
                        }
                        if let last = transcription.segments.last { previousEnd = last.timestamp + last.duration }
                        partial = transcription.formattedString
                        self.text = [committed, partial].filter { !$0.isEmpty }.joined(separator: " ")
                    }
                    if result?.isFinal == true && error == nil {
                        if singlePhrase || self.finishing {
                            self.alternatives = result?.transcriptions.prefix(8).map(\.formattedString) ?? []
                            self.stop()
                            return
                        }
                        // Speech may finalize on a pause. Keep listening until the
                        // user taps stop; carry the completed words into the next task.
                        self.endCapture()
                        self.generation = UUID()
                        self.begin(recognizer, context: context, singlePhrase: false)
                    } else if error != nil {
                        TenderTrace.point(.speech, outcome: .failed)
                        self.stop()
                        self.message = "Dictation paused. Your words are kept; tap the microphone to continue."
                    }
                }
            }
        } catch { stop(); message = "Couldn’t start the microphone. Your text is kept; try typing or dictate again." }
    }
    private func endCapture() {
        engine.stop()
        if hasTap { engine.inputNode.removeTap(onBus: 0); hasTap = false }
        request?.endAudio(); task?.cancel(); task = nil; request = nil
    }
    func finish() {
        guard recording, !finishing else { return }
        finishing = true
        recording = false
        engine.stop()
        if hasTap { engine.inputNode.removeTap(onBus: 0); hasTap = false }
        request?.endAudio()
        task?.finish()
        finishTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            self?.stop()
        }
    }
    func stop() {
        startingID = nil
        generation = UUID()
        finishTimeout?.cancel(); finishTimeout = nil
        endCapture(); recording = false; finishing = false
        if audioActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            audioActive = false
        }
    }
}
