import Foundation

/// How the key behaves. Handy's default is the same hold-or-tap mix.
public enum Activation: String, Codable, CaseIterable, Sendable {
    /// Dictate while the key is down.
    case hold
    /// Press once to start, press again to stop.
    case toggle
    /// A quick tap latches the recording on; a long press behaves like `hold`.
    case holdOrToggle
}

public enum PasteMode: String, Codable, CaseIterable, Sendable {
    /// Put the text on the clipboard and press Command-V (fast, works nearly everywhere).
    case clipboardPaste
    /// Type the characters as key events (slower; for fields that block paste).
    case typeKeys
}

/// The six menu bar marks in `branding/`. The raw value is also the asset basename, so adding a
/// drawing means adding a case and two PNGs, nothing else.
public enum MenuBarIcon: String, Codable, CaseIterable, Sendable, Identifiable {
    case arc, wave, bubble, keycap, monogram, pulse

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .arc: "Arc"
        case .wave: "Wave"
        case .bubble: "Bubble"
        case .keycap: "Keycap"
        case .monogram: "Signal V"
        case .pulse: "Pulse"
        }
    }
}

/// Used when no specific input device is pinned.
public enum MicrophonePolicy: String, Codable, Sendable {
    case system, bluetoothOnly, preferBluetooth
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var hotkey: Hotkey
    public var cancelKey: Hotkey
    public var activation: Activation
    public var holdThresholdMs: Int
    /// Keep recording this long after the key is released, so the end of the last word is not clipped.
    public var tailMs: Int
    /// A specific Core Audio input takes precedence over the automatic choices.
    public var microphoneUID: String?
    public var microphonePolicy: MicrophonePolicy = .system
    public var modelID: String
    /// Language hint for engines that take one; nil lets the engine decide.
    public var language: String?
    public var cleaner: TextCleaner
    public var pasteMode: PasteMode
    public var restoreClipboard: Bool
    public var historyLimit: Int
    public var soundFeedback: Bool
    /// Free the model's memory after this many idle minutes; 0 keeps it loaded.
    public var unloadAfterMinutes: Int
    /// Which hand-drawn menu bar mark to use. SF Symbols remain the fallback when an asset is missing.
    public var menuBarIcon: MenuBarIcon
    /// Breathe the menu bar mark while the microphone is live, the same rhythm as the overlay.
    public var menuBarPulse: Bool
    /// Optional shell command that polishes the transcript (stdin in, stdout out). Empty disables it.
    public var postProcessCommand: String
    public var postProcessTimeout: Double

    /// Right Option, not Left Shift: Handy owns Left Shift on this Mac and both apps would
    /// otherwise paste every dictation twice while they coexist.
    public static let `default` = AppSettings(
        hotkey: .rightOption, cancelKey: .escape, activation: .holdOrToggle, holdThresholdMs: 300,
        tailMs: 150, microphoneUID: nil, modelID: "parakeet-v2-en", language: nil,
        cleaner: TextCleaner(), pasteMode: .clipboardPaste, restoreClipboard: true,
        historyLimit: 50, soundFeedback: false, unloadAfterMinutes: 5, menuBarIcon: .arc,
        postProcessCommand: "", postProcessTimeout: 8, menuBarPulse: true)

    public init(hotkey: Hotkey, cancelKey: Hotkey, activation: Activation, holdThresholdMs: Int, tailMs: Int,
                microphoneUID: String?, modelID: String, language: String?, cleaner: TextCleaner,
                pasteMode: PasteMode, restoreClipboard: Bool, historyLimit: Int, soundFeedback: Bool,
                unloadAfterMinutes: Int, menuBarIcon: MenuBarIcon,
                postProcessCommand: String, postProcessTimeout: Double, menuBarPulse: Bool) {
        self.hotkey = hotkey; self.cancelKey = cancelKey; self.activation = activation
        self.holdThresholdMs = holdThresholdMs; self.tailMs = tailMs; self.microphoneUID = microphoneUID
        self.modelID = modelID; self.language = language; self.cleaner = cleaner; self.pasteMode = pasteMode
        self.restoreClipboard = restoreClipboard; self.historyLimit = historyLimit
        self.soundFeedback = soundFeedback; self.unloadAfterMinutes = unloadAfterMinutes
        self.menuBarIcon = menuBarIcon
        self.postProcessCommand = postProcessCommand
        self.postProcessTimeout = postProcessTimeout
        self.menuBarPulse = menuBarPulse
    }

    /// Tolerant decoding: a settings file written by an older build still loads, with new
    /// fields at their defaults, instead of resetting everything.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let d = AppSettings.default
        hotkey = try c.decodeIfPresent(Hotkey.self, forKey: .hotkey) ?? d.hotkey
        cancelKey = try c.decodeIfPresent(Hotkey.self, forKey: .cancelKey) ?? d.cancelKey
        activation = try c.decodeIfPresent(Activation.self, forKey: .activation) ?? d.activation
        holdThresholdMs = try c.decodeIfPresent(Int.self, forKey: .holdThresholdMs) ?? d.holdThresholdMs
        tailMs = try c.decodeIfPresent(Int.self, forKey: .tailMs) ?? d.tailMs
        microphoneUID = try c.decodeIfPresent(String.self, forKey: .microphoneUID)
        microphonePolicy = (try c.decodeIfPresent(String.self, forKey: .microphonePolicy))
            .flatMap(MicrophonePolicy.init(rawValue:)) ?? .system
        modelID = try c.decodeIfPresent(String.self, forKey: .modelID) ?? d.modelID
        language = try c.decodeIfPresent(String.self, forKey: .language)
        cleaner = try c.decodeIfPresent(TextCleaner.self, forKey: .cleaner) ?? d.cleaner
        pasteMode = try c.decodeIfPresent(PasteMode.self, forKey: .pasteMode) ?? d.pasteMode
        restoreClipboard = try c.decodeIfPresent(Bool.self, forKey: .restoreClipboard) ?? d.restoreClipboard
        historyLimit = try c.decodeIfPresent(Int.self, forKey: .historyLimit) ?? d.historyLimit
        soundFeedback = try c.decodeIfPresent(Bool.self, forKey: .soundFeedback) ?? d.soundFeedback
        unloadAfterMinutes = try c.decodeIfPresent(Int.self, forKey: .unloadAfterMinutes) ?? d.unloadAfterMinutes
        // A settings file from a newer build may name a mark this build doesn't know yet.
        menuBarIcon = (try c.decodeIfPresent(String.self, forKey: .menuBarIcon))
            .flatMap(MenuBarIcon.init(rawValue:)) ?? d.menuBarIcon
        postProcessCommand = try c.decodeIfPresent(String.self, forKey: .postProcessCommand) ?? d.postProcessCommand
        postProcessTimeout = try c.decodeIfPresent(Double.self, forKey: .postProcessTimeout) ?? d.postProcessTimeout
        menuBarPulse = try c.decodeIfPresent(Bool.self, forKey: .menuBarPulse) ?? d.menuBarPulse
    }

    enum Keys: String, CodingKey {
        case hotkey, cancelKey, activation, holdThresholdMs, tailMs, microphoneUID, microphonePolicy, modelID, language
        case cleaner, pasteMode, restoreClipboard, historyLimit, soundFeedback, unloadAfterMinutes, menuBarIcon
        case postProcessCommand, postProcessTimeout, menuBarPulse
    }
}

public struct SettingsStore: Sendable {
    public let url: URL
    public init(url: URL) { self.url = url }

    public func load() -> AppSettings {
        guard let data = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return .default
        }
        return s
    }

    public func save(_ settings: AppSettings) throws {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try PrivateFile.write(enc.encode(settings), to: url)
    }
}

/// Where everything lives. `VOICEBY_HOME` redirects it, which the tests and the benchmark use.
public struct AppPaths: Sendable {
    public let home: URL
    public init(home: URL) { self.home = home }

    public static var `default`: AppPaths {
        if let override = ProcessInfo.processInfo.environment["VOICEBY_HOME"], !override.isEmpty {
            return AppPaths(home: URL(fileURLWithPath: override, isDirectory: true))
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return AppPaths(home: support.appendingPathComponent("VoiceByDefault", isDirectory: true))
    }

    public var models: URL { home.appendingPathComponent("Models", isDirectory: true) }
    public var settings: URL { home.appendingPathComponent("settings.json") }
    public var history: URL { home.appendingPathComponent("history.json") }

    /// Files written before this rule existed are still 0644; fix them on launch.
    public func tightenPermissions() {
        let fm = FileManager.default
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home.path)
        for name in ["settings.json", "history.json", "custom-models.json"] {
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: home.appendingPathComponent(name).path)
        }
    }
}
