import SwiftUI
import Speech
import AVFoundation
import os

@MainActor @Observable
final class ShoppingSpeech {
    var text = ""
    private(set) var alternatives: [String] = []
    var message: String?
    var recording = false
    private(set) var finishing = false
    private var microphone: SpeechMicrophone?
    private var task: SFSpeechRecognitionTask?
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
        text = existingText.trimmingCharacters(in: .whitespacesAndNewlines)
        alternatives = []
        message = nil
        await begin(recognizer, context: Array(context.prefix(100)), singlePhrase: singlePhrase)
    }
    private func begin(_ recognizer: SFSpeechRecognizer, context: [String], singlePhrase: Bool) async {
        let generation = self.generation
        let capture = SpeechMicrophone()
        microphone = capture
        do {
            let request = try await capture.start(context: context, singlePhrase: singlePhrase)
            guard self.generation == generation else { return }
            guard !Task.isCancelled else { stop(); return }
            recording = true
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
                        await self.begin(recognizer, context: context, singlePhrase: false)
                    } else if error != nil {
                        TenderTrace.point(.speech, outcome: .failed)
                        self.stop()
                        self.message = singlePhrase
                            ? "Dictation paused. Your words are kept; review them before sending or try again."
                            : "Dictation paused. Your words are kept; tap the microphone to continue."
                    }
                }
            }
        } catch {
            guard self.generation == generation else { return }
            stop()
            message = "Couldn’t start the microphone. Your text is kept; try typing or dictate again."
        }
    }
    private func endCapture() {
        microphone?.stop()
        microphone = nil
        task?.cancel()
        task = nil
    }
    func finish() {
        guard recording, !finishing else { return }
        finishing = true
        recording = false
        microphone?.finish()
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
    }
}

// A single FIFO orders hardware startup and shutdown, even if Nova is closed
// and immediately reopened. Engine and tap state are confined to this queue.
enum SpeechHardware {
    static let queue = DispatchQueue(label: "com.sean.tender.speech", qos: .userInitiated)
    private static let silentUntil = OSAllocatedUnfairLock(initialState: TimeInterval(0))
    /// Replaces the next moment of microphone sound with silence.
    static func silenceInput(for seconds: TimeInterval) {
        let end = ProcessInfo.processInfo.systemUptime + seconds
        silentUntil.withLock { $0 = max($0, end) }
    }
    static var inputIsSilenced: Bool { silentUntil.withLock { ProcessInfo.processInfo.systemUptime < $0 } }
}

private final class SpeechMicrophone: @unchecked Sendable {
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var active = false

    func start(context: [String], singlePhrase: Bool) async throws -> SFSpeechAudioBufferRecognitionRequest {
        try await withCheckedThrowingContinuation { continuation in
            SpeechHardware.queue.async { [self] in
                do {
                    let session = AVAudioSession.sharedInstance()
                    try session.setCategory(.playAndRecord, mode: .measurement, options: .duckOthers)
                    // iOS otherwise mutes haptics for as long as the microphone is on.
                    try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
                    try session.setActive(true)
                    active = true
                    let request = SFSpeechAudioBufferRecognitionRequest()
                    request.requiresOnDeviceRecognition = true
                    request.shouldReportPartialResults = true
                    request.taskHint = singlePhrase ? .search : .dictation
                    request.contextualStrings = context
                    request.addsPunctuation = false
                    let engine = AVAudioEngine()
                    let node = engine.inputNode
                    let format = node.outputFormat(forBus: 0)
                    guard format.sampleRate > 0, format.channelCount > 0 else {
                        throw CocoaError(.featureUnsupported)
                    }
                    node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                        if SpeechHardware.inputIsSilenced {
                            for channel in UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList) {
                                if let samples = channel.mData { memset(samples, 0, Int(channel.mDataByteSize)) }
                            }
                        }
                        request.append(buffer)
                    }
                    self.engine = engine
                    self.request = request
                    engine.prepare()
                    try engine.start()
                    continuation.resume(returning: request)
                } catch {
                    release()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func endInput() {
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        request?.endAudio()
        request = nil
    }

    private func release() {
        endInput()
        if active {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            active = false
        }
    }

    func finish() { SpeechHardware.queue.async { self.endInput() } }
    func stop() { SpeechHardware.queue.async { self.release() } }
}
