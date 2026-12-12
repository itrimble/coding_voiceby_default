import Foundation

/// Where the voice stack lives. Honours VOICE_STACK_HOME, as the Python side does.
public struct VoiceStackPaths: Equatable {
    public let home: String

    public init(home: String) { self.home = home }

    public static func current(environment: [String: String] = ProcessInfo.processInfo.environment) -> VoiceStackPaths {
        if let custom = environment["VOICE_STACK_HOME"], !custom.isEmpty { return VoiceStackPaths(home: custom) }
        return VoiceStackPaths(home: NSHomeDirectory() + "/.voice-stack")
    }

    public var voiceBinary: String { home + "/bin/voice" }
    public var muteFlag: String { home + "/muted" }
    public var config: String { home + "/config.toml" }
    public var log: String { home + "/logs/narrator.log" }
}
