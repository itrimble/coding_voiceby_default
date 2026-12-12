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
        /// Recordings shorter than this are treated as accidental taps.
        public var minAudioSeconds: Double = 0.3
        public var trimmer: SilenceTrimmer = SilenceTrimmer()

        public init(activation: Activation, holdThresholdMs: Int, tailMs: Int, cleaner: TextCleaner, modelID: String) {
            self.activation = activation; self.holdThresholdMs = holdThresholdMs; self.tailMs = tailMs
            self.cleaner = cleaner; self.modelID = modelID
        }
        public init(_ s: AppSettings) {
            self.init(activation: s.activation, holdThresholdMs: s.holdThresholdMs, tailMs: s.tailMs,
                      cleaner: s.cleaner, modelID: s.modelID)
        }
    }

    public struct Dependencies: Sendable {
        public var recorder: AudioRecording
        public var engine: SpeechEngine
        public var output: TextOutput
        public var history: HistoryStore?
        public var now: @Sendable () -> Date
        public var sleep: @Sendable (Int) async -> Void
        public var onState: @Sendable (DictationState) -> Void

        public init(recorder: AudioRecording, engine: SpeechEngine, output: TextOutput, history: HistoryStore? = nil,
                    now: @escaping @Sendable () -> Date = { Date() },
                    sleep: @escaping @Sendable (Int) async -> Void = { try? await Task.sleep(for: .milliseconds($0)) },
                    onState: @escaping @Sendable (DictationState) -> Void = { _ in }) {
            self.recorder = recorder; self.engine = engine; self.output = output; self.history = history
            self.now = now; self.sleep = sleep; self.onState = onState
        }
    }

    private var config: Config
    private let deps: Dependencies
    private(set) var state: DictationState = .idle { didSet { if state != oldValue { deps.onState(state) } } }
    private var pressedAt: Date?
    /// The key came up while the microphone was still opening.
    private var releaseDuringStart = false
    private var pipeline: Task<Void, Never>?
    /// Bumped on every new recording and on cancel, so a stale pipeline cannot paste after being cancelled.
    private var generation = 0

    public init(config: Config, dependencies: Dependencies) {
        self.config = config; self.deps = dependencies
    }

    public func update(_ config: Config) { self.config = config }
    public func currentState() -> DictationState { state }

    /// Wait for the transcription in flight, if any. Tests and the CLI use it.
    public func waitUntilIdle() async { await pipeline?.value }

    public func handle(_ event: HotkeyEvent) async {
        switch event {
        case .pressed: await pressed()
        case .released: await released()
        case .cancel: await cancelCurrent()
        case .interrupted:
            switch state {
            case .starting where withinHoldThreshold(): await cancelCurrent()
            case .recording(let latched) where !latched && withinHoldThreshold(): await cancelCurrent()
            default: break
            }
        }
    }

    // MARK: - Events

    private func pressed() async {
        switch state {
        case .idle, .failed:
            generation += 1
            let gen = generation
            pressedAt = deps.now()
            releaseDuringStart = false
            state = .starting
            do { try await deps.recorder.start() } catch {
                guard gen == generation else { return }
                pressedAt = nil
                state = .failed(error.localizedDescription)
                return
            }
            // A cancel can land while the microphone is still opening; if so, close it again.
            guard gen == generation else { await deps.recorder.cancel(); return }
            state = .recording(latched: config.activation == .toggle)
            if releaseDuringStart { releaseDuringStart = false; await released() }
        case .recording(let latched):
            if latched { beginTranscription() }  // second press of a toggle
        case .starting, .transcribing:
            break
        }
    }

    private func released() async {
        if case .starting = state { releaseDuringStart = true; return }
        guard case .recording(let latched) = state, !latched else { return }
        switch config.activation {
        case .hold: beginTranscription()
        case .toggle: break
        case .holdOrToggle:
            if withinHoldThreshold() { state = .recording(latched: true) } else { beginTranscription() }
        }
    }

    private func cancelCurrent() async {
        switch state {
        case .starting, .recording:
            generation += 1
            pressedAt = nil
            state = .idle
            await deps.recorder.cancel()
        case .transcribing:
            generation += 1  // let the engine finish, throw the result away
            pipeline?.cancel()
            state = .idle
        case .idle, .failed:
            break
        }
    }

    private func withinHoldThreshold() -> Bool {
        guard let pressedAt else { return false }
        return deps.now().timeIntervalSince(pressedAt) * 1000 < Double(config.holdThresholdMs)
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
        let samples = await deps.recorder.stop()
        guard gen == generation else { return }

        let seconds = Double(samples.count) / 16_000
        guard seconds >= config.minAudioSeconds, let speech = config.trimmer.trim(samples) else {
            finish(.idle, gen)  // a tap, or nothing but room noise: say nothing rather than guess
            return
        }
        do {
            let transcript = try await deps.engine.transcribe(speech)
            guard gen == generation else { return }
            let text = config.cleaner.clean(transcript.text)
            guard !text.isEmpty else { finish(.idle, gen); return }
            try await deps.output.insert(text)
            guard gen == generation else { return }
            let latency = deps.now().timeIntervalSince(releasedAt)
            await deps.history?.add(HistoryItem(date: deps.now(), text: text, modelID: config.modelID,
                                                audioSeconds: seconds, latencySeconds: latency))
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
}
