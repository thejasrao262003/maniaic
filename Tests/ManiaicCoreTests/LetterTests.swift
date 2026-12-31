import CoreImage
import Foundation
import Testing
@testable import ManiaicCore

struct LetterTests {
    private let size = CGSize(width: 960, height: 540)
    private func pixels(_ i: CIImage) -> [UInt8] { let e = i.extent, w = Int(e.width), h = Int(e.height); var p = [UInt8](repeating: 0, count: w * h * 4); Renderer.ctx.render(i, toBitmap: &p, rowBytes: w * 4, bounds: e, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)); return p }
    @Test(arguments: LetterStyle.allCases) func everyStyleDrawsLettersAndLeavesTheRestClear(_ f: LetterStyle) {
        var t = TitleText("Big"); t.size = 0.3; let plain = TextPainter.title(t, canvas: size); t.finish = f; t.color = f.colour; let i = TextPainter.title(t, canvas: size), p = pixels(i), w = Int(i.extent.width), h = Int(i.extent.height)
        let seen = stride(from: 3, to: p.count, by: 4).count { p[$0] > 120 }; #expect(seen > 3000, "\(f) can't be seen"); #expect(Double(seen) < Double(w * h) * 0.75, "\(f) fills the frame")
        // Nothing may be cut off at the edge of its picture.
        let edge = (0..<w).flatMap { [$0, (h - 1) * w + $0] } + (0..<h).flatMap { [$0 * w, $0 * w + w - 1] }; #expect(edge.allSatisfy { p[$0 * 4 + 3] < 14 }, "\(f) is cut off")
        #expect(i.extent.midX - plain.extent.midX < 260 && i.extent.width > plain.extent.width)
    }
    @Test func lettersKeepTheirPlace() {
        var t = TitleText("Same place"); t.shadow = false; let a = TextPainter.seen(t, canvas: size), i = TextPainter.title(t, canvas: size).extent; t.finish = .gold; let b = TextPainter.seen(t, canvas: size), j = TextPainter.title(t, canvas: size).extent
        #expect(abs((a.midX - i.width / 2) - (b.midX - j.width / 2)) < 2 && abs((a.midY - i.height / 2) - (b.midY - j.height / 2)) < 2 && abs(a.width - b.width) < 3)
    }
    @Test func theBoxHugsTheLetters() {
        for f in [nil, LetterStyle.gold, .neon] { var t = TitleText("Hug me"); t.size = 0.2; t.finish = f; let r = TextPainter.reach(t, canvas: size), ink = TextPainter.seen(t, canvas: size); #expect(r.width >= ink.width && r.height >= ink.height && r.width < ink.width * 1.25 && r.height < ink.height * 2.2) }
    }
    /// What Claude is told about where the words are must hold for these letters too.
    @Test func toolsPlaceTheseLettersWhereAsked() async throws {
        let c = clip("One two three four. | Five six seven eight. | Nine ten eleven twelve."), s = Script.sentences([c]); var p = Project(clips: [c]); p.cuts = Planner.rules(s).map { CutBuilder.build($0, project: p, sentences: s) }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).maniaic"), b = Toolbox(); try p.save(to: u); defer { try? FileManager.default.removeItem(at: u) }
        guard case .text(let said) = try await b.call("add_title", ["project": u.path, "text": "THE GATE", "time": 0, "seconds": 2, "letters": "neon", "area": ["left": 0.2, "right": 0.8, "bottom": 0.3, "top": 0.6]]) else { Issue.record("no answer"); return }
        let t = try #require(Project.load(u).cuts.first { !$0.items.isEmpty }?.items[0].title); #expect(t.finish == .neon && t.color == "#38E1FF")
        let m = try #require(said.firstMatch(of: #/fills (-?[\d.]+) to ([\d.]+) across and (-?[\d.]+) to ([\d.]+) up/#)), l = Double(m.1)!, r = Double(m.2)!, d = Double(m.3)!, top = Double(m.4)!
        #expect(l >= 0.189 && r <= 0.811 && d >= 0.289 && top <= 0.611 && (r - l > 0.54 || top - d > 0.27))
        await #expect(throws: ManiaicError.self) { _ = try await b.call("add_title", ["project": u.path, "text": "No", "time": 0, "seconds": 2, "letters": "marble"]) }
    }
    @Test func typingHidesTheRest() { var t = TitleText("Magic"); t.finish = .chrome; let some = pixels(TextPainter.title(t, canvas: size, shown: 2)), all = pixels(TextPainter.title(t, canvas: size)); func n(_ p: [UInt8]) -> Int { stride(from: 3, to: p.count, by: 4).count { p[$0] > 120 } }; #expect(some.count == all.count && n(some) > 0 && n(some) < n(all) * 7 / 10) }
    @Test func olderTitlesStillOpen() throws { let t = try JSONDecoder().decode(TitleText.self, from: Data(##"{"text":"a","style":"plain","font":"Futura","size":0.1,"color":"#FFFFFF","outline":0,"shadow":true,"align":"center"}"##.utf8)); #expect(t.finish == nil) }
}

struct WordFitTests {
    @Test func aLongWordShrinksInsteadOfBreaking() {
        let wide = CGSize(width: 1920, height: 1080), tall = CGSize(width: 1080, height: 1920); var t = TitleText("WALKER"); t.size = 0.34
        #expect(TextPainter.fitted(t, tall) < 0.34 * 1080 * 0.8); let one = TextPainter.title(t, canvas: tall).extent; #expect(one.height < 0.34 * 1080 * 1.9, "stays on one line: \(one)")
        t.text = "DUNE WALKER"; #expect(TextPainter.fitted(t, tall) < 0.34 * 1080)
        t.size = 0.08; #expect(TextPainter.fitted(t, wide) == 0.08 * 1080); t.text = "Many small words that wrap onto more than one line without any trouble at all"; #expect(TextPainter.fitted(t, wide) == 0.08 * 1080)
        // Scripts without spaces may break anywhere, so they keep their size.
        t.text = String(repeating: "東京の夜景はとても美しい", count: 4); #expect(TextPainter.fitted(t, wide) == 0.08 * 1080); t.text = ""; #expect(TextPainter.fitted(t, wide) == 0.08 * 1080)
    }
}
