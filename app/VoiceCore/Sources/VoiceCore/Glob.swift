import Foundation

/// Minimal glob for repo paths: `*` stays inside one path component, `**` crosses folders,
/// `?` is one character. Used to pick the files a model really needs out of a repo that
/// also carries other precisions and formats.
public struct Glob: Equatable, Sendable {
    public let pattern: String
    private let regex: String

    public init(_ pattern: String) {
        self.pattern = pattern
        var out = "^"
        var i = pattern.startIndex
        while i < pattern.endIndex {
            let c = pattern[i]
            if c == "*" {
                let next = pattern.index(after: i)
                if next < pattern.endIndex, pattern[next] == "*" {
                    // "**/" also matches zero folders, so "a/**/b" matches "a/b".
                    let after = pattern.index(after: next)
                    if after < pattern.endIndex, pattern[after] == "/" {
                        out += "(?:.*/)?"
                        i = pattern.index(after: after)
                    } else {
                        out += ".*"
                        i = after
                    }
                    continue
                }
                out += "[^/]*"
            } else if c == "?" {
                out += "[^/]"
            } else {
                out += NSRegularExpression.escapedPattern(for: String(c))
            }
            i = pattern.index(after: i)
        }
        out += "$"
        self.regex = out
    }

    public func matches(_ path: String) -> Bool {
        path.range(of: regex, options: .regularExpression) != nil
    }

    public static func anyMatches(_ globs: [Glob], _ path: String) -> Bool {
        globs.contains { $0.matches(path) }
    }
}
