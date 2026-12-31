import Foundation
import Testing
@testable import ManiaicCore

struct IdeaTests {
    /// Two recordings: the second starts partway through the cut, and the first jumps far ahead once.
    private func made(_ text: String = "Welcome to the show. | First, we need 40% more light. | Second, keep it steady. | That is the whole plan for today and it works.") -> (Project, Cut) {
        var a = clip(text), b = clip("Now we are outside in the garden with everyone here."); a.name = "Studio.mp4"; b.name = "Garden.mp4"; b.id = UUID(); a.duration = 400; b.duration = 60
        let mid = a.words[a.words.count / 2 - 1].end + 0.02;
        let cut = Cut(kind: .story, segments: [Segment(source: a.id, start: 0, end: mid), Segment(source: a.id, start: mid, end: a.words.last!.end + 0.3), Segment(source: a.id, start: 200, end: 206), Segment(source: b.id, start: 0, end: b.words.last!.end + 0.3)])
        return (Project(clips: [a, b], cuts: [cut]), cut)
    }
    @Test func joinsGetATransitionOnlyWhereThingsChange() {
        let (p, c) = made(), l = Ideas.rules(c, p).filter { $0.kind == .transition }
        #expect(l.count == 1 || l.count == 2); #expect(!l.contains { $0.into == c.segments[1].id }, "clips that run on need nothing")
        #expect(l.contains { $0.into == c.segments[3].id && $0.why.contains("Garden.mp4") } || l.contains { $0.into == c.segments[2].id && $0.why.contains("ahead") }); #expect(Set(l.compactMap(\.transition?.kind)).count == 1, "one kind throughout")
        var used = c; used.segments[2].transition = Transition(.cube); #expect(Ideas.rules(used, p).filter { $0.kind == .transition }.allSatisfy { $0.transition?.kind == .cube }, "it follows what's already used")
        #expect(Ideas.rules(used, p).contains { $0.kind == .sound && $0.into == c.segments[2].id && $0.transition?.sound == "Soft whoosh" })
    }
    @Test func wordsWorthShowing() {
        let (p, c) = made(), l = Ideas.rules(c, p).filter { $0.kind == .title }
        #expect(l.contains { $0.name == "Welcome to the show" }); #expect(l.contains { $0.item?.graphic?.words.first == "40%" } || l.contains { $0.name == "Point 1" }); #expect(l.allSatisfy { !$0.why.isEmpty })
        for (a, b) in zip(l, l.dropFirst()) { #expect(a.time(in: c)! + a.item!.length <= b.time(in: c)! + 1e-6, "never two at once") }
        for (s, want) in [("40%", "40%"), ("$2,000.", "$2,000"), ("12", "12"), ("7", nil), ("2024", nil), ("room101b", nil), ("3x", "3x"), ("hello", nil)] as [(String, String?)] { #expect(Ideas.figure(s) == want, "\(s)") }
        for (s, want) in [("days to walk to", "days to walk"), ("days to the", "days"), ("years ago, we", "years ago"), ("percent of the", "percent"), ("more light. And", "more light"), ("7 people", ""), ("", "")] { #expect(Ideas.after(s.split(separator: " ").map(String.init)) == want, "\(s)") }
        func said(_ s: String) -> [[Word]] { s.components(separatedBy: " | ").map { $0.split(separator: " ").map { Word(String($0), 0, 1) } } }
        for (s, want) in [("Welcome to the show", true), ("Okay, I think we are rolling.", false), ("Is this recording", false), ("um hello there", false)] { #expect(Ideas.opens(said(s)[0]) == want, "\(s)") }
        #expect(Ideas.counted(said("First we go | then this | Second we stop | Third is last")).map(\.1) == [0, 2, 3]); #expect(Ideas.counted(said("One day I went | Two people came")).isEmpty); #expect(Ideas.counted(said("Number one is light | Number two is sound")).count == 2)
    }
    @Test func eachComesOutByItself() async throws {
        let (p, c) = made(), rate = p.rate, l = Ideas.rules(c, p).filter { $0.kind != .music }; #expect(l.count >= 2); var d = c, clips: [SourceClip] = []
        for i in l { let k = try await i.clip(p, d); if let k { clips.append(k); #expect(k.duration > 0) }; #expect(i.add(to: &d, clip: k, rate: rate)); #expect(i.isIn(d)); #expect(!i.add(to: &d, clip: k, rate: rate), "never twice") }
        #expect(clips.count == l.filter { $0.kind == .title && $0.sound != nil }.count)
        for i in l.shuffled() { let others = l.filter { $0.id != i.id && $0.isIn(d) }; i.takeOut(of: &d); #expect(!i.isIn(d)); #expect(others.allSatisfy { $0.isIn(d) }) }
        #expect(d.items.isEmpty && d.segments == c.segments, "back to how it was")
    }
    @Test func theyMoveWithTheCut() throws {
        let (p, c) = made(), l = Ideas.rules(c, p), i = try #require(l.last { $0.kind == .transition }), at = try #require(i.time(in: c)); var d = c
        d.segments[0].start += 0.5; #expect(abs(try #require(i.time(in: d)) - (at - 0.5)) < 1e-6); d.segments.removeAll { $0.id == i.into }; #expect(i.time(in: d) == nil && !i.add(to: &d, clip: nil, rate: p.rate))
        #expect(Ideas.rules(c, p).map(\.id) == l.map(\.id), "the same cut gives the same ideas"); #expect(try JSONDecoder().decode([Idea].self, from: JSONEncoder().encode(l)) == l)
    }
    @Test func wordsStayOffFaces() {
        var (p, c) = made(); let id = c.segments[0].source
        p.faces[id] = (0..<40).map { Face(time: Double($0) * 0.25, x: 0.4, y: 0.45, w: 0.2, h: 0.2, eyes: 0.3) }; let up = Ideas.clear(0.5, c, p); #expect(up + 0.5 > 0.45 + 0.2 * 1.35 + 0.05)
        p.faces[id] = (0..<40).map { Face(time: Double($0) * 0.25, x: 0.3, y: 0.5, w: 0.4, h: 0.4, eyes: 0.3) }; #expect(Ideas.clear(0.5, c, p) + 0.5 < 0.46); #expect(Ideas.clear(0.5, c, Project()) == 0); c.segments = []; #expect(Ideas.rules(c, p).isEmpty)
    }
    /// Claude can only use what's really in the library and really in the cut.
    @Test func answersFromClaudeAreChecked() throws {
        let (p, c) = made(), joins = Ideas.joins(c, p); #expect(joins.count == 2)
        func one(_ s: String) throws -> [Idea] { Ideas.made(try JSONDecoder().decode(Ideas.Reply.self, from: Data("{\"ideas\":[\(s)]}".utf8)), c, p) }
        let good = try one(#"{"kind":"transition","name":"whip","join":1,"why":"New place","sound":"fast whoosh"},{"kind":"title","name":"letters-gold","line":1,"word":"40%","words":["40% more"],"why":"The figure","behind":true},{"kind":"design","name":"counter","line":2,"words":["2"],"why":"Second point"},{"kind":"sound","name":"Deep boom","line":0,"why":"A start"},{"kind":"music","name":"Be Chillin","why":"Calm"},{"kind":"music","name":"Chronos","why":"Twice"}"#)
        #expect(good.count == 5); let w = try #require(good.first { $0.kind == .transition }); #expect(w.transition?.kind == .whip && w.transition?.sound == "Fast whoosh")
        let g = try #require(good.first { $0.item?.title != nil }); #expect(g.item?.title?.finish == .gold && abs(g.moment - p.clips[0].words.first { $0.text == "40%" }!.start) < 1e-6)
        #expect(good.first { $0.item?.graphic != nil }?.item?.graphic?.words == ["2", ""], "no example words left in")
        for bad in [#"{"kind":"transition","name":"teleport","join":0,"why":"x"}"#, #"{"kind":"transition","name":"whip","join":9,"why":"x"}"#, #"{"kind":"title","name":"opener","line":99,"words":["x"],"why":"x"}"#, #"{"kind":"title","name":"opener","line":0,"words":[" "],"why":"x"}"#, #"{"kind":"title","name":"opener","line":0,"words":["x"],"why":""}"#, #"{"kind":"design","name":"cardStack","line":0,"words":["x"],"why":"x"}"#, #"{"kind":"sound","name":"Be Chillin","line":0,"why":"x"}"#, #"{"kind":"music","name":"Deep boom","why":"x"}"#] { #expect(try one(bad).isEmpty, "\(bad)") }
        #expect(try one(#"{"kind":"title","name":"opener","line":0,"words":["A"],"why":"x"},{"kind":"title","name":"quote","line":0,"words":["B"],"why":"x"}"#).count == 1)
        let same = try one(#"{"kind":"title","name":"soft","line":0,"words":["A"],"why":"x"},{"kind":"title","name":"letters-gold","line":3,"words":["B"],"why":"x"}"#).compactMap(\.item?.title); #expect(same.count == 2 && same.allSatisfy { $0.font == same[0].font && $0.finish == nil }, "one style all through")
        let q = Ideas.prompt(c, p); #expect(q.ask.contains("[0] at") && q.ask.contains("another recording starts") && q.ask.contains("40% more light")); #expect(q.system.contains("Deep boom") && q.system.contains("letters-gold") && !q.system.contains("cardStack"))
    }
    @Test func wordsGoWhereThePictureIsEmpty() {
        func map(_ busy: Range<Int>) -> [[Float]] { (0..<60).map { r in Array(repeating: busy.contains(r) ? 0.8 : 0.02, count: 60) } }
        #expect(Ideas.calm(map(20..<40), usual: 0, tall: 0.15, captions: true) > 0.15); #expect(Ideas.calm(map(20..<60), usual: 0, tall: 0.15, captions: false) < -0.1)
        #expect(Ideas.calm(map(20..<60), usual: 0, tall: 0.15, captions: true) == 0, "never on the captions"); #expect(Ideas.calm(map(0..<0), usual: 0, tall: 0.15, captions: false) == 0); let left = (0..<60).map { _ in (0..<60).map { Float((15..<36).contains($0) ? 0.8 : 0.02) } }; #expect(Ideas.aside(left) == 0.27 && Ideas.aside(left.map { $0.reversed() }) == -0.27 && Ideas.aside(map(0..<0)) == 0 && Ideas.aside([]) == 0)
        #expect(Ideas.calm([], usual: 0.1, tall: 0.1, captions: false) == 0.1)
    }
    @Test func chatCanAskAndAdd() async throws {
        let (p, _) = made(), u = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).maniaic"), b = Toolbox(); try p.save(to: u); defer { try? FileManager.default.removeItem(at: u) }
        func call(_ a: [String: Any]) async throws -> String { if case .text(let t) = try await b.call("suggest_finish", a.merging(["project": u.path]) { x, _ in x }) { t } else { "" } }
        let list = try await call([:]); #expect(list.contains("Welcome to the show") && list.contains("transition")); #expect(try Project.load(u).cuts[0].items.isEmpty)
        let id = try #require(list.split(separator: "\n").first { $0.contains("transition") }).split(separator: " ")[1]
        _ = try await call(["add": [String(id)]]); let c = try Project.load(u).cuts[0]; #expect(c.segments.filter { $0.transition != nil }.count == 1 && c.items.isEmpty)
        await #expect(throws: ManiaicError.self) { _ = try await call(["add": ["nothere1"]]) }
    }
}
