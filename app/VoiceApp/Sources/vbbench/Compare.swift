import Foundation
import VoiceCore

/// Run each model in child processes of this same binary, then write one table. Separate
/// processes are the point: a Core ML model's memory is only attributable to it if nothing else
/// (a download, another engine) ran in the same process first.
///
/// Each model runs twice. The first run pays for the one-off Core ML / Neural Engine compile and
/// is kept only for its load time; the second is what you see on every normal launch.
func compare(models: [String], setDir: URL, modelsDir: URL, outDir: URL, repeats: Int, install: Bool) async throws {
    try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    let exe = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
    var results: [EngineResult] = []
    var failures: [(String, String)] = []

    func child(_ arguments: [String]) throws -> Int32 {
        let p = Process()
        p.executableURL = exe
        p.arguments = arguments
        p.standardError = FileHandle.standardError
        try p.run()
        p.waitUntilExit()
        return p.terminationStatus
    }

    for id in models {
        log("== \(id)")
        if install, try child(["install", "--model", id, "--set", setDir.path, "--models", modelsDir.path]) != 0 {
            failures.append((id, "install failed")); continue
        }
        let first = outDir.appendingPathComponent("\(id).first.json")
        let out = outDir.appendingPathComponent("\(id).json")
        for f in [first, out] { try? FileManager.default.removeItem(at: f) }
        let base = ["run", "--model", id, "--set", setDir.path, "--models", modelsDir.path]
        log("  first run (pays the one-off compile)")
        guard try child(base + ["--repeat", "1", "--out", first.path]) == 0,
              let firstData = try? Data(contentsOf: first), let firstResult = try? JSONDecoder.iso.decode(EngineResult.self, from: firstData) else {
            failures.append((id, "first run failed")); continue
        }
        log("  measured run")
        guard try child(base + ["--repeat", String(repeats), "--out", out.path]) == 0,
              let data = try? Data(contentsOf: out), var r = try? JSONDecoder.iso.decode(EngineResult.self, from: data) else {
            failures.append((id, "measured run failed")); continue
        }
        r.firstEverLoadSeconds = firstResult.loadSeconds
        results.append(r)
        try? FileManager.default.removeItem(at: first)
    }

    let report = render(results, failures: failures, setDir: setDir, repeats: repeats)
    try report.write(to: outDir.appendingPathComponent("report.md"), atomically: true, encoding: .utf8)
    print(report)
    log("\nwrote \(outDir.path)")
}

func render(_ results: [EngineResult], failures: [(String, String)], setDir: URL, repeats: Int) -> String {
    var s = "# Dictation engine comparison\n\n"
    s += "Set: `\(setDir.lastPathComponent)`, \(repeats) runs per clip (median), each engine in its own process, after one warm-up run.\n"
    s += "Memory is `phys_footprint` (what Activity Monitor calls Memory) inside the process: it includes Neural Engine and GPU allocations that RSS leaves out. Growth is measured over the process's own baseline before the model loaded.\n\n"

    let sources = Set(results.flatMap { $0.clips.compactMap(\.referenceSource) })
    let werLabel = sources == ["handy"] ? "Differs from Handy" : "WER"
    s += "| Model | Size | Load (every launch) | Load (very first) | First call | Median × real time | \(werLabel) | Memory loaded | Memory peak | Left after unload | Process peak RSS |\n"
    s += "|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|\n"
    for r in results {
        let size = r.modelBytes == 0 ? "built in" : String(format: "%.2f GB", Double(r.modelBytes) / 1e9)
        let wer = r.wer.map { String(format: "%.1f%%", $0) } ?? "n/a"
        let firstLoad = r.firstEverLoadSeconds.map { "\(fmt($0)) s" } ?? "n/a"
        s += "| \(r.modelName) | \(size) | \(fmt(r.loadSeconds)) s | \(firstLoad) | \(fmt(r.coldFirstCallSeconds)) s | \(String(format: "%.0f", r.rtfx))× | \(wer) | "
        s += "\(Int(r.footprintAfterLoadMB - r.footprintBeforeMB)) MB | \(Int(r.footprintPeakMB - r.footprintBeforeMB)) MB | \(Int(r.footprintAfterUnloadMB - r.footprintBeforeMB)) MB | \(r.peakResidentMB.map { "\(Int($0)) MB" } ?? "n/a") |\n"
    }
    s += "\n'Load (very first)' only shows a cold compile the first time a model ever ran on this Mac; Core ML keeps the compiled result, so later comparisons show a small number there. 'Process peak RSS' is the whole process including the benchmark itself; the footprint columns are growth over the baseline.\n"
    for r in results {
        if let h = r.helperMB { s += "\n\(r.modelName) works inside system processes; their resident size while it ran was about \(Int(h)) MB (RSS, shared with other apps, so only roughly comparable).\n" }
    }
    if sources == ["handy"] {
        s += "\n**Not an accuracy score.** The reference text is what Handy transcribed, which is itself a guess. \"Differs from Handy\" measures disagreement with Handy, not correctness. A real WER needs the read-aloud script or hand-corrected references.\n"
    }
    for (id, why) in failures { s += "\n**\(id) failed:** \(why)\n" }
    return s
}

func fmt(_ x: Double) -> String { String(format: "%.2f", x) }
