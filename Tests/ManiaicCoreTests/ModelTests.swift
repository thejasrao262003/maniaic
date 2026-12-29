import CoreImage
import Foundation
import Testing
@testable import ManiaicCore

struct ModelTests {
    /// A one-triangle .glb that slides one unit to the right in a second.
    func triangle() throws -> URL {
        var bin = Data(); func put(_ f: [Float]) { f.forEach { v in withUnsafeBytes(of: v) { bin.append(contentsOf: $0) } } }
        put([0, 0, 0, 1, 0, 0, 0, 1, 0]); put([0, 1]); put([0, 0, 0, 1, 0, 0])
        var json = Data("""
        {"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0}],"meshes":[{"primitives":[{"attributes":{"POSITION":0}}]}],
        "animations":[{"name":"Slide","samplers":[{"input":1,"output":2}],"channels":[{"sampler":0,"target":{"node":0,"path":"translation"}}]}],
        "buffers":[{"byteLength":\(bin.count)}],"bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":36},{"buffer":0,"byteOffset":36,"byteLength":8},{"buffer":0,"byteOffset":44,"byteLength":24}],
        "accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3","min":[0,0,0],"max":[1,1,0]},{"bufferView":1,"componentType":5126,"count":2,"type":"SCALAR","min":[0],"max":[1]},{"bufferView":2,"componentType":5126,"count":2,"type":"VEC3"}]}
        """.utf8)
        while json.count % 4 != 0 { json.append(0x20) }
        var out = Data(); func word(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { out.append(contentsOf: $0) } }
        word(0x46546C67); word(2); word(12 + 8 + json.count + 8 + bin.count); word(json.count); word(0x4E4F534A); out += json; word(bin.count); word(0x004E4942); out += bin
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).glb"); try out.write(to: u); return u
    }

    @Test func aModelBecomesAClip() async throws {
        let u = try triangle(); defer { try? FileManager.default.removeItem(at: u) }
        let c = try await Analysis.probe(u)
        #expect(c.isModel && c.isImage && c.extra && c.motions == ["Slide"] && abs(c.duration - 1) < 0.001)
        let s = Cut.piece(c, TimeSpan(0, 3), rate: FrameRate(num: 30, den: 1)); #expect(s.look.model?.spin == 0 && abs(s.length - 3) < 0.001)
        var still = c; still.motions = []; #expect(still.firstLook.model?.spin == 30)
    }
    /// How much of the picture has something in it, from 0 to 1.
    private func ink(_ i: CIImage?) -> Double {
        guard let i else { return 0 }; let n = 64; var d = [UInt8](repeating: 0, count: n * n * 4)
        CIContext().render(i.transformed(by: CGAffineTransform(translationX: -i.extent.minX, y: -i.extent.minY)).transformed(by: CGAffineTransform(scaleX: Double(n) / i.extent.width, y: Double(n) / i.extent.height)), toBitmap: &d, rowBytes: n * 4, bounds: CGRect(x: 0, y: 0, width: n, height: n), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return Double(stride(from: 3, to: d.count, by: 4).filter { d[$0] > 128 }.count) / Double(n * n)
    }
    @Test func aModelIsDrawnAlsoAfterSomeoneWoreIt() async throws {
        let u = try triangle(); defer { try? FileManager.default.removeItem(at: u) }
        let m = try await Model.load(u); var plain = ModelLook(); plain.shadow = false; let first = ink(m.image(at: 0, yaw: 0, pitch: 0, plain, side: 128)); #expect(first > 0.03)
        let f: Float = 0.08, cast = HeadCast(focal: 1, who: [], points: [SIMD3(-f, 0, 0), SIMD3(f, 0, 0), SIMD3(0, 0.1, 0)], faces: [0, 1, 2], eyes: .zero, bridge: 0.02, half: f, crown: 0.1, nose: SIMD3(0, -0.03, 0.04), chin: -0.1, back: -0.1)
        let p = Heads.Pose(t: 0, x: 0, y: 0, z: 1, q: SIMD4(0, 0, 0, 1), e: [UInt8](repeating: 0, count: 68), lids: SIMD2(8, 8)), path = HeadPath(cast, [p]); var l = Look.model(spins: false); l.wear(.eyes); l.model?.shadow = false
        let worn = m.image(at: 0, on: path, p, l.model!.worn!, look: l, local: 0, frame: CGSize(width: 640, height: 360), scale: 1); #expect(ink(worn?.0) > 0.01)
        #expect(abs(ink(m.image(at: 0.5, yaw: 0, pitch: 0, plain, side: 130)) - first) < 0.02)
    }
    @Test func brokenFilesSaySo() async throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).glb"); defer { try? FileManager.default.removeItem(at: u) }
        for d in [Data(), Data("glTF".utf8), Data(repeating: 0xFF, count: 64), try Data(contentsOf: try triangle()).prefix(200)] { try d.write(to: u); await #expect(throws: (any Error).self) { try await Model.load(u) } }
    }
    @Test func splittingKeepsItTurning() {
        var l = Look.model(spins: true); l.model!.pace = 2; let b = l.shifted(by: 1.5).shifted(by: -0.5)
        #expect(b.model!.from == 1 && b.model!.spin == 30 && b.model!.pace == 2)
    }
    @Test func looksSurviveSavingAndOldProjectsOpen() throws {
        var l = Look.model(spins: true); l.model!.finish = .gold; l.model!.animation = "Walk"; l[.turn] = 720
        #expect(try JSONDecoder().decode(Look.self, from: JSONEncoder().encode(l)) == l)
        #expect(try JSONDecoder().decode(ModelLook.self, from: Data("{}".utf8)) == ModelLook())
        let old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Look())) as! [String: Any]; #expect(old["model"] == nil)
    }
    @Test func replacingWithAPictureDropsTheModelLook() {
        var m = SourceClip(path: "/x/a.glb", name: "a.glb", duration: 5); m.isImage = true; m.motions = []
        var p = SourceClip(path: "/x/a.png", name: "a.png", duration: 5); p.isImage = true
        let r = FrameRate(num: 30, den: 1); var c = Cut(kind: .story, segments: [Cut.piece(m, TimeSpan(0, 2), rate: r)]), id = c.segments[0].id
        #expect(c.replace(id, with: p, from: 0, rate: r) && c.segments[0].look.model == nil); #expect(c.replace(id, with: m, from: 0, rate: r) && c.segments[0].look.model != nil); id = UUID()
    }
    @Test func aSplitOverlayPlaysOnAsBefore() {
        let r = FrameRate(num: 30, den: 1); var c = Cut(kind: .story, segments: []), it = Item(kind: .video, source: UUID(), start: 2, at: 1, length: 4)
        it.speed = 2; it.fadeIn = 0.5; it.fadeOut = 0.5; it.look = .model(spins: true); c.items = [it]
        #expect(!c.split(item: it.id, at: 1, rate: r) && !c.split(item: it.id, at: 9, rate: r) && !c.split(item: UUID(), at: 2, rate: r))
        #expect(c.split(item: it.id, at: 2.5, rate: r) && c.items.count == 2); let a = c.items[0], b = c.items[1]
        #expect(a.id == it.id && a.length == 1.5 && a.fadeIn == 0.5 && a.fadeOut == 0)
        #expect(b.id != it.id && b.at == 2.5 && b.length == 2.5 && b.start == 5 && b.fadeIn == 0 && b.fadeOut == 0.5 && b.look.model!.from == 1.5)
    }
    @Test func layoutsKeepTheWholeModelInTheFrame() {
        for p in Placement.allCases { var it = Item(kind: .image, at: 0, length: 1); it.look = .model(spins: false); it.apply(p); #expect(it.look.fit == .fit && it.look[.cropLeft] == 0 && it.look[.tip] == 12, "\(p)") }
    }
}
