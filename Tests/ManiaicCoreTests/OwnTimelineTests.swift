import Foundation
import Testing
@testable import ManiaicCore

struct OwnTimelineTests {
    private func made() -> Project { let c = clip("One two three four. | Five six seven eight."), s = Script.sentences([c]); var p = Project(clips: [c]); p.cuts = Planner.rules(s).map { CutBuilder.build($0, project: p, sentences: s) }; return p }
    @Test func copiesAndEmptyOnes() throws {
        var p = made(); let story = p.cuts.first { $0.kind == .story }!, a = p.newTimeline(story, like: story, name: nil); #expect(a.kind == .own && a.title == "Story copy" && a.id != story.id && a.segments == story.segments); p.cuts.append(a)
        #expect(p.newTimeline(story, like: story, name: nil).title == "Story copy 2" && p.newTimeline(a, like: a, name: nil).title == "Story copy 2"); let e = p.newTimeline(nil, like: story, name: "Try"); #expect(e.segments.isEmpty && e.items.isEmpty && e.canvas == story.canvas && e.title == "Try")
        #expect(p.freeName("STORY") == "STORY 2" && p.freeName("Story copy", except: a.id) == "Story copy"); #expect(try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p)) == p)
    }
    @Test func chatCanAddRenameAndDelete() async throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).maniaic"), b = Toolbox(); try made().save(to: u); defer { try? FileManager.default.removeItem(at: u) }
        func call(_ n: String, _ a: [String: Any]) async throws { _ = try await b.call(n, a.merging(["project": u.path]) { x, _ in x }) }
        try await call("new_timeline", ["name": "Trial"]); try await call("add_marker", ["cut": "trial", "time": 0.5, "text": "Here"]); var p = try Project.load(u); #expect(p.cuts.count == 4 && p.cuts[3].markers.count == 1 && p.cuts[0...2].allSatisfy { $0.markers.isEmpty })
        try await call("rename_timeline", ["cut": "trial", "name": "Final"]); p = try Project.load(u); #expect(p.cuts[3].title == "Final")
        await #expect(throws: ManiaicError.self) { try await call("rename_timeline", ["cut": "story", "name": "X"]) }; await #expect(throws: ManiaicError.self) { try await call("delete_timeline", ["name": "story"]) }
        try await call("delete_timeline", ["name": "Final"]); #expect(try Project.load(u).cuts.count == 3)
    }
}
