import AppKit
import VoiceCore

/// The mark, the floating pill and the key in Settings all use the same palette.
enum RecordingPhase: CaseIterable {
    case opening, listening, transcribing

    var color: NSColor {
        switch self {
        case .opening: NSColor(srgbRed: 1, green: 0.68, blue: 0.05, alpha: 1)
        case .listening: NSColor(srgbRed: 1, green: 0.23, blue: 0.19, alpha: 1)
        case .transcribing: NSColor(srgbRed: 0.16, green: 0.56, blue: 1, alpha: 1)
        }
    }

    var label: String {
        switch self {
        case .opening: "Opening"
        case .listening: "Listening"
        case .transcribing: "Transcribing"
        }
    }

    var symbol: String {
        switch self {
        case .opening: "clock"
        case .listening: "record.circle"
        case .transcribing: "waveform"
        }
    }
}

/// The controller can already be preparing a transcript while the microphone
/// is still capturing the end of a word. Only the mic events start and stop red.
struct RecordingIndicator: Equatable {
    private(set) var state: DictationState = .idle
    private(set) var liveSince: ContinuousClock.Instant?
    var inputName: String?
    var outcome: DictationOutcome?
    enum CopyNotice: Equatable { case copied(Date), failed }
    var copyNotice: CopyNotice?

    var didCopy: Bool {
        if case .copied = copyNotice { return true }
        return false
    }

    mutating func update(_ state: DictationState) {
        if state == .starting {
            inputName = nil
            outcome = nil
            copyNotice = nil
        }
        self.state = state
    }

    /// Older entries remain reachable by timestamp in Recent. They must never be
    /// offered as the output of a silent, cancelled, failed or still-running take.
    func copyable(in history: [HistoryItem]) -> HistoryItem? {
        guard case .transcript(let id) = outcome, let latest = history.first, latest.id == id else { return nil }
        return latest
    }

    var hasNotice: Bool {
        if copyNotice != nil { return true }
        if case .failed = state { return true }
        return state == .idle && (outcome == .noSpeech || outcome == .noText)
    }

    mutating func microphone(_ cue: ListeningCue, at time: ContinuousClock.Instant = .now) {
        liveSince = cue == .start ? time : nil
    }

    var phase: RecordingPhase? {
        if liveSince != nil { return .listening }
        switch state {
        case .starting: return .opening
        case .transcribing: return .transcribing
        default: return nil
        }
    }

    var title: String {
        switch phase {
        case .opening: "Opening the microphone…"
        case .listening: inputName.map { "Listening · \($0)" } ?? "Listening"
        case .transcribing: "Transcribing on this Mac…"
        case nil: noticeTitle
        }
    }

    private var noticeTitle: String {
        if case .copied(let date) = copyNotice {
            return "Copied · " + date.formatted(date: .omitted, time: .standard)
        }
        if copyNotice == .failed { return "Couldn’t copy" }
        if case .failed = state {
            if case .transcript = outcome { return "Couldn’t paste" }
            return inputName == nil ? "Couldn’t start recording" : "Dictation failed"
        }
        if outcome == .noSpeech { return "No speech detected" }
        if outcome == .noText { return "No words recognized" }
        return "No new transcript"
    }

    var detail: String {
        if didCopy { return "Press Command-V (⌘V) to paste" }
        if copyNotice == .failed { return "Clipboard unavailable. Try Recent again." }
        if state == .idle, outcome == .noSpeech {
            return "Check " + (inputName ?? "the microphone") + " in Settings"
        }
        if state == .idle, outcome == .noText { return "Nothing pasted. Try speaking again." }
        return switch state {
        case .recording(true): "Tap again to finish · Esc to discard"
        case .recording(false): "Release to finish · Esc to discard"
        case .starting: liveSince == nil ? "Wait for the red light" : "Esc to discard"
        case .transcribing, .idle: liveSince == nil ? "Microphone off" : "Finishing recording…"
        case .failed(let message): message
        }
    }

    func elapsed(at time: ContinuousClock.Instant = .now) -> String? {
        guard let liveSince else { return nil }
        let seconds = max(0, liveSince.duration(to: time).components.seconds)
        return String(format: "%lld:%02lld", seconds / 60, seconds % 60)
    }
}
