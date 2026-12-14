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

    mutating func update(_ state: DictationState) {
        self.state = state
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
        case .listening: "Listening"
        case .transcribing: "Transcribing on this Mac…"
        case nil: "Didn’t catch that"
        }
    }

    var detail: String {
        switch state {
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
