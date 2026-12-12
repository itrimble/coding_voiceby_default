import Foundation

/// A folder of clips plus what each one says. Lives under Application Support, never in the repo:
/// the recordings are the user's own voice and this repository is public.
struct BenchSet: Codable {
    struct Clip: Codable {
        var file: String
        /// What was actually said, if known.
        var reference: String?
        /// Where `reference` came from: "script" (read aloud, exact), "corrected" (a person fixed it),
        /// or "handy" (Handy's own output, which is a guess, not a truth).
        var referenceSource: String?
    }
    var name: String
    var clips: [Clip]
}

struct ClipResult: Codable {
    var file: String
    var audioSeconds: Double
    /// Median wall time of the repeat runs.
    var medianSeconds: Double
    var runSeconds: [Double]
    var text: String
    var errors: Int?
    var referenceWords: Int?
    var referenceSource: String?
}

struct EngineResult: Codable {
    var modelID: String
    var modelName: String
    var license: String
    var modelBytes: Int64
    var loadSeconds: Double
    /// Load time of the very first run on this Mac, which includes the one-off Core ML /
    /// Neural Engine compile. Filled in by `compare`; `loadSeconds` is the everyday figure.
    var firstEverLoadSeconds: Double?
    /// First transcription after load.
    var coldFirstCallSeconds: Double
    /// Growth in the summed resident size (RSS) of the system's Neural Engine and speech daemons
    /// between before the model loaded and after the clips ran. Coarse: those daemons serve every
    /// app on the Mac, so other activity moves it too.
    var daemonGrowthMB: Double?
    var footprintBeforeMB: Double
    var footprintAfterLoadMB: Double
    var footprintPeakMB: Double
    var footprintAfterUnloadMB: Double
    /// Peak resident set of the whole process (getrusage), a second opinion on the footprint figures.
    var peakResidentMB: Double?
    var clips: [ClipResult]
    var failure: String?

    var totalAudioSeconds: Double { clips.reduce(0) { $0 + $1.audioSeconds } }
    var totalMedianSeconds: Double { clips.reduce(0) { $0 + $1.medianSeconds } }
    var rtfx: Double { totalMedianSeconds > 0 ? totalAudioSeconds / totalMedianSeconds : 0 }
    var wer: Double? {
        let scored = clips.filter { $0.errors != nil && ($0.referenceWords ?? 0) > 0 }
        let words = scored.reduce(0) { $0 + ($1.referenceWords ?? 0) }
        guard words > 0 else { return nil }
        return Double(scored.reduce(0) { $0 + ($1.errors ?? 0) }) / Double(words) * 100
    }
}

func median(_ xs: [Double]) -> Double {
    let s = xs.sorted()
    guard !s.isEmpty else { return 0 }
    return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
}

func mb(_ bytes: Int64) -> Double { Double(bytes) / 1_048_576 }

func log(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }
