import Foundation

/// A sentence somebody said, as a run of words in one clip.
public struct Sentence: Identifiable, Hashable, Sendable {
    public var id: Int
    public var source: UUID
    public var words: Range<Int>
    public var text: String
    public var span: TimeSpan
    public var tokens: [String]
    /// Ends in . ? or !, so the speaker probably finished the thought.
    public var complete: Bool
}

public enum Script {
    static let fillers: Set<String> = ["um", "uh", "uhm", "umm", "uhh", "er", "erm", "hmm", "mm", "mhm", "äh", "ähm", "öh", "öhm", "hm", "euh", "heu", "ehm", "eeh", "あの", "えっと", "えーと"]
    static let stutterable: Set<String> = ["the", "a", "an", "i", "to", "and", "we", "it", "in", "of", "is", "you", "my", "this", "for", "but", "so", "they", "he", "she", "on", "with"]
    static let asides = ["where was i", "let me start again", "let me start over", "start over", "let me redo", "let me try that again", "try that again", "scratch that",
                         "cut that", "is this recording", "is it recording", "are we recording", "take two", "take three", "hold on", "one more time", "lost my train of thought", "forgot what i was"]

    public static func norm(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "’", with: "'").filter { $0.isLetter || $0.isNumber || $0 == "'" || $0 == "$" || $0 == "%" }
    }
    public static func isFiller(_ w: String) -> Bool { fillers.contains(norm(w)) }

    public static func sentences(_ clips: [SourceClip]) -> [Sentence] {
        var out: [Sentence] = []
        for c in clips where c.nest == nil {   // a nested clip repeats words its footage already has
            var from = 0
            for i in c.words.indices {
                let last = i == c.words.count - 1
                let ends = c.words[i].text.last.map { ".?!…。？！।".contains($0) } ?? false
                let gap = last ? 0 : c.words[i + 1].start - c.words[i].end
                guard last || ends || gap > 1.2 else { continue }
                let ws = c.words[from...i]
                out.append(Sentence(id: out.count, source: c.id, words: from..<(i + 1), text: ws.map(\.text).joined(separator: " "),
                                    span: TimeSpan(ws.first!.start, ws.last!.end),
                                    tokens: ws.map { norm($0.text) }.filter { !$0.isEmpty && !fillers.contains($0) }, complete: ends))
                from = i + 1
            }
        }
        return out
    }

    static func lcs(_ a: [String], _ b: [String]) -> Int {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var prev = [Int](repeating: 0, count: b.count + 1)
        for x in a {
            var cur = [0]
            for (j, y) in b.enumerated() { cur.append(x == y ? prev[j] + 1 : max(prev[j + 1], cur[j])) }
            prev = cur
        }
        return prev[b.count]
    }

    public struct Retake: Sendable { public let dropped: Int; public let kept: Int; public let falseStart: Bool }

    /// Finds lines that were said again, and prefers the last finished version.
    public static func retakes(_ s: [Sentence]) -> [Retake] {
        var groups: [[Int]] = [], groupOf: [Int: Int] = [:], falseStarts: Set<Int> = []
        for i in s.indices {
            let a = s[i]
            guard a.tokens.count >= 3 else { continue }
            for j in (i + 1)..<min(s.count, i + 9) where i + 1 < s.count {
                let b = s[j]
                if a.source == b.source, b.span.start - a.span.end > 120 { break }
                guard b.tokens.count >= 3 else { continue }
                let prefix = zip(a.tokens, b.tokens).prefix { $0 == $1 }.count
                let same = lcs(a.tokens, b.tokens)
                let alike = Double(same) / Double(max(a.tokens.count, b.tokens.count))
                let restarted = prefix >= 3 && a.tokens.count < b.tokens.count + 3 && Double(prefix) / Double(a.tokens.count) >= 0.55 && !(a.complete && prefix < a.tokens.count && !stutters(a))
                // "I want change. I want action." is style, not a second take: takes have a pause between them.
                let gap = a.source == b.source ? (j == i + 1 ? b.span.start - a.span.end : 1) : 1
                let sameEnding = a.tokens.last == b.tokens.last
                let repeated = a.tokens.count >= 4 && b.tokens.count >= 4 && (alike >= 0.9 || (alike >= 0.65 && gap >= 0.5 && sameEnding) || (alike >= 0.8 && gap >= 0.9))
                guard restarted || repeated else { continue }
                if restarted && !repeated { falseStarts.insert(i) }
                let g = groupOf[i] ?? groupOf[j] ?? { groups.append([]); return groups.count - 1 }()
                for k in [i, j] where groupOf[k] == nil { groupOf[k] = g; groups[g].append(k) }
                break
            }
        }
        return groups.flatMap { g -> [Retake] in
            let whole = g.filter { !falseStarts.contains($0) }
            guard let best = whole.last(where: { s[$0].complete && !stutters(s[$0]) }) ?? whole.last else { return [] }
            return g.filter { $0 != best }.map { Retake(dropped: $0, kept: best, falseStart: falseStarts.contains($0)) }
        }
    }

    /// "the first thing you need is the first thing you": starts itself over.
    static func stutters(_ s: Sentence) -> Bool {
        let t = s.tokens
        guard t.count >= 6 else { return false }
        for k in 3...max(3, t.count / 2) where t.count >= 2 * k {
            if Array(t.suffix(k)) == Array(t.prefix(k)) { return true }
        }
        return false
    }

    public static func isAside(_ s: Sentence) -> Bool {
        let t = s.tokens.joined(separator: " ")
        return s.tokens.count <= 9 && asides.contains { t.contains($0) }
    }

    /// Single words that can go without touching the sentence: ums, and "the the".
    public static func wordFillers(_ c: SourceClip, in r: Range<Int>) -> [Int] {
        r.filter { i in
            if isFiller(c.words[i].text) { return true }
            return i + 1 < r.upperBound && norm(c.words[i].text) == norm(c.words[i + 1].text) && stutterable.contains(norm(c.words[i].text)) && !c.words[i].text.hasSuffix(".")
        }
    }
}

/// Flags edits that may change what the speaker meant.
public enum MeaningGuard {
    static let negations: Set<String> = ["not", "never", "no", "none", "nothing", "without", "cannot", "neither", "nor", "hardly"]
    static let limits: Set<String> = ["only", "unless", "except", "if", "maybe", "might", "sometimes", "usually", "about", "roughly", "almost", "until", "probably"]
    static let turns: Set<String> = ["but", "however", "except", "unless", "although", "though", "actually", "instead", "only"]
    static let pointsBack: Set<String> = ["that", "this", "it", "these", "those", "they", "which", "he", "she"]

    static func isNegation(_ t: String) -> Bool { negations.contains(t) || t.hasSuffix("n't") }
    static func isNumber(_ t: String) -> Bool { t.contains(where: \.isNumber) || ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety", "hundred", "thousand", "million", "billion", "half", "double"].contains(t) }

    public static func retakeRisk(dropped: Sentence, kept: Sentence) -> String? {
        let d = dropped.tokens, k = kept.tokens
        if d.filter(isNegation).isEmpty != k.filter(isNegation).isEmpty { return "One take says it in the negative and the other doesn't." }
        let dn = Set(d.filter(isNumber)), kn = Set(k.filter(isNumber))
        if !dn.isEmpty, !kn.isEmpty, dn != kn { return "The two takes give different numbers." }
        let gone = Set(d).intersection(limits).subtracting(k)
        if let w = gone.sorted().first { return "The take that was left out says “\(w)”. The one in the cut doesn't." }
        return nil
    }

    /// `before` and `after` are the lines that end up next to the gap.
    public static func dropRisk(_ s: Sentence, before: Sentence?, after: Sentence?, followsDirectly: Bool) -> String? {
        if let f = s.tokens.first, turns.contains(f), before != nil { return "This line qualifies the one before it, which stays in." }
        if followsDirectly, let a = after, let f = a.tokens.first, pointsBack.contains(f) || (f == "so" && a.tokens.count > 1 && pointsBack.contains(a.tokens[1])), !Script.isAside(s) {
            return "The next line starts with “\(a.text.split(separator: " ").first ?? "")”, which may refer to this."
        }
        return nil
    }
}
