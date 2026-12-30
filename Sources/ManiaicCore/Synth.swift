import AVFoundation

/// The parts sounds are built from: waves, noise, filters, struck and plucked things, and a room.
/// Everything in the sound and music library is made with these on the Mac, so nothing is downloaded or licensed.
typealias Wave = [Float]
typealias Curve = (Double) -> Double

/// Random numbers that come out the same every time for the same seed.
struct Dice {
    private var s: UInt64
    init(_ seed: UInt64) { s = seed &* 0x9E37_79B9_7F4A_7C15 &+ 0x1234_5678_9ABC_DEF1 }
    init(_ name: String) { self.init(name.utf8.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }) }
    mutating func next() -> UInt64 { s &+= 0x9E37_79B9_7F4A_7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB; return z ^ (z >> 31) }
    /// From 0 to 1.
    mutating func unit() -> Double { Double(next() >> 11) / 9_007_199_254_740_992 }
    mutating func within(_ r: ClosedRange<Double>) -> Double { r.lowerBound + unit() * (r.upperBound - r.lowerBound) }
    mutating func chance(_ p: Double) -> Bool { unit() < p }
    mutating func pick<T>(_ a: [T]) -> T { a[min(a.count - 1, Int(unit() * Double(a.count)))] }
}

enum Synth {
    static let rate = 48_000.0
    static func count(_ s: Double) -> Int { max(1, Int(s * rate)) }
    static func note(_ n: Double) -> Double { 440 * pow(2, (n - 69) / 12) }

    // MARK: Sources

    static func noise(_ s: Double, _ d: inout Dice) -> Wave {
        var v = Wave(repeating: 0, count: count(s)); for i in v.indices { v[i] = Float(d.unit() * 2 - 1) }; return v
    }
    /// Noise with more low than high, like wind and distant traffic.
    static func pink(_ s: Double, _ d: inout Dice) -> Wave {
        var a = 0.0, b = 0.0, c = 0.0; var v = Wave(repeating: 0, count: count(s))
        for i in v.indices { let w = d.unit() * 2 - 1; a = 0.99765 * a + w * 0.0990460; b = 0.963 * b + w * 0.2965164; c = 0.57 * c + w * 1.0526913; v[i] = Float((a + b + c + w * 0.1848) * 0.2) }
        return v
    }
    /// A pure tone whose pitch and loudness follow curves over time.
    static func sine(_ s: Double, _ f: Curve, _ a: Curve = { _ in 1 }) -> Wave {
        var v = Wave(repeating: 0, count: count(s)), p = 0.0, hz = 0.0, g = 0.0, dg = 0.0
        for i in v.indices {
            if i & 15 == 0 { let t = Double(i) / rate; hz = f(t); g = a(t); dg = (a(t + 16 / rate) - g) / 16 }
            p += hz / rate; if p >= 1 { p -= p.rounded(.down) }; v[i] = Float(sin(2 * .pi * p) * g); g += dg
        }
        return v
    }
    enum Shape { case saw, square, triangle }
    /// A bright wave with its corners rounded off, so high notes don't whistle.
    static func wave(_ shape: Shape, _ s: Double, _ f: Curve, phase: Double = 0, width: Double = 0.5) -> Wave {
        var v = Wave(repeating: 0, count: count(s)), p = phase, dp = 0.0, tri = 0.0
        func blep(_ t: Double) -> Double { if t < dp { let x = t / dp; return x + x - x * x - 1 }; if t > 1 - dp { let x = (t - 1) / dp; return x * x + x + x + 1 }; return 0 }
        for i in v.indices {
            if i & 15 == 0 { dp = min(0.45, max(1e-6, f(Double(i) / rate) / rate)) }
            var y: Double
            switch shape {
            case .saw: y = 2 * p - 1 - blep(p)
            case .square, .triangle:
                var q = p + 1 - width; if q >= 1 { q -= 1 }
                y = (p < width ? 1 : -1) + blep(p) - blep(q)
                if shape == .triangle { tri += 4 * dp * y; tri *= 0.9995; y = tri }
            }
            v[i] = Float(y); p += dp; if p >= 1 { p -= 1 }
        }
        return v
    }
    /// Something struck: tones that each fade at their own pace. Ratios decide whether it's a bell, a bar of wood or a sheet of metal.
    static func struck(_ s: Double, _ base: Double, _ parts: [(ratio: Double, gain: Double, decay: Double)]) -> Wave {
        var v = Wave(repeating: 0, count: count(s))
        for (k, p) in parts.enumerated() where base * p.ratio < rate * 0.45 {
            let w = 2 * .pi * base * p.ratio / rate, c = cos(w), sn = sin(w), fade = exp(-1 / (p.decay * rate)); var x = cos(Double(k) * 1.7) * p.gain, y = sin(Double(k) * 1.7) * p.gain
            for i in v.indices { v[i] += Float(y); let nx = (x * c - y * sn) * fade; y = (x * sn + y * c) * fade; x = nx; if i & 4095 == 0, abs(x) + abs(y) < 1e-6 { break } }
        }
        return v
    }
    /// A plucked string. Bright is how hard it's plucked, hold is how long it rings.
    static func pluck(_ s: Double, _ hz: Double, bright: Double = 0.6, hold: Double = 0.996, _ d: inout Dice) -> Wave {
        let period = rate / hz - 0.5, n = max(2, Int(period)), frac = Float(period - Double(n)); var line = Wave(repeating: 0, count: n + 1), low: Float = 0
        for i in 0..<n { let w = Float(d.unit() * 2 - 1); low += (w - low) * Float(bright); line[i] = low }
        let at = max(1, n / 5), raw = line; for i in 0..<n { line[i] = raw[i] - 0.7 * raw[(i + at) % n] }   // plucked a fifth of the way along
        var v = Wave(repeating: 0, count: count(s)), k = 0, last: Float = 0, before: Float = 0; let h = Float(hold)
        for i in v.indices {
            let x = line[k], y = (x + last) * 0.5 * h; last = x
            let z = y + frac * (before - y); before = y
            v[i] = x; line[k] = z; k += 1; if k == n { k = 0 }
        }
        return v
    }

    // MARK: Shaping

    enum Pass { case low, band, high }
    static func filter(_ x: Wave, _ pass: Pass, _ f: Curve, q: Double = 0.7) -> Wave {
        var v = x, a = 0.0, b = 0.0, g = 0.0, h = 0.0; let k = 1 / q
        for i in v.indices {
            if i & 15 == 0 { g = tan(.pi * min(max(f(Double(i) / rate), 10), rate * 0.45) / rate); h = 1 / (1 + g * (g + k)) }
            let y = Double(v[i]), m = h * (a + g * (y - b)), l = b + g * m; a = 2 * m - a; b = 2 * l - b
            v[i] = Float(pass == .low ? l : pass == .band ? m * k : y - k * m - l)
        }
        return v
    }
    static func filter(_ x: Wave, _ pass: Pass, _ f: Double, q: Double = 0.7) -> Wave { filter(x, pass, { _ in f }, q: q) }
    static func shape(_ x: Wave, _ a: Curve) -> Wave {
        var v = x, g = 0.0, dg = 0.0
        for i in v.indices { if i & 15 == 0 { let t = Double(i) / rate; g = a(t); dg = (a(t + 16 / rate) - g) / 16 }; v[i] *= Float(g); g += dg }
        return v
    }
    static func drive(_ x: Wave, _ g: Float) -> Wave { let k = 1 / tanhf(g); return x.map { tanhf($0 * g) * k } }
    static func gain(_ x: Wave, _ g: Double) -> Wave { let k = Float(g); return x.map { $0 * k } }
    static func mix(_ a: Wave, _ b: Wave) -> Wave { var v = a.count >= b.count ? a : b; let o = a.count >= b.count ? b : a; for i in o.indices { v[i] += o[i] }; return v }
    /// Fewer steps and fewer samples, like an old game.
    static func crush(_ x: Wave, bits: Double, every: Int) -> Wave { let s = Float(pow(2, bits - 1)); var v = x, h: Float = 0; for i in v.indices { if i % every == 0 { h = (x[i] * s).rounded() / s }; v[i] = h }; return v }

    // MARK: Curves

    /// Starts at once and fades away; `t` seconds in it has dropped to about a third.
    static func fade(_ d: Double, attack: Double = 0.002) -> Curve { { t in t < attack ? t / attack : exp(-(t - attack) / d) } }
    /// Swells to its loudest at `peak` and dies away again by `end`.
    static func swell(_ peak: Double, _ end: Double, _ sharp: Double = 2) -> Curve { { t in t <= 0 || t >= end ? 0 : t < peak ? pow(t / peak, sharp) : pow(1 - (t - peak) / (end - peak), sharp) } }
    static func slide(_ a: Double, _ b: Double, _ s: Double, _ bend: Double = 1) -> Curve { { t in a * pow(b / a, pow(min(max(t / s, 0), 1), bend)) } }
    static func hold(_ s: Double, attack: Double = 0.01, release: Double = 0.05) -> Curve { { t in min(1, t / max(attack, 1e-4)) * min(1, max(0, (s - t) / release)) } }
}

/// Left and right.
struct Stereo {
    var l: Wave, r: Wave
    var count: Int { l.count }
    var seconds: Double { Double(l.count) / Synth.rate }
    init(_ s: Double) { l = Wave(repeating: 0, count: Synth.count(s)); r = l }
    init(_ m: Wave) { l = m; r = m }
    /// Adds a sound at a time, growing to fit it. Pan is -1 left to 1 right.
    mutating func add(_ w: Wave, at t: Double = 0, _ g: Double = 1, pan: Double = 0, grow: Bool = true) {
        let a = max(0, Int(t * Synth.rate)); var e = a + w.count
        if e > l.count { if grow { let z = Wave(repeating: 0, count: e - l.count); l += z; r += z } else { e = l.count } }
        guard a < e else { return }
        let p = (min(max(pan, -1), 1) + 1) * .pi / 4, gl = Float(cos(p) * g * 1.414), gr = Float(sin(p) * g * 1.414)
        for i in a..<e { let x = w[i - a]; l[i] += x * gl; r[i] += x * gr }
    }
    mutating func add(_ o: Stereo, at t: Double = 0, _ g: Double = 1, grow: Bool = true) {
        let a = max(0, Int(t * Synth.rate)), k = Float(g); var e = a + o.count
        if e > l.count { if grow { let z = Wave(repeating: 0, count: e - l.count); l += z; r += z } else { e = l.count } }
        guard a < e else { return }; for i in a..<e { l[i] += o.l[i - a] * k; r[i] += o.r[i - a] * k }
    }
    func each(_ f: (Wave) -> Wave) -> Stereo { var s = self; s.l = f(l); s.r = f(r); return s }
    /// Moves across from one side to the other.
    func pan(_ c: Curve) -> Stereo { var s = self; for i in l.indices { let p = (min(max(c(Double(i) / Synth.rate), -1), 1) + 1) * .pi / 4; s.l[i] *= Float(cos(p) * 1.414); s.r[i] *= Float(sin(p) * 1.414) }; return s }
    var backwards: Stereo { var s = self; s.l.reverse(); s.r.reverse(); return s }
    /// Puts the sound in a room. Size is how long the room rings, in seconds.
    func room(_ size: Double, _ wet: Double, dark: Double = 0.4, tail: Bool = true) -> Stereo {
        let n = l.count + (tail ? Synth.count(size * 0.9) : 0), damp = Float(dark); var out = self; if tail { let z = Wave(repeating: 0, count: n - l.count); out.l += z; out.r += z }
        let combs = [1557, 1617, 1491, 1422, 1277, 1356, 1188, 1116], passes = [225, 556, 441, 341]
        for side in 0..<2 {
            let spread = side * 23, src = side == 0 ? l : r, other = side == 0 ? r : l; var sum = Wave(repeating: 0, count: n)
            for c in combs {
                let len = Int(Double(c + spread) * 1.088), back = Float(pow(0.001, Double(len) / Synth.rate / size)); var line = Wave(repeating: 0, count: len), k = 0, low: Float = 0
                for i in 0..<n { let y = line[k]; low = y * (1 - damp) + low * damp; line[k] = (i < src.count ? src[i] * 0.75 + other[i] * 0.25 : 0) + low * back; sum[i] += y; k += 1; if k == len { k = 0 } }
            }
            for p in passes { let len = p + spread; var line = Wave(repeating: 0, count: len), k = 0; for i in 0..<n { let y = line[k], x = sum[i]; line[k] = x + y * 0.5; sum[i] = y - x; k += 1; if k == len { k = 0 } } }
            let g = Float(wet * 0.09); if side == 0 { for i in 0..<n { out.l[i] += sum[i] * g } } else { for i in 0..<n { out.r[i] += sum[i] * g } }
        }
        return out
    }
    /// Loud enough to use straight away, never clipping, with no click at either end.
    func finished(peak: Double = 0.75, loud: Double = 0.26, trim: Bool = true) -> Stereo {
        var s = self, top: Float = 0, busiest: Float = 0, run: Float = 0; let w = Synth.count(0.12)
        for i in l.indices { top = max(top, abs(l[i]), abs(r[i])); run += (l[i] * l[i] + r[i] * r[i]) / 2; if i >= w { run -= (l[i - w] * l[i - w] + r[i - w] * r[i - w]) / 2 }; busiest = max(busiest, run) }
        guard top > 1e-6 else { return s }
        let g = min(Float(peak) / top, Float(loud) / max(1e-6, sqrt(busiest / Float(w))))
        for i in s.l.indices { s.l[i] *= g; s.r[i] *= g }
        if trim, let e = s.l.indices.reversed().first(where: { abs(s.l[$0]) > 0.0008 || abs(s.r[$0]) > 0.0008 }) { let n = min(s.l.count, e + Synth.count(0.02)); s.l.removeLast(s.l.count - n); s.r.removeLast(s.r.count - n) }
        let a = min(48, s.l.count / 4), b = min(Synth.count(0.015), s.l.count / 4)
        for i in 0..<a { let k = Float(i) / Float(a); s.l[i] *= k; s.r[i] *= k }
        for i in 0..<b { let k = Float(i) / Float(b), j = s.l.count - 1 - i; s.l[j] *= k; s.r[j] *= k }
        return s
    }
    /// Writes a sound file: compressed for .m4a, plain for anything else.
    func write(to u: URL) throws {
        let small = u.pathExtension == "m4a"
        let set: [String: Any] = small ? [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Synth.rate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000] : [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Synth.rate, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        let t = u.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString.prefix(8)).\(u.pathExtension)"); defer { try? FileManager.default.removeItem(at: t) }
        do {
            let f = try AVAudioFile(forWriting: t, settings: set, commonFormat: .pcmFormatFloat32, interleaved: false)
            var i = 0
            while i < l.count {
                let n = min(65_536, l.count - i); guard let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(n)), let c = b.floatChannelData else { throw ManiaicError("Couldn't make the sound file.") }
                b.frameLength = AVAudioFrameCount(n); for k in 0..<n { c[0][k] = l[i + k]; c[1][k] = r[i + k] }
                try f.write(from: b); i += n
            }
        }
        if FileManager.default.fileExists(atPath: u.path) { _ = try FileManager.default.replaceItemAt(u, withItemAt: t) } else { try FileManager.default.moveItem(at: t, to: u) }
    }
}
