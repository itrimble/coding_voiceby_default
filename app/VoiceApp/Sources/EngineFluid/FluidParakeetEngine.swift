import Foundation
import CoreML
import FluidAudio
import VoiceCore

/// Parakeet TDT (v2, v3, Ultra) through FluidAudio: Core ML models that run on the Neural Engine,
/// which is what keeps CPU and RAM use low. Models come from a folder the model store owns and
/// are loaded with `loadLocal`, which never touches the network or FluidAudio's own cache, so
/// the size cap and the swap logic have one source of truth.
public actor FluidParakeetEngine: SpeechEngine {
    public nonisolated let engineID = "fluid.parakeet"

    private var manager: AsrManager?

    public init() {}

    static func version(for entry: ModelEntry) throws -> AsrModelVersion {
        switch entry.options["version"] {
        case "ultra": return .ultra
        case "v2": return .v2
        case "v3": return .v3
        default: throw EngineError.unsupported("unknown Parakeet version \(entry.options["version"] ?? "nil") for \(entry.id)")
        }
    }

    public func load(_ entry: ModelEntry, installed: InstalledModel?, language: String?) async throws {
        guard let installed else { throw EngineError.modelMissing(entry.name) }
        let version = try Self.version(for: entry)
        await unload()
        do {
            let models = try AsrModels.loadLocal(from: installed.loadDirectory, version: version)
            let asr = AsrManager()
            try await asr.loadModels(models)
            manager = asr
        } catch {
            throw EngineError.failed("could not load \(entry.name): \(error.localizedDescription)")
        }
    }

    public func transcribe(_ samples: [Float]) async throws -> Transcript {
        guard let manager else { throw EngineError.notLoaded }
        let started = Date()
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        do {
            let result = try await manager.transcribe(samples, decoderState: &state)
            return Transcript(text: result.text, language: nil, engineSeconds: Date().timeIntervalSince(started))
        } catch {
            throw EngineError.failed(error.localizedDescription)
        }
    }

    public func unload() async {
        await manager?.cleanup()
        manager = nil
    }
}
