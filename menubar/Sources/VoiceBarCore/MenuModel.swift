import Foundation

public enum MenuAction: Equatable {
    case toggleNarration
    case toggleDictation
    case repeatLast
    case stopSpeaking
    case setVoice(String)
    case setSpeed(Double)
    case setVolume(Double)
    case openSettings
    case openConfig
    case quit
}

public enum DictationState: Equatable {
    case on
    case off
    case working(String)
    case unknown

    public var isOn: Bool? {
        switch self {
        case .on: return true
        case .off: return false
        case .working, .unknown: return nil
        }
    }
}

public struct MenuItemModel: Equatable {
    public enum Kind: Equatable {
        case header
        case item
        case separator
        case submenu([MenuItemModel])
    }

    public var kind: Kind
    public var title: String
    public var action: MenuAction?
    public var checked: Bool
    public var enabled: Bool
    public var keyEquivalent: String

    public init(_ kind: Kind = .item, _ title: String = "", action: MenuAction? = nil, checked: Bool = false,
                enabled: Bool = true, key: String = "") {
        self.kind = kind
        self.title = title
        self.action = action
        self.checked = checked
        self.enabled = enabled
        self.keyEquivalent = key
    }

    static let separator = MenuItemModel(.separator)
}

public struct MenuContext: Equatable {
    public var state: VoiceState?
    public var dictation: DictationState
    public var voices: [String]
    public var version: String
    public var voiceError: String?

    public init(state: VoiceState?, dictation: DictationState, voices: [String] = [], version: String = "dev",
                voiceError: String? = nil) {
        self.state = state
        self.dictation = dictation
        self.voices = voices
        self.version = version
        self.voiceError = voiceError
    }
}

public enum VoiceNames {
    static let accents: [(key: Character, title: String)] = [
        ("a", "American English"), ("b", "British English"), ("e", "Spanish"), ("f", "French"),
        ("h", "Hindi"), ("i", "Italian"), ("j", "Japanese"), ("p", "Brazilian Portuguese"),
        ("z", "Mandarin Chinese"),
    ]

    /// "af_heart" becomes "Heart (female)".
    public static func display(_ id: String) -> String {
        let parts = id.split(separator: "_", maxSplits: 1)
        guard parts.count == 2 else { return id }
        let name = parts[1].replacingOccurrences(of: "_", with: " ").capitalized
        switch parts[0].dropFirst().first {
        case "f"?: return "\(name) (female)"
        case "m"?: return "\(name) (male)"
        default: return name
        }
    }
}

public enum MenuModel {
    public static let speeds: [Double] = [0.8, 0.9, 1.0, 1.1, 1.2, 1.3]
    public static let volumes: [Double] = [0.2, 0.4, 0.6, 0.8, 1.0]

    public static func build(_ ctx: MenuContext) -> [MenuItemModel] {
        let state = ctx.state
        var items: [MenuItemModel] = [
            MenuItemModel(.header, "Voice by Default v\(ctx.version)", enabled: false),
            .separator,
        ]

        // The two switches.
        if let state = state {
            let mutedInConfig = state.muted && state.configMuted == true
            items.append(MenuItemModel(.item, mutedInConfig ? "Narration (muted in config.toml)" : "Narration",
                                       action: .toggleNarration, checked: !state.muted))
        } else {
            items.append(MenuItemModel(.item, "Narration (voice command needs updating)", enabled: false))
        }
        switch ctx.dictation {
        case .on: items.append(MenuItemModel(.item, "Dictation (Handy)", action: .toggleDictation, checked: true))
        case .off: items.append(MenuItemModel(.item, "Dictation (Handy)", action: .toggleDictation))
        case .working(let text): items.append(MenuItemModel(.item, text, enabled: false))
        case .unknown: items.append(MenuItemModel(.item, "Dictation (Handy not found)", enabled: false))
        }
        items.append(.separator)

        items.append(MenuItemModel(.item, "Repeat Last Summary", action: .repeatLast, enabled: state != nil))
        items.append(MenuItemModel(.item, "Stop Speaking", action: .stopSpeaking, enabled: state != nil))
        items.append(.separator)

        if let state = state {
            items.append(voiceMenu(ctx, state))
            items.append(MenuItemModel(.submenu(speeds.map { value in
                MenuItemModel(.item, speedTitle(value), action: .setSpeed(value), checked: same(state.speed, value))
            }), "Speed: \(speedTitle(state.speed))"))
            items.append(MenuItemModel(.submenu(volumes.map { value in
                MenuItemModel(.item, volumeTitle(value), action: .setVolume(value), checked: same(state.volume, value))
            }), "Volume: \(volumeTitle(state.volume))"))
            items.append(.separator)
        }

        items.append(MenuItemModel(.item, "Settings…", action: .openSettings, key: ","))
        items.append(MenuItemModel(.item, "Open Config File", action: .openConfig, enabled: state != nil))
        items.append(.separator)
        items.append(MenuItemModel(.item, "Quit Voice Bar", action: .quit, key: "q"))
        return items
    }

    static func voiceMenu(_ ctx: MenuContext, _ state: VoiceState) -> MenuItemModel {
        let title = "Voice: \(VoiceNames.display(state.voice))"
        guard !ctx.voices.isEmpty else {
            var children = [MenuItemModel(.item, VoiceNames.display(state.voice), checked: true, enabled: false)]
            children.append(MenuItemModel(.item, ctx.voiceError ?? "Voice list not loaded yet", enabled: false))
            return MenuItemModel(.submenu(children), title)
        }
        var groups: [MenuItemModel] = []
        var placed = Set<String>()
        for accent in VoiceNames.accents {
            let ids = ctx.voices.filter { $0.first == accent.key }
            placed.formUnion(ids)
            guard !ids.isEmpty else { continue }
            groups.append(MenuItemModel(.submenu(ids.map { id in
                MenuItemModel(.item, VoiceNames.display(id), action: .setVoice(id), checked: id == state.voice)
            }), accent.title))
        }
        let others = ctx.voices.filter { !placed.contains($0) }
        if !others.isEmpty {
            groups.append(MenuItemModel(.submenu(others.map { id in
                MenuItemModel(.item, id, action: .setVoice(id), checked: id == state.voice)
            }), "Other"))
        }
        return MenuItemModel(.submenu(groups), title)
    }

    static func same(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.001 }
    public static func speedTitle(_ value: Double) -> String { String(format: "%.1f×", value) }
    public static func volumeTitle(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

    /// Plain-text picture of a menu, for `VoiceBar --print-menu` and tests.
    public static func render(_ items: [MenuItemModel], indent: Int = 0) -> String {
        var lines: [String] = []
        let pad = String(repeating: "  ", count: indent)
        for item in items {
            switch item.kind {
            case .separator:
                lines.append(pad + "----")
            case .header:
                lines.append(pad + item.title)
            case .item:
                let mark = item.checked ? "[x] " : item.action == .toggleNarration || item.action == .toggleDictation ? "[ ] " : ""
                let key = item.keyEquivalent.isEmpty ? "" : "   ⌘" + item.keyEquivalent.uppercased()
                lines.append(pad + mark + item.title + (item.enabled ? "" : "  (disabled)") + key)
            case .submenu(let children):
                lines.append(pad + item.title + " >")
                lines.append(render(children, indent: indent + 1))
            }
        }
        return lines.joined(separator: "\n")
    }
}
