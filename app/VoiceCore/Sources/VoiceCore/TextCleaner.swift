import Foundation

/// The text-only part of Handy's feature list: filler-word removal, a custom
/// dictionary and the trailing space. Pure functions, so every rule is tested.
public struct TextCleaner: Equatable, Sendable, Codable {
    public static let defaultFillers = ["um", "uh", "uhm", "umm", "er", "erm", "hmm", "mm", "ah"]

    public var removeFillers: Bool
    public var fillers: [String]
    /// Spoken form → written form, matched whole-word and case-insensitively.
    /// Example: "swift ui" → "SwiftUI", "kubernetes" → "Kubernetes".
    public var dictionary: [String: String]
    public var appendTrailingSpace: Bool

    public init(removeFillers: Bool = true,
                fillers: [String] = TextCleaner.defaultFillers,
                dictionary: [String: String] = [:],
                appendTrailingSpace: Bool = false) {
        self.removeFillers = removeFillers
        self.fillers = fillers
        self.dictionary = dictionary
        self.appendTrailingSpace = appendTrailingSpace
    }

    public func clean(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var lostLeadingWord = false
        if removeFillers { (text, lostLeadingWord) = stripFillers(text) }
        // "Um, so I think" loses its capital with the "Um"; give it back to the new first word.
        // This happens before the dictionary so "Um iphone is out" can still become "iPhone is out".
        if lostLeadingWord, let first = text.first, first.isLowercase {
            text = first.uppercased() + text.dropFirst()
        }
        for (spoken, written) in dictionary.sorted(by: { $0.key.count > $1.key.count }) {
            text = replaceWholeWord(in: text, spoken: spoken, written: written)
        }
        text = Self.tidy(text)
        if !text.isEmpty && appendTrailingSpace { text += " " }
        return text
    }

    /// Returns the text and whether a filler was removed from the very start.
    private func stripFillers(_ text: String) -> (String, Bool) {
        var out = text
        var atStart = false
        for filler in fillers where !filler.isEmpty {
            let escaped = NSRegularExpression.escapedPattern(for: filler)
            // The filler, its trailing comma or ellipsis, and the space after it.
            let pattern = "(?<![\\p{L}\\p{N}'])\(escaped)(?![\\p{L}\\p{N}'])[,.…]*\\s*"
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            if let first = re.firstMatch(in: out, range: NSRange(out.startIndex..., in: out)), first.range.location == 0 {
                atStart = true
            }
            out = re.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "")
        }
        return (out, atStart)
    }

    private func replaceWholeWord(in text: String, spoken: String, written: String) -> String {
        guard !spoken.isEmpty else { return text }
        let escaped = NSRegularExpression.escapedPattern(for: spoken)
        let pattern = "(?<![\\p{L}\\p{N}'])\(escaped)(?![\\p{L}\\p{N}'])"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return text }
        let template = NSRegularExpression.escapedTemplate(for: written)
        return re.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    /// Collapse runs of spaces and fix "word ," spacing.
    static func tidy(_ text: String) -> String {
        var out = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        out = out.replacingOccurrences(of: "\\s+([,.;:!?])", with: "$1", options: .regularExpression)
        return out.trimmingCharacters(in: .whitespaces)
    }
}
