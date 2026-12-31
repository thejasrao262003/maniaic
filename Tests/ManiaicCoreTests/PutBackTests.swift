import Foundation
import Testing
@testable import ManiaicCore

struct PutBackTests {
    /// Ten words with a two second pause after the fourth, which the cut has already tightened.
    private func made() -> (Project, SourceClip) {
        var c = SourceClip(path: "/x/a.mov", name: "a.mov", duration: 12); var t = 0.5
        for (i, w) in "one two three four five six seven eight nine ten".split(separator: " ").enumerated() { c.words.append(Word(String(w), t, t + 0.4)); t += i == 3 ? 2.4 : 0.5 }
        let r = FrameRate(num: 30, den: 1); var p = Project(clips: [c]), k = Cut(kind: .story, segments: [Cut.piece(c, TimeSpan(0, 9), rate: r)])
        k.remove(source: c.id, span: TimeSpan(2.7, 4.2), rate: p.rate); k.removals = [Removal(source: c.id, span: TimeSpan(2.7, 4.2), kind: .pause, reason: "A pause")]; p.cuts = [k]; return (p, c)
    }
    @Test func everyCutComesBackExactly() {
        let (p, c) = made(), was = p.cuts[0]
        for i in 0..<9 { for n in 1...min(4, 10 - i) {
            var k = was; k.cutWords(c.id, i..<(i + n), project: p); #expect(k.duration < was.duration); k.putBackWords(c.id, i..<(i + n), project: p)
            #expect(abs(k.duration - was.duration) < 0.001 && k.removals == was.removals, "words \(i) to \(i + n): \(k.duration - was.duration)")
            k = was; k.cutWords(c.id, i..<(i + n), project: p); k.putBack(k.removals.last!, rate: p.rate); #expect(abs(k.duration - was.duration) < 0.001 && k.removals == was.removals)
        } }
    }
    @Test func someOfACutComesBackWithoutThePause() {
        let (p, c) = made(), was = p.cuts[0]; var k = was; k.cutWords(c.id, 2..<6, project: p); k.putBackWords(c.id, 3..<5, project: p)
        #expect(k.covers(c.id, c.words[3].span.mid) && k.covers(c.id, c.words[4].span.mid) && !k.covers(c.id, c.words[2].span.mid) && !k.covers(c.id, 3.5) && k.duration < was.duration)
        k.putBackWords(c.id, 2..<6, project: p); #expect(abs(k.duration - was.duration) < 0.001)
    }
    @Test func aCutInsideACutComesBackInSteps() {
        let (p, c) = made(), was = p.cuts[0]; var k = was; k.cutWords(c.id, 6..<7, project: p); let one = k; k.cutWords(c.id, 5..<8, project: p); k.putBack(k.removals.last!, rate: p.rate)
        #expect(abs(k.duration - one.duration) < 0.001 && k.removals == one.removals); k.putBack(k.removals.last!, rate: p.rate); #expect(abs(k.duration - was.duration) < 0.001)
    }
    @Test func savedCutsRemember() throws {
        let (p, c) = made(); var k = p.cuts[0]; k.cutWords(c.id, 3..<5, project: p); let r = k.removals.last!; #expect(r.took?.isEmpty == false && r.under?.count == 1); #expect(try JSONDecoder().decode(Removal.self, from: JSONEncoder().encode(r)) == r)
    }
}
