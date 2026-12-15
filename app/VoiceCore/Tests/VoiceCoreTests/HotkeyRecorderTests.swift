import Foundation
import Testing
@testable import VoiceCore

@Suite("Hotkey recorder")
struct HotkeyRecorderTests {
    let rightOptionDown = RawKeyEvent.flagsChanged(keyCode: 61, flags: 0x80000 | 0x40)
    let rightOptionUp = RawKeyEvent.flagsChanged(keyCode: 61, flags: 0)

    @Test func aModifierTappedOnItsOwnIsCaptured() {
        var r = HotkeyRecorder()
        #expect(r.handle(rightOptionDown) == .waiting)
        #expect(r.handle(rightOptionUp) == .captured(.rightOption))
    }

    @Test func aChordIsCapturedAtTheKeyAndNotAgainWhenTheModifierComesUp() {
        var r = HotkeyRecorder()
        _ = r.handle(rightOptionDown)
        let d = r.handle(.keyDown(keyCode: 2, flags: 0x80000 | 0x40, isRepeat: false))   // ⌥D
        #expect(d == .captured(Hotkey(keyCode: 2, modifiers: 0x80000)))
        #expect(r.handle(.keyUp(keyCode: 2, flags: 0x80000)) == .waiting)
        #expect(r.handle(rightOptionUp) == .waiting, "releasing the modifier after a chord must not capture it a second time")
    }

    @Test func escapeCancels() {
        var r = HotkeyRecorder()
        #expect(r.handle(.keyDown(keyCode: 53, flags: 0, isRepeat: false)) == .cancelled)
    }

    @Test func aBareLetterIsRefusedBecauseItWouldFireWhileTyping() {
        var r = HotkeyRecorder()
        guard case .rejected = r.handle(.keyDown(keyCode: 0, flags: 0, isRepeat: false)) else { Issue.record("expected a refusal"); return }
        // Shift alone is not enough either: capital letters would trigger it.
        guard case .rejected = r.handle(.keyDown(keyCode: 0, flags: 0x20000, isRepeat: false)) else { Issue.record("expected a refusal"); return }
    }

    @Test func aFunctionKeyNeedsNoModifier() {
        var r = HotkeyRecorder()
        #expect(r.handle(.keyDown(keyCode: 96, flags: 0, isRepeat: false)) == .captured(Hotkey(keyCode: 96)))   // F5
    }

    @Test func keyRepeatIsIgnored() {
        var r = HotkeyRecorder()
        #expect(r.handle(.keyDown(keyCode: 96, flags: 0, isRepeat: true)) == .waiting)
    }

    @Test func aCapturedChordIsWhatTheMatcherActuallyFiresOn() {
        var r = HotkeyRecorder()
        _ = r.handle(rightOptionDown)
        guard case let .captured(chord) = r.handle(.keyDown(keyCode: 2, flags: 0x80000 | 0x40, isRepeat: false)) else {
            Issue.record("no capture"); return
        }
        var m = HotkeyMatcher(hotkey: chord)
        #expect(m.handle(.keyDown(keyCode: 2, flags: 0x80000 | 0x40, isRepeat: false)) == [.pressed])
        #expect(m.handle(.keyUp(keyCode: 2, flags: 0)) == [.released])
    }

    @Test func aCapturedModifierIsWhatTheMatcherActuallyFiresOn() {
        var r = HotkeyRecorder()
        _ = r.handle(rightOptionDown)
        guard case let .captured(key) = r.handle(rightOptionUp) else { Issue.record("no capture"); return }
        var m = HotkeyMatcher(hotkey: key)
        #expect(m.handle(rightOptionDown) == [.pressed])
        #expect(m.handle(rightOptionUp) == [.released])
    }
}
