import AppKit
import ApplicationServices
import Foundation
import VoiceCore

enum OutputError: LocalizedError {
    case needsAccessibility, clipboardUnavailable, keystrokeFailed

    var errorDescription: String? {
        switch self {
        case .needsAccessibility: "Copied. Press ⌘V. Allow Accessibility for automatic paste."
        case .clipboardUnavailable: "Clipboard unavailable. Check Recent in the menu."
        case .keystrokeFailed: "Copied. Press Command-V (⌘V) to paste."
        }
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
            guard await Self.write(text, to: .general) else { throw OutputError.clipboardUnavailable }
            throw OutputError.needsAccessibility
        }
        switch mode() {
        case .clipboardPaste: try await pasteThroughClipboard(text)
        case .typeKeys: await type(text)
        }
    }

    @MainActor static func write(_ text: String, to pb: NSPasteboard, transient: Bool = true) -> Bool {
        let item = NSPasteboardItem()
        guard !text.isEmpty, item.setString(text, forType: .string) else { return false }
        if transient {
            item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        }
        pb.clearContents()
        return pb.writeObjects([item])
    }

    // Snapshot, write and record ownership on the same main-actor turn. A later
    // manual copy, including a copy from Recent, must always win over restoration.
    @MainActor
    struct ClipboardBackup {
        private let saved: [NSPasteboardItem]
        private let change: Int

        init(replacing pb: NSPasteboard, with text: String, restore: Bool) throws {
            saved = restore ? (pb.pasteboardItems ?? []).compactMap { original in
                let item = NSPasteboardItem()
                for type in original.types {
                    if let data = original.data(forType: type) { item.setData(data, forType: type) }
                }
                return item.types.isEmpty ? nil : item
            } : []
            guard Paster.write(text, to: pb) else { throw OutputError.clipboardUnavailable }
            change = pb.changeCount
        }

        func restoreIfUnchanged(_ pb: NSPasteboard) {
            guard pb.changeCount == change else { return }
            pb.clearContents()
            if !saved.isEmpty { pb.writeObjects(saved) }
        }
    }

    @MainActor private func pasteThroughClipboard(_ text: String) async throws {
        try Task.checkCancellation()
        let restore = restoreClipboard()
        let backup = try ClipboardBackup(replacing: .general, with: text, restore: restore)
        guard Self.press(virtualKey: 9, flags: .maskCommand) else { throw OutputError.keystrokeFailed }
        if restore {
            try? await Task.sleep(for: .milliseconds(500))
            backup.restoreIfUnchanged(.general)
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

    private static func press(virtualKey: CGKeyCode, flags: CGEventFlags) -> Bool {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: virtualKey, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: virtualKey, keyDown: false) else { return false }
        for event in [down, up] {
            event.flags = flags
            event.post(tap: .cghidEventTap)
        }
        return true
    }
}
