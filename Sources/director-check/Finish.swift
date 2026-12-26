import AVFoundation
import CoreImage
import ImageIO
@testable import DirectorCore

/// director-check --finish <part> <folder>: measures one finishing feature on footage whose right answer is known.
enum Finish {
    static func run(_ part: String, _ dir: URL) async throws -> Int {
        var bad = 0
        func say(_ ok: Bool, _ s: String) { print(ok ? "  ok   \(s)" : "  FAIL \(s)"); if !ok { bad += 1 } }
        func clip(_ n: String, extra: Bool = true) async throws -> SourceClip { try await Analysis.analyze(dir.appendingPathComponent(n), extra: extra) }
        func save(_ i: CGImage, _ n: String) { let d = CGImageDestinationCreateWithURL(dir.appendingPathComponent(n + ".jpg") as CFURL, "public.jpeg" as CFString, 1, nil)!; CGImageDestinationAddImage(d, i, nil); CGImageDestinationFinalize(d) }
        let cache = MediaCache()
        func whole(_ c: SourceClip, _ a: Double = 0, _ b: Double? = nil) -> Cut { Cut(kind: .story, segments: [Segment(source: c.id, start: a, end: c.rate.snapDown(b ?? c.duration))]) }
        func export(_ c: Cut, _ p: Project, _ n: String) async throws -> SourceClip { let u = dir.appendingPathComponent(n); let t = Date(); try await Exporter.movie(c, project: p, cache: cache, to: u); print(String(format: "  exported %@ in %.1f s", n, -t.timeIntervalSinceNow)); return try await Analysis.probe(u) }
        func sheet(_ look: [(String, Cut, Double)], _ p: Project, _ n: String) async throws {
            var ims: [CGImage] = []; for (_, c, t) in look { ims.append(try await Exporter.still(c, project: p, cache: cache, at: t, maxSide: 480)) }
            let w = ims[0].width, h = ims[0].height, cols = 4, rows = (ims.count + cols - 1) / cols
            let g = CGContext(data: nil, width: w * cols, height: h * rows, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            for (i, m) in ims.enumerated() { g.draw(m, in: CGRect(x: i % cols * w, y: (rows - 1 - i / cols) * h, width: w, height: h)) }
            save(g.makeImage()!, n); print("  \(n): \(look.map(\.0).joined(separator: ", "))")
        }
        switch part {
        case "steady":
            let c = try await clip("shaky.mp4"); var k = whole(c); let p = Project(clips: [c]); let t = Date()
            func shake(_ c: SourceClip) async throws -> Double { let s = try await Steadier.steps(c, TimeSpan(0.2, c.duration - 0.2)); return (s.dropFirst(3).map { Double($0.x * $0.x + $0.y * $0.y) }.reduce(0, +) / Double(max(1, s.count - 3))).squareRoot() * 100 }
            let before = try await shake(c); print(String(format: "  measured in %.1f s", -t.timeIntervalSinceNow))
            k.segments[0].look.steady = 0.6; let a = try await shake(export(k, p, "steady.mp4"))
            say(a < before * 0.4, String(format: "shake per frame %.2f%% → %.2f%% of the picture", before, a))
        case "slow":
            let c = try await clip("mover.mp4"); let p = Project(clips: [c])
            /// Share of neighbouring frames that differ around the moving square.
            func moving(_ u: SourceClip) async throws -> Double {
                let a = AVURLAsset(url: u.url), v = try await a.loadTracks(withMediaType: .video)[0]
                let r = try AVAssetReader(asset: a), o = AVAssetReaderTrackOutput(track: v, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]); r.add(o); r.startReading()
                var prev: [UInt8]?, n = 0, d = 0
                while let s = o.copyNextSampleBuffer() { guard let b = CMSampleBufferGetImageBuffer(s) else { continue }; CVPixelBufferLockBaseAddress(b, .readOnly); let q = CVPixelBufferGetBaseAddressOfPlane(b, 0)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRowOfPlane(b, 0); var x: [UInt8] = []; for y in stride(from: 200, to: 520, by: 8) { for i in stride(from: 150, to: 900, by: 4) { x.append(q[y * row + i]) } }; CVPixelBufferUnlockBaseAddress(b, .readOnly)
                    if let e = prev { n += 1; if zip(x, e).filter({ abs(Int($0) - Int($1)) > 30 }).count > 8 { d += 1 } }; prev = x }
                return Double(d) / Double(max(1, n))
            }
            var a = whole(c, 1, 3); a.setSpeed(a.segments[0].id, 0.25, rate: p.rate); var b = a; b.segments[0].smooth = true
            let x = try await moving(export(a, p, "slow-plain.mp4")), y = try await moving(export(b, p, "slow-smooth.mp4")); say(x < 0.35 && y > 0.85, String(format: "new picture on %.0f%% of frames without smoothing, %.0f%% with", x * 100, y * 100))
            var m = whole(c); m.rampMiddle(m.segments[0].id, to: 3, rate: p.rate); let e = try await export(m, p, "ramp.mp4"); say(abs(e.duration - m.duration) < 0.05, String(format: "ramped cut exports at its own length, %.2f s", m.duration))
        case "track":
            let c = try await clip("mover.mp4"), p = Project(clips: [c]), k = whole(c), t = Date()
            let path = try await Tracker.follow(CGRect(x: 200.0 / 1280, y: 1 - 440.0 / 720, width: 160.0 / 1280, height: 160.0 / 720), in: k, project: p, cache: cache, from: 0, to: 5.5)
            let worst = path.map { q in max(abs(q.x - 120 * q.time / 1280), abs(q.y + 100 * sin(q.time) / 720)) }.max()!; say(worst < 0.02 && path.last!.time > 5.3, String(format: "followed for %.1f s, never more than %.1f%% of the frame off (%.1f s)", path.last!.time, worst * 100, -t.timeIntervalSinceNow))
            var h = k; var i = Item(kind: .adjust, at: 0, length: 5.5); i.look[.pixelate] = 0.8; var ms = Mask(.oval); ms.x = 280.0 / 1280 - 0.5; ms.y = 0.5 - 360.0 / 720; ms.w = 0.18; ms.h = 0.3; i.look.mask = ms; i.ride(path); h.place(i)
            print("  keys: \(h.items[0].look.keys[.x]!.count)"); try await sheet([0.1, 1.5, 3, 5].map { ("\($0)", h, $0) }, p, "track")
        case "sound":
            let m = try await clip("beat.wav"), t = Date(), b = try await Beat.find(m); let off = b.map { x in abs(x * 2 - (x * 2).rounded()) / 2 }
            say(b.count >= 36 && off.max()! < 0.05, String(format: "%d beats at 120 a minute, at most %.0f ms off (%.1f s)", b.count, off.max()! * 1000, -t.timeIntervalSinceNow))
            let a = try await clip("barnett.mp4"), q = try await clip("cam2.mp4"); let o = Sync.offset(a, q); say(o.map { abs($0 - 3.4) < 0.05 } ?? false, "second camera starts at \(o.map { String(format: "%.2f", $0) } ?? "nothing") s (really 3.40)"); say(Sync.offset(m, q) == nil, "and doesn't line up with unrelated music")
        case "look":
            let c = try await clip("barnett.mp4"), l = try await clip("mover.mp4"), p = Project(clips: [c, l]), at = 4.0
            func with(_ f: (inout Look) -> Void) -> Cut { var k = whole(c, 20, 30); f(&k.segments[0].look); return k }
            func over(_ f: (inout Item) -> Void) -> Cut { var k = whole(c, 20, 30); var i = Item(kind: .video, source: l.id, at: 0, length: 6); f(&i); k.place(i); return k }
            let t = Date(); try await sheet([
                ("plain", with { _ in }), ("teal table", with { $0.lut = LUT(dir.appendingPathComponent("teal.cube").path) }), ("table at 40%", with { $0.lut = LUT(dir.appendingPathComponent("teal.cube").path, strength: 0.4) }), ("S curve", with { var g = Grade(); g.curves[.all] = [.init(0, 0), .init(0.25, 0.12), .init(0.75, 0.88), .init(1, 1)]; $0.grade = g }),
                ("warm mids, blue shadows", with { var g = Grade(); g.mids = .init(x: 0.35, y: 0.15); g.shadows = .init(x: -0.3, y: -0.5); $0.grade = g }), ("background removed", with { $0.backdrop = Backdrop(.remove) }), ("background blurred", with { $0.backdrop = Backdrop(.blur) }), ("background coloured", with { $0.backdrop = Backdrop(.color) }),
                ("oval mask", with { $0.mask = Mask(.oval) }), ("split mask, turned", with { $0.mask = { var m = Mask(.split); m.rotation = 20; return m }() }), ("screen blend", over { $0.look.blend = .screen }), ("difference blend", over { $0.look.blend = .difference }),
                ("adjustment, right half mono", over { $0.kind = .adjust; $0.source = nil; $0.look.filter = .mono; $0.look.mask = { var m = Mask(.split); m.rotation = 90; m.feather = 0; return m }() }), ("mirrored and removed", with { $0.mirrored = true; $0.backdrop = Backdrop(.remove) })
            ].map { ($0.0, $0.1, at) }, p, "look"); print(String(format: "  %.1f s", -t.timeIntervalSinceNow))
            var words: [(String, Cut, Double)] = []
            for x in TitleTemplate.all { for u in [0.12, 1.2] { var k = whole(c, 20, 30); var i = x.item(at: 0); if x.id == "quote" || x.id == "typed" { i.length = 4 }; k.place(i); words.append(("\(x.id) \(u)", k, u)) } }
            try await sheet(words, p, "titles")
        case "words":
            let a = try await Translator.onDevice(["The crew is ready for launch.", "See you on the moon."], from: nil, to: "es"); print("  \(a)"); say(a.count == 2 && a.values.allSatisfy { !$0.isEmpty }, "translates on this Mac")
            let c = try await clip("barnett.mp4"), t = Date(), s = await Sights.look(c); say(s.contains { $0.labels.contains("people") || $0.labels.contains("adult") }, String(format: "describes %d frames in %.1f s: %@", s.count, -t.timeIntervalSinceNow, s.first?.labels.joined(separator: ", ") ?? "")); print("  text seen: \(Set(s.map(\.text)).prefix(4))")
        case "speech":
            let u = dir.appendingPathComponent("es.aiff"), c = try await Analysis.analyze(u, locale: Locale(identifier: "es_ES")), l = Script.sentences([c]), text = c.words.map(\.text).joined(separator: " ")
            say(text.lowercased().contains("cohete") && l.count >= 4, "writes down Spanish, \(l.count) sentences: \(text.prefix(90))")
            let p = Project(clips: [c]), made = Planner.rules(l, prefs: Preferences(), extraAsides: [:], brief: p.brief); say(made.count == 3 && made.allSatisfy { !CutBuilder.build($0, project: p, sentences: l).segments.isEmpty }, "and builds three cuts from it")
        case "proxy":
            let u = dir.appendingPathComponent("uhd.mp4"); let c = try await Analysis.probe(u), t = Date(); say(Proxy.helps(c), "4K footage gets a small copy"); try await Proxy.make(c); say(Proxy.ready(c), String(format: "made in %.1f s", -t.timeIntervalSinceNow))
            let p = Project(clips: [c]), a = try await Compositor.build(whole(c), project: p, cache: cache, short: 1080, proxies: true); say(a.layout.pictures.first?.value.size == CGSize(width: c.width, height: c.height) && a.videoComposition!.renderSize.height == 1080, "preview uses it at the right shape")
        default: throw DirectorError("No part called \(part)")
        }
        return bad
    }
}
