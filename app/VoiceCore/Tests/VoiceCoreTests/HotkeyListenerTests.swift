import Testing
@testable import VoiceCore

@Suite("Global dictation hotkey")
struct HotkeyListenerTests {
    // Quartz can return a port even when it stripped the requested key events.
    private final class Tap: HotkeyListener {
        var isEnabled = false
        var canEnable = true
        var installed = false
        var attempts = 0

        func start() -> Bool {
            if installed { return true }
            attempts += 1
            installed = true
            isEnabled = canEnable
            return true
        }

        func stop() {
            installed = false
            isEnabled = false
        }
    }

    @Test func deniedAtLaunchThenGranted() {
        let tap = Tap()
        #expect(!tap.refresh(inputMonitoring: false))
        #expect(tap.attempts == 0)
        #expect(tap.refresh(inputMonitoring: true))
        #expect(tap.refresh(inputMonitoring: true))
        #expect(tap.attempts == 1)
    }

    @Test func disabledPortIsNeverReadyAndCanRecover() {
        let tap = Tap()
        tap.canEnable = false
        #expect(!tap.refresh(inputMonitoring: true))
        #expect(!tap.installed)
        tap.canEnable = true
        #expect(tap.refresh(inputMonitoring: true))
        #expect(tap.isEnabled)
        #expect(tap.attempts == 2)
    }

    @Test func revokeRemovesTheTapAndRegrantRebuildsIt() {
        let tap = Tap()
        #expect(tap.refresh(inputMonitoring: true))
        #expect(!tap.refresh(inputMonitoring: false))
        #expect(!tap.installed)
        #expect(tap.refresh(inputMonitoring: true))
        #expect(tap.attempts == 2)
    }

    @Test func disabledWhileRunningReplacesTheStalePort() {
        let tap = Tap()
        #expect(tap.refresh(inputMonitoring: true))
        tap.isEnabled = false
        #expect(tap.refresh(inputMonitoring: true))
        #expect(tap.isEnabled)
        #expect(tap.attempts == 2)
    }

    @Test func leftShiftOnlyStartsAndStopsOnce() {
        var matcher = HotkeyMatcher(hotkey: .leftShift)
        #expect(matcher.handle(.flagsChanged(keyCode: 60, flags: 0x20004)).isEmpty)
        #expect(matcher.handle(.flagsChanged(keyCode: 56, flags: 0x20006)) == [.pressed])
        #expect(matcher.handle(.flagsChanged(keyCode: 56, flags: 0x20006)).isEmpty)
        #expect(matcher.handle(.flagsChanged(keyCode: 56, flags: 0x20004)) == [.released])
    }
}
