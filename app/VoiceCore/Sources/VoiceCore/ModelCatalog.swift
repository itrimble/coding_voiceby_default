import Foundation

/// A model the app knows how to run. Entries are data, so adding a model is a catalogue
/// line, not a code change, as long as an existing engine can load its files.
public struct ModelEntry: Codable, Equatable, Identifiable, Sendable {
    public enum Task: String, Codable, Sendable { case speechToText, textToSpeech }

    public var id: String
    public var name: String
    public var task: Task
    /// Which `SpeechEngine` loads it, for example "fluid.parakeet" or "apple.speech".
    public var engine: String
    /// Engine-specific settings, such as the Parakeet version ("ultra", "v3").
    public var options: [String: String]
    /// Hugging Face repo, or nil for a model that ships with macOS and needs no download.
    public var repo: String?
    /// Globs of the files that variant loads. The repo usually holds other precisions too, and
    /// only these count toward the size cap and the download.
    public var include: [String]
    /// Folder inside the repo the engine should be pointed at (for example "q8"), if any.
    public var loadSubpath: String?
    public var license: String
    public var languages: [String]
    public var streaming: Bool
    public var note: String

    public init(id: String, name: String, task: Task = .speechToText, engine: String,
                options: [String: String] = [:], repo: String? = nil, include: [String] = [],
                loadSubpath: String? = nil, license: String, languages: [String],
                streaming: Bool = false, note: String = "") {
        self.id = id; self.name = name; self.task = task; self.engine = engine; self.options = options
        self.repo = repo; self.include = include; self.loadSubpath = loadSubpath; self.license = license
        self.languages = languages; self.streaming = streaming; self.note = note
    }

    public var isSystem: Bool { repo == nil }
}

public enum ModelCatalog {
    /// The curated list. Sizes are not stored here: they come from the Hub at install time, so
    /// the cap is checked against the files that will really be downloaded.
    public static let builtIn: [ModelEntry] = [
        ModelEntry(
            id: "apple-speech", name: "Apple on-device speech", engine: "apple.speech",
            license: "Part of macOS", languages: ["system"], streaming: true,
            note: "Built into macOS 26. Nothing to download; a good baseline and a fallback."),
        ModelEntry(
            id: "parakeet-ultra", name: "Parakeet Ultra 0.6B", engine: "fluid.parakeet",
            options: ["version": "ultra"], repo: "FluidInference/parakeet-ultra-coreml",
            include: ["Preprocessor.mlmodelc/**", "Encoder.mlmodelc/**", "Decoder.mlmodelc/**",
                      "JointDecisionv3.mlmodelc/**", "parakeet_vocab.json", "parakeet_v3_vocab.json"],
            license: "CC-BY-4.0", languages: ["en", "multi-eu"],
            note: "Neural Engine. FluidAudio's newer Parakeet build. No published English error rate found, so it is not the default."),
        ModelEntry(
            id: "parakeet-v2-en", name: "Parakeet 0.6B v2 (English)", engine: "fluid.parakeet",
            options: ["version": "v2"], repo: "FluidInference/parakeet-tdt-0.6b-v2-coreml",
            include: ["Preprocessor.mlmodelc/**", "Encoder.mlmodelc/**", "Decoder.mlmodelc/**",
                      "JointDecision.mlmodelc/**", "parakeet_vocab.json"],
            license: "CC-BY-4.0", languages: ["en"],
            note: "English only. Neural Engine. Published English error rate 4.11% (Handy's model benchmark); the default."),
        ModelEntry(
            id: "parakeet-v3", name: "Parakeet 0.6B v3 (25 languages)", engine: "fluid.parakeet",
            options: ["version": "v3"], repo: "FluidInference/parakeet-tdt-0.6b-v3-coreml",
            include: ["Preprocessor.mlmodelc/**", "Encoder.mlmodelc/**", "Decoder.mlmodelc/**",
                      "JointDecisionv3.mlmodelc/**", "parakeet_vocab.json", "parakeet_v3_vocab.json"],
            license: "CC-BY-4.0", languages: ["multi-eu"],
            note: "25 European languages. Neural Engine."),
    ]

    public static func entry(id: String, in catalogue: [ModelEntry] = builtIn) -> ModelEntry? {
        catalogue.first { $0.id == id }
    }
}
