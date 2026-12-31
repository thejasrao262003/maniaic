import Foundation
import Testing
@testable import ManiaicCore

struct BrandTests {
    private func brand(_ main: String, text: String = "#FFFFFF", back: String = "#101820") -> Brand { var b = Brand(); b.main = main; b.text = text; b.back = back; b.headline = "Futura Bold"; return b }
    @Test func designsTakeTheBrand() {
        var c = Cut(kind: .story, segments: []), g = Graphic(.slam); g.words = ["Keep these"]; c.items = [.graphic(g, at: 0)]
        c.apply(brand("#4FD1A5"), logo: nil, rate: FrameRate(num: 30, den: 1))
        let n = c.items[0].graphic!; #expect(n.colours == ["#FFFFFF", "#4FD1A5"] && n.font == "Futura Bold" && n.words == ["Keep these"])
    }
    @Test func wordsStayReadableOnTheMainColour() {
        for m in ["#FFE14D", "#4FD1A5", "#1B2A6B", "#111111", "#FFFFFF", "#D0021B"] { for d in [Design.tagBlock, .marker, .tape, .ticker, .sale, .ribbon, .badge] {
            var g = Graphic(d); let b = brand(m); b.style(&g)
            #expect(Brand.contrast(g.colours[0], g.colours[1]) >= 2.9, "\(d) on \(m): \(g.colours)")
        } }
    }
    @Test func nothingDisappears() {
        for d in Design.allCases where d.plan.group == .backdrops { for m in ["#4FD1A5", "#1B2A6B"] { var g = Graphic(d); brand(m).style(&g); #expect(d.plan.colours.count < 2 || Set(g.colours).count > 1, "\(d)") } }
        var g = Graphic(.bars); let b = brand("#1B2A6B", back: "#0B1026"); b.style(&g); #expect(Brand.contrast(g.colours[0], b.back) > 2)
    }
    @Test func someKeepTheirOwnColours() {
        for d in [Design.live, .like, .phone, .emoji] { var g = Graphic(d); brand("#4FD1A5").style(&g); #expect(g == Graphic(d)) }
        var g = Graphic(.progress); brand("#4FD1A5").style(&g); #expect(g.colours == ["#4FD1A5", "#FFFFFF55"])
        g = Graphic(.versus); brand("#4FD1A5").style(&g); #expect(g.colours[0] == "#4FD1A5" && g.colours[1] != g.colours[0])
        for d in Design.allCases { var g = Graphic(d); brand("#4FD1A5").style(&g); #expect(g.colours.count == d.plan.colours.count) }
    }
    @Test func chatSwitchesPartsOff() async throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).maniaic"), b = Toolbox(); defer { try? FileManager.default.removeItem(at: u) }
        let c = clip("One two three four. | Five six seven eight."), s = Script.sentences([c]); var p = Project(clips: [c]); p.cuts = Planner.rules(s).map { CutBuilder.build($0, project: p, sentences: s) }
        let i = p.cuts.firstIndex { $0.kind == .story }!; p.cuts[i].segments[0].look[.exposure] = 0.4; try p.save(to: u); let id = p.cuts[i].segments[0].id.uuidString
        func call(_ v: Any) async throws -> Look { _ = try await b.call("set_clip", ["project": u.path, "ids": [id], "parts_off": v]); return try Project.load(u).cuts[i].segments[0].look }
        var l = try await call(["colour", "mask"]); #expect(!l.isOn(.colour) && !l.isOn(.mask) && l.isOn(.effects) && l[.exposure] == 0.4 && l.awake[.exposure] == 0)
        l = try await call([String]()); #expect(l.resting == nil && l[.exposure] == 0.4)
        await #expect(throws: ManiaicError.self) { _ = try await call(["everything"]) }
    }
}
