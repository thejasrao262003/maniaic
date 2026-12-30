import Foundation
@testable import ManiaicCore

/// Measures the sound library itself, run with maniaic-check --sounds.
enum SoundCheck {
    static func effects() -> [(String, Bool)] {
        let all = SoundEffect.all; var out: [(String, Bool)] = [("\(all.count) effects, \(Set(all.map(\.id)).count) different names", Set(all.map(\.id)).count == all.count)]
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: all.count) { i in
            let e = all[i], t = Date(), s = e.sound(); var top: Float = 0, bad = false; for k in 0..<s.count { let a = max(abs(s.l[k]), abs(s.r[k])); top = max(top, a); if !a.isFinite { bad = true } }
            let edge = max(abs(s.l[0]), abs(s.l[s.count - 1]), abs(s.r[0]), abs(s.r[s.count - 1]))
            // The loudest moment should be near where the sound says it hits.
            let w = 960; var busiest = (0, Float(0)); for k in stride(from: 0, to: max(1, s.count - w), by: w) { var v: Float = 0; for j in k..<min(k + w, s.count) { v += s.l[j] * s.l[j] + s.r[j] * s.r[j] }; if v > busiest.1 { busiest = (k, v) } }
            let hit = Double(busiest.0) / Synth.rate, ok = !bad && top > 0.05 && top < 0.9 && edge < 0.01 && s.seconds > 0.02 && s.seconds < 14 && (e.lead == 0 || abs(hit - e.lead) < 0.25)
            lock.lock(); out.append((String(format: "%@: %.2f s, peak %.2f, hits at %.2f (says %.2f), edges %.3f, made in %.2f s", e.title, s.seconds, top, hit, e.lead, edge, -t.timeIntervalSinceNow), ok)); lock.unlock()
        }
        return out
    }
    static func refits(_ lengths: [Double] = [24, 61.3, 420]) async -> [(String, Bool)] {
        await withTaskGroup(of: [(String, Bool)].self) { g in
            var out: [(String, Bool)] = []; var left = LibraryTrack.music[...]
            func more() { if let t = left.popFirst() { g.addTask { await one(t, lengths) } } }
            for _ in 0..<4 { more() }
            for await r in g { out += r; more() }
            return out
        }
    }
    private static func one(_ t: LibraryTrack, _ lengths: [Double]) async -> [(String, Bool)] {
        do {
            guard let u = t.preview else { return [("\(t.title): file missing", false)] }
            let c = try await Analysis.analyze(u, extra: true), b = try await Beat.find(c), s = try Stereo(reading: u); var out: [(String, Bool)] = []
            for n in lengths {
                let j = Refit.jumps(s, to: n, beats: b), r = s.refit(to: n, beats: b)
                // The ending must be the music's own: its loudness has to rise and fall the same way over the last 3 seconds.
                func shape(_ x: Stereo) -> [Float] { let w = Synth.count(0.05); return (1...60).map { k in var v: Float = 0; for i in max(0, x.count - k * w)..<max(0, x.count - (k - 1) * w) { v += x.l[i] * x.l[i] + x.r[i] * x.r[i] }; return sqrt(v / Float(w)) } }
                let p = shape(s), q = shape(r), mp = p.reduce(0, +) / 60, mq = q.reduce(0, +) / 60; var ab: Float = 0, aa: Float = 0, bb: Float = 0; for k in 0..<60 { ab += (p[k] - mp) * (q[k] - mq); aa += (p[k] - mp) * (p[k] - mp); bb += (q[k] - mq) * (q[k] - mq) }
                let same = ab / max(1e-9, sqrt(aa * bb))
                // A join should change the sound no more than the song's own beats do.
                let span = b.count > 12 ? (b.last! - b[0]) / Double(b.count - 1) : 0.5, look = { (t: Double) in Refit.character(s, t, span) }, usual = (4..<24).map { k -> Double in let t = s.seconds * Double(k) / 26; return Refit.far(look(t), look(t + span)) }.sorted()[14]
                let worst = j.map { Refit.far(look($0.from), look($0.to)) }.max() ?? 9
                out.append((String(format: "%@ %.1f -> %.1f s: %.2f s, %d joins, %d beats, ending alike %.2f, join %.2f against a usual %.2f", t.title, s.seconds, n, r.seconds, j.count, b.count, same, worst, usual), abs(r.seconds - n) < 0.01 && !j.isEmpty && same > 0.8 && worst < usual * 2.6))
            }
            return out
        } catch { return [("\(t.title): \(error.localizedDescription)", false)] }
    }
}
