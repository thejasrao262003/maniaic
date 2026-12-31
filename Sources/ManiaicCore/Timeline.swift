import Foundation

/// Manual edits. The main track ripples: pieces always sit back to back with no holes.
extension Cut {
    public struct Placed: Sendable { public let index: Int; public let segment: Segment; public let at: Double; public var end: Double { at + segment.length } }

    public var placed: [Placed] {
        var t = 0.0
        return segments.enumerated().map { i, s in defer { t += s.length }; return Placed(index: i, segment: s, at: t) }
    }
    /// Where the whole cut ends, including titles or music that run past the main track.
    public var fullDuration: Double { max(duration, items.filter { !$0.isSound && $0.kind != .adjust && shows($0) }.map(\.end).max() ?? 0) }

    public func locate(_ time: Double) -> (index: Int, sourceTime: Double)? {
        var t = 0.0
        for (i, s) in segments.enumerated() {
            if time < t + s.length { return (i, s.source(at: max(0, time - t))) }
            t += s.length
        }
        return nil
    }

    /// First moment in the cut where this source time is heard.
    public func timelineTime(source: UUID, at time: Double) -> Double? {
        var t = 0.0
        for s in segments {
            if s.source == source, s.freeze == 0, time >= s.start - 1e-6, time < s.end { return t + s.offset(of: time) }
            t += s.length
        }
        return nil
    }

    public func covers(_ source: UUID, _ t: Double) -> Bool { segments.contains { $0.source == source && $0.span.contains(t) } }

    /// True while a removed passage is still mostly missing from the cut.
    public func isOut(_ r: Removal) -> Bool { missing(source: r.source, span: r.span).reduce(0) { $0 + $1.length } > r.span.length * 0.5 }

    public func missing(source: UUID, span: TimeSpan) -> [TimeSpan] {
        var left = [span]
        for s in segments where s.source == source && s.freeze == 0 { left = left.flatMap { Self.subtract(s.span, from: $0) } }
        return left.filter { $0.length > 1e-4 }
    }

    static func subtract(_ x: TimeSpan, from s: TimeSpan) -> [TimeSpan] {
        guard x.overlap(s) > 0 else { return [s] }
        var out: [TimeSpan] = []
        if x.start > s.start { out.append(TimeSpan(s.start, x.start)) }
        if x.end < s.end { out.append(TimeSpan(x.end, s.end)) }
        return out
    }

    // MARK: Main track

    /// Splits the main clip under this time. Returns false on a join, where there is nothing to split.
    @discardableResult
    public mutating func split(at time: Double, rate: FrameRate) -> Bool {
        guard let (i, _) = locate(time) else { return false }
        let s = segments[i], off = rate.snap(time - placed[i].at)
        guard off > rate.frame * 0.5, s.length - off > rate.frame * 0.5 else { return false }
        var a = s, b = s
        b.id = UUID(); b.transition = nil; b.lead = 0; b.look = s.look.shifted(by: off)
        if s.freeze > 0 { a.freeze = off; b.freeze = s.freeze - off }
        else { let x = s.source(at: off); if s.rampTo != nil { a.rampTo = s.speed(at: off); b.speed = s.speed(at: off) }; if s.reversed { a.start = x; b.end = x } else { a.end = x; b.start = x } }
        segments[i] = a; segments.insert(b, at: i + 1)
        return true
    }

    /// Splits an overlay or a sound under a time. Both halves together look and sound the same as before.
    @discardableResult public mutating func split(item id: UUID, at time: Double, rate: FrameRate) -> Bool {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return false }
        let it = items[i], off = rate.snap(time - it.at)
        guard off > rate.frame * 0.5, it.length - off > rate.frame * 0.5 else { return false }
        var a = it, b = it
        a.length = off; a.fadeOut = 0; a.fadeIn = min(it.fadeIn, off)
        b.id = UUID(); b.at = it.at + off; b.length = it.length - off; b.start = it.start + off * it.speed; b.fadeIn = 0; b.fadeOut = min(it.fadeOut, b.length); b.look = it.look.shifted(by: off)
        b.title?.motion = nil   // or the words would arrive twice
        items[i] = a; items.insert(b, at: i + 1)
        return true
    }

    public mutating func delete(_ ids: Set<UUID>) { segments.removeAll { ids.contains($0.id) }; items.removeAll { ids.contains($0.id) } }

    public enum Edge: String, Sendable { case head, tail }

    /// Moves one edge of a main clip by a number of seconds on the timeline.
    public mutating func trim(_ id: UUID, edge: Edge, by delta: Double, clip: SourceClip, rate: FrameRate) {
        guard let i = segments.firstIndex(where: { $0.id == id }) else { return }
        let s = segments[i], len = rate.frames(s.length)
        var n = rate.frames(delta)
        n = edge == .head ? min(n, len - 1) : max(n, 1 - len)
        if s.freeze > 0 { segments[i].freeze = rate.seconds(edge == .head ? len - n : len + n); return }
        // A reversed clip's first frame is the end of its footage.
        let atStart = (edge == .head) != s.reversed, pace = s.pace
        let room = clip.isImage ? 1e6 : max(0, Int(((atStart ? s.start : clip.duration - s.end) / pace * rate.fps + 1e-6).rounded(.down)).asDouble)
        if edge == .head { n = max(n, -Int(room)) } else { n = min(n, Int(room)) }
        let d = rate.seconds(n) * pace
        switch (edge, s.reversed) {
        case (.head, false): segments[i].start = clip.isImage ? s.start + d : max(0, s.start + d)
        case (.head, true): segments[i].end = s.end - d
        case (.tail, false): segments[i].end = s.end + d
        case (.tail, true): segments[i].start = max(0, s.start - d)
        }
        if s.rampTo != nil { if segments[i].end - segments[i].start < rate.frame * 0.5 { segments[i] = s; return }; fitRamp(i, rate) }
        if edge == .head { segments[i].look = s.look.shifted(by: rate.seconds(n)) }
    }

    /// Nudges both ends of a ramp so the piece fills whole frames.
    private mutating func fitRamp(_ i: Int, _ rate: FrameRate) {
        guard let r = segments[i].rampTo else { return }
        let l = segments[i].length, k = l / rate.seconds(max(1, rate.frames(l)))
        segments[i].speed *= k; segments[i].rampTo = r * k
    }

    /// Speeds up or slows down evenly across a piece.
    public mutating func setRamp(_ id: UUID, from: Double, to: Double, rate: FrameRate) {
        guard let i = segments.firstIndex(where: { $0.id == id }), segments[i].freeze == 0 else { return }
        func c(_ v: Double) -> Double { min(max(v.isFinite ? v : 1, 0.1), 16) }
        if abs(c(from) - c(to)) < 0.01 { setSpeed(id, from, rate: rate); return }
        segments[i].speed = c(from); segments[i].rampTo = c(to); fitRamp(i, rate)
    }
    /// Eases into `speed` for the middle of a piece and back out again.
    @discardableResult
    public mutating func rampMiddle(_ id: UUID, to speed: Double, rate: FrameRate) -> Bool {
        guard let p = placed.first(where: { $0.segment.id == id }), p.segment.freeze == 0, p.segment.length > rate.frame * 8 else { return false }
        setSpeed(id, 1, rate: rate)
        let at = placed[p.index].at, l = segments[p.index].length
        split(at: rate.snap(at + l * 0.65), rate: rate); split(at: rate.snap(at + l * 0.35), rate: rate)
        guard p.index + 2 < segments.count else { return false }
        let ids = segments[p.index...(p.index + 2)].map(\.id)
        setRamp(ids[0], from: 1, to: speed, rate: rate); setSpeed(ids[1], speed, rate: rate); setRamp(ids[2], from: speed, to: 1, rate: rate)
        return true
    }

    // MARK: Moving a cut point without changing anything else

    private func room(_ s: Segment, _ c: SourceClip, _ rate: FrameRate) -> (head: Int, tail: Int) {
        if s.freeze > 0 || c.isImage { return (1 << 30, 1 << 30) }
        let a = Int((s.start / s.pace * rate.fps + 1e-6).rounded(.down)), b = Int(((c.duration - s.end) / s.pace * rate.fps + 1e-6).rounded(.down))
        return s.reversed ? (max(0, b), max(0, a)) : (max(0, a), max(0, b))
    }
    /// Moves the join before a piece: one side gets longer by what the other loses, so the cut stays the same length.
    public mutating func roll(_ id: UUID, by delta: Double, project: Project) {
        guard let i = segments.firstIndex(where: { $0.id == id }), i > 0, let a = project.clip(segments[i - 1].source), let b = project.clip(segments[i].source) else { return }
        let r = project.rate, l = segments[i - 1], s = segments[i]
        let n = min(max(r.frames(delta), -room(s, b, r).head, 1 - r.frames(l.length)), room(l, a, r).tail, r.frames(s.length) - 1)
        guard n != 0 else { return }
        trim(l.id, edge: .tail, by: r.seconds(n), clip: a, rate: r); trim(id, edge: .head, by: r.seconds(n), clip: b, rate: r)
    }
    /// Shows a different stretch of the same recording in the same place.
    public mutating func slip(_ id: UUID, by delta: Double, project: Project) {
        let r = project.rate
        if let i = segments.firstIndex(where: { $0.id == id }), segments[i].freeze == 0, let c = project.clip(segments[i].source), !c.isImage {
            let d = min(max(r.snap(delta), -segments[i].start), max(0, r.snapDown(c.duration) - segments[i].end))
            segments[i].start += d; segments[i].end += d
        } else if let i = items.firstIndex(where: { $0.id == id }), items[i].kind == .video || items[i].kind == .audio, let c = items[i].source.flatMap(project.clip) {
            items[i].start = min(max(0, items[i].start + r.snap(delta)), max(0, c.duration - items[i].length * items[i].speed))
        }
    }
    /// Moves a piece between its neighbours, which give and take footage to make room.
    public mutating func slide(_ id: UUID, by delta: Double, project: Project) {
        guard let i = segments.firstIndex(where: { $0.id == id }), i > 0, i + 1 < segments.count, let a = project.clip(segments[i - 1].source), let b = project.clip(segments[i + 1].source) else { return }
        let r = project.rate, l = segments[i - 1], s = segments[i + 1]
        let n = min(max(r.frames(delta), -room(s, b, r).head, 1 - r.frames(l.length)), room(l, a, r).tail, r.frames(s.length) - 1)
        guard n != 0 else { return }
        trim(l.id, edge: .tail, by: r.seconds(n), clip: a, rate: r); trim(s.id, edge: .head, by: r.seconds(n), clip: b, rate: r)
    }

    /// How early a piece's sound really starts, given what its neighbours can spare.
    public func lead(_ i: Int) -> Double {
        guard i > 0, i < segments.count, segments[i].lead != 0 else { return 0 }
        let a = segments[i - 1], b = segments[i], most = min(a.length, b.length) / 2
        guard (b.lead > 0 ? b : a).steady else { return 0 }
        return b.lead > 0 ? min(b.lead, most, b.start / b.speed) : max(b.lead, -most)
    }
    /// When a piece's sound plays, on its own clock. Zero to its length unless a J or L cut moves an end.
    public func soundSpan(_ i: Int) -> TimeSpan { TimeSpan(-lead(i), segments[i].length - lead(i + 1)) }

    /// Uses another cut's version of a stretch of footage.
    @discardableResult
    public mutating func adopt(_ source: UUID, _ span: TimeSpan, from other: Cut, rate: FrameRate) -> Bool {
        let x = TimeSpan(rate.snap(span.start), rate.snap(span.end))
        var o = other
        for e in [x.start, x.end] { if let t = o.timelineTime(source: source, at: e) { o.split(at: t, rate: rate) } }
        let new = o.segments.filter { $0.source == source && x.overlap($0.span) > $0.span.length / 2 }.map { s -> Segment in var c = s; c.id = UUID(); c.transition = nil; return c }
        guard !new.isEmpty else { return false }
        // Work out where it goes before taking the old version out.
        let after = segments.lastIndex { $0.source == source && $0.start < x.start - rate.frame * 0.5 }.map { segments[$0] }
        remove(source: source, span: x, rate: rate)
        let slot = after.flatMap { a in segments.lastIndex { $0.source == source && $0.start >= a.start - 1e-6 && $0.start < x.start - rate.frame * 0.5 } }.map { $0 + 1 }
            ?? segments.firstIndex { $0.source == source && $0.start >= x.end - rate.frame * 0.5 } ?? 0
        segments.insert(contentsOf: new, at: slot)
        removals.removeAll { $0.source == source && $0.span.overlap(x) > $0.span.length / 2 }
        removals += other.removals.filter { $0.source == source && $0.span.overlap(x) > $0.span.length / 2 }
        return true
    }

    /// Moves a piece so it sits before the piece currently at `slot` (0...count).
    public mutating func move(_ id: UUID, toSlot slot: Int) {
        guard let i = segments.firstIndex(where: { $0.id == id }) else { return }
        let s = segments.remove(at: i)
        segments.insert(s, at: min(max(slot > i ? slot - 1 : slot, 0), segments.count))
    }

    public mutating func setVolume(_ id: UUID, db: Double) {
        let v = min(max(db, -60), 24)
        if let i = segments.firstIndex(where: { $0.id == id }) { segments[i].volumeDB = v }
        if let i = items.firstIndex(where: { $0.id == id }) { items[i].volumeDB = v }
    }

    /// Changes speed. Nudges it by a hair so the clip still ends exactly on a frame.
    public mutating func setSpeed(_ id: UUID, _ speed: Double, rate: FrameRate) {
        let v = min(max(speed.isFinite ? speed : 1, 0.1), 16)
        if let i = segments.firstIndex(where: { $0.id == id }), segments[i].freeze == 0 {
            let len = segments[i].end - segments[i].start, n = max(1, rate.frames(len / v))
            segments[i].rampTo = nil
            segments[i].speed = v == 1 && abs(len - rate.seconds(n)) < 1e-6 ? 1 : len / rate.seconds(n)
        }
        if let i = items.firstIndex(where: { $0.id == id }), items[i].kind == .video || items[i].kind == .audio {
            let used = items[i].length * items[i].speed
            items[i].speed = v; items[i].length = max(rate.frame, rate.snap(used / v))
            settle(keep: id)   // slower is longer, and may now reach the next thing in its lane
        }
    }

    /// Holds the frame at this time as a still.
    @discardableResult
    public mutating func freeze(at time: Double, for seconds: Double, rate: FrameRate) -> Bool {
        guard let (i, st) = locate(time), segments[i].freeze == 0 else { return false }
        var f = Segment(source: segments[i].source, start: st, end: st)
        f.freeze = max(rate.frame, rate.snap(min(max(seconds, 0.1), 60))); f.look = segments[i].look.shifted(by: time - placed[i].at)
        let didSplit = split(at: time, rate: rate)
        // On a join there's nothing to split; hold the frame before the clip it opens.
        segments.insert(f, at: didSplit ? i + 1 : i)
        return true
    }

    public mutating func duplicate(_ ids: Set<UUID>) -> Set<UUID> {
        var made: Set<UUID> = []
        if let last = segments.lastIndex(where: { ids.contains($0.id) }) {
            let copies = segments.filter { ids.contains($0.id) }.map { s -> Segment in var c = s; c.id = UUID(); made.insert(c.id); return c }
            segments.insert(contentsOf: copies, at: last + 1)
        }
        for i in items where ids.contains(i.id) { var c = i; c.id = UUID(); c.at = i.end; made.insert(c.id); items.append(c) }
        settle(); return made
    }

    /// Takes a passage of a source out, wherever it plays.
    public mutating func remove(source: UUID, span: TimeSpan, rate: FrameRate) {
        let x = TimeSpan(rate.snap(span.start), rate.snap(span.end))
        guard x.length > 0 else { return }
        segments = segments.flatMap { s -> [Segment] in
            guard s.source == source, s.freeze == 0, x.overlap(s.span) > 0 else { return [s] }
            let parts = Self.subtract(x, from: s.span).filter { $0.length > rate.frame * 0.5 }
            return (s.reversed ? parts.reversed() : parts).enumerated().map { n, p in
                var c = s; c.start = p.start; c.end = p.end
                let shift = max(0, s.offset(of: s.reversed ? p.end : p.start))
                if n > 0 || shift > 1e-9 { c.id = UUID(); c.look = s.look.shifted(by: shift); c.transition = nil; c.lead = 0 }
                // Keep sped-up pieces on whole frames.
                if s.rampTo != nil {
                    let a = s.speed(at: shift), b = s.speed(at: s.offset(of: s.reversed ? p.start : p.end)), len = (p.end - p.start) * 2 / (a + b), k = len / rate.seconds(max(1, rate.frames(len)))
                    c.speed = a * k; c.rampTo = b * k
                } else if s.speed != 1 { c.speed = (p.end - p.start) / rate.seconds(max(1, rate.frames((p.end - p.start) / s.speed))) }
                return c
            }
        }
        square(rate)
    }

    /// Next to sped-up pieces, footage can start between frames. Trims a leftover fraction so every piece fills whole frames.
    mutating func square(_ rate: FrameRate) {
        for i in segments.indices where segments[i].freeze == 0 && segments[i].speed == 1 && segments[i].rampTo == nil {
            let s = segments[i], f = s.length * rate.fps
            guard abs(f - f.rounded()) > 1e-4 else { continue }
            let len = rate.seconds(max(1, Int(f)))
            if s.reversed { segments[i].start = max(0, s.end - len); segments[i].end = segments[i].start + len }
            else if f < 1 { segments[i].start = max(0, s.end - len); segments[i].end = segments[i].start + len }
            else { segments[i].end = s.start + len }
        }
    }

    /// Drops scraps of silence that a cut can leave between two gaps.
    public mutating func dropSlivers(_ project: Project) {
        guard segments.count > 1 else { return }
        segments.removeAll { s in
            guard s.freeze == 0, s.length < 0.5, let c = project.clip(s.source), !c.words.isEmpty else { return false }
            return !c.words.contains { s.span.contains($0.span.mid) }
        }
    }

    /// Puts a passage back next to the footage it came from.
    public mutating func restore(source: UUID, span: TimeSpan, rate: FrameRate) {
        let x = TimeSpan(rate.snap(span.start), rate.snap(span.end)), eps = rate.frame * 0.6
        func plain(_ s: Segment) -> Bool { s.source == source && s.freeze == 0 && s.speed == 1 && s.rampTo == nil && !s.reversed }
        for part in missing(source: source, span: x) where part.length > rate.frame * 0.5 {
            let before = segments.lastIndex { plain($0) && abs($0.end - part.start) < eps }
            let after = segments.firstIndex { plain($0) && abs($0.start - part.end) < eps }
            if let b = before {
                segments[b].end = part.end
                if b + 1 < segments.count, after == b + 1, segments[b].volumeDB == segments[b + 1].volumeDB, segments[b].look == segments[b + 1].look, segments[b].look.keys.isEmpty,
                   segments[b].muted == segments[b + 1].muted, segments[b + 1].transition == nil {
                    segments[b].end = segments[b + 1].end
                    segments.remove(at: b + 1)
                }
            } else if let a = after {
                let d = segments[a].start - part.start
                segments[a].start = part.start; segments[a].look = segments[a].look.shifted(by: -d)
            } else {
                let new = Segment(source: source, start: part.start, end: part.end)
                let prior = segments.indices.filter { segments[$0].source == source && segments[$0].end <= part.start + eps }
                    .max { segments[$0].end < segments[$1].end }
                let next = segments.indices.filter { segments[$0].source == source && segments[$0].start >= part.end - eps }
                    .min { segments[$0].start < segments[$1].start }
                segments.insert(new, at: prior.map { $0 + 1 } ?? next ?? segments.count)
            }
        }
        square(rate)
    }

    /// Words heard in the cut, with times on the cut's own clock. Sound detached from its picture still counts, unless `detached` is off.
    public func spokenWords(_ project: Project, detached: Bool = true) -> [(word: Word, segment: Int)] {
        var out: [(Word, Int)] = [], t = 0.0
        for (i, s) in segments.enumerated() {
            if let c = project.clip(s.source), s.freeze == 0, !s.reversed, !s.muted, !s.off {
                let play = soundSpan(i), heard = play == TimeSpan(0, s.length) ? s.span : TimeSpan(s.source(at: play.start), s.source(at: play.end))
                for w in c.words where heard.contains(w.span.mid) {
                    var x = Word(w.text, t + max(play.start, s.offset(of: w.start)), t + min(play.end, s.offset(of: w.end))); x.heard = w.heard; x.speaker = w.speaker; x.sure = w.sure
                    out.append((x, i))
                }
            }
            t += s.length
        }
        let voices = detached ? items.compactMap { i in i.kind == .audio && shows(i) ? i.source.flatMap(project.clip).flatMap { $0.words.isEmpty ? nil : (i, $0) } : nil } : []
        guard !voices.isEmpty else { return out }
        // Where the main track is already talking, its words win.
        let main = out.map(\.0.span), ends = placed.map(\.end)
        for (i, c) in voices {
            let heard = TimeSpan(i.start, i.start + i.length * i.speed); var n = 0, k = 0
            for w in c.words where heard.contains(w.span.mid) {
                var x = Word(w.text, max(i.at, i.at + (w.start - i.start) / i.speed), min(i.end, i.at + (w.end - i.start) / i.speed)); x.heard = w.heard; x.speaker = w.speaker; x.sure = w.sure
                while n < main.count, main[n].end <= x.start { n += 1 }
                if n < main.count, main[n].start < x.end { continue }
                while k + 1 < ends.count, ends[k] <= x.start { k += 1 }
                out.append((x, k))
            }
        }
        return out.sorted { $0.0.start < $1.0.start }
    }

    // MARK: Everything else on the timeline

    @discardableResult
    public mutating func place(_ item: Item) -> UUID { items.append(item); settle(keep: item.id); return item.id }

    /// Trims a title, overlay or sound. Its other edge stays where it is.
    public mutating func trimItem(_ id: UUID, edge: Edge, by delta: Double, clip: SourceClip?, rate: FrameRate) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        var it = items[i], d = rate.seconds(rate.frames(delta))
        let bounded = it.kind == .video || it.kind == .audio
        if edge == .head {
            d = min(max(d, -it.at), it.length - rate.frame)
            if bounded { d = max(d, -it.start / it.speed); it.start = max(0, it.start + d * it.speed) }
            it.at += d; it.length -= d; it.look = it.look.shifted(by: d)
        } else {
            d = max(d, rate.frame - it.length)
            if bounded, let clip { d = min(d, (clip.duration - it.start) / it.speed - it.length) }
            it.length += d
        }
        items[i] = it; settle(keep: id)
    }

    public mutating func moveItem(_ id: UUID, to at: Double, lane: Int? = nil, rate: FrameRate) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].at = max(0, rate.snap(at)); if let lane { items[i].lane = max(1, lane) }
        settle(keep: id)
    }

    /// No two things share a lane at the same time. Whatever is in the way moves out one lane.
    public mutating func settle(keep: UUID? = nil) {
        for sound in [true, false] {
            var done: [Item] = []
            let order = items.indices.filter { items[$0].isSound == sound }.sorted { a, b in
                if !tracks.isEmpty, isLocked(items[a].track) != isLocked(items[b].track) { return isLocked(items[a].track) }
                if (items[a].id == keep) != (items[b].id == keep) { return items[a].id == keep }
                return (items[a].lane, items[a].at) < (items[b].lane, items[b].at)
            }
            for i in order {
                let home = items[i].lane
                while done.contains(where: { $0.lane == items[i].lane && $0.at < items[i].end - 1e-6 && items[i].at < $0.end - 1e-6 }) || (items[i].lane != home && isLocked(items[i].track)) { items[i].lane += 1 }
                done.append(items[i])
            }
        }
    }

    /// Turns a main clip's sound into its own item, so picture and sound can be edited apart. An item plays at one speed, so a clip that changes speed keeps its sound.
    @discardableResult
    public mutating func detachSound(_ id: UUID) -> UUID? {
        guard let p = placed.first(where: { $0.segment.id == id }), p.segment.freeze == 0, p.segment.rampTo == nil, !p.segment.reversed, !p.segment.muted else { return nil }
        let play = soundSpan(p.index)   // a J or L cut starts or ends it away from the picture
        var a = Item(kind: .audio, source: p.segment.source, start: p.segment.source(at: play.start), at: p.at + play.start, length: play.length)
        a.volumeDB = p.segment.volumeDB; a.speed = p.segment.speed
        for k in p.segment.look.shifted(by: play.start).keys[.volume] ?? [] { a.look.setKey(.volume, at: k.time, k.value); a.look.setEase(k.ease ?? .smooth, near: k.time, .volume) }
        segments[p.index].muted = true
        return place(a)
    }

    /// This cut without pieces of footage the project no longer has. They would play as black and silence.
    public func without(missingFrom project: Project) -> Cut {
        var c = self
        c.segments.removeAll { project.clip($0.source) == nil }; c.items.removeAll { $0.source.map { project.clip($0) == nil } ?? false }; c.removals.removeAll { project.clip($0.source) == nil }
        c.follow(from: self); return c
    }

    /// After the main track changed, moves titles, overlays and markers along with the moments they sat on.
    public mutating func follow(from old: Cut) {
        guard old.segments != segments else { return }
        let was = old.placed, now = placed
        var lost = false   // set when the moment itself is no longer in the cut
        func map(_ t: Double) -> Double {
            lost = false
            guard let w = was.last(where: { $0.at <= t + 1e-6 }) else { return t }
            if t >= w.end - 1e-6, w.index == was.count - 1 { return max(0, duration + t - w.end) }
            let st = w.segment.source(at: t - w.at)
            if let n = now.first(where: { $0.segment.id == w.segment.id }) {
                // Different footage in the same slot: what sat over it keeps its place.
                if n.segment.source != w.segment.source { lost = true; return n.at + min(t - w.at, n.segment.length) }
                let o = n.segment.freeze > 0 ? min(t - w.at, n.segment.length) : n.segment.offset(of: st)
                if o >= -1e-6, o < n.segment.length + 1e-6 { return n.at + o }
            }
            // The piece was split or merged: look where it sat, up to the next piece that's still there.
            func here(_ p: Placed) -> Bool { p.segment.source == w.segment.source && p.segment.freeze == 0 && st >= p.segment.start - 1e-6 && st < p.segment.end }
            func index(_ p: Placed) -> Int? { now.firstIndex { $0.segment.id == p.segment.id } }
            let from = was[...w.index].reversed().lazy.compactMap(index).first ?? 0, next = was[(w.index + 1)...].lazy.compactMap(index).first ?? now.count
            if from < next, let n = now[from..<next].first(where: here) { return n.at + n.segment.offset(of: st) }
            // Elsewhere only if that moment played once. Another copy of the same footage is a different moment.
            if !was.contains(where: { $0.index != w.index && here($0) }), let x = timelineTime(source: w.segment.source, at: st) { return x }
            lost = true
            // Something was put over it, and nothing around it moved. Then neither does this.
            let later = was[(w.index + 1)...].lazy.compactMap { l in now.first { $0.segment.id == l.segment.id }.map { ($0.at, l.at) } }.first
            if later.map({ abs($0.0 - $0.1) < 1e-6 }) ?? (duration >= old.duration - 1e-6) { return t }
            // That moment is gone. Go to whatever now plays where it used to be.
            if let later { return later.0 }
            return duration
        }
        for i in items.indices where !items[i].pinned {
            guard let o = old.items.first(where: { $0.id == items[i].id }), o.at == items[i].at else { continue }
            items[i].at = map(o.at)
        }
        for i in markers.indices { if let o = old.markers.first(where: { $0.id == markers[i].id }), o.time == markers[i].time { markers[i].time = map(o.time) } }
        if let own = captions.lines, let before = old.captions.lines {
            // A caption goes when everything it was over has gone, and shrinks when part of it has.
            captions.lines = own.compactMap { x in
                guard let o = before.first(where: { $0.id == x.id }), o.start == x.start, o.end == x.end else { return x }
                let a = map(o.start + 0.02) - 0.02, la = lost, b = map(o.end - 0.02) + 0.02
                if la, lost { return nil }
                var n = x; n.start = max(0, a); n.end = min(max(b, a + 0.2), a + (x.end - x.start) * 1.5); return n
            }
        }
        settle()
    }

    /// Just the part between two times, as a cut of its own.
    public func slice(_ from: Double, _ to: Double, rate: FrameRate) -> Cut {
        var c = self
        c.id = UUID(); c.notes = []; c.reviewLog = []; c.reviewedSegments = nil
        c.split(at: rate.snap(from), rate: rate); c.split(at: rate.snap(to), rate: rate)
        c.segments = c.placed.filter { $0.at + $0.segment.length / 2 > from && $0.at + $0.segment.length / 2 < to }.map { var s = $0.segment; s.id = UUID(); return s }
        if !c.segments.isEmpty { c.segments[0].transition = nil }
        let len = c.duration
        c.items = items.compactMap { i in
            let a = max(i.at, from), b = min(i.end, to)
            guard b - a > 0.1 else { return nil }
            var n = i; n.id = UUID(); n.start += (a - i.at) * i.speed; n.look = i.look.shifted(by: a - i.at); n.at = a - from; n.length = min(b - a, len - n.at)
            return n.length > 0.05 ? n : nil
        }
        for sound in [true, false] {   // no empty lanes left by what stayed behind
            let used = Set(c.items.filter { $0.isSound == sound }.map(\.lane)).sorted()
            for i in c.items.indices where c.items[i].isSound == sound { c.items[i].lane = used.firstIndex(of: c.items[i].lane)! + 1 }
        }
        c.markers = markers.filter { $0.time >= from && $0.time < to }.map { var m = $0; m.id = UUID(); m.time -= from; return m }
        c.captions.lines = captions.lines?.compactMap { x in guard min(x.end, to) - max(x.start, from) > 0.1 else { return nil }; var n = x; n.id = UUID(); n.start = max(x.start, from) - from; n.end = min(x.end, to) - from; if x.start < from || x.end > to { n.words = nil }; return n }
        c.removals = []
        return c
    }

    /// Alternates a slight zoom between neighbouring pieces of the same shot, which hides the jump.
    public mutating func punchIn(_ amount: Double, project: Project) {
        var wide = true
        for i in segments.indices {
            guard let c = project.clip(segments[i].source), c.hasVideo, !c.isImage else { continue }
            let sameShot = i > 0 && segments[i - 1].source == segments[i].source
            if i > 0, sameShot, segments[i - 1].runs(into: segments[i], rate: project.rate) {} else { wide = sameShot ? !wide : true }
            for p in [Param.scale, .x, .y] where segments[i].look.keys[p] == nil { segments[i].look[p] = p.neutral }
            guard !wide, amount > 1 else { continue }
            // Zoom towards the face so it stays put and only gets bigger.
            let f = Framing.face(project.faces[c.id] ?? [], at: segments[i].span.mid)
            segments[i].look[.scale] = amount
            segments[i].look[.x] = (0.5 - (f?.midX ?? 0.5)) * (amount - 1)
            segments[i].look[.y] = (0.5 - (f?.midY ?? 0.5)) * (amount - 1)
        }
    }
}

extension Int { var asDouble: Double { Double(self) } }

public enum Framing {
    /// Smoothed face position, so a followed frame glides instead of twitching.
    public static func face(_ f: [Face], at t: Double) -> Face? {
        guard !f.isEmpty else { return nil }
        let window = 1.6
        var sum = 0.0, x = 0.0, y = 0.0, w = 0.0, h = 0.0
        var lo = 0, hi = f.count
        while lo < hi { let m = (lo + hi) / 2; if f[m].time < t - window { lo = m + 1 } else { hi = m } }
        var i = lo
        while i < f.count, f[i].time <= t + window {
            let k = pow(1 - abs(f[i].time - t) / (window + 0.01), 2)
            sum += k; x += f[i].midX * k; y += f[i].midY * k; w += f[i].w * k; h += f[i].h * k; i += 1
        }
        guard sum > 0 else {
            // Between sparse samples: slide from one to the next.
            guard lo > 0 else { return f[0] }
            guard lo < f.count else { return f[f.count - 1] }
            let a = f[lo - 1], b = f[lo], k = (t - a.time) / max(0.01, b.time - a.time)
            func mix(_ p: Double, _ q: Double) -> Double { p + (q - p) * min(max(k, 0), 1) }
            return Face(time: t, x: mix(a.x, b.x), y: mix(a.y, b.y), w: mix(a.w, b.w), h: mix(a.h, b.h), eyes: a.eyes)
        }
        return Face(time: t, x: (x - w / 2) / sum, y: (y - h / 2) / sum, w: w / sum, h: h / sum, eyes: 0)
    }
}

extension Segment { /// Footage used per second on the timeline, on average.
    var pace: Double { rampTo.map { ($0 + speed) / 2 } ?? speed } }

/// Timelines people add next to the three cuts.
extension Project {
    /// The name, with a number after it if another cut has it already.
    public func freeName(_ want: String, except: UUID? = nil) -> String {
        let taken = Set(cuts.filter { $0.id != except }.map { $0.title.lowercased() }); if !taken.contains(want.lowercased()) { return want }
        var n = 2; while taken.contains("\(want) \(n)".lowercased()) { n += 1 }; return "\(want) \(n)"
    }
    /// A copy of a cut, or an empty timeline with the same shape and mixer when there's nothing to copy.
    public func newTimeline(_ copy: Cut?, like c: Cut, name: String?) -> Cut {
        var n = copy ?? Cut(kind: .own, segments: []); if copy == nil { n.canvas = c.canvas }
        n.id = UUID(); n.kind = .own; n.name = freeName(name ?? (copy.map { ($0.title.replacing(#/ copy( \d+)?$/#, with: "")) + " copy" } ?? "Timeline")); n.versionless(); return n
    }
}
private extension Cut { mutating func versionless() { reviewLog = []; notes = []; reviewedSegments = nil } }
