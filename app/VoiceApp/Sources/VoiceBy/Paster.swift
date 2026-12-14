import AppKit
import ApplicationServices
import Foundation
import VoiceCore

enum OutputError: LocalizedError {
    case needsAccessibility

    var errorDescription: String? {
        "Typing into other apps needs permission to post keyboard events. The text is on the clipboard; press ⌘V. Turn it on in System Settings > Privacy & Security > Accessibility."
    }
}

/// Posting a synthetic ⌘V or keystrokes is gated by the PostEvent TCC service, not full
/// Accessibility. That distinction matters here: App Sandbox blocks most Accessibility APIs but
/// allows event posting after this grant.
enum EventPosting {
    static var isTrusted: Bool { CGPreflightPostEventAccess() }
    static func prompt() {
        _ = CGRequestPostEventAccess()
    }
}

/// Puts text where the cursor is: through the clipboard with a synthetic ⌘V (fast, works nearly
/// everywhere) or by typing it key by key (slower, leaves the clipboard alone).
final class Paster: TextOutput, @unchecked Sendable {
    private let mode: @Sendable () -> PasteMode
    private let restoreClipboard: @Sendable () -> Bool

    init(mode: @escaping @Sendable () -> PasteMode, restoreClipboard: @escaping @Sendable () -> Bool) {
        self.mode = mode; self.restoreClipboard = restoreClipboard
    }

    func insert(_ text: String) async throws {
        guard !text.isEmpty else { return }
        guard EventPosting.isTrusted else {
            // Never lose a dictation: leave it on the clipboard and say why it was not pasted.
            await MainActor.run { Self.write(text, to: .general) }
            throw OutputError.needsAccessibility
        }
        switch mode() {
        case .clipboardPaste: try await pasteThroughClipboard(text)
        case .typeKeys: await type(text)
        }
    }

    @MainActor private static func write(_ text: String, to pb: NSPasteboard) {
        pb.clearContents()
        pb.setString(text, forType: .string)
        // Tell clipboard managers this is not something to keep.
        pb.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
    }

    private func pasteThroughClipboard(_ text: String) async throws {
        let restore = restoreClipboard()
        let saved: [[(NSPasteboard.PasteboardType, Data)]] = restore ? await MainActor.run { Self.snapshot() } : []
        let ours = await MainActor.run { () -> Int in Self.write(text, to: .general); return NSPasteboard.general.changeCount }

        Self.press(virtualKey: 9, flags: .maskCommand)             // V
        try? await Task.sleep(for: .milliseconds(250))             // let the target app read it

        if restore {
            await MainActor.run {
                // Only put the old contents back if nobody copied something in the meantime.
                guard NSPasteboard.general.changeCount == ours else { return }
                let pb = NSPasteboard.general
                pb.clearContents()
                for item in saved {
                    let restored = NSPasteboardItem()
                    for (type, data) in item { restored.setData(data, forType: type) }
                    pb.writeObjects([restored])
                }
            }
        }
    }

    @MainActor private static func snapshot() -> [[(NSPasteboard.PasteboardType, Data)]] {
        (NSPasteboard.general.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
    }

    private func type(_ text: String) async {
        let units = Array(text.utf16)
        var index = 0
        while index < units.count {
            let chunk = Array(units[index..<min(index + 20, units.count)])
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down) else { continue }
                chunk.withUnsafeBufferPointer { event.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: $0.baseAddress) }
                event.post(tap: .cghidEventTap)
            }
            index += chunk.count
            try? await Task.sleep(for: .milliseconds(3))
        }
    }

    private static func press(virtualKey: CGKeyCode, flags: CGEventFlags) {
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: virtualKey, keyDown: down) else { continue }
            event.flags = flags
            event.post(tap: .cghidEventTap)
        }
    }
}
