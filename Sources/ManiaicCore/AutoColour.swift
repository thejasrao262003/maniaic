import AVFoundation
import CoreImage

/// Works out colour settings by looking at the picture. It tries settings through the same drawing code as the preview, so what it measures is what shows.
public enum AutoColour {
    public static let settings: [Param] = [.exposure, .contrast, .saturation, .warmth, .tint]

    struct Sample {
        var px: [SIMD3<Double>]
        init(_ i: CIImage) {
            let e = i.extent, w = 72, h = max(8, Int((72 * e.height / max(e.width, 1)).rounded()))
            let s = i.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY)).transformed(by: CGAffineTransform(scaleX: Double(w) / e.width, y: Double(h) / e.height))
            var b = [UInt8](repeating: 0, count: w * h * 4)
            Renderer.ctx.render(s, toBitmap: &b, rowBytes: w * 4, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBA8, colorSpace: Grading.srgb)
            px = stride(from: 0, to: b.count, by: 4).map { SIMD3(Double(b[$0]), Double(b[$0 + 1]), Double(b[$0 + 2])) / 255 }
        }
        static func luma(_ p: SIMD3<Double>) -> Double { 0.2126 * p.x + 0.7152 * p.y + 0.0722 * p.z }
        static func sat(_ p: SIMD3<Double>) -> Double { let m = p.max(); return m > 0.02 ? (m - p.min()) / m : 0 }
        func mean(_ at: [Int]? = nil) -> SIMD3<Double> { let i = at ?? Array(px.indices); return i.reduce(SIMD3<Double>()) { $0 + px[$1] } / Double(max(1, i.count)) }
        /// Dark, middle and bright levels.
        var levels: (Double, Double, Double) { let l = px.map(Self.luma).sorted(), n = l.count - 1; return (l[n * 3 / 100], l[n / 2], l[n * 97 / 100]) }
        var spread: Double { let l = px.map(Self.luma), m = l.reduce(0, +) / Double(l.count); return (l.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(l.count)).squareRoot() }
        var saturation: Double { px.map(Self.sat).reduce(0, +) / Double(px.count) }
    }

    /// Nudges one setting at a time, in smaller and smaller steps, for as long as it helps.
    private static func search(_ ps: [(Param, ClosedRange<Double>)], from: Look, _ cost: (Look) -> Double) -> Look {
        var l = from, best = cost(l), step = 0.4
        while step > 0.015 {
            var better = false
            for (p, r) in ps { for d in [step, -step] {
                var n = l; n[p] = min(max(l[p] + d, r.lowerBound), r.upperBound); guard n[p] != l[p] else { continue }
                let c = cost(n); if c < best - 1e-7 { best = c; l = n; better = true; break }
            } }
            if !better { step /= 2 }
        }
        return l
    }

    /// Neutral whites, sensible brightness and full contrast, without pushing it.
    public static func balance(_ image: CGImage) -> [Param: Double] {
        let i = small(image), start = Sample(i)
        // Judge the colour cast on things that are probably grey: not vivid, not black, not blown out.
        var grey = start.px.indices.filter { let l = Sample.luma(start.px[$0]); return l > 0.12 && l < 0.95 && Sample.sat(start.px[$0]) < 0.4 }
        if grey.count < start.px.count / 25 { grey = Array(start.px.indices) }
        func after(_ l: Look) -> Sample { Sample(Renderer.colour(i) { l[$0] }) }
        var look = search([(.exposure, -1.5...1.5), (.contrast, 0.85...1.3)], from: Look()) { l in
            let v = after(l).levels; return pow(v.2 - 0.9, 2) + 0.6 * pow(v.1 - 0.44, 2) + 0.4 * pow(v.0 - 0.04, 2) + 0.02 * pow(l[.exposure], 2) + 0.05 * pow(l[.contrast] - 1, 2)
        }
        look = search([(.warmth, -0.8...0.8), (.tint, -0.8...0.8)], from: look) { l in
            let m = after(l).mean(grey), g = max(0.05, Sample.luma(m)); return pow((m.x - m.y) / g, 2) + pow((m.z - m.y) / g, 2) + 0.004 * (pow(l[.warmth], 2) + pow(l[.tint], 2))
        }
        return Dictionary(uniqueKeysWithValues: [.exposure, .contrast, .warmth, .tint].map { ($0, (look[$0] * 100).rounded() / 100) })
    }

    /// Settings that bring a picture's brightness and colour close to another's. `look` is what the clip already has.
    public static func match(_ image: CGImage, _ look: Look, to other: CGImage) -> [Param: Double] {
        let i = small(image), goal = Sample(small(other)), want = goal.mean(), spread = goal.spread, sat = goal.saturation
        var base = look; settings.forEach { base.clearKeys($0); base[$0] = $0.neutral }
        let l = search([(.exposure, -3...3), (.contrast, 0.6...1.5), (.warmth, -1...1), (.tint, -1...1), (.saturation, 0...2)], from: base) { l in
            let s = Sample(Renderer.treat(i, l, at: 0)), d = s.mean() - want
            return (d * d).sum() * 3 + pow(s.spread - spread, 2) * 2 + pow(s.saturation - sat, 2) * 0.5 + 0.0005 * (pow(l[.warmth], 2) + pow(l[.tint], 2) + pow(l[.exposure], 2))
        }
        return Dictionary(uniqueKeysWithValues: settings.map { ($0, (l[$0] * 100).rounded() / 100) })
    }
    private static func small(_ c: CGImage) -> CIImage {
        let i = CIImage(cgImage: c), k = min(1, 160 / Double(max(c.width, c.height))); return i.transformed(by: CGAffineTransform(scaleX: k, y: k)).cropped(to: CGRect(x: 0, y: 0, width: (Double(c.width) * k).rounded(.down), height: (Double(c.height) * k).rounded(.down)))
    }

    /// A frame straight from the footage.
    public static func frame(_ clip: SourceClip, at t: Double, maxSide: Double = 640) async throws -> CGImage {
        if clip.isModel { guard let f = try await Model.load(clip.url).poster(Int(maxSide)) else { throw ManiaicError("Couldn't draw \(clip.name).") }; return f }
        if clip.isImage { guard let s = Still(clip.url), let f = Renderer.ctx.createCGImage(s.image(at: t), from: s.image(at: t).extent) else { throw ManiaicError("Couldn't open \(clip.name).") }; return f }
        guard clip.hasVideo else { throw ManiaicError("\(clip.name) has no picture.") }
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: clip.url)); g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: maxSide, height: maxSide)
        g.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 10); g.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 10)
        return try await g.image(at: CMTime(seconds: min(max(0, t), max(0, clip.duration - 0.05)), preferredTimescale: 60000)).image
    }

    /// What a piece on the timeline shows part-way through: its footage, its look, and the frame before the look.
    static func shown(_ id: UUID, _ cut: Cut, _ p: Project) async throws -> (raw: CGImage, look: Look) {
        if let s = cut.segments.first(where: { $0.id == id }), let c = p.clip(s.source) { return (try await frame(c, at: s.source(at: s.length / 2)), s.look) }
        if let i = cut.items.first(where: { $0.id == id }), let c = i.source.flatMap(p.clip), c.hasVideo { return (try await frame(c, at: i.start + i.length * i.speed / 2), i.look) }
        throw ManiaicError("That clip has no picture.")
    }
    /// Settings for each clip, balanced on its own or matched to `other`.
    public static func settings(for ids: [UUID], in cut: Cut, project: Project, matching other: UUID? = nil) async throws -> [UUID: [Param: Double]] {
        var goal: CGImage?
        if let other { let o = try await shown(other, cut, project); guard let g = Swatch.image(o.raw, o.look) else { throw ManiaicError("Couldn't read that clip's picture.") }; goal = g }
        var out: [UUID: [Param: Double]] = [:]
        for id in ids where id != other { guard let s = try? await shown(id, cut, project) else { continue }; out[id] = goal.map { match(s.raw, s.look, to: $0) } ?? balance(s.raw) }
        guard !out.isEmpty else { throw ManiaicError("Those clips have no picture.") }
        return out
    }
}

extension Cut {
    public mutating func apply(_ s: [UUID: [Param: Double]]) {
        func put(_ l: inout Look, _ v: [Param: Double]) { for (p, x) in v { l.clearKeys(p); l[p] = x } }
        for i in segments.indices { if let v = s[segments[i].id] { put(&segments[i].look, v) } }
        for i in items.indices { if let v = s[items[i].id] { put(&items[i].look, v) } }
    }
}

extension ColourPick {
    /// A range around one colour in the picture. `at` is a share of the frame from the bottom left.
    public init?(sampling i: CGImage, at p: CGPoint) {
        let c = CIImage(cgImage: i), w = Double(i.width), h = Double(i.height), r = max(2, w / 100)
        let box = CGRect(x: p.x * w - r, y: p.y * h - r, width: r * 2, height: r * 2).intersection(c.extent); guard !box.isEmpty else { return nil }
        let m = AutoColour.Sample(c.cropped(to: box)).mean(), v = Grading.hsv(m.x, m.y, m.z)
        guard v.s > 0.08, v.v > 0.06 else { return nil }   // greys have no colour to pick
        self.init(hue: v.h.rounded()); minSaturation = (max(0.05, v.s * 0.45) * 100).rounded() / 100
    }
}
