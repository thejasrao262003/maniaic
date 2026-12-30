import Foundation

/// What a planner wants done. Code, not the model, turns this into edits.
public struct EditPlan: Sendable {
    public struct Drop: Sendable {
        public var kind: RemovalKind; public var reason: String; public var usedInstead: Int?
        public init(_ kind: RemovalKind, _ reason: String, usedInstead: Int? = nil) { self.kind = kind; self.reason = reason; self.usedInstead = usedInstead }
    }
    public var kind: CutKind
    public var dropLines: [Int: Drop] = [:]
    public var dropFillers = true
    /// Silence left between sentences, in seconds.
    public var pause: Double
    /// A line to open on, if not the first one.
    public var opening: Int?
    public init(kind: CutKind, pause: Double, dropFillers: Bool = true) { self.kind = kind; self.pause = pause; self.dropFillers = dropFillers }
}

public enum CutBuilder {
    public static func build(_ plan: EditPlan, project: Project, sentences: [Sentence], keepID: UUID? = nil, rate fixed: FrameRate? = nil) -> Cut {
        let rate = fixed ?? project.rate
        var cut = Cut(kind: plan.kind, segments: [])
        if let keepID { cut.id = keepID }
        let anySpeech = project.clips.contains { !$0.words.isEmpty }
        for clip in project.clips where !clip.extra {
            guard !clip.words.isEmpty else {
                // Nothing to judge it by. Use it whole only when no clip has speech.
                if !anySpeech { cut.segments.append(Segment(source: clip.id, start: 0, end: rate.snapDown(clip.duration))) }
                continue
            }
            let lines = sentences.filter { $0.source == clip.id }
            var why = [Int: EditPlan.Drop](), lineOf = [Int: Int]()
            for l in lines {
                for w in l.words { lineOf[w] = l.id }
                if let d = plan.dropLines[l.id] { for w in l.words { why[w] = d } }
                else if plan.dropFillers { for w in Script.wordFillers(clip, in: l.words) { why[w] = .init(.filler, Script.isFiller(clip.words[w].text) ? "Filler word" : "Said twice") } }
            }
            let kept = clip.words.indices.filter { why[$0] == nil }
            guard let first = kept.first, let last = kept.last else {
                cut.removals += removals(words: clip.words.indices, clip: clip, why: why, lineOf: lineOf, sentences: sentences, from: 0, to: clip.duration)
                continue
            }
            let head = snapIn(boundary(before: first, clip, pad: min(plan.pause * 0.5 + 0.08, 0.3)), rate)
            if first > 0 { cut.removals += removals(words: 0..<first, clip: clip, why: why, lineOf: lineOf, sentences: sentences, from: clip.words[0].start, to: head) }
            var start = head
            for (a, b) in zip(kept, kept.dropFirst()) {
                let gap = clip.words[b].start - clip.words[a].end
                let betweenLines = lineOf[a] != lineOf[b]
                if b == a + 1, gap <= (betweenLines ? plan.pause : max(plan.pause, 0.35)) + 0.25 { continue }
                let tail = betweenLines ? plan.pause * 0.6 : min(plan.pause * 0.5, 0.12)
                let lead = betweenLines ? plan.pause * 0.4 : min(plan.pause * 0.4, 0.08)
                var out = snapOut(boundary(after: a, clip, pad: tail), rate), back = snapIn(boundary(before: b, clip, pad: lead), rate)
                // Very short words: never leave more than half of one behind.
                if b > a + 1 { out = min(out, rate.snapDown(clip.words[a + 1].span.mid)); back = max(back, rate.snapUp(clip.words[b - 1].span.mid)) }
                guard back - out > rate.frame * 1.5, out > start else { continue }
                cut.segments.append(Segment(source: clip.id, start: start, end: out))
                if b == a + 1 {
                    cut.removals.append(Removal(source: clip.id, span: TimeSpan(out, back), kind: .pause, reason: String(format: "%.1f s of silence shortened", gap)))
                } else {
                    cut.removals += removals(words: (a + 1)..<b, clip: clip, why: why, lineOf: lineOf, sentences: sentences, from: out, to: back)
                }
                start = back
            }
            let end = snapOut(boundary(after: last, clip, pad: 0.4), rate)
            cut.segments.append(Segment(source: clip.id, start: start, end: min(end, rate.snapDown(clip.duration))))
            if last + 1 < clip.words.count { cut.removals += removals(words: (last + 1)..<clip.words.count, clip: clip, why: why, lineOf: lineOf, sentences: sentences, from: end, to: clip.words.last!.end) }
        }
        flagRisks(&cut, plan: plan, sentences: sentences)
        if let o = plan.opening, let l = sentences.first(where: { $0.id == o }), plan.dropLines[o] == nil { open(&cut, with: l, project: project) }
        return cut
    }

    /// The stretch to take out when someone cuts these words by hand.
    public static func gap(words r: Range<Int>, clip c: SourceClip, rate: FrameRate) -> TimeSpan {
        // The nearest frame, not one that favours the words either side, or a sliver of the deleted word stays.
        let a = r.lowerBound > 0 ? rate.snap(boundary(after: r.lowerBound - 1, c, pad: 0.12)) : 0
        let b = r.upperBound < c.words.count ? rate.snap(boundary(before: r.upperBound, c, pad: 0.1)) : rate.snapDown(c.duration)
        return TimeSpan(min(a, rate.snapDown(c.words[r.lowerBound].span.mid)), max(b, rate.snapUp(c.words[r.upperBound - 1].span.mid)))
    }

    /// A line with just a breath either side, for putting it back without the dead air around it.
    public static func snug(words r: Range<Int>, clip c: SourceClip, rate: FrameRate) -> TimeSpan {
        TimeSpan(snapIn(boundary(before: r.lowerBound, c, pad: 0.17), rate), min(snapOut(boundary(after: r.upperBound - 1, c, pad: 0.25), rate), rate.snapDown(c.duration)))
    }

    static func snapOut(_ t: Double, _ r: FrameRate) -> Double { r.snapUp(t) }
    static func snapIn(_ t: Double, _ r: FrameRate) -> Double { max(0, r.snapDown(t)) }

    /// Where to stop after a word: some breathing room, or the quietest instant when words touch.
    static func boundary(after i: Int, _ c: SourceClip, pad: Double) -> Double {
        let e = c.words[i].end, next = i + 1 < c.words.count ? c.words[i + 1].start : c.duration
        if next - e < 0.09 { return min(max(c.quietest(near: e), c.words[i].start), c.duration) }
        return min(e + max(pad, 0.05), next - 0.04)
    }
    static func boundary(before i: Int, _ c: SourceClip, pad: Double) -> Double {
        let s = c.words[i].start, prev = i > 0 ? c.words[i - 1].end : 0
        if s - prev < 0.09 { return max(0, min(c.quietest(near: s), c.words[i].end)) }
        return max(s - max(pad, 0.05), prev + 0.04, 0)
    }

    static func removals(words: Range<Int>, clip: SourceClip, why: [Int: EditPlan.Drop], lineOf: [Int: Int], sentences: [Sentence], from: Double, to: Double) -> [Removal] {
        var groups: [(Range<Int>, EditPlan.Drop)] = []
        for w in words {
            guard let d = why[w] else { continue }
            if let g = groups.last, d.kind != .filler, g.1.kind != .filler, lineOf[g.0.lowerBound] == lineOf[w] { groups[groups.count - 1].0 = g.0.lowerBound..<(w + 1) }
            else { groups.append((w..<(w + 1), d)) }
        }
        return groups.enumerated().map { n, g in
            let a = n == 0 ? from : clip.words[g.0.lowerBound].start
            let b = n == groups.count - 1 ? to : clip.words[groups[n + 1].0.lowerBound].start
            return Removal(source: clip.id, span: TimeSpan(min(a, b), max(a, b)), kind: g.1.kind, text: clip.words[g.0].map(\.text).joined(separator: " "), reason: g.1.reason,
                           usedInstead: g.1.usedInstead.flatMap { u in sentences.first { $0.id == u }?.span })
        }
    }

    static func flagRisks(_ cut: inout Cut, plan: EditPlan, sentences: [Sentence]) {
        for i in cut.removals.indices {
            let r = cut.removals[i]
            guard r.kind == .tangent || r.kind == .retake,
                  let n = sentences.firstIndex(where: { $0.source == r.source && r.span.contains($0.span.mid) }) else { continue }
            let s = sentences[n]
            if r.kind == .retake, let u = plan.dropLines[s.id]?.usedInstead, let k = sentences.first(where: { $0.id == u }) {
                cut.removals[i].risk = MeaningGuard.retakeRisk(dropped: s, kept: k)
            } else if r.kind == .tangent {
                let before = sentences[..<n].last { $0.source == s.source && plan.dropLines[$0.id] == nil }
                let after = sentences[(n + 1)...].first { $0.source == s.source && plan.dropLines[$0.id] == nil }
                cut.removals[i].risk = MeaningGuard.dropRisk(s, before: before, after: after, followsDirectly: after?.id == s.id + 1)
            }
        }
    }

    /// Moves one line to the front.
    static func open(_ cut: inout Cut, with l: Sentence, project: Project, force: Bool = false) {
        let rate = project.rate
        guard let clip = project.clip(l.source), force || l.words.lowerBound > 0 || project.clips.first?.id != clip.id else { return }
        let a = snapIn(boundary(before: l.words.lowerBound, clip, pad: 0.12), rate), b = snapOut(boundary(after: l.words.upperBound - 1, clip, pad: 0.18), rate)
        guard cut.covers(l.source, l.span.mid) else { return }
        // Words and pauses already cut from the line stay out. What's missing only around it is breathing room.
        let first = clip.words[l.words.lowerBound].start, last = clip.words[l.words.upperBound - 1].end
        let out = cut.missing(source: l.source, span: TimeSpan(a, b)).filter { m in (m.start > first && m.end < last) || clip.words[l.words].contains { m.contains($0.span.mid) } }
        let kept = out.reduce([TimeSpan(a, b)]) { left, m in left.flatMap { Cut.subtract(TimeSpan(rate.snap(m.start), rate.snap(m.end)), from: $0) } }.filter { $0.length > rate.frame * 0.5 }
        cut.remove(source: l.source, span: TimeSpan(a, b), rate: rate)
        cut.dropSlivers(project)
        cut.segments.insert(contentsOf: kept.map { Segment(source: l.source, start: $0.start, end: $0.end) }, at: 0)
    }
}
