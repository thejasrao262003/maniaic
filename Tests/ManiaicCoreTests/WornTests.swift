import Foundation
import simd
import Testing
@testable import ManiaicCore

struct WornTests {
    @Test func shapeKeysAreMatchedByName() {
        func names(_ k: String) -> [String] { Acting.moves(k).map { Acting.names[$0] } }
        #expect(Acting.names.count == 68 && names("jawOpen") == ["jaw_drop"] && names("eyeBlinkLeft") == ["eyes_closed_l"] && names("mouth_smile.R") == ["lip_corner_puller_r"])
        #expect(names("Blink") == ["eyes_closed_l", "eyes_closed_r"] && names("eyeLookInLeft") == ["eyes_look_right_l"] && names("eyeLookOutRight") == ["eyes_look_right_r"] && names("Fatness").isEmpty)
    }
    @Test func blinksAreJudgedByHowOpenTheirEyesUsuallyAre() {
        func p(_ t: Float, _ mm: Float) -> Heads.Pose { Heads.Pose(t: t, x: 0, y: 0, z: 1, q: SIMD4(0, 0, 0, 1), e: [UInt8](repeating: 0, count: 68), lids: SIMD2(mm, 8)) }
        var l = (0..<20).map { p(Float($0) / 10, $0 == 10 ? 2 : 8) }; Acting.blink(&l); let k = Acting.names.firstIndex(of: "eyes_closed_l")!
        #expect(l[10].e[k] == 255 && l[9].e[k] == 0 && l[10].e[k + 1] == 0)
    }
    @Test func aCutEndsTheSmoothing() {
        let cast = HeadCast(focal: 1.1, who: [], points: [], faces: [], eyes: .zero, bridge: 0, half: 0.08, crown: 0.1, nose: .zero, chin: -0.1, back: -0.1)
        func p(_ t: Float, _ x: Float) -> Heads.Pose { Heads.Pose(t: t, x: x, y: 0, z: 1, q: SIMD4(0, 0, 0, 1), e: [UInt8](repeating: 0, count: 68), lids: SIMD2(8, 8)) }
        let h = HeadPath(cast, (0..<30).map { p(Float($0) / 30, $0 < 15 ? 0 : 0.5) } + [p(3, 0)])
        #expect(abs(h.pose(at: 14 / 30)!.x) < 0.001 && abs(h.pose(at: 15 / 30)!.x - 0.5) < 0.001 && h.pose(at: 2) == nil && h.pose(at: 3) != nil)
    }
    @Test func wearingAndTakingOff() throws {
        var l = Look.model(spins: true); l[.x] = 0.3; l.wear(.top)
        #expect(l.model?.worn?.spot == .top && l.model?.light == .shot && l.model?.spin == 0 && l[.x] == 0)
        #expect(try JSONDecoder().decode(Look.self, from: JSONEncoder().encode(l)) == l); l.takeOff(); #expect(l.model?.worn == nil && l.model?.light == .studio)
        #expect(try JSONDecoder().decode(Worn.self, from: Data(#"{"spot":"eyes","out":1e9}"#.utf8)).out == 20)
        var plain = Look(); plain.wear(.eyes); #expect(plain == Look())
    }
    @Test func damagedModelFilesAreRefused() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)"); defer { try? FileManager.default.removeItem(at: u) }
        for d in [Data(), Data(repeating: 0xFF, count: 400), Data([28, 0, 0, 0]) + Data("TFL3".utf8) + Data(repeating: 0x7F, count: 200), Data("PK".utf8) + Data(repeating: 1, count: 100)] {
            try d.write(to: u); #expect(throws: (any Error).self) { _ = try Network(u) }; #expect(throws: (any Error).self) { _ = try Arrays(u).floats("x", [nil]) }
        }
    }
}
