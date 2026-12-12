import Foundation
import VoiceCore
import EngineFluid
import EngineApple

/// Download a model through the real store (4 GB cap, free-disk floor, checksums). This runs in its
/// own process, never the measuring one: download buffers would otherwise inflate its baseline.
func installModel(modelID: String, modelsDir: URL) async throws {
    guard let entry = ModelCatalog.entry(id: modelID) else { throw EngineError.unsupported("unknown model \(modelID)") }
    guard !entry.isSystem else { return }
    let store = ModelStore(root: modelsDir, client: HFClient(transport: URLSessionTransport()))
    if await store.installed(id: entry.id) != nil { log("\(entry.name): already installed"); return }
    let plan = try await store.plan(entry)
    log("installing \(entry.name): \(String(format: "%.2f", Double(plan.totalBytes) / 1e9)) GB, \(plan.files.count) files")
    let last = LockedPercent()
    _ = try await store.install(entry) { p in
        if last.advance(to: Int(p.fraction * 100) / 10) { log("  \(Int(p.fraction * 100))%") }
    }
}

/// Measure one engine in this process. Each engine gets its own process (see `Compare`) so one
/// engine's memory cannot be blamed on another.
func runOne(modelID: String, setDir: URL, modelsDir: URL, repeats: Int) async throws -> EngineResult {
    guard let entry = ModelCatalog.entry(id: modelID) else { throw EngineError.unsupported("unknown model \(modelID)") }
    let setData = try Data(contentsOf: setDir.appendingPathComponent("manifest.json"))
    let set = try JSONDecoder().decode(BenchSet.self, from: setData)

    var installed: InstalledModel?
    if !entry.isSystem {
        let store = ModelStore(root: modelsDir, client: HFClient(transport: URLSessionTransport()))
        installed = await store.installed(id: entry.id)
        guard installed != nil else { throw EngineError.modelMissing("\(entry.name) is not installed; run `vbbench install --model \(entry.id)` first") }
    }

    let engine = try makeEngine(for: entry)
    let before = MemoryFootprint.currentBytes()
    var peak = before

    let loadStart = Date()
    try await engine.load(entry, installed: installed, language: "en-US")
    let loadSeconds = Date().timeIntervalSince(loadStart)
    let afterLoad = MemoryFootprint.currentBytes()
    peak = max(peak, afterLoad)

    var results: [ClipResult] = []
    var cold = 0.0
    for (index, clip) in set.clips.enumerated() {
        let samples = try AudioFileLoader.load16kMono(setDir.appendingPathComponent(clip.file))
        var times: [Double] = []
        var text = ""
        // The very first call is reported separately: it pays for model compilation and caches.
        if index == 0 {
            let t = Date()
            _ = try await engine.transcribe(samples)
            cold = Date().timeIntervalSince(t)
            peak = max(peak, MemoryFootprint.currentBytes())
        }
        for _ in 0..<max(1, repeats) {
            let t = Date()
            text = try await engine.transcribe(samples).text
            times.append(Date().timeIntervalSince(t))
            peak = max(peak, MemoryFootprint.currentBytes())
        }
        var r = ClipResult(file: clip.file, audioSeconds: AudioFileLoader.duration(of: samples),
                           medianSeconds: median(times), runSeconds: times, text: text)
        if let ref = clip.reference {
            let score = WordErrorRate.score(reference: ref, hypothesis: text)
            r.errors = score.errors; r.referenceWords = score.referenceWords; r.referenceSource = clip.referenceSource
        }
        results.append(r)
    }

    let helpers = entry.isSystem ? SystemHelpers.residentMB() : nil
    await engine.unload()
    try? await Task.sleep(for: .seconds(2))   // give the allocator a moment before measuring what stays behind
    let afterUnload = MemoryFootprint.currentBytes()
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    let peakRSS = Double(usage.ru_maxrss) / 1_048_576   // macOS reports bytes

    return EngineResult(
        modelID: entry.id, modelName: entry.name, license: entry.license,
        modelBytes: installed?.bytes ?? 0, loadSeconds: loadSeconds, firstEverLoadSeconds: nil,
        coldFirstCallSeconds: cold, helperMB: helpers,
        footprintBeforeMB: mb(before), footprintAfterLoadMB: mb(afterLoad), footprintPeakMB: mb(peak),
        footprintAfterUnloadMB: mb(afterUnload), peakResidentMB: peakRSS, clips: results, failure: nil)
}

/// Apple's recogniser does its work in system processes, so our own footprint hides its cost.
/// This sums the resident size of those processes (RSS, so not directly comparable with footprint).
enum SystemHelpers {
    static let names = ["speechrecognitiond", "speechanalyzerd", "SpeechRecognitionCore", "speechd", "corespeechd", "assistantd"]

    static func residentMB() -> Double {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-axo", "rss=,comm="]
        let pipe = Pipe()
        p.standardOutput = pipe
        guard (try? p.run()) != nil else { return 0 }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        var kb = 0.0
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard parts.count == 2, let rss = Double(parts[0]) else { continue }
            if names.contains(where: { parts[1].contains($0) }) { kb += rss }
        }
        return kb / 1024
    }
}

func makeEngine(for entry: ModelEntry) throws -> any SpeechEngine {
    switch entry.engine {
    case "fluid.parakeet": return FluidParakeetEngine()
    case "apple.speech":
        if #available(macOS 26.0, *) { return AppleSpeechEngine() }
        throw EngineError.unsupported("Apple's on-device speech needs macOS 26")
    default: throw EngineError.unsupported("no engine named \(entry.engine)")
    }
}

final class LockedPercent: @unchecked Sendable {
    private let lock = NSLock(); private var last = -1
    func advance(to v: Int) -> Bool { lock.withLock { if v > last { last = v; return true }; return false } }
}
