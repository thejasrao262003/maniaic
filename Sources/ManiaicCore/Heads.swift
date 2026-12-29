import AVFoundation
import CoreImage
import Vision
import simd

/// Follows a head through a clip: where it is and which way it's turned in every frame, so a 3D model can be worn.
public enum Heads {
    /// Metres from the camera, with x right, y down and z away.
    struct Pose: Codable, Sendable {
        var t: Float, x: Float, y: Float, z: Float, q: SIMD4<Float>
        /// What the face is doing, from 0 to 255, in the order of `Acting.names`.
        var e: [UInt8]
        /// How far open the eyes are in millimetres, theirs on the left first.
        var lids: SIMD2<Float>
    }
    static let part = 10.0

    /// Does the slow part ahead of time. Needs the model to be on this Mac.
    public static func prepare(_ clip: SourceClip, _ span: TimeSpan, progress: (@Sendable (Double) -> Void)? = nil) async throws { _ = try await path(clip, span, progress: progress) }

    /// Follows whoever is under a worn model, for as long as it's worn. Gives the share of that time their face can be seen.
    public static func find(for it: Item, in cut: Cut, _ project: Project, progress: (@Sendable (Double) -> Void)? = nil) async throws -> Double {
        let l = under(it, cut, project); guard !l.isEmpty else { throw ManiaicError("There's no footage under it. Put it over a shot of someone's face.") }
        var seen = 0.0, problem: Error?
        for (n, s) in l.enumerated() {
            do { let p = try await path(s.clip, s.span) { progress?((Double(n) + $0) / Double(l.count)) }; seen += p.seen(s.span) * s.length } catch is CancellationError { throw CancellationError() } catch { problem = problem ?? error }
        }
        if seen == 0, let problem { throw problem }; guard seen > 0 else { throw ManiaicError("There's no face to be found here.") }
        return min(1, seen / max(0.01, it.length))
    }
    /// The footage under an overlay, and which stretch of it.
    static func under(_ it: Item, _ cut: Cut, _ project: Project) -> [(id: UUID, clip: SourceClip, span: TimeSpan, length: Double)] {
        var out: [(UUID, SourceClip, TimeSpan, Double)] = []
        func add(_ id: UUID, _ source: UUID?, _ at: Double, _ end: Double, _ foot: (Double) -> Double) {
            guard let clip = source.flatMap(project.clip), clip.hasVideo, !clip.isModel, !clip.isSolid else { return }
            let a = max(at, it.at), b = min(end, it.end); guard b > a + 1e-6 else { return }; let x = foot(a - at), y = foot(b - at); out.append((id, clip, TimeSpan(min(x, y), max(x, y)), b - a))
        }
        for p in cut.placed where !p.segment.off { add(p.segment.id, p.segment.source, p.at, p.end) { p.segment.source(at: $0) } }
        for i in cut.items where (i.kind == .video || i.kind == .image) && i.lane < it.lane && i.id != it.id && i.off != true { add(i.id, i.source, i.at, i.end) { i.start + $0 * i.speed } }
        return out
    }

    /// Kept in ten-second parts, so trimming a clip never starts over.
    static func path(_ clip: SourceClip, _ span: TimeSpan, progress: (@Sendable (Double) -> Void)? = nil) async throws -> HeadPath {
        let span = clip.isImage ? TimeSpan(0, 0) : span
        let a = Int(max(0, span.start) / part), b = max(a, Int((min(span.end, clip.duration) - 1e-6) / part)), who = try Derived.url(clip, "head5", "plist")
        var maker: Maker?
        func make() throws -> Maker { if let m = maker { return m }; guard HeadModel.ready else { throw ManiaicError("Finding a head needs Google's face model. Attach the 3D model to a face again to download it.") }; let m = try Maker(); maker = m; return m }
        let cast: HeadCast
        if let d = try? Data(contentsOf: who), let c = try? PropertyListDecoder().decode(HeadCast.self, from: d) { cast = c }
        else { cast = try await make().meet(clip, span); let e = PropertyListEncoder(); e.outputFormat = .binary; try e.encode(cast).write(to: who, options: .atomic) }
        progress?(0.1); var out: [Pose] = []
        for k in a...b {
            try Task.checkCancellation(); let u = try Derived.url(clip, "head5 \(k)", "json")
            if let d = try? Data(contentsOf: u), let s = try? JSONDecoder().decode([Pose].self, from: d) { out += s }
            else { let n = Double(b - a + 1), at = Double(k - a); let s = try await make().follow(clip, k, cast) { progress?(0.1 + 0.9 * (at + $0) / n) }; try JSONEncoder().encode(s).write(to: u, options: .atomic); out += s }
            progress?(0.1 + 0.9 * Double(k - a + 1) / Double(b - a + 1))
        }
        guard !out.isEmpty else { throw ManiaicError("There's no face to be found here.") }
        return HeadPath(cast, out)
    }

    /// Finds points on faces and fits heads to them.
    final class Maker {
        private let net: Network, mood: Network, shape: HeadShape
        private static let side = 448, ctx = CIContext(options: [.cacheIntermediates: false]), rgb = CGColorSpace(name: CGColorSpace.sRGB)!
        init() throws { net = try Network(HeadModel.file("landmarks.tflite")); mood = try Network(HeadModel.file("expressions.tflite")); shape = try HeadShape() }

        /// The biggest face, in pixels from the top left.
        private func find(_ i: CIImage) -> CGRect? {
            let r = VNDetectFaceRectanglesRequest(); try? VNImageRequestHandler(ciImage: i).perform([r])
            guard let f = r.results?.filter({ $0.boundingBox.height * i.extent.height > 40 }).max(by: { $0.boundingBox.height < $1.boundingBox.height })?.boundingBox else { return nil }
            return CGRect(x: f.minX * i.extent.width, y: (1 - f.maxY) * i.extent.height, width: f.width * i.extent.width, height: f.height * i.extent.height)
        }
        struct Seen { var p: [SIMD2<Double>], sigma: [Double], all: (SIMD2<Double>, Double), marks: [SIMD2<Double>] }
        /// `at` is the middle of a square of side `size`, in pixels from the top left.
        private func look(_ i: CIImage, _ at: SIMD2<Double>, _ size: Double) throws -> Seen {
            let n = Self.side, k = Double(n) / size, H = i.extent.height
            let sq = i.transformed(by: CGAffineTransform(scaleX: k, y: k).translatedBy(x: -(at.x - size / 2), y: -(H - at.y - size / 2)), highQualityDownsample: k < 1)
            var raw = [UInt8](repeating: 0, count: n * n * 4), rgb = [UInt8](repeating: 0, count: n * n * 3)
            Self.ctx.render(sq.composited(over: CIImage(color: .black)), toBitmap: &raw, rowBytes: n * 4, bounds: CGRect(x: 0, y: 0, width: n, height: n), format: .RGBA8, colorSpace: Self.rgb)
            for j in 0..<n * n { rgb[j * 3] = raw[j * 4]; rgb[j * 3 + 1] = raw[j * 4 + 1]; rgb[j * 3 + 2] = raw[j * 4 + 2] }
            let o = try net.run(rgb); guard let l = o["landmarks_pixel"], let v = o["landmarks_variances"], l.count >= 1458, v.count >= 729 else { throw Arrays.bad }
            func pt(_ j: Int) -> SIMD2<Double> { SIMD2(Double(l[j * 2]), Double(l[j * 2 + 1])) / k + at - size / 2 }
            var lo = pt(0), hi = lo; for j in 0..<729 { let q = pt(j); lo = simd_min(lo, q); hi = simd_max(hi, q) }
            return Seen(p: shape.use.map(pt), sigma: shape.use.map { Double(max(0, v[$0])).squareRoot() / k }, all: ((lo + hi) / 2, max(hi.x - lo.x, hi.y - lo.y)), marks: Acting.marks.map(pt))
        }
        private func look(_ i: CIImage, face f: CGRect) throws -> Seen { try look(i, SIMD2(f.midX, f.minY + f.height * 0.42), max(f.width, f.height) * 1.45) }
        private func size(_ s: Seen) -> Double { var lo = s.p[0], hi = lo; for q in s.p { lo = simd_min(lo, q); hi = simd_max(hi, q) }; return max(hi.x - lo.x, hi.y - lo.y) }

        /// Part of a picture shrunk to a few averaged pixels, in linear light from the top left.
        private static func small(_ i: CIImage, _ r: CGRect, _ w: Int, _ h: Int) -> [Float] {
            // Halving it first makes every pixel count.
            let k = max(1, min(r.width / Double(w), r.height / Double(h)) / 2), part = i.clampedToExtent().cropped(to: r.insetBy(dx: -k * 4, dy: -k * 4)).applyingGaussianBlur(sigma: k).cropped(to: r)
            let to = part.transformed(by: CGAffineTransform(translationX: -r.minX, y: -r.minY).concatenating(CGAffineTransform(scaleX: Double(w) / r.width, y: Double(h) / r.height)))
            var o = [Float](repeating: 0, count: w * h * 4); ctx.render(to, toBitmap: &o, rowBytes: w * 16, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBAf, colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!)
            return (0..<w * h).flatMap { j in (0..<3).map { let v = o[j * 4 + $0]; return v.isFinite ? min(max(v, 0), 8) : 0 } }
        }

        /// Works out the shape of someone's head from a few moments.
        func meet(_ clip: SourceClip, _ span: TimeSpan) async throws -> HeadCast {
            var all: [(who: [Double], weight: Double)] = [], glow = [Float](repeating: 0, count: Glow.wide * Glow.high * 3), sides: [Float] = []; let focal = 1.1
            func one(_ i: CIImage) throws {
                guard let f = find(i) else { return }
                let s = try look(i, face: f), F = focal * max(i.extent.width, i.extent.height), c = SIMD2(i.extent.width / 2, i.extent.height / 2), n = size(s)
                var x = shape.place(s.p, s.sigma, focal: F, centre: c, who: [Double](repeating: 0, count: 253)); x = shape.solve(s.p, s.sigma, x, focal: F, centre: c, face: true, who: true, times: 8)
                if x.error < n * 0.03 { all.append((x.who, 1 / max(0.002, x.error / n))) }
                for (k, v) in Self.small(i, i.extent, Glow.wide, Glow.high).enumerated() { glow[k] += v }
                // One cheek brighter than the other shows where the light comes from.
                func cheek(_ x: Double) -> Float { let c = Self.small(i, CGRect(x: f.minX + f.width * x, y: i.extent.height - f.minY - f.height * 0.72, width: f.width * 0.14, height: f.height * 0.2), 1, 1); return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2] }
                sides.append(log2(max(0.002, cheek(0.70)) / max(0.002, cheek(0.16))))
            }
            if clip.isImage { if let s = Still(clip.url) { try one(s.image(at: 0)) } } else {
                let g = AVAssetImageGenerator(asset: AVURLAsset(url: clip.url)); g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 1920, height: 1920)
                let end = min(span.end, clip.duration), n = 8
                for k in 0..<n { try Task.checkCancellation(); if let i = await FaceScan.frame(g, at: span.start + (end - span.start) * (Double(k) + 0.5) / Double(n)) { try one(CIImage(cgImage: i)) } }
            }
            guard !all.isEmpty else { throw ManiaicError("There's no face to be found here. It works best when someone's face is big and clear.") }
            let w = all.map(\.weight).reduce(0, +)
            var cast = try shape.cast((0..<253).map { k in all.reduce(0) { $0 + $1.who[k] * $1.weight } / w }, focal: focal)
            if !sides.isEmpty { cast.glow = Glow(picture: glow.map { $0 / Float(sides.count) }, side: min(max(sides.sorted()[sides.count / 2] * 0.8, -1.3), 1.3)) }
            return cast
        }

        func follow(_ clip: SourceClip, _ k: Int, _ cast: HeadCast, progress: (Double) -> Void) async throws -> [Pose] {
            var last: (seen: Seen, fit: HeadShape.Fit)?, out: [Pose] = [], blind = 0
            func step(_ i: CIImage, _ t: Double) throws {
                let F = cast.focal * max(i.extent.width, i.extent.height), c = SIMD2(i.extent.width / 2, i.extent.height / 2)
                func good(_ s: Seen, _ f: HeadShape.Fit) -> Bool { f.error < size(s) * 0.04 && s.sigma.reduce(0, +) / Double(s.sigma.count) < size(s) * 0.05 }
                if let l = last {
                    let s = try look(i, l.seen.all.0, l.seen.all.1 * 1.2), f = shape.solve(s.p, s.sigma, l.fit, focal: F, centre: c, face: true, who: false, times: 2)
                    // A jump means the picture changed to something else.
                    last = good(s, f) && size(s) > size(l.seen) * 0.6 && size(s) < size(l.seen) * 1.6 ? (s, f) : nil
                }
                if last == nil {
                    if blind > 0 { blind -= 1; return }
                    if let f = find(i) {
                        let s = try look(i, face: f); var x = shape.place(s.p, s.sigma, focal: F, centre: c, who: cast.who); x = shape.solve(s.p, s.sigma, x, focal: F, centre: c, face: true, who: false, times: 6)
                        if good(s, x) { last = (s, x) }
                    }
                    if last == nil { blind = 2 }   // look again a few frames on
                }
                if let l = last {
                    let q = simd_quatd(l.fit.turn).vector, millimetres = l.fit.at.z / F * 1000
                    var m = try mood.run(l.fit.face.map { Float($0) }).values.first ?? []; guard m.count == Acting.names.count else { throw Arrays.bad }
                    let lids = Acting.watch(l.seen.marks.map { $0 * millimetres }, l.fit.turn, &m)
                    out.append(Pose(t: Float(t), x: Float(l.fit.at.x), y: Float(l.fit.at.y), z: Float(l.fit.at.z), q: SIMD4<Float>(q), e: m.map { UInt8(min(max($0, 0), 1) * 255) }, lids: lids))
                }
            }
            if clip.isImage { if let s = Still(clip.url) { try step(s.image(at: 0), 0) }; return out }
            let asset = AVURLAsset(url: clip.url); guard let v = try await asset.loadTracks(withMediaType: .video).first else { return [] }
            let tf = try await v.load(.preferredTransform), r = try AVAssetReader(asset: asset), o = AVAssetReaderTrackOutput(track: v, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelBufferMetalCompatibilityKey as String: true])
            o.alwaysCopiesSampleData = false; let from = Double(k) * Heads.part
            r.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 60000), duration: CMTime(seconds: Heads.part, preferredTimescale: 60000)); r.add(o); guard r.startReading() else { throw r.error ?? ManiaicError("Couldn't read \(clip.name).") }
            while let b = o.copyNextSampleBuffer() {
                try Task.checkCancellation(); guard let p = CMSampleBufferGetImageBuffer(b) else { continue }
                let t = CMSampleBufferGetPresentationTimeStamp(b).seconds; guard t >= from - 1e-4, t < from + Heads.part - 1e-4 else { continue }
                try autoreleasepool { try step(Renderer.upright(Renderer.read(p), tf), t) }
                progress((t - from) / Heads.part)
            }
            return out
        }
    }
}

/// A head's movement with the shaking taken out.
final class HeadPath: Sendable {
    let cast: HeadCast
    private let at: [Heads.Pose]
    /// How far away the head usually is, in metres.
    let usual: Float
    init(_ c: HeadCast, _ raw: [Heads.Pose]) {
        cast = c; var p = raw.sorted { $0.t < $1.t }; usual = p.map(\.z).sorted()[p.count / 2]
        Acting.blink(&p)
        // How far off to the side it is steadies quickly; how far away it is can only be guessed from its size, so that takes a longer look.
        at = p.indices.map { i in
            var o = p[i], side = SIMD2<Float>.zero, deep: Float = 0, q = SIMD4<Float>.zero, a: Float = 0, b: Float = 0, e = [Float](repeating: 0, count: p[i].e.count), s: Float = 0
            func add(_ j: Int) -> Bool {
                let d = abs(p[j].t - p[i].t); guard d < 0.4 else { return false }
                let w = exp(-0.5 * pow(d / 0.045, 2)), v = exp(-0.5 * pow(d / 0.13, 2)), u = exp(-0.5 * pow(d / 0.03, 2)); a += w; b += v
                if u > 0.01 { s += u; for k in e.indices { e[k] += Float(p[j].e[k]) * u } }
                side += SIMD2(p[j].x, p[j].y) / p[j].z * w; deep += log(p[j].z) * v; q += p[j].q * (simd_dot(p[j].q, p[i].q) < 0 ? -w : w); return true
            }
            /// A gap or a jump is where one shot ends and the next begins.
            func joined(_ j: Int, _ k: Int) -> Bool { abs(p[j].t - p[k].t) < 0.25 && abs(p[j].x / p[j].z - p[k].x / p[k].z) < 0.12 && abs(log(p[j].z / p[k].z)) < 0.25 }
            _ = add(i); var j = i - 1; while j >= 0, joined(j, j + 1), add(j) { j -= 1 }; j = i + 1; while j < p.count, joined(j, j - 1), add(j) { j += 1 }
            o.z = exp(deep / b); o.x = side.x / a * o.z; o.y = side.y / a * o.z; o.q = simd_normalize(q); o.e = e.map { UInt8($0 / s) }; return o
        }
    }
    /// The share of a stretch where the face can be seen.
    func seen(_ s: TimeSpan) -> Double { let n = max(1, min(200, Int(s.length * 10))); return Double((0..<n).filter { pose(at: s.start + s.length * (Double($0) + 0.5) / Double(n)) != nil }.count) / Double(n) }
    /// The frame on screen is the last one at or before this moment. Nil while the face can't be seen.
    func pose(at t: Double) -> Heads.Pose? {
        if at.count == 1 { return at[0] }
        var lo = 0, hi = at.count; while lo < hi { let m = (lo + hi) / 2; if Double(at[m].t) <= t + 0.004 { lo = m + 1 } else { hi = m } }
        let i = max(0, lo - 1); return abs(Double(at[i].t) - t) < 0.2 ? at[i] : nil
    }
}

/// Lets a character act with the face of whoever wears it. Its shape keys are matched by name: the ones iPhones use (jawOpen, eyeBlinkLeft), Google's own, and a few plain ones such as blink and smile.
enum Acting {
    static let names = "brow_lowerer_l brow_lowerer_r cheek_puff_l cheek_puff_r cheek_raiser_l cheek_raiser_r cheek_suck_l cheek_suck_r chin_raiser_b chin_raiser_t dimpler_l dimpler_r eyes_closed_l eyes_closed_r eyes_look_down_l eyes_look_down_r eyes_look_left_l eyes_look_left_r eyes_look_right_l eyes_look_right_r eyes_look_up_l eyes_look_up_r inner_brow_raiser_l inner_brow_raiser_r jaw_drop jaw_sideways_left jaw_sideways_right jaw_thrust lid_tightener_l lid_tightener_r lip_corner_depressor_l lip_corner_depressor_r lip_corner_puller_l lip_corner_puller_r lip_funneler_lb lip_funneler_lt lip_funneler_rb lip_funneler_rt lip_pressor_l lip_pressor_r lip_pucker_l lip_pucker_r lip_stretcher_l lip_stretcher_r lip_suck_lb lip_suck_lt lip_suck_rb lip_suck_rt lip_tightener_l lip_tightener_r lips_toward lower_lip_depressor_l lower_lip_depressor_r mouth_left mouth_right nose_wrinkler_l nose_wrinkler_r outer_brow_raiser_l outer_brow_raiser_r upper_lid_raiser_l upper_lid_raiser_r upper_lip_raiser_l upper_lip_raiser_r tongue_out tongue_left tongue_right tongue_up tongue_down".split(separator: " ").map(String.init)
    /// The points it measures: both eyes (upper lid, lower lid, corners, then eight around the iris), the lips, and both sides of the tongue.
    static let marks = [170, 179, 175, 186] + Array(291...298) + [541, 550, 546, 557] + Array(647...654) + [233, 226, 381, 721]
    /// Talking, sticking out a tongue and looking around are measured from the points themselves, which is steadier than working them out from the shape of the face.
    /// Gives how far open each eye is. `p` is in millimetres, x right and y down.
    static func watch(_ p: [SIMD2<Double>], _ turn: simd_double3x3, _ m: inout [Float]) -> SIMD2<Float> {
        func gap(_ a: Int, _ b: Int) -> Double { simd_distance(p[a], p[b]) }
        func set(_ n: String, _ v: Double) { if let i = names.firstIndex(of: n) { m[i] = Float(min(max(v, 0), 1)) } }
        let lips = gap(24, 25), jaw = names.firstIndex(of: "jaw_drop")!
        set("jaw_drop", max(Double(m[jaw]) * 0.8, pow(max(0, lips - 1.2) / 30, 0.8)))
        // A tongue that's out looks a third wider next to the eyes than one that's in.
        set("tongue_out", lips > 2.5 ? (gap(26, 27) / max(1, gap(0, 12)) - 0.162) / 0.022 : 0)
        for (o, s) in [(0, "l"), (12, "r")] {
            // Where the iris would be if they looked straight ahead, from the corners of the eye.
            let corners = (p[o + 2] + p[o + 3]) / 2, iris = p[(o + 4)..<(o + 12)].reduce(.zero, +) / 8, ahead = turn * SIMD3(o == 0 ? -1.1 : 1.1, -3.2, -4.1), d = (iris - corners - SIMD2(ahead.x, ahead.y)) / 5
            // Their left is on the right of the picture.
            set("eyes_look_left_" + s, d.x); set("eyes_look_right_" + s, -d.x); set("eyes_look_up_" + s, -d.y); set("eyes_look_down_" + s, d.y)
        }
        return SIMD2(Float(gap(0, 1)), Float(gap(12, 13)))
    }
    /// Eyes differ, so how shut they are is judged by how far open they usually are in this clip.
    static func blink(_ p: inout [Heads.Pose]) {
        let all = p.flatMap { [$0.lids.x, $0.lids.y] }.sorted(); guard !all.isEmpty else { return }
        let usual = min(max(all[all.count * 6 / 10], 5), 9), shut = usual * 0.36, open = usual * 0.78
        guard let l = names.firstIndex(of: "eyes_closed_l"), let r = names.firstIndex(of: "eyes_closed_r") else { return }
        for i in p.indices where p[i].e.count == names.count { for (k, v) in [(l, p[i].lids.x), (r, p[i].lids.y)] { p[i].e[k] = UInt8(min(max((open - v) / (open - shut), 0), 1) * 255) } }
    }
    /// Other names for them. L stands for both sides.
    private static let alike: [String: [String]] = {
        var o: [String: [String]] = [:]
        for (a, b) in ["jawopen": "jaw_drop", "mouthopen": "jaw_drop", "jawleft": "jaw_sideways_left", "jawright": "jaw_sideways_right", "jawforward": "jaw_thrust", "mouthleft": "mouth_left", "mouthright": "mouth_right", "tongueout": "tongue_out", "mouthclose": "lips_toward"] { o[a] = [b] }
        for (a, b) in ["eyeblink": "eyes_closed", "blink": "eyes_closed", "mouthsmile": "lip_corner_puller", "smile": "lip_corner_puller", "mouthfrown": "lip_corner_depressor", "frown": "lip_corner_depressor", "browdown": "brow_lowerer", "browouterup": "outer_brow_raiser", "browup": "outer_brow_raiser", "browinnerup": "inner_brow_raiser", "eyewide": "upper_lid_raiser", "eyesquint": "lid_tightener", "cheekpuff": "cheek_puff", "cheeksquint": "cheek_raiser", "nosesneer": "nose_wrinkler", "mouthpucker": "lip_pucker", "mouthstretch": "lip_stretcher", "mouthdimple": "dimpler", "mouthpress": "lip_pressor", "mouthupperup": "upper_lip_raiser", "mouthlowerdown": "lower_lip_depressor"] {
            o[a] = [b + "_l", b + "_r"]; o[a + "left"] = [b + "_l"]; o[a + "right"] = [b + "_r"]; o[a + "l"] = [b + "_l"]; o[a + "r"] = [b + "_r"]
        }
        for (a, l, r) in [("up", "up", "up"), ("down", "down", "down"), ("in", "right", "left"), ("out", "left", "right")] { o["eyelook" + a + "left"] = ["eyes_look_\(l)_l"]; o["eyelook" + a + "right"] = ["eyes_look_\(r)_r"] }
        o["mouthfunnel"] = ["lip_funneler_lb", "lip_funneler_lt", "lip_funneler_rb", "lip_funneler_rt"]; o["mouthrolllower"] = ["lip_suck_lb", "lip_suck_rb"]; o["mouthrollupper"] = ["lip_suck_lt", "lip_suck_rt"]; o["mouthshruglower"] = ["chin_raiser_b"]; o["mouthshrugupper"] = ["chin_raiser_t"]
        for n in names { o[n.replacingOccurrences(of: "_", with: "")] = [n] }
        return o
    }()
    /// Which expressions move a shape key, by where they are in `names`. Empty when it isn't about the face.
    static func moves(_ key: String) -> [Int] { (alike[key.lowercased().filter(\.isLetter)] ?? []).compactMap(names.firstIndex) }
}
