import AVFoundation
import CoreImage
import ImageIO
@testable import DirectorCore

/// More parts for director-check --finish: noise, light, nest, depth, plugs and cams.
enum Later {
    static let parts = ["noise", "light", "nest", "depth", "plugs", "cams"]
    /// Brightness of every frame of a file, as stored (8 or 10 bits), row by row, thinned out.
    static func luma(_ u: URL, wide: Bool = false, step: Int = 2) async throws -> (frames: [[Float]], w: Int, h: Int) {
        let a = AVURLAsset(url: u), v = try await a.loadTracks(withMediaType: .video)[0], r = try AVAssetReader(asset: a)
        let o = AVAssetReaderTrackOutput(track: v, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: wide ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]); r.add(o); r.startReading()
        var out: [[Float]] = [], w = 0, h = 0
        while let s = o.copyNextSampleBuffer() {
            guard let b = CMSampleBufferGetImageBuffer(s) else { continue }; CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
            let W = CVPixelBufferGetWidth(b), H = CVPixelBufferGetHeight(b), row = CVPixelBufferGetBytesPerRowOfPlane(b, 0), p = CVPixelBufferGetBaseAddressOfPlane(b, 0)!
            w = W / step; h = H / step; var f = [Float](repeating: 0, count: w * h)
            for y in 0..<h { let q = p + y * step * row; for x in 0..<w { f[y * w + x] = wide ? Float(q.assumingMemoryBound(to: UInt16.self)[x * step] >> 6) : Float(q.assumingMemoryBound(to: UInt8.self)[x * step]) } }
            out.append(f)
        }
        return (out, w, h)
    }
    static func run(_ part: String, _ dir: URL) async throws -> Int {
        var bad = 0
        func say(_ ok: Bool, _ s: String) { print(ok ? "  ok   \(s)" : "  FAIL \(s)"); if !ok { bad += 1 } }
        let cache = MediaCache()
        func clip(_ n: String) async throws -> SourceClip { try await Analysis.analyze(dir.appendingPathComponent(n), extra: false) }
        func export(_ c: Cut, _ p: Project, _ n: String, _ q: Exporter.Preset = .source) async throws -> URL { let u = dir.appendingPathComponent(n), t = Date(); try await Exporter.movie(c, project: p, cache: cache, to: u, preset: q); print(String(format: "  exported %@ in %.1f s", n, -t.timeIntervalSinceNow)); return u }
        func seg(_ c: SourceClip, _ a: Double = 0, _ b: Double? = nil) -> Segment { Segment(source: c.id, start: a, end: c.rate.snapDown(b ?? c.duration)) }
        func rgb(_ i: CGImage, _ x: Double, _ y: Double) -> [Int] {
            var p = [UInt8](repeating: 0, count: 4); let g = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            g.draw(i, in: CGRect(x: -x * Double(i.width), y: -(1 - y) * Double(i.height), width: Double(i.width), height: Double(i.height))); return p.prefix(3).map(Int.init)
        }
        func save(_ g: CGImage, _ n: String) { let d = CGImageDestinationCreateWithURL(dir.appendingPathComponent(n + ".jpg") as CFURL, "public.jpeg" as CFString, 1, nil)!; CGImageDestinationAddImage(d, g, nil); CGImageDestinationFinalize(d) }
        func sheet(_ look: [(String, Cut, Double)], _ p: Project, _ n: String) async throws {
            var ims: [CGImage] = []; for (_, c, t) in look { ims.append(try await Exporter.still(c, project: p, cache: cache, at: t, maxSide: 480)) }
            let w = ims[0].width, h = ims[0].height, cols = 4, rows = (ims.count + cols - 1) / cols
            let g = CGContext(data: nil, width: w * cols, height: h * rows, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            for (i, m) in ims.enumerated() { g.draw(m, in: CGRect(x: i % cols * w, y: (rows - 1 - i / cols) * h, width: w, height: h)) }
            save(g.makeImage()!, n); print("  \(n).jpg: \(look.map(\.0).joined(separator: ", "))")
        }
        switch part {
        case "noise":
            let c = try await clip("noisy.mp4"), p = Project(clips: [c]), truth = try await luma(dir.appendingPathComponent("clean.mp4"))
            /// Average error against the clean picture, flicker of still areas, and error on the moving box's path.
            func score(_ u: URL) async throws -> (err: Double, flicker: Double, moving: Double) {
                let a = try await luma(u), n = min(a.frames.count, truth.frames.count); var e = 0.0, k = 0.0, m = 0.0, ec = 0.0, kc = 0.0, mc = 0.0
                for f in stride(from: 5, to: n - 5, by: 5) { for y in 0..<a.h { for x in 0..<a.w {
                    let i = y * a.w + x, d = Double(a.frames[f][i] - truth.frames[f][i]), band = y >= 145 && y < 235
                    if band { m += d * d; mc += 1 } else { e += d * d; ec += 1; let q = Double(a.frames[f][i] - a.frames[f - 1][i]); k += q * q; kc += 1 }
                } } }
                return ((e / ec).squareRoot(), (k / kc).squareRoot(), (m / mc).squareRoot())
            }
            let plain = Cut(kind: .story, segments: [seg(c)]); let before = try await score(export(plain, p, "n0.mp4", .prores))
            var one = plain; one.segments[0].look.denoise = 1; let single = try await score(export(one, p, "n1.mp4", .prores))
            for k in [0.1, 0.3, 0.6, 0.8, 1.0] {
                var x = plain; x.segments[0].look.clean = k; let s = try await score(export(x, p, "n2-\(k).mp4", .prores))
                print(String(format: "  strength %.1f: error %.2f → %.2f, flicker %.2f → %.2f, moving area %.2f → %.2f (one frame at a time: %.2f, %.2f, %.2f)", k, before.err, s.err, before.flicker, s.flicker, before.moving, s.moving, single.err, single.flicker, single.moving))
                if k == 1 { say(s.err < before.err * 0.75 && s.flicker < before.flicker * 0.6 && s.moving < before.moving * 1.02, "noise and flicker drop, and the moving box isn't smeared") }
            }
        case "light":
            for n in ["hlg.mp4", "pq.mp4"] {
                let c = try await clip(n), p = Project(clips: [c]); var k = Cut(kind: .story, segments: [seg(c)]); k.canvas.hdr = true
                var t = Item(kind: .title, at: 0, length: 3); t.title = TitleText("████"); t.title!.color = "#FFFFFF"; t.title!.size = 0.2; t.title!.shadow = false; k.place(t)
                let u = try await export(k, p, "wide-\(n)"), v = try await AVURLAsset(url: u).loadTracks(withMediaType: .video)[0], f = try await v.load(.formatDescriptions)[0]
                let ext = CMFormatDescriptionGetExtensions(f) as! [String: Any]
                say(ext["CVImageBufferTransferFunction"] as? String == "ITU_R_2100_HLG" && ext["CVImageBufferColorPrimaries"] as? String == "ITU_R_2020" && (ext["BitsPerComponent"] as? Int ?? 0) == 10, "\(n) exports as 10-bit HLG, BT.2020")
                let a = try await luma(u, wide: true), b = a.frames[60]; func at(_ x: Double, _ y: Double) -> Int { Int(b[Int(y * Double(a.h)) * a.w + Int(x * Double(a.w))]) }
                print("  codes: left \(at(0.1, 0.1)), middle \(at(0.5, 0.1)), right \(at(0.9, 0.1)), title \(at(0.5, 0.5)); SDR white is 721")
                if n == "hlg.mp4" { say(abs(at(0.1, 0.1) - 721) < 14 && abs(at(0.5, 0.1) - 440) < 14 && at(0.9, 0.1) > 900, "brightness survives, brighter than white included") } else { say(at(0.9, 0.1) > 760, "PQ highlights stay brighter than white") }
                say(abs(at(0.5, 0.5) - 721) < 25, "a white title sits at normal white")
                var s = k; s.canvas.hdr = nil; let w = try await luma(export(s, p, "std-\(n)")); let e = w.frames[60]; func dot(_ f: [Float]) -> [Int] { [60, w.w / 2, w.w - 60].map { Int(f[20 * w.w + $0]) } }
                print("  without HDR: \(dot(e))"); say(w.frames.allSatisfy { zip(dot($0), dot(e)).allSatisfy { abs($0 - $1) < 3 } }, "every frame is the same brightness, the first one too"); say(dot(e)[0] < dot(e)[2] && dot(e)[2] <= 236, "highlights are fitted in, not clipped together")
            }
            let c = try await clip("blue.mp4"), p = Project(clips: [c]); var k = Cut(kind: .story, segments: [seg(c, 0, 2)])
            func colour(_ u: URL) async throws -> [Int] {   // what a screen would show
                let a = AVURLAsset(url: u), v = try await a.loadTracks(withMediaType: .video)[0], r = try AVAssetReader(asset: a), o = AVAssetReaderTrackOutput(track: v, outputSettings: [AVVideoAllowWideColorKey: true, kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange]); r.add(o); r.startReading(); let i = Renderer.read(CMSampleBufferGetImageBuffer(o.copyNextSampleBuffer()!)!, wide: true)
                var q = [Float](repeating: 0, count: 4); WideRenderer.context.render(i, toBitmap: &q, rowBytes: 16, bounds: CGRect(x: 600, y: 300, width: 1, height: 1), format: .RGBAf, colorSpace: CGColorSpace(name: CGColorSpace.extendedSRGB)!); return q.prefix(3).map { Int(($0 * 255).rounded()) }
            }
            let own = try await colour(dir.appendingPathComponent("blue.mp4")), s = try await colour(export(k, p, "blue-std.mp4")); k.canvas.hdr = true; let h = try await colour(export(k, p, "blue-wide.mp4"))
            for q in [Exporter.Preset.prores, .hd] { let g = try await colour(export(k, p, "blue-wide-\(q.rawValue)." + q.ext, q)); say(zip(own, g).allSatisfy { abs($0 - $1) < 6 }, "HDR as \(q.rawValue) keeps it too: \(g)") }
            print("  blue as filmed \(own), exported \(s), through HDR \(h)")
            say(zip(own, s).allSatisfy { abs($0 - $1) < 4 }, "an ordinary export keeps the footage's colour"); say(zip(own, h).allSatisfy { abs($0 - $1) < 6 }, "and so does an HDR one")
        case "nest":
            let a = try await clip("blue.mp4"), b = try await clip("clean.mp4"); var p = Project(clips: [a, b])
            var k = Cut(kind: .story, segments: [seg(a, 0, 2), seg(b, 0, 2), seg(a, 4, 6)]); var t = Item(kind: .title, at: 2.5, length: 1); t.title = TitleText("Inside"); k.place(t); p.cuts = [k]
            let flat = try await luma(export(k, p, "flat.mp4")); let one = try p.nest([k.segments[0].id, k.segments[1].id, k.items[0].id], in: k.id)
            say(p.cuts[0].segments.count == 2 && p.cuts[0].items.isEmpty && p.cuts.last!.items.count == 1 && p.cuts[0].duration == 6, "two clips and the title over them become one clip"); let n = try await luma(export(p.cuts[0], p, "nested.mp4"))
            func diff(_ x: [[Float]], _ y: [[Float]]) -> Double { var w = 0.0; for f in stride(from: 1, to: min(x.count, y.count), by: 7) { w = max(w, Double(zip(x[f], y[f]).map { abs($0 - $1) }.reduce(0, +)) / Double(x[f].count)) }; return w }
            say(flat.frames.count == n.frames.count && diff(flat.frames, n.frames) < 1.6, String(format: "a nested cut looks the same: %d and %d frames, worst difference %.2f of 255", flat.frames.count, n.frames.count, diff(flat.frames, n.frames)))
            var x = p.cuts[0]; x.setSpeed(one, 2, rate: p.rate); x.segments[0].reversed = true; let f = try await luma(export(x, p, "nest-fast.mp4")); say(abs(f.frames.count - 120) <= 1, "it can be sped up and reversed (\(f.frames.count) frames)")
            // Overlays on their own keep what's behind them.
            var over = Cut(kind: .story, segments: [seg(a, 0, 3)]); var i1 = Item(kind: .title, at: 0.5, length: 2); i1.title = TitleText("███"); i1.title!.color = "#FFFFFF"; i1.title!.size = 0.2; i1.title!.shadow = false; let id = over.place(i1); p.cuts.append(over)
            let was = try await Exporter.still(over, project: p, cache: cache, at: 1.5); _ = try p.nest([id], in: over.id); let now = try await Exporter.still(p.cuts.first { $0.id == over.id }!, project: p, cache: cache, at: 1.5)
            say(rgb(now, 0.1, 0.1)[2] > 120 && rgb(now, 0.5, 0.5)[0] > 230 && zip(rgb(was, 0.1, 0.1), rgb(now, 0.1, 0.1)).allSatisfy { abs($0 - $1) < 5 }, "a nested title is see-through around the letters: \(rgb(now, 0.1, 0.1)), letters \(rgb(now, 0.5, 0.5))")
            // A change inside shows outside.
            let inner = p.cuts.firstIndex { $0.kind == .nest && !$0.segments.isEmpty }!; let key = Compositor.layoutKey(p.cuts[0], p); p.cuts[inner].segments[0].look.filter = .mono; p.syncNests()
            let grey = rgb(try await Exporter.still(p.cuts[0], project: p, cache: cache, at: 1), 0.5, 0.5); say(key != Compositor.layoutKey(p.cuts[0], p) && abs(grey[0] - grey[2]) < 4, "a change inside shows outside: \(grey)")
        case "depth":
            let c = try await clip("clean.mp4"), d = try await clip("blue.mp4"), p = Project(clips: [c, d])
            func with(_ f: (inout Look) -> Void) -> Cut { var k = Cut(kind: .story, segments: [seg(c)]); f(&k.segments[0].look); return k }
            var turn: [(String, Cut, Double)] = [("lean back 45", with { $0[.tiltX] = 45 }, 1), ("sideways 50", with { $0[.tiltY] = 50 }, 1)]
            for e in [Effect.snow, .rain, .confetti, .sparks, .dust] { turn.append((e.rawValue, with { $0[e] = 0.8 }, 2)) }
            for k in [Transition.Kind.flip, .cube] { for t in [2.7, 2.95, 3.2] { var x = Cut(kind: .story, segments: [seg(c, 0, 3), seg(d, 0, 3)]); x.segments[1].transition = Transition(k, 0.8); turn.append(("\(k.rawValue) \(t)", x, t)) } }
            for (at, u) in [(0.0, 0.15), (0.0, 1.5)] { var k = Cut(kind: .story, segments: [seg(d)]); var i = TitleTemplate.all.first { $0.id == "deep" }!.item(at: at); i.length = 3; k.place(i); turn.append(("deep \(u)", k, u)) }
            do { var k = Cut(kind: .story, segments: [seg(d)]); var i = Item(kind: .title, at: 0, length: 3); i.title = TitleText("Turn in"); i.title!.motion = .turn; i.title!.depth = 0.6; i.look[.tiltY] = 25; k.place(i); turn.append(("turn in", k, 0.12)); turn.append(("landed", k, 1.5)) }
            let t = Date(); try await sheet(turn, p, "depth"); print(String(format: "  %d stills in %.1f s", turn.count, -t.timeIntervalSinceNow))
            var heavy = with { $0[.snow] = 1; $0[.tiltY] = 30 }; var i = Item(kind: .title, at: 0, length: 6); i.title = TitleText("Heavy"); i.title!.depth = 1; heavy.place(i); let s = Date(); _ = try await export(heavy, p, "heavy.mp4"); say(-s.timeIntervalSinceNow < 6, String(format: "six seconds with all of it export in %.1f s", -s.timeIntervalSinceNow))
        case "plugs":
            let all = PlugIns.all(); print("  \(all.count) plug-ins: \(all.prefix(60).map(\.name).joined(separator: ", "))")
            let c = try await clip("blue.mp4"), p = Project(clips: [c]); let k = Cut(kind: .story, segments: [seg(c, 0, 4)])
            func high(_ u: URL) async throws -> (all: Double, high: Double) {
                let a = AVURLAsset(url: u), v = try await a.loadTracks(withMediaType: .audio)[0], r = try AVAssetReader(asset: a), o = AVAssetReaderTrackOutput(track: v, outputSettings: Analysis.pcm(48000, 1)); r.add(o); r.startReading(); var s: [Float] = []
                while let b = o.copyNextSampleBuffer() { s += Analysis.int16(b).map { Float($0) / 32768 } }
                s = Array(s.dropFirst(24000).prefix(96000)); var e = 0.0, h = 0.0; for i in 1..<s.count { e += Double(s[i] * s[i]); let d = Double(s[i] - s[i - 1]); h += d * d }
                return ((e / Double(s.count)).squareRoot(), (h / Double(s.count)).squareRoot())
            }
            let a = try await high(export(k, p, "p0.mp4"))
            guard var low = PlugIns.find("AULowpass"), let u = PlugIns.unit(low, live: false) else { say(false, "the low-pass filter loads"); break }
            print("  settings: \(u.settings.map { "\($0.name) \($0.value) \($0.unit) (\($0.least) to \($0.most))" })"); say(u.set(u.settings[0].name, 400), "a setting can be changed by name"); low.state = u.state()
            var x = k; x.mixer["voice"] = Channel(); x.mixer["voice"]!.plugins = [low]; let b = try await high(export(x, p, "p1.mp4"))
            say(b.high < a.high * 0.12 && b.all > a.all * 0.03, String(format: "a low-pass at 400 Hz is heard in the export: treble %.4f → %.4f, level %.4f → %.4f", a.high, b.high, a.all, b.all))
            let back = try JSONDecoder().decode(Cut.self, from: JSONEncoder().encode(x)); say(back == x, "and it's saved with the project")
            x.mixer["voice"]!.plugins![0].off = true; let o = try await high(export(x, p, "p2.mp4")); say(abs(o.high - a.high) < a.high * 0.02, "switched off, the sound is as it was")
            x.mixer["voice"]!.plugins![0].off = false; x.mixer["voice"]!.plugins![0].subtype = 0x7a7a7a7a; let m = try await high(export(x, p, "p3.mp4")); say(abs(m.high - a.high) < a.high * 0.02, "one that isn't installed is skipped")
            var fails: [String] = []; for q in all { guard let u = PlugIns.unit(q, live: false) else { fails.append(q.name + " (won't load)"); continue }
                let who = NSObject(); u.prepare(48000, 512, for: who); var l = (0..<512).map { Float(sin(Double($0) * 0.05)) * 0.3 }, r = l; var peak: Float = 0
                for n in 0..<20 { l.withUnsafeMutableBufferPointer { x in r.withUnsafeMutableBufferPointer { y in u.run([x.baseAddress!, y.baseAddress!], 512, at: Double(n) * 512 / 48000, for: who) } }; peak = max(peak, l.map(abs).max()!) }
                if !peak.isFinite || peak > 20 { fails.append("\(q.name) peaks at \(peak)") } }
            say(fails.isEmpty, "all \(all.count) load and run\(fails.isEmpty ? "" : ": \(fails)")")
        case "cams":
            let fin = dir.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("fin")
            let a = try await Analysis.analyze(fin.appendingPathComponent("barnett.mp4")), b = try await Analysis.analyze(fin.appendingPathComponent("cam2.mp4")); var p = Project(clips: [a, b])
            let missed = try p.lineUp([a.id, b.id]); say(missed.isEmpty && p.cameras.count == 1, "two cameras line up: \(p.cameras[0].map(\.offset))")
            var k = Cut(kind: .story, segments: [Segment(source: a.id, start: 10, end: 14), Segment(source: a.id, start: 20, end: 24)])
            say(k.show(b.id, at: 2, project: p) && k.items.count == 2 && k.switches == 1, "switching at 2 s carries on over the next clip: \(k.items.map { "\($0.at)+\($0.length) from \($0.start)" })")
            say(k.show(a.id, at: 5, project: p) && k.camera(at: 1) == a.id && k.camera(at: 3) == b.id && k.camera(at: 4.5) == b.id && k.camera(at: 6) == a.id && k.switches == 2, "and back at 5 s")
            let off = p.cameras[0].first { $0.clip == b.id }!.offset - p.cameras[0].first { $0.clip == a.id }!.offset; say(k.items.allSatisfy { i in let s = k.placed.first { i.at >= $0.at - 1e-6 && i.at < $0.end }!; return abs(i.start - (s.segment.source(at: i.at - s.at) - off)) < 0.02 }, "each picture is from the same moment as the sound")
            _ = try await export(k, p, "cams.mp4")
        default: throw DirectorError("No part called \(part)")
        }
        return bad
    }
}
