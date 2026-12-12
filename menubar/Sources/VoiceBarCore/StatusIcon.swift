/// The menu bar symbol says at a glance what is switched off.
public enum StatusIcon {
    /// SF Symbol names. nil means "could not tell yet".
    public static func symbol(narration: Bool?, dictation: Bool?) -> String {
        switch (narration, dictation) {
        case (true?, true?): return "waveform"
        case (false?, true?): return "speaker.slash"
        case (true?, false?): return "mic.slash"
        case (false?, false?): return "moon.zzz"
        default: return "waveform.badge.exclamationmark"
        }
    }

    public static func description(narration: Bool?, dictation: Bool?) -> String {
        switch (narration, dictation) {
        case (true?, true?): return "Voice by Default: narration and dictation on"
        case (false?, true?): return "Voice by Default: narration muted"
        case (true?, false?): return "Voice by Default: dictation paused"
        case (false?, false?): return "Voice by Default: narration muted and dictation paused"
        default: return "Voice by Default: status unknown"
        }
    }
}
