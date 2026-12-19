import AVFoundation
import Speech

/// Listens to the microphone and turns speech into utterances with Apple Speech, on-device when
/// the phone supports it. Free, and nothing leaves the phone when recognition is on-device.
///
/// Keeping the microphone open is also what lets Stardive keep working in the background while
/// it drives other apps (the `audio` background mode).
@MainActor
final class Listener {
    enum Failure: LocalizedError {
        case microphoneDenied, speechDenied, unavailable, noInput

        var errorDescription: String? {
            switch self {
            case .microphoneDenied: "Microphone access is off. Turn it on in Settings › Stardive."
            case .speechDenied: "Speech Recognition is off. Turn it on in Settings › Stardive."
            case .unavailable: "Speech recognition isn't available for this language right now."
            case .noInput: "No microphone input is available."
            }
        }
    }

    /// The words so far of the utterance in progress.
    var onPartial: ((String) -> Void)?
    /// A finished utterance.
    var onUtterance: ((String) -> Void)?

    /// Seconds without new words that end an utterance.
    var pause: TimeInterval = 1.0
    /// Microphone level from 0 to 1, for the meter.
    var level: Float { feed.level }
    private(set) var isRunning = false

    private let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let engine = AVAudioEngine()
    private let feed = AudioFeed()
    private var task: SFSpeechRecognitionTask?
    private var transcript = ""
    private var endTimer: Timer?
    private var generation = 0

    static func requestPermissions() async throws {
        guard await AVAudioApplication.requestRecordPermission() else { throw Failure.microphoneDenied }
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard status == .authorized else { throw Failure.speechDenied }
    }

    func start() throws {
        guard !isRunning else { return }
        guard let recognizer, recognizer.isAvailable else { throw Failure.unavailable }
        let session = AVAudioSession.sharedInstance()
        // Mixing keeps other apps' sound playing while Stardive listens.
        try session.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker])
        try session.setActive(true)

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.noInput }
        Self.installTap(on: input, format: format, feed: feed)
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw error
        }
        isRunning = true
        beginRecognition()
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        endTimer?.invalidate()
        endTimer = nil
        endRecognition()
        transcript = ""
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - Recognition

    private func beginRecognition() {
        guard isRunning, let recognizer else { return }
        generation += 1
        let current = generation
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = false
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        feed.setRequest(request)
        task = Self.recognize(request, with: recognizer) { [weak self] text, isFinal, failed in
            Task { @MainActor [weak self] in
                self?.handle(text: text, isFinal: isFinal, failed: failed, generation: current)
            }
        }
    }

    // The audio tap and recognition callbacks run on other threads, so their closures are made
    // outside the main actor.

    nonisolated private static func installTap(on input: AVAudioInputNode, format: AVAudioFormat, feed: AudioFeed) {
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            feed.receive(buffer)
        }
    }

    nonisolated private static func recognize(
        _ request: SFSpeechAudioBufferRecognitionRequest, with recognizer: SFSpeechRecognizer,
        update: @escaping @Sendable (String?, Bool, Bool) -> Void
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            update(result?.bestTranscription.formattedString, result?.isFinal ?? false, error != nil)
        }
    }

    private func endRecognition() {
        feed.setRequest(nil)?.endAudio()
        task?.cancel()
        task = nil
    }

    private func handle(text: String?, isFinal: Bool, failed: Bool, generation: Int) {
        guard isRunning, generation == self.generation else { return }
        if let text, text != transcript {
            transcript = text
            onPartial?(text)
            endTimer?.invalidate()
            endTimer = Timer.scheduledTimer(withTimeInterval: pause, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.finishUtterance() }
            }
        }
        if isFinal || failed {
            // Recognition also ends on its own after a long silence or about a minute: start again.
            finishUtterance()
        }
    }

    private func finishUtterance() {
        endTimer?.invalidate()
        endTimer = nil
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        transcript = ""
        endRecognition()
        if !text.isEmpty { onUtterance?(text) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self, self.isRunning, self.task == nil else { return }
            self.beginRecognition()
        }
    }
}

/// Hands microphone buffers from the audio thread to the current recognition request.
private final class AudioFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var latestLevel: Float = 0

    var level: Float { lock.withLock { latestLevel } }

    /// Replaces the request and returns the old one.
    @discardableResult
    func setRequest(_ new: SFSpeechAudioBufferRecognitionRequest?) -> SFSpeechAudioBufferRecognitionRequest? {
        lock.withLock {
            let old = request
            request = new
            return old
        }
    }

    func receive(_ buffer: AVAudioPCMBuffer) {
        var rms: Float = 0
        if let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 {
            var sum: Float = 0
            for i in 0..<Int(buffer.frameLength) { sum += samples[i] * samples[i] }
            rms = (sum / Float(buffer.frameLength)).squareRoot()
        }
        lock.withLock {
            request?.append(buffer)
            latestLevel = min(1, rms * 8)
        }
    }
}
