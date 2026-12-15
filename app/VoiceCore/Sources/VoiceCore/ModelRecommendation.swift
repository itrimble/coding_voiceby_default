import Foundation

/// Everything needed to make a local choice. No serial number, recording or text.
public struct ModelProfile: Sendable {
    public let appleSilicon: Bool
    public let memoryGiB: Int
    public let freeBytes: Int64
    public let language: String
    public let systemSpeech: Bool

    public init(appleSilicon: Bool, memoryGiB: Int, freeBytes: Int64, language: String, systemSpeech: Bool) {
        self.appleSilicon = appleSilicon
        self.memoryGiB = memoryGiB
        self.freeBytes = freeBytes
        self.language = String(language.lowercased().prefix { $0 != "-" && $0 != "_" })
        self.systemSpeech = systemSpeech
    }
}

/// Release-to-text times come from the existing local history. Clearing history resets the evidence.
public struct ModelTiming: Sendable {
    public let modelID: String
    public let duration: Double
    public let latency: Double

    public init(modelID: String, duration: Double, latency: Double) {
        self.modelID = modelID
        self.duration = duration
        self.latency = latency
    }
}

public struct ModelRecommendation: Equatable, Sendable {
    public let id: String?
    public let reason: String

    // NVIDIA's Parakeet TDT v3 language list. Only recommend variants with known coverage.
    private static let european: Set<String> = [
        "bg", "hr", "cs", "da", "nl", "en", "et", "fi", "fr", "de", "el", "hu", "it",
        "lv", "lt", "mt", "pl", "pt", "ro", "sk", "sl", "es", "sv", "ru", "uk",
    ]

    public static func choose(for mac: ModelProfile, installed: Set<String>, sizes: [String: Int64],
                              timings: [ModelTiming] = [], limits: ModelStore.Limits = .init()) -> Self {
        func system(_ reason: String) -> Self {
            if mac.systemSpeech {
                return Self(id: "apple-speech", reason: reason + " macOS manages any language downloads.")
            }
            return Self(id: nil, reason: reason + " Apple speech is unavailable for this Mac or language.")
        }
        guard mac.appleSilicon else {
            return system("The bundled Parakeet engines target Apple silicon.")
        }
        guard european.contains(mac.language) else {
            return system("This language is outside Parakeet v3’s 25 languages.")
        }
        let english = mac.language == "en"
        let candidates = english ? ["parakeet-v2-en", "parakeet-v3"] : ["parakeet-v3"]
        let local = candidates.filter(installed.contains)
        if local.count > 1, let measured = measuredChoice(local, timings: timings) { return measured }
        if let first = local.first {
            return Self(id: first, reason: "Already installed with support for this language. No download needed.")
        }
        // This is a preference for smaller Macs, not a hard requirement for running Core ML.
        if mac.memoryGiB <= 8 && mac.systemSpeech {
            return system("With \(mac.memoryGiB) GB of memory, start with the system recognizer.")
        }
        let room = max(0, mac.freeBytes - limits.minFreeBytesAfter)
        guard room > 0 else { return system("Keep 5 GB free before installing another model.") }
        for id in candidates {
            guard let bytes = sizes[id] else { continue }
            if bytes > 0, bytes <= min(room, limits.maxModelBytes) {
                let detail = id == "parakeet-v2-en" ? "English only" : "25 languages"
                return Self(id: id, reason: "\(detail). Runs on Apple silicon and fits with 5 GB left free.")
            }
        }
        if let first = candidates.first(where: { sizes[$0] == nil }) {
            return Self(id: first, reason: "Matches this language. Check the download size and available space before installing.")
        }
        return system("The compatible downloads exceed the size limit or would leave less than 5 GB free.")
    }

    /// Compare similar short utterances only. A small difference or one lucky result cannot win.
    private static func measuredChoice(_ models: [String], timings: [ModelTiming]) -> Self? {
        var medians: [(String, Double)] = []
        for id in models {
            let values = timings.filter {
                $0.modelID == id && (2...6).contains($0.duration) && (0.001...60).contains($0.latency)
            }.prefix(15).map(\.latency).sorted()
            guard values.count >= 3 else { return nil }
            let median = (values[(values.count - 1) / 2] + values[values.count / 2]) / 2
            medians.append((id, median))
        }
        medians.sort { $0.1 < $1.1 }
        guard medians.count >= 2, medians[0].1 < medians[1].1 * 0.85 else { return nil }
        let ms = Int((medians[0].1 * 1000).rounded())
        return Self(id: medians[0].0,
                    reason: "Faster on this Mac for 2–6 second dictations. Median time to text after release was \(ms) ms.")
    }
}

public enum ModelCheckSchedule {
    public static func isDue(enabled: Bool, lastAttempt: Date?, now: Date = Date()) -> Bool {
        guard enabled else { return false }
        guard let lastAttempt else { return true }
        let elapsed = now.timeIntervalSince(lastAttempt)
        return elapsed < 0 || elapsed >= 24 * 60 * 60
    }
}
