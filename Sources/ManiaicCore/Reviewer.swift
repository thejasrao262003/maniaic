import AVFoundation

/// Checks a finished cut the way an editor would: look at the joints, then listen to it.
public enum Reviewer {
    public static func check(_ cut: Cut, project: Project, pause: Double? = nil) -> [ReviewNote] {
        var notes: [ReviewNote] = []
        let p = cut.placed, rate = project.rate
        for x in p {
            let s = x.segment
            guard let c = project.clip(s.source), s.freeze == 0, !s.muted, !s.off else { continue }
            if s.length < 0.4, p.count > 1 { notes.append(ReviewNote(kind: .shortClip, time: x.at, text: String(format: "This piece is only %.1f s long, so it may flash by.", s.length))) }
            for (edge, isHead) in [(s.start, true), (s.end, false)] {
                // A piece that runs straight into the next one has no joint to check.
                let n = isHead ? x.index - 1 : x.index + 1
                if p.indices.contains(n), isHead ? p[n].segment.runs(into: s, rate: rate) : s.runs(into: p[n].segment, rate: rate) { continue }
                guard let w = c.words.first(where: { edge > $0.start + 0.06 && edge < $0.end - 0.1 }) else { continue }
                if c.level(at: edge) > -38 { notes.append(ReviewNote(kind: .clippedWord, time: isHead != s.reversed ? x.at : max(x.at, x.at + s.length - 0.05), text: "“\(w.text)” is cut off partway.")) }
            }
        }
        for (a, b) in zip(p, p.dropFirst()) {
            // Voices fall at the end of a sentence, so within one recording a jump means nothing. Compare whole recordings.
            guard a.segment.source != b.segment.source, let ca = project.clip(a.segment.source), let cb = project.clip(b.segment.source),
                  let la = ca.speechLevel(in: TimeSpan(0, ca.duration)), let lb = cb.speechLevel(in: TimeSpan(0, cb.duration)) else { continue }
            let d = (lb + b.segment.volumeDB) - (la + a.segment.volumeDB)
            if abs(d) > 5 { notes.append(ReviewNote(kind: .loudnessJump, time: b.at, text: "The voice gets \(d > 0 ? "louder" : "quieter") by \(Int(abs(d).rounded())) dB here.")) }
        }
        let limit = max(1.5, (pause ?? 0) * 2 + 0.6), w = cut.spokenWords(project)
        for (a, b) in zip(w, w.dropFirst()) where b.word.start - a.word.end > limit {
            notes.append(ReviewNote(kind: .longPause, time: a.word.end, text: String(format: "Nobody speaks for %.1f s.", b.word.start - a.word.end)))
        }
        return (notes + leftOut(cut, project)).sorted { $0.time < $1.time }
    }

    /// Long stretches without words that aren't in the cut. They may be dead air, or a demo, or another language, so say so.
    static func leftOut(_ cut: Cut, _ project: Project) -> [ReviewNote] {
        guard cut.kind != .short else { return [] }
        return project.clips.filter { !$0.extra && !$0.isImage }.flatMap { c -> [ReviewNote] in
            let edges: [Double] = [0] + c.words.flatMap { [$0.start, $0.end] } + [c.duration]
            return stride(from: 0, to: edges.count - 1, by: 2).compactMap { (i: Int) -> ReviewNote? in
                let a = edges[i], b = edges[i + 1]
                guard b - a > 10, !cut.covers(c.id, (a + b) / 2) else { return nil }
                let place = c.words.isEmpty ? "All of \(c.name)" : String(format: "%d:%02d to %d:%02d of ", Int(a) / 60, Int(a) % 60, Int(b) / 60, Int(b) % 60) + c.name
                let at = cut.timelineTime(source: c.id, at: b + 0.05) ?? cut.timelineTime(source: c.id, at: a - 0.05) ?? 0
                return ReviewNote(kind: .leftOut, time: at, text: "\(place) was left out because no speech was recognised there.")
            }
        }
    }

    /// Renders the cut's sound, transcribes it again and compares it with the words that should be there.
    public static func listen(_ cut: Cut, project: Project, cache: MediaCache) async throws -> [ReviewNote] {
        guard cut.segments.contains(where: { s in project.clip(s.source)?.words.isEmpty == false }) else { return [] }
        let p = try await Compositor.build(cut.segments, project: project, cache: cache, videoless: true)
        let tmp = Analysis.tempFile("wav"); defer { try? FileManager.default.removeItem(at: tmp) }
        _ = try await Analysis.extractAudio(p.composition, mix: p.audioMix, to: tmp)
        let heard = try await Analysis.transcribe(tmp, locale: cut.segments.lazy.compactMap { project.clip($0.source) }.first { !$0.words.isEmpty }?.locale ?? Locale(identifier: "en_US"), exact: false)
        return compare(expected: cut.spokenWords(project, detached: false), heard: heard, joints: joints(cut, project.rate))
    }

    static func joints(_ cut: Cut, _ rate: FrameRate) -> [Double] {
        let p = cut.placed
        return zip(p, p.dropFirst()).compactMap { a, b in a.segment.runs(into: b.segment, rate: rate) ? nil : b.at }
    }

    static func compare(expected: [(word: Word, segment: Int)], heard: [Word], joints: [Double]) -> [ReviewNote] {
        let e = expected.map { Script.norm($0.word.heard ?? $0.word.text) }, h = heard.map { Script.norm($0.text) }
        let diff = h.difference(from: e)
        let added = diff.insertions.compactMap { c -> Word? in if case .insert(let i, _, _) = c { return heard[i] }; return nil }
        // Speech recognition slips anywhere. Only differences right at a joint point to a bad cut.
        var notes: [ReviewNote] = []
        for r in diff.removals {
            guard case .remove(let i, _, _) = r, !Script.isFiller(e[i]) else { continue }
            let w = expected[i].word
            guard let j = joints.first(where: { w.start - 0.15 < $0 && w.end + 0.15 > $0 }) else { continue }
            if notes.contains(where: { abs($0.time - j) < 0.02 }) { continue }
            notes.append(ReviewNote(kind: .wrongWords, time: j, text: "“\(w.text)” isn't clear at this joint." + (added.first { abs($0.span.mid - w.span.mid) < 0.5 }.map { " It sounds like “\($0.text)”." } ?? "")))
        }
        return notes
    }

    /// Reviews, repairs what it safely can, and keeps the better version. Never adds or drops words.
    public static func reviewAndFix(_ original: Cut, project: Project, cache: MediaCache, progress: (@Sendable (String) -> Void)? = nil) async throws -> Cut {
        func all(_ c: Cut) async throws -> [ReviewNote] { check(c, project: project) + (try await listen(c, project: project, cache: cache)) }
        progress?("Listening to the cut")
        var best = original
        best.notes = try await all(original)
        var log = ["Listened to the whole cut and checked \(joints(original, project.rate).count) joints."]
        for round in 1...2 {
            let bad = best.notes.filter { [.clippedWord, .wrongWords, .loudnessJump].contains($0.kind) }
            guard !bad.isEmpty else { break }
            var next = best
            // Find every joint first: each repair makes the cut longer, which moves the ones after it.
            for (n, b) in bad.map({ ($0, joint($0, best)) }) { if let b { repair(n, at: b, &next, project: project) } }
            guard next.segments != best.segments else { break }
            progress?("Fixing \(bad.count) joint\(bad.count == 1 ? "" : "s"), then listening again")
            next.notes = try await all(next)
            guard next.notes.count < best.notes.count else { log.append("Tried a repair on pass \(round), but it wasn't better, so the earlier version stays."); break }
            log.append("Fixed \(best.notes.count - next.notes.count) problem\(best.notes.count - next.notes.count == 1 ? "" : "s") on pass \(round) and listened again.")
            best = next
        }
        if best.notes.isEmpty { log.append("Nothing left to fix.") } else { log.append("\(best.notes.count) thing\(best.notes.count == 1 ? "" : "s") left for you to check.") }
        progress?("Looking at the picture")
        let seen = await look(best, project: project)
        best.notes += seen.notes; log.append(seen.log)
        best.notes.sort { $0.time < $1.time }
        best.reviewLog = log; best.reviewedSegments = best.segments
        return best
    }

    /// The piece that starts at the joint a note is about.
    static func joint(_ n: ReviewNote, _ cut: Cut) -> Int? { let p = cut.placed; return p.firstIndex { abs($0.at - n.time) < 0.12 } ?? p.lastIndex { $0.at <= n.time } }

    static func repair(_ n: ReviewNote, at b: Int, _ cut: inout Cut, project: Project) {
        let rate = project.rate
        switch n.kind {
        case .clippedWord, .wrongWords:
            // Give both sides of the joint a little more room, without reaching the next word.
            for (i, isTail) in [(b - 1, true), (b, false)] where cut.segments.indices.contains(i) {
                let s = cut.segments[i]
                guard let c = project.clip(s.source), s.speed == 1, !s.reversed, s.freeze == 0 else { continue }
                if isTail {
                    let next = c.words.first { $0.start > s.end - 0.03 }?.start ?? c.duration
                    cut.segments[i].end = max(s.end, rate.snapDown(min(s.end + 0.1, next)))
                } else {
                    let prev = c.words.last { $0.end < s.start + 0.03 }?.end ?? 0
                    cut.segments[i].start = min(s.start, rate.snapUp(max(s.start - 0.1, prev)))
                }
            }
        case .loudnessJump:
            guard b > 0, let ca = project.clip(cut.segments[b - 1].source), let cb = project.clip(cut.segments[b].source), ca.id != cb.id,
                  let la = ca.speechLevel(in: TimeSpan(0, ca.duration)), let lb = cb.speechLevel(in: TimeSpan(0, cb.duration)) else { return }
            // Different recordings: match the whole second clip to the first, not just one joint. The first may have been matched itself.
            let gain = min(max((la + cut.segments[b - 1].volumeDB - lb).rounded(), -12), 9)
            for i in cut.segments.indices where cut.segments[i].source == cb.id { cut.segments[i].volumeDB = gain }
        default: break
        }
    }

    /// Looks at the frames either side of every join, and at how the speaker is framed.
    public static func look(_ cut: Cut, project: Project) async -> (notes: [ReviewNote], log: String) {
        let p = cut.placed, rate = project.rate
        var gens: [UUID: AVAssetImageGenerator] = [:], usual: [UUID: Double] = [:]
        for c in project.clips where c.hasVideo && !c.isImage && !c.extra {
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: c.url)); g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 960, height: 960)
            g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero; gens[c.id] = g
            let e = (project.faces[c.id] ?? []).map(\.eyes).filter { $0 < 1 }.sorted(); if e.count >= 8 { usual[c.id] = e[e.count / 2] }
        }
        guard !gens.isEmpty else { return ([], "There is no picture to check.") }
        var notes: [ReviewNote] = [], detail: [(UUID, Double, Double)] = [], checked = 0, jumps: [Double] = []
        for x in p {
            let s = x.segment
            guard let g = gens[s.source], s.freeze == 0 else { continue }
            for head in [true, false] {
                let n = x.index + (head ? -1 : 1)
                guard p.indices.contains(n), !(head ? p[n].segment.runs(into: s, rate: rate) : s.runs(into: p[n].segment, rate: rate)) else { continue }
                if head, p[n].segment.source == s.source, s.transition == nil, abs(s.look[.scale] - p[n].segment.look[.scale]) < 0.05 { jumps.append(x.at) }
                guard checked < 240, !Task.isCancelled else { continue }
                checked += 1
                let t = s.source(at: head ? rate.frame * 0.5 : s.length - rate.frame * 0.5)
                guard let img = await FaceScan.frame(g, at: t), let f = FaceScan.face(img, at: t) else { continue }
                if let u = usual[s.source], f.eyes < u * 0.5 { notes.append(ReviewNote(kind: .blink, time: head ? x.at : max(x.at, x.end - rate.frame), text: head ? "This clip starts mid-blink. Trim a few frames." : "This clip ends mid-blink. Trim a few frames.")) }
                detail.append((s.source, head ? x.at : x.end - rate.frame, FaceScan.detail(img, in: f)))
            }
        }
        for (id, d) in Dictionary(grouping: detail, by: \.0) where d.count >= 5 {
            let mid = d.map(\.2).sorted()[d.count / 2]; _ = id
            for x in d where x.2 < mid * 0.2 { notes.append(ReviewNote(kind: .soft, time: x.1, text: "The face looks blurred here.")) }
        }
        for x in p {
            let s = x.segment, f = (project.faces[s.source] ?? []).filter { s.span.contains($0.time) }
            guard f.count >= 2 else { continue }
            if Double(f.filter { $0.x < 0.005 || $0.x + $0.w > 0.995 || $0.y + $0.h > 0.999 }.count) > Double(f.count) * 0.6 { notes.append(ReviewNote(kind: .framing, time: x.at, text: "The face is cut off by the edge of the frame.")) }
        }
        if jumps.count >= 2 { notes.append(ReviewNote(kind: .jump, time: jumps[0], text: "\(jumps.count) joins in the same shot will look like small jumps. Punch-in zooms hide them.")) }
        return (notes, "Looked at \(checked) frames next to joins for blinks, blur and framing. It can't judge style or expression.")
    }
}
