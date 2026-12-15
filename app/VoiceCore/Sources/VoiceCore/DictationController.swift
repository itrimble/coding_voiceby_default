import Foundation

/// The microphone, as the controller sees it. The real one wraps AVAudioEngine; tests use a fake.
public protocol AudioRecording: Sendable {
    func start() async throws
    /// Stop and return everything captured as 16 kHz mono floats.
    func stop() async -> [Float]
    /// Stop and throw the audio away.
    func cancel() async
}

/// Where finished text goes. The real one pastes into the focused app.
public protocol TextOutput: Sendable {
    func insert(_ text: String) async throws
}

/// Audible boundaries of capture, independent of the overlay and transcription.
public enum ListeningCue: Sendable, Equatable {
    case start, end
}

/// The most recent take, independent of whether its text could be inserted.
/// Only the ID travels to the UI. History remains the sole source of copyable text.
public enum DictationOutcome: Equatable, Sendable {
    case noSpeech
    case noText
    case transcript(UUID)
}

public enum DictationState: Equatable, Sendable {
    case idle
    /// The key is down and the microphone is opening. With AirPods this can take a moment
    /// while the Bluetooth link switches to headset mode, so it is a state of its own.
    case starting
    case recording(latched: Bool)
    case transcribing
    /// Something went wrong; the next key press starts again from idle.
    case failed(String)
}

public enum DictationError: Error, LocalizedError, Equatable, Sendable {
    case transcriptionTimedOut

    public var errorDescription: String? {
        "Transcription took too long. Try again; if it keeps happening, pick another model."
    }
}

/// Key events in, text out. All the timing rules live here so they can be tested without a
/// keyboard, a microphone or a model.
///
/// Rules, matching Handy's hold-or-tap behaviour:
///  - hold:         record while the key is down, transcribe on release
///  - toggle:       press to start, press again to stop
///  - holdOrToggle: a tap shorter than `holdThresholdMs` latches recording on; a long press is hold
///  - the cancel key, or another key pressed during the first moments (a shortcut), discards the audio
public actor DictationController {
    public struct Config: Equatable, Sendable {
        public var activation: Activation
        public var holdThresholdMs: Int
        public var tailMs: Int
        public var cleaner: TextCleaner
        public var modelID: String
        /// Empty means "insert the cleaned transcript as it is".
        public var postProcessCommand: String
        public var postProcessTimeout: Double
        /// Recordings shorter than this are treated as accidental taps.
        public var minAudioSeconds: Double = 0.3
        /// A stuck model must not swallow every later hotkey press. On timeout the take fails with
        /// a visible message and the next press can start a new recording.
        public var transcriptionTimeoutSeconds: Double = 120
        public var trimmer: SilenceTrimmer = SilenceTrimmer()

        public init(activation: Activation, holdThresholdMs: Int, tailMs: Int, cleaner: TextCleaner, modelID: String) {
            self.activation = activation; self.holdThresholdMs = holdThresholdMs; self.tailMs = tailMs
            self.cleaner = cleaner; self.modelID = modelID
            self.postProcessCommand = ""; self.postProcessTimeout = 8
        }
        public init(_ s: AppSettings) {
            self.init(activation: s.activation, holdThresholdMs: s.holdThresholdMs, tailMs: s.tailMs,
                      cleaner: s.cleaner, modelID: s.modelID)
            self.postProcessCommand = s.postProcessCommand
            self.postProcessTimeout = s.postProcessTimeout
        }
    }

    public struct Dependencies: Sendable {
        public var recorder: AudioRecording
        public var engine: SpeechEngine
        public var output: TextOutput
        public var history: HistoryStore?
        public var now: @Sendable () -> Date
        public var sleep: @Sendable (Int) async -> Void
        public var onListeningCue: @Sendable (ListeningCue) -> Void
        public var onOutcome: @Sendable (DictationOutcome) -> Void
        public var onState: @Sendable (DictationState) -> Void

        public init(recorder: AudioRecording, engine: SpeechEngine, output: TextOutput, history: HistoryStore? = nil,
                    now: @escaping @Sendable () -> Date = { Date() },
                    sleep: @escaping @Sendable (Int) async -> Void = { try? await Task.sleep(for: .milliseconds($0)) },
                    onListeningCue: @escaping @Sendable (ListeningCue) -> Void = { _ in },
                    onOutcome: @escaping @Sendable (DictationOutcome) -> Void = { _ in },
                    onState: @escaping @Sendable (DictationState) -> Void = { _ in }) {
            self.recorder = recorder; self.engine = engine; self.output = output; self.history = history
            self.now = now; self.sleep = sleep; self.onListeningCue = onListeningCue
            self.onOutcome = onOutcome; self.onState = onState
        }
    }

    private var config: Config
    private let deps: Dependencies
    private(set) var state: DictationState = .idle { didSet { if state != oldValue { deps.onState(state) } } }
    private var recordingStartedAt = Date.distantPast
    private var pressedAt: Duration?
    /// A release can arrive reentrantly while start() is suspended. Preserve its original time.
    private var releaseDuringStart: Duration?
    private var pipeline: Task<Void, Never>?
    /// Bumped on every new recording and on cancel, so a stale pipeline cannot paste after being cancelled.
    private var generation = 0
    /// A released key still has a live mic until the configured tail has elapsed.
    private var listeningGeneration: Int?

    public init(config: Config, dependencies: Dependencies) {
        self.config = config; self.deps = dependencies
    }

    public func update(_ config: Config) { self.config = config }
    public func currentState() -> DictationState { state }

    /// Wait for the transcription in flight, if any. Tests and the CLI use it.
    public func waitUntilIdle() async { await pipeline?.value }

    /// Supply the keyboard event time for the entire gesture. The serial event consumer
    /// may not deliver a release until the microphone or sound device has finished opening.
    public func handle(_ event: HotkeyEvent, at timestamp: Duration? = nil) async {
        let time = timestamp ?? .seconds(deps.now().timeIntervalSince1970)
        switch event {
        case .pressed: await pressed(at: time)
        case .released: released(at: time)
        case .cancel: await cancelCurrent()
        case .interrupted:
            switch state {
            case .starting where withinHoldThreshold(at: time): await cancelCurrent()
            case .recording(let latched) where !latched && withinHoldThreshold(at: time): await cancelCurrent()
            default: break
            }
        }
    }

    // MARK: - Events

    private func pressed(at time: Duration) async {
        switch state {
        case .idle, .failed:
            generation += 1
            let gen = generation
            pressedAt = time
            releaseDuringStart = nil
            state = .starting
            do { try await deps.recorder.start() } catch {
                guard gen == generation else { return }
                pressedAt = nil
                state = .failed(error.localizedDescription)
                return
            }
            // A cancel can land while the microphone is still opening; if so, close it again.
            guard gen == generation else { await deps.recorder.cancel(); return }
            listeningGeneration = gen
            recordingStartedAt = deps.now()
            deps.onListeningCue(.start)
            state = .recording(latched: config.activation == .toggle)
            if let release = releaseDuringStart {
                releaseDuringStart = nil
                released(at: release)
            }
        case .recording(let latched):
            if latched { beginTranscription() }  // second press of a toggle
        case .starting, .transcribing:
            break
        }
    }

    private func released(at time: Duration) {
        if case .starting = state { releaseDuringStart = time; return }
        guard case .recording(let latched) = state, !latched else { return }
        switch config.activation {
        case .hold: beginTranscription()
        case .toggle: break
        case .holdOrToggle:
            if withinHoldThreshold(at: time) { state = .recording(latched: true) } else { beginTranscription() }
        }
    }

    /// A disconnected listener cannot deliver the release that closes the mic.
    /// A take that has already been released can finish transcribing normally.
    public func listenerDisconnected() async {
        switch state {
        case .starting, .recording: await cancelCurrent()
        default: break
        }
    }

    private func cancelCurrent() async {
        switch state {
        case .starting, .recording, .transcribing:
            let cancelled = generation
            let closeMic = state == .starting || listeningGeneration == cancelled
            if state == .transcribing { pipeline?.cancel() }
            generation += 1
            pressedAt = nil
            state = .idle
            if closeMic {
                await deps.recorder.cancel()
                finishedListening(cancelled)
            }
        case .idle, .failed:
            break
        }
    }

    private func finishedListening(_ gen: Int) {
        guard listeningGeneration == gen else { return }
        listeningGeneration = nil
        deps.onListeningCue(.end)
    }

    private func withinHoldThreshold(at time: Duration) -> Bool {
        guard let pressedAt, time >= pressedAt else { return false }
        return time - pressedAt < .milliseconds(config.holdThresholdMs)
    }

    // MARK: - Pipeline

    private func beginTranscription() {
        let releasedAt = deps.now()
        let gen = generation
        state = .transcribing
        pipeline = Task { [config, deps] in await self.runPipeline(config: config, deps: deps, generation: gen, releasedAt: releasedAt) }
    }

    private func runPipeline(config: Config, deps: Dependencies, generation gen: Int, releasedAt: Date) async {
        if config.tailMs > 0 { await deps.sleep(config.tailMs) }
        guard gen == generation else { return }  // a cancelled tail must not stop the next take
        let samples = await deps.recorder.stop()
        guard gen == generation else { return }
        finishedListening(gen)

        let seconds = Double(samples.count) / 16_000
        guard seconds >= config.minAudioSeconds else {
            // Ignore accidental taps, but explain a device that stopped sending samples mid-take.
            if releasedAt.timeIntervalSince(recordingStartedAt) >= 1 { deps.onOutcome(.noSpeech) }
            finish(.idle, gen)
            return
        }
        guard let speech = config.trimmer.trim(samples) else {
            deps.onOutcome(.noSpeech)
            finish(.idle, gen)
            return
        }
        do {
            let transcript = try await Self.transcribe(speech, using: deps.engine,
                                                       timeout: config.transcriptionTimeoutSeconds)
            guard gen == generation else { return }
            var text = config.cleaner.clean(transcript.text)
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                deps.onOutcome(.noText)
                finish(.idle, gen)
                return
            }
            if !config.postProcessCommand.trimmingCharacters(in: .whitespaces).isEmpty {
                text = await PostProcessor(command: config.postProcessCommand,
                                           timeout: config.postProcessTimeout).process(text)
                guard gen == generation else { return }
            }
            // Preserve recognized text when a permission, pasteboard or target app error
            // prevents insertion. A cancelled transcription must never publish a result.
            let deliveryError: Error?
            do {
                try await deps.output.insert(text)
                deliveryError = nil
            } catch {
                deliveryError = error
            }
            guard gen == generation else { return }
            let now = deps.now()
            let item = HistoryItem(date: now, text: text, modelID: config.modelID,
                                   audioSeconds: seconds, latencySeconds: now.timeIntervalSince(releasedAt))
            await deps.history?.add(item)
            guard gen == generation else { return }
            deps.onOutcome(.transcript(item.id))
            if let deliveryError { throw deliveryError }
            finish(.idle, gen)
        } catch {
            finish(.failed(error.localizedDescription), gen)
        }
    }

    private func finish(_ next: DictationState, _ gen: Int) {
        guard gen == generation else { return }
        pressedAt = nil
        state = next
    }

    /// Race the engine against a deadline. The engine task is unstructured: an engine that ignores
    /// cancellation may keep running, but it can no longer hold the state machine in `.transcribing`.
    private static func transcribe(_ samples: [Float], using engine: SpeechEngine,
                                   timeout: Double) async throws -> Transcript {
        let gate = ResumeGate()
        return try await withCheckedThrowingContinuation { continuation in
            let work = Task {
                do {
                    let result = try await engine.transcribe(samples)
                    if gate.claim() { continuation.resume(returning: result) }
                } catch {
                    if gate.claim() { continuation.resume(throwing: error) }
                }
            }
            Task {
                try? await Task.sleep(for: .seconds(max(0.05, timeout)))
                if gate.claim() {
                    continuation.resume(throwing: DictationError.transcriptionTimedOut)
                    work.cancel()
                }
            }
        }
    }
}

private final class ResumeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false

    func claim() -> Bool {
        lock.withLock {
            guard !finished else { return false }
            finished = true
            return true
        }
    }
}
