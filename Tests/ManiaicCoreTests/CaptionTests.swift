import CoreImage
import Foundation
import Testing
@testable import ManiaicCore

struct CaptionTests {
    private let size = CGSize(width: 640, height: 360)
    private func line(_ t: String, _ from: Double, _ each: Double = 0.4) -> CaptionLine { let w = t.split(separator: " ").enumerated().map { Word(String($1), from + Double($0) * each, from + Double($0 + 1) * each) }; return CaptionLine(words: w, start: from, end: w.last!.end) }
    private func ink(_ i: CIImage) -> Double {
        let e = i.extent; guard e.width > 1, !e.isInfinite else { return 0 }
        let w = Int(e.width), h = Int(e.height); var p = [UInt8](repeating: 0, count: w * h * 4); Renderer.ctx.render(i, toBitmap: &p, rowBytes: w * 4, bounds: e, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)); return stride(from: 3, to: p.count, by: 4).reduce(0.0) { $0 + Double(p[$1]) / 255 }
    }
    @Test(arguments: Captions.Style.allCases.filter(\.moves)) func everyStyleShowsAllItsWordsAndMoves(_ s: Captions.Style) {
        var c = Captions(); c.style = s; c.size = 0.09; let l = line("three little words", 2)
        let at = [2.02, 2.1, 2.45, 2.6, 2.9, 3.15].map { CaptionPainter.draw(l, at: $0, c, canvas: size) }, inks = at.map(ink)
        #expect(inks.last! > 300, "\(s) is empty at the end"); #expect(Set(at.map { "\($0.extent)" }).count == 1, "\(s) changes size as it goes")
        let k = CIContext(options: nil), shots = at.map { k.pngRepresentation(of: $0, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)! }; #expect(Set(shots).count >= 3, "\(s) doesn't move")
        #expect(at[0].extent.width <= size.width, "\(s) is wider than the picture")
        if [.build, .bounce, .stack].contains(s) { #expect(inks[0] < inks.last! * 0.6, "\(s) shows words before they're said") }
    }
    @Test func aFewWordsAtATime() {
        let l = line("one two three four five six seven", 1), g = CaptionMaker.few(l, 3)
        #expect(g.map { $0.words.count } == [3, 2, 2]); #expect(g[0].start == 1 && g[0].end == g[1].start && g[2].end == l.end); #expect(CaptionMaker.few(l, 9).count == 1 && CaptionMaker.few(l, 1).count == 7)
    }
    @Test func movedInTime() {
        let l = CaptionMaker.shifted([line("one two", 0.1), line("three", 4)], -0.5); #expect(l[0].start == 0 && abs(l[1].start - 3.5) < 1e-9 && abs(l[1].words[0].start - 3.5) < 1e-9); #expect(CaptionMaker.shifted([line("one", 0, 0.2)], -1).isEmpty)
    }
    @Test func olderCaptionsLookTheSame() throws {
        let c = try JSONDecoder().decode(Captions.self, from: Data(##"{"on":true,"style":"bold","size":0.055,"height":0.16,"color":"#FFFFFF","accent":"#FFD23F","uppercase":false}"##.utf8)); #expect(c.words == nil && c.shift == nil && c.font == nil && c.style.words == nil)
    }
    @MainActor @Test func oddWordsAreFound() async {
        var clip = SourceClip(path: "/x.mov", name: "x", duration: 10); clip.words = [Word("The", 0, 0.2), Word("desrt", 0.2, 0.6), Word("is", 0.6, 0.8), Word("quiet", 0.8, 1.2), Word("The", 2, 2.2), Word("desrt,", 2.2, 2.6), Word("again", 2.6, 3)]; clip.words[3].sure = 0.1
        var p = Project(clips: [clip]); let c = Cut(kind: .story, segments: [Segment(source: clip.id, start: 0, end: 10)]), d = await CaptionMaker.doubts(c, p)
        #expect(d.map(\.text) == ["desrt", "quiet"]); #expect(d.first?.count == 2 && d.first?.guesses.contains("desert") == true)
        p.knownWords = ["Desrt"]; let e = await CaptionMaker.doubts(c, p); #expect(e.map(\.text) == ["quiet"])
    }
}
