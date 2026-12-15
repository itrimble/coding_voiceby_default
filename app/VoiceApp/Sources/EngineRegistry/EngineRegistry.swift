import Foundation
import VoiceCore
import EngineFluid
import EngineApple

/// The one place that knows which engine type loads which catalogue entry. The app and the
/// benchmark both call it, so they can never disagree about what a model id means.
public enum EngineRegistry {
    public static func make(for entry: ModelEntry) throws -> any SpeechEngine {
        switch entry.engine {
        case "fluid.parakeet":
            return FluidParakeetEngine()
        case "apple.speech":
            if #available(macOS 26.0, *) { return AppleSpeechEngine() }
            throw EngineError.unsupported("Apple's on-device speech needs macOS 26")
        default:
            throw EngineError.unsupported("no engine named \(entry.engine)")
        }
    }
}
