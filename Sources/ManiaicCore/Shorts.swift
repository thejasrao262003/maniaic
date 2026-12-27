import Foundation

/// Finds and builds short vertical clips from a longer cut.
public enum Shorts {
    public struct Pick: Sendable {
        public var lines: ClosedRange<Int>, title: String, why: String
        public init(lines: ClosedRange<Int>, title: String, why: String) { self.lines = lines; self.title = title; self.why = why }
    }

    /// A run of whole lines that could be a short.
    struct Stretch: Sendable {
        let lines: [Sentence], score: Double
        func overlaps(_ o: Stretch) -> Bool { lines[0].id <= o.lines.last!.id && o.lines[0].id <= lines.last!.id }
        func pick(_ why: String) -> Pick {
            let w = lines[0].text.split(separator: " ")
            return Pick(lines: lines[0].id...lines.last!.id, title: w.prefix(6).joined(separator: " ").trimmingCharacters(in: .punctuationCharacters) + (w.count > 6 ? "…" : ""), why: why)
        }
    }

    /// Rules only: whole thoughts of 15 to 50 seconds that open strongly. Needs a person to check they make sense alone.
    public static func find(_ sentences: [Sentence], in cut: Cut, count: Int = 3) -> [Pick] {
        var out: [Stretch] = []
        for s in stretches(sentences, in: cut) where !out.contains(where: { $0.overlaps(s) }) { out.append(s); if out.count == count { break } }
        return out.sorted { $0.lines[0].id < $1.lines[0].id }.map { $0.pick("Opens on a strong line and ends on a finished sentence") }
    }

    /// Every stretch that could stand alone, best first.
    static func stretches(_ sentences: [Sentence], in cut: Cut) -> [Stretch] {
        let kept = sentences.filter { cut.covers($0.source, $0.span.mid) }
        var best: [Stretch] = []
        for i in kept.indices {
            let first = kept[i]
            guard let f = first.tokens.first, first.tokens.count >= 4, !MeaningGuard.pointsBack.contains(f), !MeaningGuard.turns.contains(f), !["and", "so", "because", "or", "then"].contains(f) else { continue }
            var score = 0.0
            if first.text.hasSuffix("?") { score += 3 }
            if first.tokens.contains(where: MeaningGuard.isNumber) { score += 2 }
            if first.tokens.contains(where: MeaningGuard.isNegation) { score += 1.5 }
            if !Set(first.tokens).isDisjoint(with: ["most", "best", "worst", "secret", "mistake", "why", "how", "first", "1st", "stop", "money", "people"]) { score += 1.5 }
            var len = 0.0
            for j in i..<min(kept.count, i + 14) {
                guard kept[j].source == first.source else { break }
                len += kept[j].span.length + 0.3
                if len > 50 { break }
                guard len >= 15, kept[j].complete else { continue }
                let next = j + 1 < kept.count ? kept[j + 1].tokens.first ?? "" : ""
                let ending = MeaningGuard.pointsBack.contains(next) || next == "and" ? -1.0 : 1.0, last = j == kept.count - 1 ? 0.5 : 0
                best.append(Stretch(lines: Array(kept[i...j]), score: score + ending + last - abs(len - 30) / 25))
            }
        }
        return best.sorted { $0.score > $1.score }
    }

    public static func build(_ pick: Pick, from cut: Cut, sentences: [Sentence], project: Project) throws -> Cut {
        let lines = sentences.filter { pick.lines.contains($0.id) && cut.covers($0.source, $0.span.mid) }
        let spans = cut.placed.filter { p in lines.contains { $0.source == p.segment.source && $0.span.overlap(p.segment.span) > 0.05 } }
        guard let a = lines.compactMap({ cut.timelineTime(source: $0.source, at: $0.span.mid) }).min(), spans.first != nil else { throw ManiaicError("Those lines aren't in this cut.") }
        // From just before the first word to just after the last.
        let words = cut.spokenWords(project).map(\.word)
        let ids = lines.flatMap { l in [cut.timelineTime(source: l.source, at: l.span.start + 0.02), cut.timelineTime(source: l.source, at: l.span.end - 0.02)].compactMap { $0 } }
        let lo = min(a, ids.min() ?? a), hi = ids.max() ?? a
        let prev = words.last { $0.end <= lo + 0.03 }?.end ?? 0, next = words.first { $0.start >= hi }?.start ?? cut.duration
        var c = cut.slice(max(lo - 0.12, (prev + lo) / 2), min(hi + 0.35, (hi + next) / 2 + 0.05), rate: project.rate)
        guard !c.segments.isEmpty else { throw ManiaicError("Those lines aren't in this cut.") }
        c.kind = .short; c.name = pick.title; c.canvas = Canvas(.tall); c.captions.on = true; c.captions.style = .highlight; c.captions.size = 0.075; c.captions.height = 0.24
        return c
    }
}
