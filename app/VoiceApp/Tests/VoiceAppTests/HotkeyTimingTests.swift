import CoreGraphics
import Testing
import VoiceCore
@testable import VoiceBy

@Suite("Hotkey timing")
struct HotkeyTimingTests {
    // These events stay in memory. No keyboard tap, live microphone or event posting.
    @Test func leftOptionCarriesQuartzTimeAcrossTheEventStream() async throws {
        let event = try #require(CGEvent(source: nil))
        event.type = .flagsChanged  // A null event ignores keyboardEventKeycode.
        let key = Hotkey.Modifier.leftOption
        event.setIntegerValueField(.keyboardEventKeycode, value: Int64(key.keyCode))
        let down: UInt64 = 19_456_789_123_456
        let (events, sink) = AsyncStream.makeStream(of: HotkeyTap.Input.self)
        for (flags, instant) in [(key.flag | key.deviceMask, down), (0, down + 90_000_000)] {
            event.flags = CGEventFlags(rawValue: flags)
            event.timestamp = instant
            let input = try #require(HotkeyTap.Input(event.type, event))
            #expect(input.raw == .flagsChanged(keyCode: key.keyCode, flags: flags))
            sink.yield(input)
        }
        sink.finish()

        var matcher = HotkeyMatcher(hotkey: Hotkey(keyCode: key.keyCode))
        var matched: [HotkeyEvent] = []
        var times: [Duration] = []
        for await input in events {
            matched += matcher.handle(input.raw)
            times.append(input.timestamp)
        }
        #expect(matched == [.pressed, .released])
        #expect(times == [.nanoseconds(down), .nanoseconds(down + 90_000_000)])
    }
}
