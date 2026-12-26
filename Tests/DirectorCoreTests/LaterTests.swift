import CoreImage
import Foundation
import Testing
@testable import DirectorCore

private let r = FrameRate(num: 30, den: 1)
private func film(_ n: String, _ d: Double = 60) -> SourceClip { var c = SourceClip(path: "/\(n).mov", name: n, duration: d, rate: r, width: 1920, height: 1080); c.hasVideo = true; return c }

struct NestTests {
    func setup() -> (Project, UUID) {
        let a = film("a"), b = film("b"); var p = Project(clips: [a, b])
        var c = Cut(kind: .story, segments: [Segment(source: a.id, start: 0, end: 4), Segment(source: b.id, start: 10, end: 14), Segment(source: a.id, start: 20, end: 24)])
        var t = Item(kind: .title, at: 5, length: 2); t.title = TitleText("Hi"); c.place(t); var m = Item(kind: .title, at: 9, length: 1); m.title = TitleText("After"); c.place(m); p.cuts = [c]; return (p, c.id)
    }
    @Test func nestAndTakeApartLeaveTheCutAsItWas() throws {
        var (p, id) = setup(); let was = p.cuts[0]
        let n = try p.nest([was.segments[0].id, was.segments[1].id, was.items[0].id], in: id, name: "Opening")
        #expect(p.cuts[0].segments.count == 2 && p.cuts[0].duration == 12 && p.cuts[0].items.count == 1 && p.cuts[0].items[0].at == 9)
        #expect(p.cuts.count == 2 && p.cuts[1].title == "Opening" && p.cuts[1].duration == 8 && p.cuts[1].items[0].at == 5)
        let lost = try p.unnest(n, in: id); let c = p.cuts[0]
        #expect(lost == nil && c.duration == 12 && c.segments.map(\.start) == [0, 10, 20] && Set(c.items.map(\.at)) == [5, 9])
    }
    @Test func aChangeInsideMovesWhatFollows() throws {
        var (p, id) = setup(); _ = try p.nest([p.cuts[0].segments[0].id, p.cuts[0].segments[1].id], in: id)
        p.cuts[1].segments[0].end = 2; p.syncNests()
        #expect(p.clips.last!.duration == 6 && p.cuts[0].duration == 10 && p.cuts[0].items.first { $0.title?.text == "After" }!.at == 7)
        // A trimmed one keeps its trim unless the footage is gone.
        p.cuts[0].segments[0].end = 3; p.cuts[1].segments[0].end = 1; p.syncNests(); #expect(p.cuts[0].segments[0].end == 3)
        p.cuts[1].segments.removeLast(); p.syncNests(); #expect(p.cuts[0].segments[0].end == 1)
    }
    @Test func neverContainsItself() throws {
        var (p, id) = setup(); let n = try p.nest([p.cuts[0].segments[0].id], in: id); let inner = p.cuts[1].id, clip = p.clips.last!; _ = n
        #expect(!p.mayUse(clip, in: inner) && p.mayUse(clip, in: id))
        _ = try p.nest([p.cuts[0].segments[0].id], in: id); #expect(p.cuts.count == 3 && !p.mayUse(p.clips.last!, in: inner) && p.nested(in: p.cuts[0]).count == 2)
        #expect(p.opened(p.cuts[0]).segments.map(\.source) == [p.clips[0].id, p.clips[1].id, p.clips[0].id])
    }
    @Test func refusesWhatCannotWork() throws {
        var (p, id) = setup(); let s = p.cuts[0].segments
        let q = p; #expect(throws: DirectorError.self) { var p = q; try p.nest([s[0].id, s[2].id], in: id) }; #expect(throws: DirectorError.self) { var p = q; try p.nest([], in: id) }
        #expect(throws: DirectorError.self) { var p = q; try p.unnest(s[0].id, in: id) }; p.cuts = []
    }
    @Test func openingKeepsSpeedLevelAndLength() throws {
        var (p, id) = setup(); let s = p.cuts[0].segments, n = try p.nest([s[0].id, s[1].id], in: id), i = p.cuts[0].segments.firstIndex { $0.id == n }!
        p.cuts[0].segments[i].speed = 2; p.cuts[0].segments[i].volumeDB = -3
        let o = p.opened(p.cuts[0]); #expect(o.segments.count == 3 && abs(o.duration - 8) < 0.001 && abs(p.cuts[0].duration - 8) < 0.001 && o.segments[0].speed == 2 && o.segments[1].volumeDB == -3 && o.segments[2].speed == 1)
        #expect(o.timelineTime(source: s[1].source, at: 12) == 3)
    }
    @Test func savesAndOpens() throws { var (p, id) = setup(); _ = try p.nest([p.cuts[0].segments[0].id], in: id); let q = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p)); #expect(q == p) }
}

struct CameraTests {
    func setup() -> (Project, Cut, UUID, UUID, UUID) {
        let a = film("a"), b = film("b", 20), c = film("c"); var p = Project(clips: [a, b, c]); p.cameras = [[Camera(a.id, offset: 0), Camera(b.id, offset: 5), Camera(c.id, offset: -2)]]
        return (p, Cut(kind: .story, segments: [Segment(source: a.id, start: 10, end: 14), Segment(source: a.id, start: 30, end: 34), Segment(source: a.id, start: 34, end: 38)]), a.id, b.id, c.id)
    }
    @Test func switchesFromHereToTheNextSwitch() {
        var (p, k, a, b, c) = setup(); do { let ok = k.show(c, at: 1, project: p); #expect(ok) }; #expect(k.items.map(\.at) == [1, 4] && k.items.map(\.length) == [3, 8] && k.items.map(\.start) == [13, 32])
        do { let ok = k.show(b, at: 2, project: p); #expect(ok) }; #expect(k.camera(at: 1.5) == c && k.camera(at: 3) == b && k.camera(at: 3.9) == b)
        do { let ok = k.show(a, at: 3, project: p); #expect(ok) }; #expect(k.camera(at: 2.5) == b && k.camera(at: 3.5) == a && k.camera(at: 0) == a); p.cameras = []; do { let ok = k.show(c, at: 1, project: p); #expect(!ok) }
    }
    @Test func saysNoWhenACameraWasNotFilming() { var (p, k, _, b, _) = setup(); let ok = k.show(b, at: 6, project: p); #expect(!ok && k.items.isEmpty); _ = p; p.cuts = [] }
    @Test func titlesStayOnTopAndLooksStay() {
        var (p, k, a, _, c) = setup(); var t = Item(kind: .title, at: 1, length: 2); t.title = TitleText("x"); k.place(t); _ = k.show(c, at: 0, project: p)
        #expect(k.items.first { $0.title != nil }!.lane == 2 && k.items.first { $0.angle == true }!.lane == 1)
        for i in k.items.indices where k.items[i].angle == true { k.items[i].look[.exposure] = 0.5 }; _ = k.show(a, at: 2, project: p); #expect(k.items.filter { $0.angle == true }.allSatisfy { $0.look[.exposure] == 0.5 }); p.cuts = []
    }
    @Test func momentsMatch() { let (p, k, a, b, c) = setup(); #expect(k.moment(1, on: a, project: p) == 11 && k.moment(1, on: b, project: p) == 6 && k.moment(1, on: c, project: p) == 13 && k.moment(5, on: b, project: p) == nil) }
}

struct SpaceTests {
    let i = CIImage(color: CIColor(red: 0.2, green: 0.4, blue: 0.8)).cropped(to: CGRect(x: 0, y: 0, width: 160, height: 90))
    func bits(_ i: CIImage) -> [UInt8] { var p = [UInt8](repeating: 0, count: 160 * 90 * 4); Renderer.ctx.render(i, toBitmap: &p, rowBytes: 640, bounds: CGRect(x: 0, y: 0, width: 160, height: 90), format: .RGBA8, colorSpace: Grading.srgb); return p }
    @Test func particlesAreTheSameEveryTime() { for e in [Effect.snow, .rain, .confetti, .sparks, .dust] { let a = bits(Particles.over(i, e, 0.8, at: 2)); #expect(a == bits(Particles.over(i, e, 0.8, at: 2)) && a != bits(Particles.over(i, e, 0.8, at: 2.5)) && a != bits(i)) } }
    @Test func newFieldsSurviveSaving() throws {
        var c = Cut(kind: .story, segments: [Segment(source: UUID(), start: 0, end: 3)]); c.canvas.hdr = true; c.segments[0].look.clean = 0.8; c.segments[0].look[.tiltX] = 30; c.segments[0].look[.snow] = 0.4; c.segments[0].transition = Transition(.cube, 0.5)
        var t = Item(kind: .title, at: 0, length: 2); t.title = TitleText("x"); t.title!.depth = 0.5; t.title!.motion = .turn; c.place(t); c.mixer["voice"] = { var x = Channel(); x.plugins = [PlugIn(name: "a", maker: "b", type: 1, subtype: 2, manufacturer: 3)]; return x }()
        #expect(try JSONDecoder().decode(Cut.self, from: JSONEncoder().encode(c)) == c)
    }
    /// Reading a frame and writing it back must not change it.
    @Test(arguments: [40, 88, 150, 220]) func coloursComeBackAsTheyWere(y: Int) {
        var b: CVPixelBuffer?; CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &b)
        CVPixelBufferLockBaseAddress(b!, []); memset(CVPixelBufferGetBaseAddressOfPlane(b!, 0)!, Int32(y), CVPixelBufferGetBytesPerRowOfPlane(b!, 0) * 64); memset(CVPixelBufferGetBaseAddressOfPlane(b!, 1)!, 128, CVPixelBufferGetBytesPerRowOfPlane(b!, 1) * 32); CVPixelBufferUnlockBaseAddress(b!, [])
        var p = [UInt8](repeating: 0, count: 4); Renderer.ctx.render(Renderer.read(b!), toBitmap: &p, rowBytes: 4, bounds: CGRect(x: 9, y: 9, width: 1, height: 1), format: .RGBA8, colorSpace: Renderer.space)
        #expect(abs(Double(p[1]) - Double(y - 16) / 219 * 255) < 1.6)
    }
}
