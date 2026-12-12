import Foundation

/// What `voice state` prints.
public struct VoiceState: Codable, Equatable {
    public var muted: Bool
    public var mutedBy: String?
    public var configMuted: Bool?  // nil from an older `voice` command; treat as false
    public var voice: String
    public var speed: Double
    public var volume: Double
    public var langCode: String
    public var label: String
    public var speakHeadless: Bool
    public var configPath: String

    public init(muted: Bool = false, mutedBy: String? = nil, configMuted: Bool? = nil,
                voice: String = "af_heart", speed: Double = 1.0,
                volume: Double = 0.8, langCode: String = "a", label: String = "project",
                speakHeadless: Bool = false, configPath: String = "") {
        self.muted = muted
        self.mutedBy = mutedBy
        self.configMuted = configMuted
        self.voice = voice
        self.speed = speed
        self.volume = volume
        self.langCode = langCode
        self.label = label
        self.speakHeadless = speakHeadless
        self.configPath = configPath
    }
}

public enum VoiceCLIError: Error, Equatable, CustomStringConvertible {
    case failed(String)
    case unreadable(String)

    public var description: String {
        switch self {
        case .failed(let message): return message.isEmpty ? "the voice command failed" : message
        case .unreadable(let what): return "could not read the voice command's answer: \(what)"
        }
    }
}

/// A thin wrapper over ~/.voice-stack/bin/voice. All the real logic lives in that command.
public final class VoiceCLI {
    private let binary: String
    private let runner: CommandRunner
    private let decoder: JSONDecoder

    public init(binary: String, runner: CommandRunner) {
        self.binary = binary
        self.runner = runner
        self.decoder = JSONDecoder()
        self.decoder.keyDecodingStrategy = .convertFromSnakeCase
    }

    public func state() throws -> VoiceState {
        let result = runner.run(binary, ["state"], timeout: 5)
        guard result.succeeded else { throw VoiceCLIError.failed(result.errorText) }
        do {
            return try decoder.decode(VoiceState.self, from: Data(result.stdout.utf8))
        } catch {
            throw VoiceCLIError.unreadable(String(result.stdout.prefix(80)))
        }
    }

    /// Narration on or off. `voice on` only clears the flag file, so a config that says muted = true
    /// needs its own line cleared too.
    @discardableResult
    public func setMuted(_ muted: Bool, clearConfig: Bool = false) -> CommandResult {
        let result = runner.run(binary, [muted ? "off" : "on"], timeout: 5)
        if !muted && clearConfig && result.succeeded { return set("muted", "false") }
        return result
    }

    @discardableResult
    public func set(_ key: String, _ value: String) -> CommandResult {
        runner.run(binary, ["set", key, value], timeout: 5)
    }

    @discardableResult
    public func repeatLast() -> CommandResult { runner.run(binary, ["again"], timeout: 5) }

    @discardableResult
    public func stopSpeaking() -> CommandResult { runner.run(binary, ["stop"], timeout: 5) }

    @discardableResult
    public func tryVoice(_ name: String) -> CommandResult { runner.run(binary, ["try", name], timeout: 5) }

    /// The voices the local model offers. Asks the Kokoro server, so it can be slow: never call it on the main thread.
    public func voices() throws -> [String] {
        let result = runner.run(binary, ["voices", "--json"], timeout: 12)
        guard result.succeeded else { throw VoiceCLIError.failed(result.errorText) }
        struct Reply: Decodable { var voices: [String] }
        do {
            return try JSONDecoder().decode(Reply.self, from: Data(result.stdout.utf8)).voices
        } catch {
            throw VoiceCLIError.unreadable(String(result.stdout.prefix(80)))
        }
    }
}
