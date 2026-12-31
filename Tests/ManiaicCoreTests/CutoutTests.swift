import CoreImage
import CoreVideo
import Foundation
import Testing
@testable import ManiaicCore

struct CutoutTests {
    /// A mask with a big solid shape, thin hair touching it, and three things that aren't people.
    private func mask(_ w: Int, _ h: Int) throws -> CVPixelBuffer {
        var o: CVPixelBuffer?; CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_OneComponent8, nil, &o); let b = try #require(o)
        CVPixelBufferLockBaseAddress(b, []); defer { CVPixelBufferUnlockBaseAddress(b, []) }
        let p = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(b)
        func fill(_ x: ClosedRange<Double>, _ y: ClosedRange<Double>, _ v: UInt8) { for r in Int(y.lowerBound * Double(h))..<Int(y.upperBound * Double(h)) { memset(p + r * row + Int(x.lowerBound * Double(w)), Int32(v), Int(x.upperBound * Double(w)) - Int(x.lowerBound * Double(w))) } }
        fill(0...1, 0...1, 0); fill(0.4...0.6, 0.3...1, 255); fill(0.6...0.62, 0.5...0.6, 90)   // the person, and a soft edge
        fill(0.05...0.15, 0.1...0.4, 100); fill(0.8...0.82, 0.8...0.82, 255); fill(0.8...0.95, 0.1...0.3, 60)   // a faint poster, a speck, a shadow
        return b
    }
    private func at(_ b: CVPixelBuffer, _ x: Double, _ y: Double) -> UInt8 {
        CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        return CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self)[Int(y * Double(CVPixelBufferGetHeight(b))) * CVPixelBufferGetBytesPerRow(b) + Int(x * Double(CVPixelBufferGetWidth(b)))]
    }
    /// The large, careful mask is cleaned the same way as the small one.
    @Test(arguments: [(256, 192), (512, 384), (2016, 1512), (1513, 2017)]) func onlyThePersonStays(_ w: Int, _ h: Int) throws {
        let b = try mask(w, h); Grading.tidy(b)
        #expect(at(b, 0.5, 0.6) == 255 && at(b, 0.41, 0.31) == 255 && at(b, 0.59, 0.99) == 255, "the person is whole"); #expect(at(b, 0.61, 0.55) == 90, "the soft edge stays soft")
        #expect(at(b, 0.1, 0.25) == 0 && at(b, 0.81, 0.81) == 0 && at(b, 0.9, 0.2) == 0, "the rest is gone")
    }
    @Test func settingsStayInRange() throws {
        let c = Cutout(fine: true, edge: -4, soft: 9); #expect(c.edge == -1 && c.soft == 1); #expect(try JSONDecoder().decode(Cutout.self, from: JSONEncoder().encode(c)) == c)
        var l = Look(); #expect(l.isPlain); l.behind = Cutout(); #expect(!l.isPlain); #expect(try JSONDecoder().decode(Look.self, from: JSONEncoder().encode(l)) == l)
        // Saved before there were edge settings.
        #expect(try JSONDecoder().decode(Backdrop.self, from: Data(##"{"kind":"blur","amount":0.5,"color":"#24465A"}"##.utf8)) == Backdrop(.blur))
    }
    @Test func chatCanPutTitlesBehindPeople() async throws {
        let c = clip("One two three four. | Five six seven eight. | Nine ten eleven twelve."), s = Script.sentences([c]); var p = Project(clips: [c]); p.cuts = Planner.rules(s).map { CutBuilder.build($0, project: p, sentences: s) }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).maniaic"), b = Toolbox(); try p.save(to: u); defer { try? FileManager.default.removeItem(at: u) }
        func call(_ n: String, _ a: [String: Any]) async throws -> String { if case .text(let t) = try await b.call(n, a.merging(["project": u.path]) { x, _ in x }) { t } else { "" } }
        func title() throws -> Item { try #require(Project.load(u).cuts.flatMap(\.items).first { $0.title != nil }) }
        _ = try await call("add_title", ["text": "HELLO", "time": 0.5, "seconds": 2]); let id = String(try title().id.uuidString.prefix(8)).lowercased()
        await #expect(throws: ManiaicError.self) { _ = try await call("set_clip", ["ids": [id], "cutout": ["fine": true]]) }
        _ = try await call("set_clip", ["ids": [id], "behind_person": true, "cutout": ["edge": 0.4]]); #expect(try title().look.behind == Cutout(edge: 0.4)); #expect(try await call("get_timeline", [:]).contains("behind_person"))
        _ = try await call("set_clip", ["ids": [id], "cutout": ["fine": true]]); #expect(try title().look.behind == Cutout(fine: true, edge: 0.4), "one setting leaves the others alone")
        _ = try await call("set_clip", ["ids": [id], "behind_person": true]); #expect(try title().look.behind == Cutout(fine: true, edge: 0.4))
        _ = try await call("set_clip", ["ids": [id], "behind_person": false]); #expect(try title().look.behind == nil); #expect(try await !call("get_timeline", [:]).contains("behind_person"))
    }
}
