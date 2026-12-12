import Foundation
import Testing
@testable import VoiceCore

/// Counts what the host does to it, and can hold a transcription open.
actor ProbeEngine: SpeechEngine {
    nonisolated let engineID = "probe"
    let tag: String
    private(set) var loads = 0
    private(set) var unloads = 0
    private(set) var loaded = false
    private var gate = false
    private var waiter: CheckedContinuation<Void, Never>?
    private let failLoad: Bool

    init(tag: String, failLoad: Bool = false) { self.tag = tag; self.failLoad = failLoad }

    func hold() { gate = true }
    func release() { gate = false; waiter?.resume(); waiter = nil }

    func load(_ entry: ModelEntry, installed: InstalledModel?, language: String?) async throws {
        if failLoad { throw EngineError.failed("load failed") }
        loads += 1; loaded = true
    }
    func unload() async { unloads += 1; loaded = false }
    func transcribe(_ samples: [Float]) async throws -> Transcript {
        guard loaded else { throw EngineError.notLoaded }
        if gate { await withCheckedContinuation { waiter = $0 } }
        return Transcript(text: tag)
    }
}

/// Hands out one `ProbeEngine` per `make`, and remembers them in order.
final class Probes: @unchecked Sendable {
    private let lock = NSLock()
    private var made: [ProbeEngine] = []
    var failNext = false
    func make(_ entry: ModelEntry) -> ProbeEngine {
        lock.withLock {
            let e = ProbeEngine(tag: entry.id, failLoad: failNext)
            failNext = false
            made.append(e); return e
        }
    }
    var all: [ProbeEngine] { lock.withLock { made } }
}

func fakeInstalled(_ id: String) -> InstalledModel {
    InstalledModel(id: id, repo: "o/r", revision: "r1", files: [], installedAt: Date(), loadSubpath: nil)
}

func entry(_ id: String, system: Bool = false) -> ModelEntry {
    ModelEntry(id: id, name: id.uppercased(), engine: "probe", repo: system ? nil : "o/\(id)", include: ["**"], license: "x", languages: ["en"])
}

@Suite("EngineHost")
struct EngineHostTests {
    func host(_ probes: Probes, installed: Set<String> = ["a", "b"]) -> EngineHost {
        EngineHost(factory: { probes.make($0) }, lookup: { installed.contains($0) ? fakeInstalled($0) : nil })
    }

    @Test func nothingLoadsUntilTheFirstTranscription() async throws {
        let probes = Probes(); let h = host(probes)
        await h.select(entry("a"), language: nil)
        #expect(await h.isLoaded == false)
        #expect(probes.all.isEmpty)
        let t = try await h.transcribe([0.1])
        #expect(t.text == "a")
        #expect(await h.isLoaded)
        #expect(probes.all.count == 1)
    }

    @Test func aLoadedModelIsReusedNotReloaded() async throws {
        let probes = Probes(); let h = host(probes)
        await h.select(entry("a"), language: nil)
        _ = try await h.transcribe([0.1]); _ = try await h.transcribe([0.1]); _ = try await h.transcribe([0.1])
        #expect(probes.all.count == 1)
        #expect(await probes.all[0].loads == 1)
    }

    @Test func transcribingWithNothingSelectedFails() async {
        let h = host(Probes())
        await #expect(throws: EngineError.notLoaded) { _ = try await h.transcribe([0.1]) }
    }

    @Test func aModelThatIsNotInstalledFailsClearly() async {
        let probes = Probes(); let h = host(probes, installed: [])
        await h.select(entry("a"), language: nil)
        await #expect(throws: EngineError.modelMissing("A")) { _ = try await h.transcribe([0.1]) }
        #expect(probes.all.isEmpty, "must not build an engine for files that are not there")
    }

    @Test func aSystemModelNeedsNoFiles() async throws {
        let probes = Probes(); let h = host(probes, installed: [])
        await h.select(entry("sys", system: true), language: nil)
        #expect(try await h.transcribe([0.1]).text == "sys")
    }

    @Test func selectingAnotherModelFreesTheOldOneAndUsesTheNewOne() async throws {
        let probes = Probes(); let h = host(probes)
        await h.select(entry("a"), language: nil)
        _ = try await h.transcribe([0.1])
        await h.select(entry("b"), language: nil)
        #expect(await probes.all[0].unloads == 1)
        #expect(try await h.transcribe([0.1]).text == "b")
        #expect(await h.selectedID == "b")
    }

    @Test func selectingTheSameModelAgainChangesNothing() async throws {
        let probes = Probes(); let h = host(probes)
        await h.select(entry("a"), language: nil)
        _ = try await h.transcribe([0.1])
        await h.select(entry("a"), language: nil)
        #expect(await probes.all[0].unloads == 0)
        _ = try await h.transcribe([0.1])
        #expect(probes.all.count == 1)
    }

    @Test func aSwapDuringATranscriptionWaitsForItToFinish() async throws {
        let probes = Probes(); let h = host(probes)
        await h.select(entry("a"), language: nil)
        _ = try await h.transcribe([0.1])            // load it
        await probes.all[0].hold()
        let running = Task { try await h.transcribe([0.1]) }
        try await Task.sleep(for: .milliseconds(50))
        await h.select(entry("b"), language: nil)    // arrives mid-transcription
        #expect(await probes.all[0].unloads == 0, "the model must not be pulled out from under a running transcription")
        await probes.all[0].release()
        #expect(try await running.value.text == "a")
        #expect(await h.selectedID == "b")
        #expect(await probes.all[0].unloads == 1)
        #expect(try await h.transcribe([0.1]).text == "b")
    }

    @Test func idleModelIsFreedOnlyAfterTheThreshold() async throws {
        let probes = Probes(); let h = host(probes)
        await h.select(entry("a"), language: nil)
        _ = try await h.transcribe([0.1])
        #expect(await h.unloadIfIdle(after: 300, now: Date()) == false)
        #expect(await h.isLoaded)
        #expect(await h.unloadIfIdle(after: 300, now: Date().addingTimeInterval(301)))
        #expect(await h.isLoaded == false)
        // And it comes back by itself on the next use.
        #expect(try await h.transcribe([0.1]).text == "a")
        #expect(probes.all.count == 2)
    }

    @Test func idleUnloadLeavesABusyModelAlone() async throws {
        let probes = Probes(); let h = host(probes)
        await h.select(entry("a"), language: nil)
        _ = try await h.transcribe([0.1])
        await probes.all[0].hold()
        let running = Task { try await h.transcribe([0.1]) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(await h.unloadIfIdle(after: 0, now: Date().addingTimeInterval(1000)) == false)
        await probes.all[0].release()
        _ = try await running.value
    }

    @Test func aFailedLoadCanBeRetried() async throws {
        let probes = Probes(); let h = host(probes)
        probes.failNext = true
        await h.select(entry("a"), language: nil)
        await #expect(throws: EngineError.failed("load failed")) { _ = try await h.transcribe([0.1]) }
        #expect(await h.isLoaded == false)
        #expect(try await h.transcribe([0.1]).text == "a", "the second try builds a fresh engine")
    }

    @Test func loadThroughTheProtocolUsesTheGivenFiles() async throws {
        let probes = Probes(); let h = host(probes, installed: [])
        try await h.load(entry("a"), installed: fakeInstalled("a"), language: "en")
        #expect(await h.isLoaded)
        #expect(try await h.transcribe([0.1]).text == "a")
    }
}
