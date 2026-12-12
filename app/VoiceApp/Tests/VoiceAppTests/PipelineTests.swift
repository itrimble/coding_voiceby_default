import AVFoundation
import Foundation
import Testing
import VoiceCore
import EngineRegistry

/// The whole path except the microphone, the keyboard and the paste: a real Parakeet model, loaded
/// by the same host the app uses, transcribing real audio, through the real controller, cleaner
/// and history. The audio is synthetic speech from macOS `say`, so no person's voice is involved.
///
/// Needs the model installed (the benchmark or the app's Models window does that); without it the
/// suite is skipped rather than failed.
private let modelID = "parakeet-v2-en"
private let modelsDir = AppPaths.default.models
private let hasModel = FileManager.default.fileExists(atPath: modelsDir.appendingPathComponent("\(modelID)/manifest.json").path)
private let hasSay = FileManager.default.isExecutableFile(atPath: "/usr/bin/say")

private struct Clip: AudioRecording {
    let samples: [Float]
    func start() async throws {}
    func stop() async -> [Float] { samples }
    func cancel() async {}
}

private actor Sink: TextOutput {
    private(set) var inserted: [String] = []
    func insert(_ text: String) async throws { inserted.append(text) }
}

private func speak(_ sentence: String) throws -> [Float] {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("voiceby-test-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: file) }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    p.arguments = ["-o", file.path, "--file-format=WAVE", "--data-format=LEI16@16000", sentence]
    try p.run(); p.waitUntilExit()
    return try AudioFileLoader.load16kMono(file)
}

private func makeHost() -> EngineHost {
    let store = ModelStore(root: modelsDir, client: HFClient(transport: URLSessionTransport()))
    return EngineHost(factory: { try EngineRegistry.make(for: $0) }, lookup: { await store.installed(id: $0) })
}

@Suite("Real model, real audio", .enabled(if: hasModel && hasSay), .serialized)
struct PipelineTests {
    static let sentence = "Please open the settings window and turn on the microphone."

    @Test func theHostTranscribesSpeechAccurately() async throws {
        let host = makeHost()
        await host.select(try #require(ModelCatalog.entry(id: modelID)), language: nil)
        let heard = try await host.transcribe(try speak(Self.sentence))
        let score = WordErrorRate.score(reference: Self.sentence, hypothesis: heard.text)
        #expect(score.errors <= 2, "heard: \(heard.text)")
    }

    @Test func aWholeDictationLandsInTheOutputAndTheHistory() async throws {
        let host = makeHost()
        await host.select(try #require(ModelCatalog.entry(id: modelID)), language: nil)
        let sink = Sink()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("voiceby-hist-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let history = HistoryStore(url: dir.appendingPathComponent("h.json"), limit: 10)
        let controller = DictationController(
            config: .init(activation: .hold, holdThresholdMs: 300, tailMs: 0,
                          cleaner: TextCleaner(dictionary: ["microphone": "mic"]), modelID: modelID),
            dependencies: .init(recorder: Clip(samples: try speak(Self.sentence)), engine: host, output: sink,
                                history: history, sleep: { _ in }))
        await controller.handle(.pressed)
        await controller.handle(.released)
        await controller.waitUntilIdle()

        let out = try #require(await sink.inserted.first)
        #expect(out.lowercased().contains("settings window"), "inserted: \(out)")
        #expect(out.contains("mic"), "the dictionary should have turned 'microphone' into 'mic': \(out)")
        let saved = try #require(await history.last())
        #expect(saved.text == out)
        #expect(saved.modelID == modelID)
    }

    @Test func aModelFreedWhenIdleComesBackOnTheNextDictation() async throws {
        let host = makeHost()
        await host.select(try #require(ModelCatalog.entry(id: modelID)), language: nil)
        let audio = try speak(Self.sentence)
        _ = try await host.transcribe(audio)
        #expect(await host.isLoaded)
        #expect(await host.unloadIfIdle(after: 0, now: Date().addingTimeInterval(1)))
        #expect(await host.isLoaded == false)
        let again = try await host.transcribe(audio)
        #expect(WordErrorRate.score(reference: Self.sentence, hypothesis: again.text).errors <= 2, "heard: \(again.text)")
    }

    @Test func swappingToAnotherInstalledModelChangesWhatTranscribes() async throws {
        let host = makeHost()
        let audio = try speak(Self.sentence)
        for id in ["parakeet-v2-en", "parakeet-v3"] {
            guard FileManager.default.fileExists(atPath: modelsDir.appendingPathComponent("\(id)/manifest.json").path) else { continue }
            await host.select(try #require(ModelCatalog.entry(id: id)), language: nil)
            let heard = try await host.transcribe(audio)
            #expect(WordErrorRate.score(reference: Self.sentence, hypothesis: heard.text).errors <= 2, "\(id) heard: \(heard.text)")
            #expect(await host.selectedID == id)
        }
    }
}
