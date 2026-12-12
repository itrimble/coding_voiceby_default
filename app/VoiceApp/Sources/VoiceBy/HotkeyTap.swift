import ApplicationServices
import CoreGraphics
import Foundation
import VoiceCore

/// A listen-only event tap that turns key events into `RawKeyEvent`s in arrival order. It needs
/// Input Monitoring, not Accessibility, and never swallows or alters a keystroke.
final class HotkeyTap: @unchecked Sendable {
    let events: AsyncStream<RawKeyEvent>
    private let continuation: AsyncStream<RawKeyEvent>.Continuation
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    init() {
        (events, continuation) = AsyncStream.makeStream(of: RawKeyEvent.self, bufferingPolicy: .unbounded)
    }

    static var hasPermission: Bool { CGPreflightListenEventAccess() }
    static func requestPermission() { _ = CGRequestListenEventAccess() }

    /// False when macOS refuses the tap, which means Input Monitoring is not granted.
    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let mask: CGEventMask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            if let refcon { Unmanaged<HotkeyTap>.fromOpaque(refcon).takeUnretainedValue().receive(type, event) }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                          eventsOfInterest: mask, callback: callback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap; self.source = source
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil; source = nil
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) {
        let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags.rawValue
        switch type {
        case .flagsChanged: continuation.yield(.flagsChanged(keyCode: code, flags: flags))
        case .keyDown: continuation.yield(.keyDown(keyCode: code, flags: flags, isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0))
        case .keyUp: continuation.yield(.keyUp(keyCode: code, flags: flags))
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // macOS turns a tap off if the app stalls; turn it back on instead of going deaf.
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        default: break
        }
    }
}
