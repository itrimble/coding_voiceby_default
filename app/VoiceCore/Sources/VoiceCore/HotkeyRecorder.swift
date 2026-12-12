import Foundation

/// Learns a new hotkey from the next thing the user presses: a modifier by itself (tap Right
/// Option), or a key with modifiers held (⌃⌥D, F5). Pure, so the rules are tested.
///
/// A bare letter would turn every typed word into a dictation, so keys other than F-keys need a
/// ⌃, ⌥ or ⌘ held. Escape cancels.
public struct HotkeyRecorder: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
        case waiting
        case captured(Hotkey)
        case cancelled
        case rejected(String)
    }

    private static let relevantFlags: UInt64 = 0x20000 | 0x40000 | 0x80000 | 0x100000      // ⇧ ⌃ ⌥ ⌘
    private static let needsOne: UInt64 = 0x40000 | 0x80000 | 0x100000                      // ⌃ ⌥ ⌘
    /// F1…F20 on a Mac keyboard.
    private static let functionKeys: Set<UInt16> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]

    private var heldModifier: UInt16?
    private var usedWithAnotherKey = false

    public init() {}

    public mutating func handle(_ event: RawKeyEvent) -> Outcome {
        switch event {
        case let .flagsChanged(code, flags):
            guard let modifier = Hotkey.Modifier.forKeyCode(code) else { return .waiting }
            let down = flags & modifier.deviceMask != 0 && (modifier == .fn || flags & modifier.flag != 0)
            if down {
                if heldModifier == nil { heldModifier = code; usedWithAnotherKey = false }
                return .waiting
            }
            guard heldModifier == code else { return .waiting }
            heldModifier = nil
            return usedWithAnotherKey ? .waiting : .captured(Hotkey(keyCode: code))

        case let .keyDown(code, flags, isRepeat):
            if isRepeat { return .waiting }
            if code == Hotkey.escape.keyCode { return .cancelled }
            usedWithAnotherKey = true
            let held = flags & Self.relevantFlags
            guard Self.functionKeys.contains(code) || held & Self.needsOne != 0 else {
                return .rejected("Hold ⌃, ⌥ or ⌘ with that key, or pick an F-key or a modifier key on its own.")
            }
            return .captured(Hotkey(keyCode: code, modifiers: held))

        case .keyUp:
            return .waiting
        }
    }
}
