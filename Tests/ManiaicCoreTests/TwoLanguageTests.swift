import Foundation
import Testing
@testable import ManiaicCore

struct TwoLanguageTests {
    @Test func bothLanguagesShow() throws {
        let c = clip("The desert is quiet. | We kept walking all night long."), s = Script.sentences([c]); var p = Project(clips: [c]); var cut = CutBuilder.build(Planner.rules(s)[2], project: p, sentences: s)
        p.translations["es"] = ["The desert is quiet.": "El desierto está en silencio.", "We kept walking all night long.": "Seguimos caminando toda la noche sin parar ni una sola vez hasta el amanecer."]; cut.captions.on = true; cut.captions.language = "es"
        #expect(CaptionMaker.lines(cut, project: p, maxCharacters: 40)[0].words[0].text == "El"); #expect(CaptionMaker.under(cut, project: p, maxCharacters: 40).isEmpty)
        cut.captions.both = true; let top = CaptionMaker.lines(cut, project: p, maxCharacters: 40), low = CaptionMaker.under(cut, project: p, maxCharacters: 40)
        #expect(top[0].words[0].text == "The" && low.count >= 3 && low[0].start == top[0].start); #expect(low.allSatisfy { $0.end > $0.start && CaptionMaker.join($0.words).count <= 42 }); for (a, b) in zip(low, low.dropFirst()) { #expect(a.end <= b.start + 1e-9) }
        let srt = Exporter.srt(cut, project: p); #expect(srt.contains("The desert is quiet.\nEl desierto está en silencio.")); #expect(Exporter.vtt(cut, project: p).contains("sin parar"))
        p.translations["es"]!["The desert is quiet."] = nil; #expect(CaptionMaker.under(cut, project: p, maxCharacters: 40).allSatisfy { $0.start >= top[1].start - 1e-9 }, "nothing shown for a line that isn't translated"); #expect(try JSONDecoder().decode(Captions.self, from: JSONEncoder().encode(cut.captions)) == cut.captions)
        cut.captions.both = nil; #expect(!Exporter.srt(cut, project: p).contains("We kept walking"))
    }
}
