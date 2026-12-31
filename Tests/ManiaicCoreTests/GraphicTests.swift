import CoreImage
import Foundation
import Testing
@testable import ManiaicCore

struct GraphicTests {
    private func pixels(_ i: CIImage, _ s: CGSize) -> [UInt8] { let w = Int(s.width), h = Int(s.height); var p = [UInt8](repeating: 0, count: w * h * 4); Renderer.ctx.render(i, toBitmap: &p, rowBytes: w * 4, bounds: CGRect(origin: .zero, size: s), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)); return p }
    private func frame(_ g: Graphic, _ part: Double, _ canvas: CGSize) -> [UInt8] { let s = g.design.size(canvas); return pixels(Graphics.draw(g, at: g.design.plan.seconds * part, length: g.design.plan.seconds, size: s, unit: g.design.unit(canvas), photos: []), s) }
    private func seen(_ p: [UInt8]) -> Int { stride(from: 3, to: p.count, by: 4).count { p[$0] > 60 } }

    @Test(arguments: Design.allCases) func everyDesignShowsAndMoves(_ d: Design) {
        for c in [CGSize(width: 480, height: 270), CGSize(width: 270, height: 480), CGSize(width: 300, height: 300)] {
            let g = Graphic(d), mid = frame(g, d == .countdown ? 0.1 : 0.6, c); #expect(seen(mid) > 60, "\(d) can't be seen at \(c)")
            let again = frame(g, d == .countdown ? 0.1 : 0.6, c)
            if again != mid { let off = zip(again, mid).map { abs(Int($0) - Int($1)) }; #expect(off.max()! <= 1, "\(d) is drawn the same each time: \(off.filter { $0 > 0 }.count) values differ, by up to \(off.max()!)") }
            if d != .paper { #expect(frame(g, 0.02, c) != mid || frame(g, 0.9, c) != mid, "\(d) moves") }
        }
    }
    /// Unusual words mustn't crash anything: none at all, one letter, far too many, odd numbers.
    @Test(arguments: Design.allCases) func anyWordsWork(_ d: Design) {
        let long = String(repeating: "Extraordinarily long words ", count: 12)
        for w in ["", " ", "\n\n", "x", long, "0", "999,999,999.5%", "👩‍👩‍👧 नमस्ते مرحبا", "a\nb\nc\nd\ne\nf\ng\nh\ni\nj"] {
            var g = Graphic(d); g.words = g.words.map { _ in w }; g.colours = []; for t in [0.0, 0.3, 1] { _ = Graphics.draw(g, at: d.plan.seconds * t, length: d.plan.seconds, size: CGSize(width: 320, height: 180), unit: 180, photos: []) }
            _ = Graphics.draw(g, at: 0.02, length: 0.04, size: CGSize(width: 320, height: 180), unit: 180, photos: [])
        }
        var none = Graphic(d); none.words = []; none.pace = 0; _ = frame(none, 0.5, CGSize(width: 320, height: 180))
    }
    @Test(arguments: Design.allCases) func startsInsideEveryFrame(_ d: Design) {
        for c in [CGSize(width: 1920, height: 1080), CGSize(width: 1080, height: 1920), CGSize(width: 1080, height: 1080), CGSize(width: 1080, height: 1350)] where !d.fillsFrame {
            let h = d.home(c), s = d.size(c), w = s.width / c.width / 2, y = s.height / c.height / 2; #expect(abs(h.x) + w <= 0.5001 && abs(h.y) + y <= 0.5001, "\(d) in \(c)")
        }
    }
    @Test func aNewShapeMovesOnlyWhatWasntMoved() {
        var c = Cut(kind: .story, segments: []); c.canvas.shape = .wide; let p = Project(clips: [])
        let a = Item.graphic(Graphic(.tagLine), at: 0); var b = Item.graphic(Graphic(.tagLine), at: 5); b.look[.x] = 0.1; c.place(a); c.place(b); c.reshape(.tall, p)
        #expect(abs(c.items.first { $0.id == a.id }!.look[.x] - Design.tagLine.home(CGSize(width: 1080, height: 1920)).x) < 1e-6 && c.items.first { $0.id == b.id }!.look[.x] == 0.1)
    }
    @Test func swappingKeepsChangedWords() { var g = Graphic(.tagLine); g.words[0] = "Asha"; g.font = "Futura"; g.become(.tagTwo); #expect(g.words == ["Asha", "What you do"] && g.font == "Futura" && g.colours == Design.tagTwo.plan.colours) }
    @Test func numbersKeepTheirShape() { let b = Board(Graphic(.counter), unit: 100, size: CGSize(width: 200, height: 100), at: 0, length: 1, photos: []); #expect(b.counted("$10,000+", 0.5) == "$5,000+" && b.counted("4.5 stars", 1) == "4.5 stars" && b.counted("none", 0.3) == "none") }
    @Test func savedAndOpened() throws { var g = Graphic(.cardStack); g.photos = [UUID()]; g.pace = 1.5; let i = Item.graphic(g, at: 2); #expect(try JSONDecoder().decode(Item.self, from: JSONEncoder().encode(i)) == i) }
    @Test func chatCanFindAddAndChange() async throws {
        let c = clip("One two three four. | Five six seven eight. | Nine ten eleven twelve."), s = Script.sentences([c]); var p = Project(clips: [c]); p.cuts = Planner.rules(s).map { CutBuilder.build($0, project: p, sentences: s) }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).maniaic"), b = Toolbox(); try p.save(to: u); defer { try? FileManager.default.removeItem(at: u) }
        func call(_ n: String, _ a: [String: Any]) async throws -> String { if case .text(let t) = try await b.call(n, a.merging(["project": u.path]) { x, _ in x }) { t } else { "" } }
        for (q, d) in [("chart", "bars"), ("lower third", "tagLine"), ("subscribe", "subscribe"), ("arrow", "curved"), ("a nice graph please", "bars")] { #expect(try await b.call("find_designs", ["query": q]).words.contains(d), "\(q)") }
        for d in Design.allCases { #expect(try await b.call("find_designs", [:]).words.contains(d.rawValue)) }
        #expect(try await call("add_design", ["design": "bars", "time": 1, "words": ["Rain", "Mon 3\nTue 9"], "colors": ["#00FF00"]]).contains("Bar chart"))
        var i = try #require(Project.load(u).cuts.flatMap(\.items).first); #expect(i.graphic?.words == ["Rain", "Mon 3\nTue 9"] && i.graphic?.colours[0] == "#00FF00" && i.at == 1)
        _ = try await call("set_design", ["id": String(i.id.uuidString.prefix(8)).lowercased(), "design": "poll", "pace": 2, "x": 0.1]); i = try #require(Project.load(u).cuts.flatMap(\.items).first); #expect(i.graphic?.design == .poll && i.graphic?.words[0] == "Rain" && i.graphic?.pace == 2 && i.look[.x] == 0.1)
        #expect(try await call("get_timeline", [:]).contains("design poll “Rain”"))
        for bad in [["design": "nope", "time": 1], ["design": "bars", "time": 1, "words": ["a", "b", "c"]], ["design": "bars", "time": 1, "colors": ["green"]], ["design": "bars", "time": 1, "photos": ["x.jpg"]]] as [[String: Any]] { await #expect(throws: ManiaicError.self) { _ = try await call("add_design", bad) } }
    }
}
private extension Toolbox.Reply { var words: String { if case .text(let t) = self { t } else { "" } } }
