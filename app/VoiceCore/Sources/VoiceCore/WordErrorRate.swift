import Foundation

/// Word error rate, the number the head-to-head test is judged on.
///
/// Text is normalised first (lower case, punctuation dropped, numbers left alone) so
/// "Hello, world." against "hello world" scores zero. That matches how the public
/// benchmarks (and Handy's own `wer.db`) score, so the numbers are comparable.
public enum WordErrorRate {
    public struct Result: Equatable, Sendable {
        public let substitutions: Int
        public let deletions: Int
        public let insertions: Int
        public let referenceWords: Int

        public var errors: Int { substitutions + deletions + insertions }
        /// Percent, 0 when the reference is empty and the hypothesis is too.
        public var percent: Double {
            guard referenceWords > 0 else { return insertions == 0 ? 0 : 100 }
            return Double(errors) / Double(referenceWords) * 100
        }
    }

    public static func words(_ text: String) -> [String] {
        let folded = text.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "-", with: " ")
        var out: [String] = []
        var current = ""
        for ch in folded {
            if ch.isLetter || ch.isNumber || ch == "'" {
                current.append(ch)
            } else if !current.isEmpty {
                out.append(current); current = ""
            }
        }
        if !current.isEmpty { out.append(current) }
        return out.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }.filter { !$0.isEmpty }
    }

    public static func score(reference: String, hypothesis: String) -> Result {
        let r = words(reference), h = words(hypothesis)
        if r.isEmpty { return Result(substitutions: 0, deletions: 0, insertions: h.count, referenceWords: 0) }
        if h.isEmpty { return Result(substitutions: 0, deletions: r.count, insertions: 0, referenceWords: r.count) }

        // Levenshtein over words, keeping the three error kinds apart.
        struct Cell { var cost: Int; var sub: Int; var del: Int; var ins: Int }
        var prev = (0...h.count).map { Cell(cost: $0, sub: 0, del: 0, ins: $0) }
        for i in 1...r.count {
            var cur = [Cell(cost: i, sub: 0, del: i, ins: 0)]
            for j in 1...h.count {
                let match = r[i - 1] == h[j - 1]
                var best = prev[j - 1]
                if !match { best.cost += 1; best.sub += 1 }
                var del = prev[j]; del.cost += 1; del.del += 1
                var ins = cur[j - 1]; ins.cost += 1; ins.ins += 1
                if del.cost < best.cost { best = del }
                if ins.cost < best.cost { best = ins }
                cur.append(best)
            }
            prev = cur
        }
        let end = prev[h.count]
        return Result(substitutions: end.sub, deletions: end.del, insertions: end.ins, referenceWords: r.count)
    }
}
