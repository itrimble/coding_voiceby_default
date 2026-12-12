import Foundation

/// What every speech-to-text backend has to be. The app only ever talks to this, so a new
/// model family is a new conforming type plus a catalogue entry, nothing else.
public protocol SpeechEngine: Sendable {
    /// Stable id the catalogue refers to, for example "fluid.parakeet".
    var engineID: String { get }

    /// Load the catalogue `entry`. `installed` is its folder from the model store, or nil for
    /// engines that need no files, such as Apple's built-in recogniser. Calling it again swaps
    /// the model. Engines read their settings (for example the Parakeet version) from
    /// `entry.options`.
    func load(_ entry: ModelEntry, installed: InstalledModel?, language: String?) async throws

    /// Transcribe 16 kHz mono samples in the range -1...1.
    func transcribe(_ samples: [Float]) async throws -> Transcript

    /// Release the model's memory. A later `transcribe` must fail until `load` runs again.
    func unload() async
}

public struct Transcript: Equatable, Sendable {
    public var text: String
    public var language: String?
    /// Seconds spent inside the engine, for the benchmark and the history.
    public var engineSeconds: Double

    public init(text: String, language: String? = nil, engineSeconds: Double = 0) {
        self.text = text; self.language = language; self.engineSeconds = engineSeconds
    }
}

public enum EngineError: Error, Equatable, LocalizedError, Sendable {
    case notLoaded
    case modelMissing(String)
    case unsupported(String)
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .notLoaded: return "No speech model is loaded."
        case .modelMissing(let what): return "The model files are missing: \(what)."
        case .unsupported(let why): return "Not supported here: \(why)."
        case .failed(let why): return "Transcription failed: \(why)."
        }
    }
}
