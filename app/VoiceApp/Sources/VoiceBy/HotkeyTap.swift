import ApplicationServices
import CoreGraphics
import Foundation
import VoiceCore

/// A listen-only event tap that turns key events into `RawKeyEvent`s in arrival order. It needs
/// Input Monitoring, not Accessibility, and never swallows or alters a keystroke.
final class HotkeyTap: HotkeyListener, @unchecked Sendable {
    /// Copy only the key data and monotonic Quartz timestamp across the async boundary.
    struct Input: Sendable {
        let raw: RawKeyEvent
        let timestamp: Duration

        init?(_ type: CGEventType, _ event: CGEvent) {
            let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
            let flags = event.flags.rawValue
            switch type {
            case .flagsChanged: raw = .flagsChanged(keyCode: code, flags: flags)
            case .keyDown:
                let repeated = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
                raw = .keyDown(keyCode: code, flags: flags, isRepeat: repeated)
            case .keyUp: raw = .keyUp(keyCode: code, flags: flags)
            default: return nil
            }
            let nanos = event.timestamp
            timestamp = .nanoseconds(nanos == 0 ? DispatchTime.now().uptimeNanoseconds : nanos)
        }
    }

    let events: AsyncStream<Input>
    private let continuation: AsyncStream<Input>.Continuation
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    init() {
        (events, continuation) = AsyncStream.makeStream(of: Input.self, bufferingPolicy: .unbounded)
    }

    static var hasPermission: Bool { CGPreflightListenEventAccess() }
    static func requestPermission() { _ = CGRequestListenEventAccess() }

    var isEnabled: Bool {
        guard let tap, CFMachPortIsValid(tap) else { return false }
        return CGEvent.tapIsEnabled(tap: tap)
    }

    func start() -> Bool {
        guard tap == nil else { return isEnabled }
        let mask: CGEventMask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            if let refcon { Unmanaged<HotkeyTap>.fromOpaque(refcon).takeUnretainedValue().receive(type, event) }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                          eventsOfInterest: mask, callback: callback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            return false
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap; self.source = source
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil; source = nil
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // macOS turns a tap off if the app stalls; turn it back on instead of going deaf.
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        default:
            if let input = Input(type, event) { continuation.yield(input) }
        }
    }
}
