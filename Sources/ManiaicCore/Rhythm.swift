import Accelerate
import AVFoundation

/// Finds the beat of a piece of music.
public enum Beat {
    /// Times of the beats, in seconds from the start of the file. Empty when there's no steady beat.
    public static func find(_ clip: SourceClip) async throws -> [Double] {
        guard clip.hasAudio else { return [] }
        let u = try Derived.url(clip, "beats1", "json")
        if let d = try? Data(contentsOf: u), let b = try? JSONDecoder().decode([Double].self, from: d) { return b }
        let tmp = Analysis.tempFile("wav"); defer { try? FileManager.default.removeItem(at: tmp) }
        _ = try await Analysis.extractAudio(AVURLAsset(url: clip.url), rate: 22050, to: tmp)
        let b = try beats(tmp); try JSONEncoder().encode(b).write(to: u, options: .atomic); return b
    }

    static func beats(_ wav: URL) throws -> [Double] {
        let f = try AVAudioFile(forReading: wav), sr = f.processingFormat.sampleRate, n = 1024, hop = 256
        guard f.length > Int64(n * 8), let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(min(f.length, Int64(sr * 1200)))) else { return [] }
        try f.read(into: b); let x = UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength))
        // How much louder each band got since the moment before.
        guard let fft = vDSP.FFT(log2n: 10, radix: .radix2, ofType: DSPSplitComplex.self) else { return [] }
        let win = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: n, isHalfWindow: false), bands = 24
        var prev = [Float](repeating: 0, count: bands), onset: [Float] = []
        var re = [Float](repeating: 0, count: n / 2), im = re, mag = re
        for at in stride(from: 0, to: x.count - n, by: hop) {
            let w = vDSP.multiply(UnsafeBufferPointer(rebasing: x[at..<(at + n)]), win)
            re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in
                var s = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                w.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &s, 1, vDSP_Length(n / 2)) }
                fft.forward(input: s, output: &s); s.imagp[0] = 0; vDSP.absolute(s, result: &mag)
            } }
            var up: Float = 0
            for k in 0..<bands {
                let a = Int(pow(Double(n / 2), Double(k) / Double(bands))), z = max(a + 1, Int(pow(Double(n / 2), Double(k + 1) / Double(bands))))
                let e = log1p(mag[min(a, n / 2 - 1)..<min(z, n / 2)].reduce(0, +) * 2); up += max(0, e - prev[k]); prev[k] = e
            }
            onset.append(up)
        }
        return track(onset, fps: sr / Double(hop)).map { $0 + Double(n) / 2 / sr }
    }

    /// Picks the pace that repeats most strongly, then the run of beats that best fits both the pace and the hits.
    static func track(_ raw: [Float], fps: Double) -> [Double] {
        guard raw.count > Int(fps * 3) else { return [] }
        let w = Int(fps / 2), sums = raw.reduce(into: [Float(0)]) { $0.append($0.last! + $1) }
        var o = raw.indices.map { i -> Double in let a = max(0, i - w), b = min(raw.count, i + w); return Double(max(0, raw[i] - (sums[b] - sums[a]) / Float(b - a))) }
        let sd = (o.reduce(0) { $0 + $1 * $1 } / Double(o.count)).squareRoot(); guard sd > 1e-4 else { return [] }
        o = o.map { $0 / sd }
        func same(_ lag: Int) -> Double { var s = 0.0; for i in lag..<o.count { s += o[i] * o[i - lag] }; return s / Double(o.count - lag) }
        var best = (0.0, 0), all = 0.0, n = 0.0
        for lag in Int(fps * 60 / 200)...Int(fps * 60 / 55) { let s = same(lag); all += s; n += 1; let v = s * exp(-0.5 * pow(log2(Double(lag) / fps / 0.5) / 0.9, 2)); if v > best.0 { best = (v, lag) } }
        guard best.1 > 0, same(best.1) > max(0.12, 1.6 * all / n) else { return [] }
        let period = Double(best.1)
        var score = o, from = [Int](repeating: -1, count: o.count)
        for i in o.indices {
            var top = 0.0, k = -1
            for j in max(0, i - Int(period * 2))..<max(0, i - Int(period / 2)) { let v = score[j] - 100 * pow(log(Double(i - j) / period), 2); if v > top { top = v; k = j } }
            score[i] += top; from[i] = k
        }
        var i = score.indices.suffix(Int(period) + 1).max { score[$0] < score[$1] } ?? 0, out: [Int] = []
        while i >= 0 { out.append(i); i = from[i] }
        return out.reversed().map { Double($0) / fps }
    }
}

/// Lines up two recordings of the same moment by their sound.
public enum Sync {
    /// Where `b` starts on `a`'s clock. Nil when they don't sound like the same event.
    public static func offset(_ a: SourceClip, _ b: SourceClip) -> Double? {
        func shape(_ l: [Float]) -> [Float] {   // rises and falls, at 100 a second
            let e = l.map { max($0, -60) }, m = vDSP.mean(e); return e.indices.map { $0 == 0 ? 0 : (e[$0] - m) * 0.3 + (e[$0] - e[$0 - 1]) }
        }
        let x = shape(a.levels), y = shape(b.levels), least = 300
        guard x.count > least, y.count > least else { return nil }
        let n = vDSP_Length(ceil(log2(Double(x.count + y.count)))), N = 1 << Int(n), half = N / 2
        guard let fft = vDSP.FFT(log2n: n, radix: .radix2, ofType: DSPSplitComplex.self) else { return nil }
        func spectrum(_ v: [Float]) -> ([Float], [Float]) {
            var p = v + [Float](repeating: 0, count: N - v.count), r = [Float](repeating: 0, count: half), i = r
            r.withUnsafeMutableBufferPointer { rp in i.withUnsafeMutableBufferPointer { ip in var s = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!); p.withUnsafeMutableBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &s, 1, vDSP_Length(half)) }; fft.forward(input: s, output: &s) } }
            return (r, i)
        }
        let (ar, ai) = spectrum(x), (br, bi) = spectrum(y)
        var r = [Float](repeating: 0, count: half), i = r
        r[0] = ar[0] * br[0]; i[0] = ai[0] * bi[0]   // the two real ends of the spectrum are packed together
        for k in 1..<half { r[k] = ar[k] * br[k] + ai[k] * bi[k]; i[k] = ai[k] * br[k] - ar[k] * bi[k] }
        var out = [Float](repeating: 0, count: N)
        r.withUnsafeMutableBufferPointer { rp in i.withUnsafeMutableBufferPointer { ip in var s = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!); fft.inverse(input: s, output: &s); out.withUnsafeMutableBytes { vDSP_ztoc(&s, 1, $0.bindMemory(to: DSPComplex.self).baseAddress!, 2, vDSP_Length(half)) } } }
        let k = out.indices.max { out[$0] < out[$1] }!, lag = k > N / 2 ? k - N : k
        // Judge the match where they overlap.
        let p = max(0, lag), q = min(x.count, lag + y.count); guard q - p > least else { return nil }
        var xy: Float = 0, xx: Float = 0, yy: Float = 0; for t in p..<q { let u = x[t], v = y[t - lag]; xy += u * v; xx += u * u; yy += v * v }
        return xy / max(1e-6, (xx * yy).squareRoot()) > 0.35 ? Double(lag) / 100 : nil
    }
}

extension Cut {
    /// Shows another camera's picture over these pieces, in time with the sound that's already there.
    public mutating func switchCamera(_ ids: Set<UUID>, to other: SourceClip, offsets: [UUID: Double], rate: FrameRate) -> Int {
        var made = 0
        for p in placed where ids.contains(p.segment.id) && p.segment.steady {
            guard let off = offsets[p.segment.source] else { continue }
            let from = p.segment.start - off, late = max(0, -from / p.segment.speed), len = min(p.segment.length - late, (other.duration - max(0, from)) / p.segment.speed)
            guard len > 0.2 else { continue }
            items.removeAll { $0.source == other.id && $0.kind == .video && abs($0.at - p.at - late) < 0.05 }
            var it = Item(kind: .video, source: other.id, start: max(0, from), at: p.at + late, length: rate.snap(len)); it.speed = p.segment.speed; it.volumeDB = -60
            it.look.fit = .fill; place(it); made += 1
        }
        return made
    }

    /// Trims pieces so every join lands on a beat. `beats` are times in the cut.
    public mutating func cutToBeat(_ beats: [Double], project: Project) -> Int {
        let r = project.rate; var moved = 0
        for i in segments.indices {
            let p = placed[i], id = p.segment.id
            guard i < segments.count - 1, let c = project.clip(p.segment.source) else { continue }
            // Nearest beat the piece can reach without cutting into anything said.
            var reach = p.at + 0.25 ... Double.infinity
            if !p.segment.muted, p.segment.steady, let last = c.words.last(where: { p.segment.span.contains($0.span.mid) }) {
                let next = c.words.first { $0.start >= last.end - 0.01 && $0.span != last.span }
                let lo = max(reach.lowerBound, p.at + p.segment.offset(of: last.end + 0.03)); reach = lo ... max(lo, next.map { p.at + p.segment.offset(of: $0.start - 0.03) } ?? .infinity)
            }
            let options = beats.map { r.snap($0) }.filter { reach.contains($0) }.sorted { abs($0 - p.end) < abs($1 - p.end) }
            for b in options.prefix(4) {
                let was = self; trim(id, edge: .tail, by: b - p.end, clip: c, rate: r)
                if abs(placed[i].end - b) < r.frame { if abs(b - p.end) > r.frame / 2 { moved += 1 }; break }
                self = was
            }
        }
        return moved
    }

    /// A montage: a few beats from each clip, in turn, picking the liveliest part of each.
    public static func montage(_ clips: [SourceClip], music: SourceClip, beats: [Double], every: Int = 4, project: Project) -> Cut? {
        let r = project.rate, pics = clips.filter(\.hasVideo)
        let marks = beats.isEmpty ? Array(stride(from: 0, to: music.duration, by: 0.5)) : beats
        guard !pics.isEmpty, marks.count > every else { return nil }
        var c = Cut(kind: .story, segments: []), t = 0.0
        let ends = stride(from: every, to: marks.count, by: every).map { r.snap(marks[$0] - marks[0]) }
        var used: [UUID: Int] = [:]
        // Once through long footage more than once, but never the same moment twice.
        for (n, e) in ends.enumerated() {
            let p = pics[n % pics.count], len = e - t, k = used[p.id, default: 0]
            guard len > 0.1 else { continue }
            if n >= pics.count, !p.isImage, Double(k + 1) * len > p.duration * 0.9 { break }
            if n >= pics.count, p.isImage { break }
            let rounds = max(1, Int((Double(ends.count) / Double(pics.count)).rounded(.up))), slot = p.duration / Double(rounds)
            let from = p.isImage ? 0 : r.snap(min(max(0, slot * Double(k) + max(0, slot - len) * 0.4), max(0, p.duration - len - r.frame)))
            guard p.isImage || p.duration >= len else { continue }
            var s = Segment(source: p.id, start: from, end: from + len); s.muted = true
            if p.isModel { s.look = p.firstLook } else if p.isImage { s.look.setKey(.scale, at: 0, 1.02); s.look.setKey(.scale, at: len, 1.12); s.look.fit = .fill }
            c.segments.append(s); used[p.id] = k + 1; t = e
        }
        guard !c.segments.isEmpty else { return nil }
        var m = Item(kind: .audio, source: music.id, start: marks[0], at: 0, length: r.snap(min(music.duration - marks[0], c.duration))); m.pinned = true; m.fadeOut = 1.5; c.place(m)
        return c
    }
}
