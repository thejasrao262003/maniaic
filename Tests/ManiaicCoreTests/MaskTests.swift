import CoreImage
import Foundation
import Testing
@testable import ManiaicCore

struct MaskTests {
    private func at(_ i: CIImage, _ x: Double, _ y: Double) -> Int { var p = [UInt8](repeating: 0, count: 4); Renderer.ctx.render(i, toBitmap: &p, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8, colorSpace: nil); return Int(p[0]) }
    private let box = CGRect(x: 0, y: 0, width: 200, height: 100)

    @Test(arguments: [Mask.Shape.triangle, .diamond, .hexagon, .star, .heart]) func shapesKeepTheirMiddle(_ s: Mask.Shape) {
        var m = Mask(s); m.feather = 0; let i = Grading.mask(m, in: box); #expect(at(i, 100, 50) > 250 && at(i, 4, 4) < 5 && at(i, 196, 96) < 5)
        m.inverted = true; let n = Grading.mask(m, in: box); #expect(at(n, 100, 50) < 5 && at(n, 4, 4) > 250)
        m.inverted = false; m.feather = 0.5; let soft = Grading.mask(m, in: box); #expect((1...254).contains(at(soft, 100, 26)) || (1...254).contains(at(soft, 52, 50)), "a soft edge fades")
    }
    @Test func drawnMasksCoverWhatWasDrawn() throws {
        let m = try #require(Mask.drawn([CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.5, y: 0.1), CGPoint(x: 0.5, y: 0.9), CGPoint(x: 0.1, y: 0.9)], corners: true)); var hard = m; hard.feather = 0
        let i = Grading.mask(hard, in: box); #expect(at(i, 24, 14) > 250 && at(i, 96, 86) > 250 && at(i, 106, 50) < 5 && at(i, 14, 50) < 5)
        let ring = (0..<400).map { let a = Double($0) / 400 * 2 * .pi; return CGPoint(x: 0.5 + 0.2 * cos(a), y: 0.5 + 0.3 * sin(a)) }, r = try #require(Mask.drawn(ring, corners: false))
        #expect((8...60).contains(r.points!.count) && abs(r.w - 0.4) < 0.01 && abs(r.h - 0.6) < 0.01); let k = Grading.mask(r, in: box); #expect(at(k, 100, 50) > 250 && at(k, 64, 24) < 60 && at(k, 100, 77) > 200)
        for bad in [[], [CGPoint(x: 0, y: 0)], [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0.5, y: 0.5)], [CGPoint(x: Double.nan, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1)]] { #expect(Mask.drawn(bad, corners: true) == nil) }
        #expect(try JSONDecoder().decode(Mask.self, from: JSONEncoder().encode(m)) == m); #expect(try JSONDecoder().decode(Mask.self, from: Data(#"{"shape":"oval","x":0,"y":0,"w":0.5,"h":0.5,"feather":0.1,"rotation":0,"inverted":false}"#.utf8)) == Mask(.oval))
    }
    /// What's drawn on the frame is what's cut out of it, for a picture that has been moved, turned, resized and cropped.
    @Test func drawingLandsWhereItWasDrawn() async throws {
        let d = FileManager.default.temporaryDirectory, u = d.appendingPathComponent("white-\(UUID()).png"); defer { try? FileManager.default.removeItem(at: u) }
        try Renderer.ctx.writePNGRepresentation(of: CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 360)), to: u, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        var pic = SourceClip(path: u.path, name: "white", duration: 4, width: 640, height: 360, hasAudio: false); pic.hasVideo = true; pic.isImage = true
        let black = try SourceClip.solid("#000000"); var cut = Cut(kind: .story, segments: [Segment(source: black.id, start: 0, end: 4)]); cut.canvas.shape = .wide
        var i = Item(kind: .image, source: pic.id, at: 0, length: 4); i.look[.x] = 0.1; i.look[.y] = -0.08; i.look[.scale] = 0.8; i.look[.rotation] = 25; i.look[.cropLeft] = 0.1; cut.place(i); let id = cut.items[0].id
        var p = Project(clips: [black, pic], cuts: [cut]); let s = try #require(Swatch.space(id, cut, p, at: 1))
        for q in [CGPoint(x: 0.2, y: 0.7), CGPoint(x: 0.9, y: 0.1)] { let b = s.frame(s.picture(q)); #expect(abs(b.x - q.x) < 1e-9 && abs(b.y - q.y) < 1e-9) }
        let drawn = [CGPoint(x: 0.5, y: 0.35), CGPoint(x: 0.7, y: 0.35), CGPoint(x: 0.7, y: 0.6), CGPoint(x: 0.5, y: 0.6)], m = try #require(s.mask(drawn, corners: true))
        for (q, z) in zip(m.points!, drawn) { let f = s.frame(q, of: m), b = s.spot(z, of: m); #expect(abs(f.x - z.x) < 1e-6 && abs(f.y - z.y) < 1e-6 && abs(b.x - q.x) < 1e-6 && abs(b.y - q.y) < 1e-6) }
        cut.items[0].look.mask = m; cut.items[0].look.mask!.feather = 0; p.cuts = [cut]
        let out = CIImage(cgImage: try await Exporter.still(cut, project: p, cache: MediaCache(), at: 1)); let w = out.extent.width, h = out.extent.height
        for (x, y, on) in [(0.52, 0.38, true), (0.68, 0.58, true), (0.6, 0.47, true), (0.47, 0.47, false), (0.73, 0.47, false), (0.6, 0.3, false), (0.6, 0.65, false)] { #expect((at(out, x * w, y * h) > 200) == on, "\(x), \(y) should be \(on ? "seen" : "hidden")") }
    }
    @Test(arguments: Ease.allCases) func movementsStartAndEndInPlace(_ e: Ease) {
        #expect(abs(e.shape(0)) < 1e-9 && (e == .hold || abs(e.shape(1) - 1) < 1e-6)); let all = (0...100).map { e.shape(Double($0) / 100) }; #expect(all.allSatisfy { $0 > -0.5 && $0 < 1.6 }); if [.overshoot, .spring].contains(e) { #expect(all.max()! > 1.05) }
        var l = Look(); l.setKey(.opacity, at: 0, 0); l.setKey(.opacity, at: 1, 1); l.setEase(e, near: 0); #expect((0...50).allSatisfy { (0...1).contains(l.value(.opacity, at: Double($0) / 50)) }, "opacity never leaves 0 to 1")
    }
    @Test(arguments: SpeedCurve.allCases) func speedCurvesFlow(_ k: SpeedCurve) throws {
        let c = clip("One two three."), rate = FrameRate(approx: 30); var x = Cut(kind: .story, segments: [Segment(source: c.id, start: 2, end: 14), Segment(source: c.id, start: 20, end: 21)]); let id = x.segments[0].id
        let ids = x.setSpeedCurve(id, k, rate: rate); #expect(ids.count == k.points.count - 1 && x.segments.count == ids.count + 1 && ids[0] == id)
        let s = Array(x.segments.prefix(ids.count)); #expect(abs(s[0].start - 2) < 1e-6 && abs(s.last!.end - 14) < 1e-6)
        for (a, b) in zip(s, s.dropFirst()) { #expect(abs(a.end - b.start) < 1e-6); let u = a.speed(at: a.length), v = b.speed(at: 0); #expect(abs(u - v) / v < 0.12, "\(k) jumps from \(u) to \(v)") }
        for q in s { #expect(abs(q.length / rate.frame - (q.length / rate.frame).rounded()) < 1e-3) }
        var short = Cut(kind: .story, segments: [Segment(source: c.id, start: 2, end: 2.2)]); let was = short; #expect(k == .drift || (short.setSpeedCurve(short.segments[0].id, k, rate: rate).isEmpty && short == was))
    }
}
