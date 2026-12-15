import Foundation
import Speech
import AVFoundation
import VoiceCore

/// macOS 26's built-in recogniser (SpeechAnalyzer / SpeechTranscriber). It needs no model download
/// from us, so it is both the baseline every other engine has to beat and the fallback when a
/// download fails. Language assets are fetched by the system on first use.
@available(macOS 26.0, *)
public actor AppleSpeechEngine: SpeechEngine {
    public nonisolated let engineID = "apple.speech"

    private var locale = Locale(identifier: "en_US")
    private var ready = false

    public init() {}

    public func load(_ entry: ModelEntry, installed: InstalledModel?, language: String?) async throws {
        let wanted = Locale(identifier: language ?? Locale.current.identifier)
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) else {
            throw EngineError.unsupported("macOS has no on-device speech model for \(wanted.identifier)")
        }
        let probe = SpeechTranscriber(locale: supported, preset: .transcription)
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [probe]) {
                try await request.downloadAndInstall()
            }
        } catch {
            throw EngineError.failed("could not install the system speech assets: \(error.localizedDescription)")
        }
        locale = supported
        ready = true
    }

    public func transcribe(_ samples: [Float]) async throws -> Transcript {
        guard ready else { throw EngineError.notLoaded }
        let started = Date()
        // A fresh analyzer per utterance: the system recogniser is built around one stream per session.
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw EngineError.unsupported("no compatible audio format")
        }
        let buffer = try Self.buffer(from: samples, as: format)

        let (inputs, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
        continuation.yield(AnalyzerInput(buffer: buffer))
        continuation.finish()

        let collector = Task { () -> [String] in
            var parts: [String] = []
            for try await result in transcriber.results { parts.append(String(result.text.characters)) }
            return parts
        }
        do {
            _ = try await analyzer.analyzeSequence(inputs)
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            let parts = try await collector.value
            let text = parts.joined(separator: " ").replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return Transcript(text: text, language: locale.identifier, engineSeconds: Date().timeIntervalSince(started))
        } catch {
            collector.cancel()
            throw EngineError.failed(error.localizedDescription)
        }
    }

    public func unload() async { ready = false }

    /// 16 kHz mono floats → whatever format the analyzer asked for.
    static func buffer(from samples: [Float], as format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        guard let source = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false),
              let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(max(samples.count, 1))) else {
            throw EngineError.failed("could not allocate an audio buffer")
        }
        input.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in
            if let dst = input.floatChannelData?[0], let base = src.baseAddress { dst.update(from: base, count: samples.count) }
        }
        if format.sampleRate == 16_000, format.channelCount == 1, format.commonFormat == .pcmFormatFloat32 { return input }

        guard let converter = AVAudioConverter(from: source, to: format) else {
            throw EngineError.unsupported("cannot convert 16 kHz audio to \(format)")
        }
        let capacity = AVAudioFrameCount(Double(samples.count) * format.sampleRate / 16_000) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
            throw EngineError.failed("could not allocate a conversion buffer")
        }
        var supplied = false
        var failure: NSError?
        converter.convert(to: output, error: &failure) { _, status in
            if supplied { status.pointee = .endOfStream; return nil }
            supplied = true; status.pointee = .haveData; return input
        }
        if let failure { throw EngineError.failed(failure.localizedDescription) }
        return output
    }
}
