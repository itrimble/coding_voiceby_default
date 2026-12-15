import Foundation

/// The one `SpeechEngine` the dictation controller talks to. It owns whichever real engine is
/// selected, so swapping models is a call here and not a rebuild of the controller.
///
/// - Loads lazily on the first transcription. Parakeet loads in about a tenth of a second once
///   Core ML has compiled it, so freeing the memory when idle costs almost nothing.
/// - Swapping while a transcription is running waits for it to finish instead of pulling the
///   model out from under it.
public actor EngineHost: SpeechEngine {
    public nonisolated let engineID = "host"

    public typealias Factory = @Sendable (ModelEntry) throws -> SpeechEngine
    public typealias Lookup = @Sendable (String) async -> InstalledModel?

    private let factory: Factory
    private let lookup: Lookup

    private var selected: ModelEntry?
    private var language: String?
    private var engine: SpeechEngine?
    private var loadedID: String?
    private var loading: Task<SpeechEngine, Error>?
    private var busy = 0
    private var unloadPending = false
    private var pending: (entry: ModelEntry, language: String?)?
    private var lastUsed = Date.distantPast

    public init(factory: @escaping Factory, lookup: @escaping Lookup) {
        self.factory = factory; self.lookup = lookup
    }

    public var selectedID: String? { selected?.id }
    public var isLoaded: Bool { engine != nil }

    /// Choose the model for the next transcription. Nothing loads until it is needed.
    public func select(_ entry: ModelEntry, language: String?) async {
        if busy > 0 { pending = (entry, language); return }
        await apply(entry, language: language)
    }

    private func apply(_ entry: ModelEntry, language: String?) async {
        let changedModel = selected != entry || self.language != language
        selected = entry
        self.language = language
        if changedModel { await drop() }
    }

    private func drop() async {
        loading?.cancel(); loading = nil
        let old = engine
        engine = nil; loadedID = nil
        await old?.unload()
    }

    // MARK: SpeechEngine

    /// Select `entry` and load it now, using `installed` instead of asking the store.
    public func load(_ entry: ModelEntry, installed: InstalledModel?, language: String?) async throws {
        await select(entry, language: language)
        _ = try await ensureLoaded(installedOverride: installed)
    }

    public func transcribe(_ samples: [Float]) async throws -> Transcript {
        busy += 1
        defer { busy -= 1 }
        let result: Result<Transcript, Error>
        do {
            let loaded = try await ensureLoaded(installedOverride: nil)
            lastUsed = Date()
            result = .success(try await loaded.transcribe(samples))
        } catch {
            result = .failure(error)
        }
        lastUsed = Date()
        if busy == 1, unloadPending {
            unloadPending = false
            await drop()
        }
        if busy == 1, let next = pending {
            pending = nil
            await apply(next.entry, language: next.language)
        }
        return try result.get()
    }

    public func unload() async {
        guard busy == 0 else { unloadPending = true; return }
        await drop()
    }

    /// Free the model if nothing has used it for `seconds`. Returns whether it did.
    @discardableResult
    public func unloadIfIdle(after seconds: TimeInterval, now: Date = Date()) async -> Bool {
        guard engine != nil, busy == 0, now.timeIntervalSince(lastUsed) >= seconds else { return false }
        await drop()
        return true
    }

    // MARK: Loading

    private func ensureLoaded(installedOverride: InstalledModel?) async throws -> SpeechEngine {
        guard let entry = selected else { throw EngineError.notLoaded }
        if let engine, loadedID == entry.id { return engine }
        if let loading { return try await loading.value }

        let factory = self.factory, lookup = self.lookup, language = self.language
        let task = Task { () -> SpeechEngine in
            var installed = installedOverride
            if installed == nil, !entry.isSystem { installed = await lookup(entry.id) }
            if !entry.isSystem, installed == nil { throw EngineError.modelMissing(entry.name) }
            let made = try factory(entry)
            try await made.load(entry, installed: installed, language: language)
            return made
        }
        loading = task
        do {
            let made = try await task.value
            // A newer select() may have replaced the model while this one was loading.
            guard selected?.id == entry.id else { await made.unload(); throw CancellationError() }
            engine = made; loadedID = entry.id; loading = nil
            return made
        } catch {
            loading = nil
            throw error
        }
    }
}
