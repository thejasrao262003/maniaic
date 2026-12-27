import Foundation
import Testing
@testable import ManiaicCore

struct JevTests {
    /// Stands in for the service: answers each question with `f`, given its JSON.
    static func jev(_ code: Int = 200, _ f: @escaping @Sendable (String) -> Double?) -> Jev {
        Jev(key: "k") { r in
            let o = try JSONSerialization.jsonObject(with: r.httpBody!) as! [String: Any], q = o["questions"] as! [String: [String: Any]]
            var a: [String: Any] = [:]
            for (k, v) in q { let text = (v["instructions"] as! [String: String]).values.sorted().joined(separator: "|"); if let n = f(k + "|" + text) { a[k] = [v["type"] as! String == "score" ? "score" : "noul": n] } }
            return (try JSONSerialization.data(withJSONObject: ["answers": a]), HTTPURLResponse(url: r.url!, statusCode: code, httpVersion: nil, headerFields: nil)!)
        }
    }
    static func lines(_ l: [String]) -> (SourceClip, [Sentence]) {
        var t = 0.5; var w: [Word] = []; for s in l { for x in s.split(separator: " ") { w.append(Word(String(x), t, t + 0.3)); t += 0.34 }; t += 0.6 }
        let c = SourceClip(path: "/x.mov", name: "x.mov", duration: t + 1, width: 1920, height: 1080, words: w); return (c, Script.sentences([c]))
    }
    static let talk = ["Water the roses early in the morning.", "Roses should get their water at dawn, before the sun.", "Somebody shut that window please.", "Then feed them once every single month.", "My cousin sells very expensive boats.", "Cut the stems back hard in winter.", "That is all there is to it."]

    @Test func readingBecomesCutsThatSayWhy() async throws {
        let (_, l) = Self.lines(Self.talk)
        let r = try await Self.jev { k in k.contains("Somebody") && k.hasPrefix("a") || k.contains("cousin") && k.hasPrefix("w") || k.hasPrefix("r\(l[0].id)-\(l[1].id)|") ? 0.95 : 0.1 }.read(l)
        #expect(r.asides == [l[2].id] && r.wander == [l[4].id] && r.again == [l[0].id: l[1].id])
        let p = Planner.rules(l, reading: r), by = Dictionary(uniqueKeysWithValues: p.map { ($0.kind, $0.dropLines) })
        #expect(Set(by[.tight]!.keys) == [l[0].id, l[2].id, l[4].id]); #expect(Set(by[.story]!.keys) == [l[0].id, l[2].id]); #expect(by[.natural]!.isEmpty)
        #expect(by[.story]![l[0].id]!.usedInstead == l[1].id)
    }
    @Test func aReadingThatWouldGutTheVideoIsIgnored() async throws {
        let r = try await Self.jev { _ in 0.99 }.read(Self.lines(Self.talk + Self.talk.map { "Now " + $0 } + Self.talk.map { "Later " + $0 }).1); #expect(r.asides.isEmpty && r.wander.isEmpty)
    }
    @Test func aTakeWithAnotherNumberStays() async throws {
        let (_, l) = Self.lines(["The rocket weighs about 400 tons.", "The rocket weighs something like 500 tons.", "And it flies on Monday morning."])
        #expect(try await Self.jev { $0.hasPrefix("r") ? 0.99 : 0 }.read(l).again.isEmpty)
    }
    @Test func missingAnswersAndRefusalsAreErrors() async throws {
        await #expect(throws: ManiaicError.self) { try await Self.jev { _ in nil }.check() }
        await #expect(throws: ManiaicError.self) { try await Self.jev(401) { _ in 1 }.check() }
    }
    @Test func searchKeepsExactWordsAndAddsMeaning() async throws {
        let (c, _) = Self.lines(Self.talk), p = Project(clips: [c])
        let h = try await Self.jev { $0.contains("feed them") ? 0.9 : 0.05 }.search("winter", in: p); #expect(h.count == 2 && h[0].text.contains("winter") && h[1].text.contains("feed"))
    }
}
