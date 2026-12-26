import Accelerate
import AVFoundation
import MediaToolbox

/// Peak levels for the mixer's meters, written by the audio thread and read by the window.
public final class Meters: @unchecked Sendable {
    private var lock = os_unfair_lock()
    private var peaks: [String: Float] = [:]
    public init() {}
    func note(_ ch: String, _ v: Float) { os_unfair_lock_lock(&lock); peaks[ch] = max(peaks[ch] ?? 0, v); os_unfair_lock_unlock(&lock) }
    /// Peak since the last call, in dBFS.
    public func take() -> [String: Double] { os_unfair_lock_lock(&lock); defer { peaks = [:]; os_unfair_lock_unlock(&lock) }; return peaks.mapValues { 20 * log10(Double(max($0, 1e-5))) } }
}

/// A mixer strip's EQ, compressor and pan, run on the sound as it plays or exports.
final class Strip {
    struct Biquad {
        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
        var z1 = [0.0, 0.0], z2 = [0.0, 0.0]
        enum Kind { case low, peak, high, pass }
        init(_ k: Kind, _ f: Double, _ db: Double, _ sr: Double) {
            let A = pow(10, db / 40), w = 2 * Double.pi * min(f, sr * 0.45) / sr, c = cos(w), s = sin(w)
            var a0 = 1.0
            switch k {
            case .peak:
                let al = s / (2 * 0.9)
                b0 = 1 + al * A; b1 = -2 * c; b2 = 1 - al * A; a0 = 1 + al / A; a1 = -2 * c; a2 = 1 - al / A
            case .pass: let al = s / 2 * sqrt(2.0); b0 = (1 + c) / 2; b1 = -(1 + c); b2 = b0; a0 = 1 + al; a1 = -2 * c; a2 = 1 - al   // only what's above f
            case .low, .high:
                let al = s / 2 * sqrt(2.0), r = 2 * sqrt(A) * al, g = k == .low ? 1.0 : -1.0
                b0 = A * ((A + 1) - g * (A - 1) * c + r); b1 = g * 2 * A * ((A - 1) - g * (A + 1) * c); b2 = A * ((A + 1) - g * (A - 1) * c - r)
                a0 = (A + 1) + g * (A - 1) * c + r; a1 = -g * 2 * ((A - 1) + g * (A + 1) * c); a2 = (A + 1) + g * (A - 1) * c - r
            }
            b0 /= a0; b1 /= a0; b2 /= a0; a1 /= a0; a2 /= a0
        }
        mutating func run(_ x: Double, _ ch: Int) -> Double {
            let y = b0 * x + z1[ch]; z1[ch] = b1 * x - a1 * y + z2[ch]; z2[ch] = b2 * x - a2 * y; return y
        }
    }
    let name: String, set: Channel, meters: Meters?
    /// The track's volume over time. macOS applies it after this runs, so the meters have to add it themselves.
    let curve: [(Double, Double)]
    private var at = 0
    /// Catches peaks once the mix is turned up, so it gets louder instead of distorting.
    let limit: Bool
    private var held = 1.0
    static let ceiling = pow(10, -1.5 / 20)
    private var hiss = Biquad(.pass, 5500, 0, 48000), sharp = 0.0, whole = 0.0, open = 1.0, near = 0.0
    var bands: [Biquad] = [], env = 0.0, rate = 48000.0
    /// Plug-ins, in order. The preview keeps its own set open; every export gets a fresh one.
    private let rack: [PlugIns.Unit]
    init(_ name: String, _ set: Channel, _ meters: Meters?, curve: [(Double, Double)] = [], limit: Bool = false, slot: Int = 0) {
        self.name = name; self.set = set; self.meters = meters; self.curve = curve; self.limit = limit
        rack = (set.plugins ?? []).filter { !$0.off }.compactMap { PlugIns.unit($0, slot: slot, live: meters != nil) }
    }
    func prepare(_ sr: Double, _ most: Int = 4096) {
        for u in rack { u.prepare(sr, most, for: self) }
        rate = sr; env = 0; bands = []; hiss = Biquad(.pass, 5500, 0, sr); sharp = 0; whole = 0; open = 1; near = 0
        if set.low != 0 { bands.append(Biquad(.low, 120, set.low, sr)) }
        if set.mid != 0 { bands.append(Biquad(.peak, 1200, set.mid, sr)) }
        if set.high != 0 { bands.append(Biquad(.high, 6000, set.high, sr)) }
    }
    private func volume(_ t: Double) -> Double {
        guard t.isFinite, let last = curve.last else { return 1 }
        if at >= curve.count || curve[at].0 > t { at = 0 }
        while at + 1 < curve.count, curve[at + 1].0 <= t { at += 1 }
        let a = curve[at]; guard at + 1 < curve.count else { return last.1 }
        let b = curve[at + 1]; return t <= a.0 || b.0 - a.0 < 1e-6 ? a.1 : a.1 + (b.1 - a.1) * (t - a.0) / (b.0 - a.0)
    }
    func run(_ list: UnsafeMutableAudioBufferListPointer, _ n: Int, at time: Double) {
        let chans: [UnsafeMutablePointer<Float>] = list.compactMap { $0.mData?.assumingMemoryBound(to: Float.self) }.prefix(2).map { $0 }
        guard !chans.isEmpty else { return }
        if set.eq {
            let att = exp(-1 / (0.005 * rate)), rel = exp(-1 / (0.12 * rate)), thr = -10 - 20 * set.compress, ratio = 1 + 5 * set.compress, make = set.compress * 6
            let l = chans.count == 2 ? min(1, 1 - set.pan) : 1, r = min(1, 1 + set.pan)
            // The gate closes 24 dB down, slowly enough that word endings survive.
            let gate = set.gate ?? 0, floor = pow(10, (-62 + 30 * gate) / 20), gup = exp(-1 / (0.004 * rate)), gdown = exp(-1 / (0.15 * rate)), slow = exp(-1 / (0.05 * rate))
            let ess = set.deess ?? 0
            for i in 0..<n {
                if gate > 0 {
                    var p = 0.0; for c in chans { p = max(p, Double(abs(c[i]))) }
                    near = max(p, near * slow)
                    let want = near > floor ? 1 : 0.063
                    open = want > open ? gup * open + (1 - gup) * want : gdown * open + (1 - gdown) * want
                    for c in chans { c[i] *= Float(open) }
                }
                if ess > 0 {
                    var ph = 0.0, pw = 0.0
                    for c in chans.indices { let x = Double(chans[c][i]); ph = max(ph, abs(hiss.run(x, c))); pw = max(pw, abs(x)) }
                    sharp = max(ph, sharp * slow); whole = max(pw, whole * slow)
                    // An S is nearly all high sound, so while one lasts, turning everything down only touches the S.
                    let much = whole > 0.003 ? min(max((sharp / whole - 0.35) / 0.35, 0), 1) : 0, g = 1 - much * ess * 0.7
                    if g < 1 { for c in chans { c[i] *= Float(g) } }
                }
                var v = [0.0, 0.0], pk = 0.0
                for c in chans.indices { var x = Double(chans[c][i]); for b in bands.indices { x = bands[b].run(x, c) }; v[c] = x; pk = max(pk, abs(x)) }
                var g = 1.0
                if set.compress > 0 {
                    env = pk > env ? att * env + (1 - att) * pk : rel * env + (1 - rel) * pk
                    let over = 20 * log10(max(env, 1e-6)) - thr
                    g = pow(10, (make - max(0, over) * (1 - 1 / ratio)) / 20)
                }
                for c in chans.indices { chans[c][i] = Float(v[c] * g * (c == 0 ? l : r)) }
            }
        }
        for u in rack { u.run(chans, n, at: time, for: self) }
        if limit {
            let a = volume(time), b = volume(time + Double(n) / rate), back = exp(-1 / (0.08 * rate))
            for i in 0..<n {
                let vol = a + (b - a) * Double(i) / Double(max(n, 1))
                var pk = 0.0; for c in chans { pk = max(pk, Double(abs(c[i]))) }
                let need = pk * vol > Strip.ceiling ? Strip.ceiling / (pk * vol) : 1
                held = min(need, 1 - (1 - held) * back)
                if held < 1 { for c in chans { c[i] *= Float(held) } }
            }
        }
        if let meters { var pk: Float = 0; for c in chans { var m: Float = 0; vDSP_maxmgv(c, 1, &m, vDSP_Length(n)); pk = max(pk, m) }; meters.note(name, pk * Float(volume(time))) }
    }

    func tap() -> MTAudioProcessingTap? {
        var cb = MTAudioProcessingTapCallbacks(version: kMTAudioProcessingTapCallbacksVersion_0, clientInfo: Unmanaged.passRetained(self).toOpaque(),
            init: { _, info, out in out.pointee = info },
            finalize: { t in Unmanaged<Strip>.fromOpaque(MTAudioProcessingTapGetStorage(t)).release() },
            prepare: { t, most, f in Unmanaged<Strip>.fromOpaque(MTAudioProcessingTapGetStorage(t)).takeUnretainedValue().prepare(f.pointee.mSampleRate, most) },
            unprepare: nil,
            process: { t, n, _, list, got, flags in
                var when = CMTimeRange.invalid
                guard MTAudioProcessingTapGetSourceAudio(t, n, list, flags, &when, got) == noErr else { return }
                Unmanaged<Strip>.fromOpaque(MTAudioProcessingTapGetStorage(t)).takeUnretainedValue().run(UnsafeMutableAudioBufferListPointer(list), got.pointee, at: when.start.seconds)
            })
        var tap: MTAudioProcessingTap?
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &cb, kMTAudioProcessingTapCreationFlag_PreEffects, &tap) == noErr else { return nil }
        return tap
    }
}

/// Loudness the way streaming services measure it (ITU BS.1770).
public enum Loudness {
    public enum Target: String, Codable, CaseIterable, Sendable {
        case youtube, podcast, broadcast
        public var lufs: Double { switch self { case .youtube: -14; case .podcast: -16; case .broadcast: -23 } }
        public var title: String { switch self { case .youtube: "YouTube and social (−14)"; case .podcast: "Podcast (−16)"; case .broadcast: "Broadcast (−23)" } }
    }
    public struct Reading: Sendable { public let lufs: Double; public let peakDB: Double }

    public static func measure(_ url: URL) throws -> Reading? {
        let f = try AVAudioFile(forReading: url), sr = f.processingFormat.sampleRate, chs = Int(f.processingFormat.channelCount)
        guard abs(sr - 48000) < 1, f.length > 0 else { return nil }
        struct Q { let b0, b1, b2, a1, a2: Double; var z1 = 0.0, z2 = 0.0; mutating func run(_ x: Double) -> Double { let y = b0 * x + z1; z1 = b1 * x - a1 * y + z2; z2 = b2 * x - a2 * y; return y } }
        var s1 = [Q](repeating: Q(b0: 1.53512485958697, b1: -2.69169618940638, b2: 1.19839281085285, a1: -1.69065929318241, a2: 0.73248077421585), count: chs)
        var s2 = [Q](repeating: Q(b0: 1, b1: -2, b2: 1, a1: -1.99004745483398, a2: 0.99007225036621), count: chs)
        let hop = 4800, buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(hop))!
        var hops: [Double] = [], peak: Float = 0
        while f.framePosition < f.length {
            try f.read(into: buf, frameCount: AVAudioFrameCount(hop)); let n = Int(buf.frameLength); if n == 0 { break }
            var e = 0.0
            for c in 0..<chs { let p = buf.floatChannelData![c]; for i in 0..<n { peak = max(peak, abs(p[i])); let y = s2[c].run(s1[c].run(Double(p[i]))); e += y * y } }
            // A mono file plays from both speakers.
            hops.append(e * (chs == 1 ? 2 : 1) / Double(hop))
        }
        guard hops.count >= 4 else { return nil }
        let blocks = (0...(hops.count - 4)).map { hops[$0..<($0 + 4)].reduce(0, +) / 4 }
        func l(_ p: Double) -> Double { -0.691 + 10 * log10(max(p, 1e-12)) }
        let loud = blocks.filter { l($0) > -70 }; guard !loud.isEmpty else { return nil }
        let gate = l(loud.reduce(0, +) / Double(loud.count)) - 10, kept = loud.filter { l($0) > gate }
        return Reading(lufs: l(kept.reduce(0, +) / Double(kept.count)), peakDB: 20 * log10(Double(max(peak, 1e-6))))
    }

    /// Sets the cut's overall gain for a target. Stops short rather than clip.
    public static func match(_ cut: Cut, project: Project, cache: MediaCache, target: Target) async throws -> (gainDB: Double, lufs: Double, limited: Bool) {
        var flat = cut; flat.gainDB = 0
        let p = try await Compositor.build(flat, project: project, cache: cache, videoless: true)
        func reading(_ g: Double) async throws -> Reading {
            flat.gainDB = g
            let tmp = Analysis.tempFile("wav"); defer { try? FileManager.default.removeItem(at: tmp) }
            _ = try await Analysis.extractAudio(p.composition, mix: Compositor.restyle(p, flat, project: project).audioMix, rate: 48000, channels: 2, to: tmp)
            guard let r = try measure(tmp) else { throw DirectorError("There isn't enough sound to measure.") }
            return r
        }
        let r = try await reading(0), room = -1.5 - r.peakDB
        // The limiter can shave about 9 dB off speech peaks before it sounds squashed.
        let most = min(24, room + 9)
        var g = min(target.lufs - r.lufs, most), now = r
        for _ in 0..<3 {
            g = (g * 10).rounded() / 10; now = try await reading(g)
            let off = min(g + target.lufs - now.lufs, most) - g
            if abs(off) < 0.2 { break }
            g += off
        }
        return (flat.gainDB, now.lufs, now.lufs < target.lufs - 1)
    }
}
