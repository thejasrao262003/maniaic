import Accelerate
import AVFoundation

/// Music and recorded sounds that come with MANIAIC, all in the public domain.
public struct LibraryTrack: Codable, Identifiable, Sendable, Hashable {
    public var id: String { file }
    public let title: String, by: String, group: String, words: String, file: String, seconds: Double, source: String
    public var bpm: Double?
    /// A recorded sound effect rather than music.
    public var effect: Bool?
    public var isMusic: Bool { effect != true }

    /// The folder the files came in: inside the app, or next to the source code.
    static let bundled: URL? = {
        let f = FileManager.default; var tries: [URL] = []
        if let e = ProcessInfo.processInfo.environment["MANIAIC_SOUNDS"] { tries.append(URL(fileURLWithPath: e, isDirectory: true)) }
        if let x = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent() {
            tries.append(x.deletingLastPathComponent().appendingPathComponent("Resources/Sounds", isDirectory: true))
            var d = x; for _ in 0..<5 { d.deleteLastPathComponent(); tries.append(d.appendingPathComponent("Sounds", isDirectory: true)) }
        }
        tries.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sounds", isDirectory: true))
        return tries.first { f.fileExists(atPath: $0.appendingPathComponent("library.json").path) }
    }()
    public static let all: [LibraryTrack] = bundled.flatMap { try? Data(contentsOf: $0.appendingPathComponent("library.json")) }.flatMap { try? JSONDecoder().decode([LibraryTrack].self, from: $0) } ?? []
    public static var music: [LibraryTrack] { all.filter(\.isMusic) }
    public static var recorded: [LibraryTrack] { all.filter { !$0.isMusic } }
    static var moods: [String] { music.reduce(into: []) { if !$0.contains($1.group) { $0.append($1.group) } } }
    public static func named(_ s: String) -> LibraryTrack? { let k = s.lowercased().trimmingCharacters(in: .whitespaces); return all.first { $0.title.lowercased() == k || $0.file.lowercased() == k } }

    /// A copy that stays put, so projects keep working when the app is moved or updated.
    public func copy() throws -> URL {
        let u = SoundEffect.folder.appendingPathComponent(file); if FileManager.default.fileExists(atPath: u.path) { return u }
        guard let b = Self.bundled?.appendingPathComponent(file) else { throw ManiaicError("MANIAIC's sound library is missing. Download the app again.") }
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try FileManager.default.copyItem(at: b, to: u); return u
    }
    /// The file to listen to, without making a copy.
    public var preview: URL? { Self.bundled?.appendingPathComponent(file) }
}

/// Makes a piece of music last as long as a video, keeping its real beginning and its real ending.
public enum Refit {
    /// Where the music leaves off and picks up again, in seconds.
    public struct Jump: Equatable, Sendable { public var from: Double, to: Double }

    /// A version of the music that lasts this long. Nil when it already does.
    public static func fit(_ clip: SourceClip, to seconds: Double, named title: String? = nil) async throws -> URL? {
        guard clip.hasAudio, clip.duration > 4 else { throw ManiaicError("\(clip.name) is too short to refit.") }
        guard seconds >= 5 else { throw ManiaicError("Music can be made to last 5 seconds or more.") }
        if abs(clip.duration - seconds) < 0.05 { return nil }
        let name = title ?? (clip.name as NSString).deletingPathExtension, key = String(format: "%08x", UInt32(truncatingIfNeeded: clip.path.utf8.reduce(5381) { ($0 << 5) &+ $0 &+ Int($1) }))
        let u = SoundEffect.folder.appendingPathComponent("Fitted/\(key) \(Int((seconds * 100).rounded()))/\(name), \(seconds < 60 ? "\(Int(seconds.rounded())) s" : "\(Int(seconds.rounded()) / 60) min \(Int(seconds.rounded()) % 60) s").m4a")
        if FileManager.default.fileExists(atPath: u.path) { return u }
        let beats = try await Beat.find(clip)
        try await Task.detached(priority: .userInitiated) { let s = try Stereo(reading: clip.url); try s.refit(to: seconds, beats: beats).write(to: u) }.value
        return u
    }

    /// Places to cut that sound alike on both sides. `total` is how long the music is.
    static func jumps(_ s: Stereo, to want: Double, beats: [Double]) -> [Jump] {
        let total = s.seconds, steady = beats.count > 12
        var marks = steady ? beats : Array(stride(from: 0.5, to: total - 0.5, by: 0.1)); marks = marks.filter { $0 > 0.2 && $0 < total - 0.4 }
        guard marks.count > 8 else { return [] }
        let span = steady ? max(0.4, (marks.last! - marks[0]) / Double(marks.count - 1)) : 0.5, look = marks.map { character(s, $0, span) }, ahead = steady ? 4 : 3
        /// How different it sounds to be at `b` instead of `a`: the moments just before and after must match.
        func cost(_ a: Int, _ b: Int) -> Double {
            var c = 0.0, w = 0.0
            for k in -2..<ahead { let i = a + k * (steady ? 1 : 5), j = b + k * (steady ? 1 : 5); guard look.indices.contains(i), look.indices.contains(j) else { continue }; let g = k == -1 || k == 0 ? 2.0 : 1; c += g * far(look[i], look[j]); w += g }
            return w < 4 ? 9 : c / w
        }
        let slack = steady ? min(span * 0.55, want * 0.0115) : 0.08
        let ending = total - min(5, total / 4, want / 3)   // the last few seconds are always left whole
        func best(_ skip: Double, _ slack: Double, after: Double = 0) -> (Jump, Double)? {   // positive skips ahead, negative repeats
            var top: (Jump, Double)?
            for i in marks.indices where marks[i] >= after {
                let aim = marks[i] + skip; guard aim > 0.2, max(aim, marks[i]) < ending else { continue }
                var lo = 0, hi = marks.count; while lo < hi { let m = (lo + hi) / 2; if marks[m] < aim - slack { lo = m + 1 } else { hi = m } }
                while lo < marks.count, marks[lo] <= aim + slack {
                    if lo != i { let off = abs(marks[lo] - aim), bar = steady && (lo - i) % 4 != 0 ? 0.25 : 0, v = cost(i, lo) + bar + off / slack * 0.08; if v < (top?.1 ?? .infinity) { top = (Jump(from: marks[i], to: marks[lo]), v) } }
                    lo += 1
                }
            }
            return top
        }
        if want < total {
            let skip = total - want, one = best(skip, slack); if let one, one.1 < 0.35 { return [one.0] }
            // Two shorter skips often sound better than one long one.
            var two: ([Jump], Double)?; let step = max(span * 4, skip / 24)
            for part in stride(from: step, to: skip - step / 2, by: step) {
                guard let a = best(part, step / 2) else { continue }; let rest = skip - (a.0.to - a.0.from); guard rest > span * 2, let b = best(rest, slack, after: a.0.to + span * 4) else { continue }
                let v = max(a.1, b.1); if v < (two?.1 ?? .infinity) { two = ([a.0, b.0], v) }
            }
            if let two, two.1 < (one?.1 ?? .infinity) * 0.85 { return two.0 }
            return one.map { [$0.0] } ?? []
        }
        // Longer: go back as far as sounds good, as many times as it takes, then make the last step fit.
        var left = want - total, out: [Jump] = []
        while left > slack, out.count < 60 {
            let reach = total * 0.75
            if left <= reach { guard let j = best(-left, slack) else { break }; out.append(j.0); left -= j.0.from - j.0.to; break }
            let options = stride(from: reach, to: max(4, total * 0.4), by: -max(span, 0.5)).compactMap { best(-$0, span * 0.6) }
            guard let j = options.min(by: { $0.1 < $1.1 }) else { break }; out.append(j.0); left -= j.0.from - j.0.to
        }
        return out
    }
    /// What a moment sounds like: its notes, and how loud its lows, mids and highs are.
    static func character(_ s: Stereo, _ t: Double, _ span: Double) -> [Float] {
        let n = 4096, w = Synth.count(span); var out = [Float](repeating: 0, count: 20)
        for part in 0..<3 {
            let at = Int(t * Synth.rate) + w * part / 3; guard at + n * 2 < s.count else { break }
            var x = [Float](repeating: 0, count: n); for i in 0..<n { let k = at + i * 2; x[i] = (s.l[k] + s.r[k] + s.l[k + 1] + s.r[k + 1]) * Refit.window[i] }   // half the rate is plenty for notes
            var re = [Float](repeating: 0, count: n / 2), im = re, mag = re
            re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in
                var z = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                x.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &z, 1, vDSP_Length(n / 2)) }
                fft.forward(input: z, output: &z); z.imagp[0] = 0; vDSP.absolute(z, result: &mag)
            } }
            let hz = Synth.rate / 2 / Double(n)
            for k in Int(70 / hz)..<Int(2000 / hz) { let p = (12 * log2(Double(k) * hz / 440)).rounded(); out[(Int(p) % 12 + 12) % 12] += mag[k] }
            for b in 0..<8 { let a = Int(60 * pow(2, Double(b)) / hz), z = min(n / 2, Int(60 * pow(2, Double(b + 1)) / hz)); if a < z { out[12 + b] += mag[a..<z].reduce(0, +) } }
        }
        let notes = sqrt(out[0..<12].reduce(0) { $0 + $1 * $1 }) + 1e-6
        for k in 0..<12 { out[k] /= notes }; for k in 12..<20 { out[k] = log10(out[k] + 1e-2) }
        return out
    }
    private static let window: [Float] = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: 4096, isHalfWindow: false)
    private static let fft = vDSP.FFT(log2n: 12, radix: .radix2, ofType: DSPSplitComplex.self)!
    static func far(_ a: [Float], _ b: [Float]) -> Double {
        var n: Float = 0, e: Float = 0; for k in 0..<12 { n += (a[k] - b[k]) * (a[k] - b[k]) }; for k in 12..<20 { e += abs(a[k] - b[k]) }
        return Double(sqrt(n) + e / 8 * 0.9)
    }
}

extension Stereo {
    init(reading u: URL) throws {
        let f = try AVAudioFile(forReading: u), to = AVAudioFormat(standardFormatWithSampleRate: Synth.rate, channels: 2)!
        guard f.length > 0, f.length < 60 * 60 * 200_000, let c = AVAudioConverter(from: f.processingFormat, to: to) else { throw ManiaicError("\(u.lastPathComponent) can't be read.") }
        self.init(0); l = []; r = []; let room = Int(Double(f.length) * Synth.rate / f.processingFormat.sampleRate) + 4096; l.reserveCapacity(room); r.reserveCapacity(room)
        let small = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 32_768)!, out = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: 65_536)!; var problem: Error?
        while true {
            var e: NSError?
            let s = c.convert(to: out, error: &e) { _, state in
                if f.framePosition >= f.length { state.pointee = .endOfStream; return nil }
                do { try f.read(into: small) } catch { problem = error; state.pointee = .endOfStream; return nil }
                if small.frameLength == 0 { state.pointee = .endOfStream; return nil }; state.pointee = .haveData; return small
            }
            if let e = problem ?? e { throw e }
            if out.frameLength > 0 { l += UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength)); r += UnsafeBufferPointer(start: out.floatChannelData![1], count: Int(out.frameLength)) }
            if s == .endOfStream || s == .error { break }
        }
    }
    /// Lasts exactly this long, by skipping or repeating a passage where it won't be noticed.
    func refit(to want: Double, beats: [Double]) -> Stereo {
        let jumps = Refit.jumps(self, to: want, beats: beats), x = Synth.count(beats.count > 12 ? 0.04 : 0.5), n = Synth.count(want); var o = Stereo(0); o.l = []; o.r = []; o.l.reserveCapacity(n + 48_000); o.r.reserveCapacity(n + 48_000)
        var at = 0
        /// Carries on from another place, blending over the join.
        func run(to end: Int, blend: Bool) { let a = at, b = min(end, count); guard b > a else { return }
            if blend, o.l.count >= x { let k = o.l.count - x; for i in 0..<x where a - x + i >= 0 { let g = Float(i) / Float(x); o.l[k + i] = o.l[k + i] * cosf(g * .pi / 2) + l[a - x + i] * sinf(g * .pi / 2); o.r[k + i] = o.r[k + i] * cosf(g * .pi / 2) + r[a - x + i] * sinf(g * .pi / 2) } }
            o.l += l[a..<b]; o.r += r[a..<b]; at = b }
        for (i, j) in jumps.enumerated() { run(to: Synth.count(j.from), blend: i > 0); at = Synth.count(j.to) }
        run(to: count, blend: !jumps.isEmpty)
        // What's left is a fraction of a beat: play a touch faster or slower, far less than anyone can hear.
        let ratio = Double(o.count) / Double(n)
        if abs(ratio - 1) < 0.012, o.count > 8 {
            var s = Stereo(want); for i in 0..<s.count { let p = min(Double(i) * ratio, Double(o.count - 2)), k = Int(p), f = Float(p - Double(k)); s.l[i] = o.l[k] + (o.l[k + 1] - o.l[k]) * f; s.r[i] = o.r[k] + (o.r[k + 1] - o.r[k]) * f }; return s
        }
        // No good place was found: play it from the start and fade out.
        if o.count < n { let z = Wave(repeating: 0, count: n - o.count); o.l += z; o.r += z } else { o.l.removeLast(o.l.count - n); o.r.removeLast(o.r.count - n) }
        let f = min(Synth.count(2), n / 4); for i in 0..<f { let g = Float(i) / Float(f); o.l[n - 1 - i] *= g; o.r[n - 1 - i] *= g }
        return o
    }
}

extension Cut {
    /// Puts a sound on every join of the main track. Lead is how long into the sound its loudest moment comes.
    public mutating func sound(_ c: SourceClip, atCuts lead: Double, rate: FrameRate, volume: Double = -6) -> Int { sound(c, hitting: placed.dropFirst().map(\.at), lead: lead, rate: rate, volume: volume) }
    /// Puts a sound at each time, starting early enough that it hits then.
    public mutating func sound(_ c: SourceClip, hitting times: [Double], lead: Double, rate: FrameRate, volume: Double, duck: Bool = false) -> Int {
        var n = 0
        for t in times where t >= 0 && t < duration {
            let at = max(0, t - lead), skip = max(0, lead - t), len = min(c.duration - skip, duration - at); guard len > 0.02 else { continue }
            var i = Item(kind: .audio, source: c.id, start: skip, at: rate.snap(at), length: max(rate.frame, rate.snap(len))); i.volumeDB = volume; i.duck = duck; place(i); n += 1
        }
        return n
    }
}

/// Everything in the library, for looking things up by name, group, mood or use.
public enum SoundLibrary {
    public struct Hit: Sendable { public let title: String, group: String, words: String, seconds: Double?, music: Bool }
    public static func find(_ q: String, effects: Bool = true, music: Bool = true) -> [Hit] {
        let all = (effects ? SoundEffect.all.map { Hit(title: $0.title, group: $0.group.rawValue, words: $0.words, seconds: nil, music: false) } + LibraryTrack.recorded.map { Hit(title: $0.title, group: $0.group, words: $0.words, seconds: $0.seconds, music: false) } : [])
            + (music ? LibraryTrack.music.map { Hit(title: $0.title, group: $0.group, words: "\($0.words), by \($0.by)", seconds: $0.seconds, music: true) } : [])
        // Any of the words will do, best matches first: "epic trailer music" should find something.
        let filler: Set<String> = ["music", "sound", "sounds", "effect", "effects", "the", "for", "and"]
        var words: [String] = []
        for x in q.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }) { let v = String(x); if v.count > 2, !filler.contains(v) { words.append(v.count > 4 && v.hasSuffix("s") ? String(v.dropLast()) : v) } }
        guard !words.isEmpty else { return all }
        func score(_ h: Hit) -> Int {
            var n = 0; let t = h.title.lowercased(), g = h.group.lowercased()
            for w in words { if t.contains(w) { n += 3 } else if g.contains(w) { n += 2 } else if h.words.contains(w) { n += 1 } }
            return n
        }
        let scored: [(at: Int, hit: Hit, n: Int)] = all.enumerated().map { (at: $0.offset, hit: $0.element, n: score($0.element)) }.filter { $0.n > 0 }
        return scored.sorted { $0.n == $1.n ? $0.at < $1.at : $0.n > $1.n }.map(\.hit)
    }
}
