import CoreImage
import Foundation
import Testing
@testable import ManiaicCore

struct TransitionTests {
    private let r = CGRect(x: 0, y: 0, width: 320, height: 180)
    private func rgb(_ i: CIImage, _ x: Double, _ y: Double) -> [Int] {
        var p = [UInt8](repeating: 0, count: 4); Renderer.ctx.render(i, toBitmap: &p, rowBytes: 4, bounds: CGRect(x: x * 320, y: y * 180, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)); return p.map(Int.init)
    }
    private var red: CIImage { CIImage(color: CIColor(red: 0.8, green: 0.1, blue: 0.1)).cropped(to: r) }
    private var blue: CIImage { CIImage(color: CIColor(red: 0.1, green: 0.1, blue: 0.8)).cropped(to: r) }

    @Test(arguments: Transition.Kind.allCases) func startsWithOneAndEndsWithTheOther(_ k: Transition.Kind) {
        for w in k.turns ? Transition.Way.allCases.map(Optional.some) : [nil] {
            let t = Transition(k, way: w)
            for (x, y) in [(0.1, 0.2), (0.5, 0.5), (0.9, 0.8)] {
                let a = rgb(Renderer.blend(t, red, blue, 0.004, r), x, y), b = rgb(Renderer.blend(t, red, blue, 0.996, r), x, y)
                #expect(a[0] > 150 && a[2] < 110, "\(k) \(w?.rawValue ?? "") begins \(a)"); #expect(b[2] > 150 && b[0] < 110, "\(k) \(w?.rawValue ?? "") ends \(b)")
            }
            for m in [0.25, 0.5, 0.75] { let i = Renderer.blend(t, red, blue, m, r); #expect(i.extent.contains(r.insetBy(dx: 1, dy: 1)), "\(k) leaves part of the frame empty at \(m): \(i.extent)"); #expect(rgb(i, 0.5, 0.5)[3] > 250, "\(k) is see-through at \(m)") }
        }
    }
    @Test func comesFromTheSideAsked() {
        for (w, x, y) in [(Transition.Way.left, 0.1, 0.5), (.right, 0.9, 0.5), (.top, 0.5, 0.9), (.bottom, 0.5, 0.1)] {
            for k in [Transition.Kind.push, .slide, .wipe, .softWipe] { let i = Renderer.blend(Transition(k, way: w), red, blue, 0.4, r); let near = rgb(i, x, y), far = rgb(i, 1 - x, 1 - y); #expect(near[2] > near[0], "\(k) \(w)"); #expect(far[0] > far[2], "\(k) \(w)") }
        }
    }
    @Test func olderProjectsStillOpen() throws {
        let t = try JSONDecoder().decode(Transition.self, from: Data(#"{"kind":"dissolve","duration":0.5}"#.utf8)); #expect(t == Transition(.dissolve))
    }
    @Test func everySoundExists() { for k in Transition.Kind.allCases { if let n = k.sound { #expect(SoundEffect.named(n) != nil, "\(k): \(n)") } } }
    @Test func soundsFollowTheirJoin() throws {
        let clip = SourceClip(path: "/x.mov", name: "x", duration: 60); var p = Project(); p.clips = [clip]
        var c = Cut(kind: .story, segments: [Segment(source: clip.id, start: 0, end: 4), Segment(source: clip.id, start: 10, end: 14), Segment(source: clip.id, start: 20, end: 24)])
        #expect(c.withTransitionSounds(p).0.items.isEmpty)
        c.segments[1].transition = Transition(.whip, sound: "Fast whoosh"); c.segments[2].transition = Transition(.flash, sound: "Camera shutter")
        let (a, q) = c.withTransitionSounds(p), lead = try #require(SoundEffect.named("Fast whoosh")).lead
        #expect(a.items.count == 2 && q.clips.count == 3 && c.items.isEmpty); #expect(abs(a.items[0].at + lead - 4) < 0.05)
        #expect(a.items.map { $0.id } == c.withTransitionSounds(p).0.items.map { $0.id })
        c.segments[0].end = 2; #expect(abs(c.withTransitionSounds(p).0.items[0].at + lead - 2) < 0.05)
        c.segments[1].transition = nil; #expect(c.withTransitionSounds(p).0.items.count == 1)
    }
}
