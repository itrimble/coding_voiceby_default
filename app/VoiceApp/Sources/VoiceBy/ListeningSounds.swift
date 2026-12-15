import AppKit
import VoiceCore

/// A short C5–G5 lift when audio arrives, then G5–C5 when the mic closes.
/// Keep both sounds in memory. The first dictation should never wait on disk.
@MainActor
final class ListeningSounds {
    private let opening = load("ListeningStart", fallback: "Tink")
    private let closing = load("ListeningEnd", fallback: "Pop")
    private var preview: Task<Void, Never>?

    private static func load(_ name: String, fallback: NSSound.Name) -> NSSound? {
        if let url = Bundle.module.url(forResource: name, withExtension: "aiff")
            ?? Bundle.module.url(forResource: name, withExtension: "aiff", subdirectory: "Sounds"),
           let sound = NSSound(contentsOf: url, byReference: false) {
            return sound
        }
        return NSSound(named: fallback)
    }

    func play(_ cue: ListeningCue) {
        stop()
        let sound = cue == .start ? opening : closing
        sound?.currentTime = 0
        sound?.play()
    }

    func previewPair() {
        play(.start)
        preview = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(850)) } catch { return }
            self?.play(.end)
        }
    }

    func stop() {
        preview?.cancel()
        preview = nil
        opening?.stop()
        closing?.stop()
    }
}
