import Foundation

/// A dictation key. Modifier keys on their own (Right Option, Right Command, Fn) are the
/// default because they never type anything, so holding one cannot insert a stray character.
public struct Hotkey: Codable, Equatable, Hashable, Sendable {
    public var keyCode: UInt16
    /// Device-independent modifier flags (CGEventFlags raw values) that must be down for a
    /// regular key to count. Ignored for modifier keys.
    public var modifiers: UInt64

    public init(keyCode: UInt16, modifiers: UInt64 = 0) {
        self.keyCode = keyCode; self.modifiers = modifiers
    }

    public static let rightOption = Hotkey(keyCode: 61)
    public static let rightCommand = Hotkey(keyCode: 54)
    public static let leftShift = Hotkey(keyCode: 56)
    public static let escape = Hotkey(keyCode: 53)

    public var isModifierKey: Bool { Modifier.forKeyCode(keyCode) != nil }

    public var displayName: String {
        if let mod = Modifier.forKeyCode(keyCode) { return mod.name }
        // One symbol per modifier, in the order macOS menus print them: ⌃⌥⇧⌘.
        let order: [Modifier] = [.leftControl, .leftOption, .leftShift, .leftCommand]
        let flags = order.filter { modifiers & $0.flag != 0 }.map(\.symbol).joined()
        return flags + (Self.keyNames[keyCode] ?? "Key \(keyCode)")
    }

    static let keyNames: [UInt16: String] = [
        53: "Esc", 49: "Space", 36: "Return", 48: "Tab", 51: "Delete",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]

    /// The eight physical modifier keys, with the device-specific bit that says which side is down.
    public enum Modifier: CaseIterable, Sendable {
        case leftShift, rightShift, leftControl, rightControl, leftOption, rightOption, leftCommand, rightCommand, fn

        public var keyCode: UInt16 {
            switch self {
            case .leftShift: 56; case .rightShift: 60; case .leftControl: 59; case .rightControl: 62
            case .leftOption: 58; case .rightOption: 61; case .leftCommand: 55; case .rightCommand: 54; case .fn: 63
            }
        }
        /// NX_DEVICE*KEYMASK: which physical key is down, so releasing Left Shift while Right Shift is held is seen.
        public var deviceMask: UInt64 {
            switch self {
            case .leftShift: 0x2; case .rightShift: 0x4; case .leftControl: 0x1; case .rightControl: 0x2000
            case .leftOption: 0x20; case .rightOption: 0x40; case .leftCommand: 0x8; case .rightCommand: 0x10
            case .fn: 0x0080_0000  // there is no per-side bit; Fn uses the shared flag
            }
        }
        /// The side-agnostic CGEventFlags bit.
        public var flag: UInt64 {
            switch self {
            case .leftShift, .rightShift: 0x20000
            case .leftControl, .rightControl: 0x40000
            case .leftOption, .rightOption: 0x80000
            case .leftCommand, .rightCommand: 0x100000
            case .fn: 0x0080_0000
            }
        }
        public var name: String {
            switch self {
            case .leftShift: "Left Shift"; case .rightShift: "Right Shift"; case .leftControl: "Left Control"
            case .rightControl: "Right Control"; case .leftOption: "Left Option"; case .rightOption: "Right Option"
            case .leftCommand: "Left Command"; case .rightCommand: "Right Command"; case .fn: "Fn"
            }
        }
        public var symbol: String {
            switch self {
            case .leftShift, .rightShift: "⇧"; case .leftControl, .rightControl: "⌃"
            case .leftOption, .rightOption: "⌥"; case .leftCommand, .rightCommand: "⌘"; case .fn: "fn "
            }
        }
        public static func forKeyCode(_ code: UInt16) -> Modifier? { allCases.first { $0.keyCode == code } }
    }
}

/// What the keyboard did, reduced to what the dictation logic cares about.
public enum HotkeyEvent: Equatable, Sendable {
    case pressed
    case released
    /// The cancel key was pressed.
    case cancel
    /// Another key went down while the dictation key was held, so this was a shortcut such as
    /// Option+E, not a request to dictate.
    case interrupted
}

public enum RawKeyEvent: Equatable, Sendable {
    case flagsChanged(keyCode: UInt16, flags: UInt64)
    case keyDown(keyCode: UInt16, flags: UInt64, isRepeat: Bool)
    case keyUp(keyCode: UInt16, flags: UInt64)
}

/// Turns the raw event stream into `HotkeyEvent`s. Pure state machine, so it is tested without a keyboard.
public struct HotkeyMatcher: Sendable {
    public var hotkey: Hotkey
    public var cancelKey: Hotkey
    public private(set) var isDown = false

    public init(hotkey: Hotkey, cancelKey: Hotkey = .escape) {
        self.hotkey = hotkey; self.cancelKey = cancelKey
    }

    public mutating func handle(_ event: RawKeyEvent) -> [HotkeyEvent] {
        switch event {
        case let .flagsChanged(code, flags):
            guard let mod = Hotkey.Modifier.forKeyCode(code), hotkey.isModifierKey, hotkey.keyCode == code else { return [] }
            // Fn has no side bit; the others report which physical key is down.
            let down = flags & mod.deviceMask != 0 && (mod == .fn || flags & mod.flag != 0)
            if down && !isDown { isDown = true; return [.pressed] }
            if !down && isDown { isDown = false; return [.released] }
            return []

        case let .keyDown(code, flags, isRepeat):
            if code == cancelKey.keyCode, !isRepeat { return [.cancel] }
            if hotkey.isModifierKey {
                // A chord such as Option+E. Only the first key after the press matters.
                return isDown && !isRepeat ? [.interrupted] : []
            }
            guard code == hotkey.keyCode, !isRepeat, !isDown, Self.modifiersMatch(flags, hotkey.modifiers) else { return [] }
            isDown = true
            return [.pressed]

        case let .keyUp(code, _):
            guard !hotkey.isModifierKey, code == hotkey.keyCode, isDown else { return [] }
            isDown = false
            return [.released]
        }
    }

    private static func modifiersMatch(_ flags: UInt64, _ required: UInt64) -> Bool {
        let relevant: UInt64 = 0x20000 | 0x40000 | 0x80000 | 0x100000
        return flags & relevant == required & relevant
    }
}
