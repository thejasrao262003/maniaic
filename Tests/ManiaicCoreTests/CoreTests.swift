import Foundation
import AVFoundation
import Testing
@testable import ManiaicCore

/// Builds a clip from text. "|" is a long pause, other words follow each other closely.
func clip(_ text: String, gap: Double = 1.5) -> SourceClip {
    var t = 0.5, words: [Word] = []
    for w in text.split(separator: " ") {
        if w == "|" { t += gap; continue }
        words.append(Word(String(w), t, t + 0.3)); t += 0.3
    }
    return SourceClip(path: "/tmp/\(UUID().uuidString).mov", name: "a.mov", duration: t + 1, words: words)
}
func plan(_ c: SourceClip, _ k: CutKind) -> (Cut, Project, [Sentence]) {
    let p = Project(clips: [c]), s = Script.sentences([c])
    return (CutBuilder.build(Planner.rules(s).first { $0.kind == k }!, project: p, sentences: s), p, s)
}
func said(_ c: Cut, _ p: Project) -> String { c.spokenWords(p).map(\.word.text).joined(separator: " ") }

struct ScriptTests {
    /// Projects from before the app was renamed end in .director.
    @Test func opensProjectsFromBeforeTheRename() async throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).director"); defer { try? FileManager.default.removeItem(at: u) }
        try Project(clips: [], cuts: [Cut(kind: .story, segments: [])]).save(to: u)
        #expect(Library.isProject(u) && Library.isProject(URL(fileURLWithPath: "/a/b.maniaic")) && !Library.isProject(URL(fileURLWithPath: "/a/b.mov")))
        #expect(try Project.load(u).cuts.count == 1); #expect(Library.place("New", in: u.deletingLastPathComponent()).pathExtension == "maniaic")
    }

    @Test func keepsLastCompleteTake() {
        let (c, p, _) = plan(clip("We sell three kinds of tea. | We sell three kinds of tea. | They ship on Monday."), .tight)
        #expect(said(c, p) == "We sell three kinds of tea. They ship on Monday.")
        #expect(c.removals.contains { $0.kind == .retake && $0.usedInstead != nil })
    }
    @Test func keepsEarlierTakeWhenTheLaterOneIsAbandoned() {
        let (c, p, _) = plan(clip("We sell three kinds of tea in our shop. | We sell three | They ship on Monday."), .tight)
        #expect(said(c, p).contains("tea in our shop."))
    }
    @Test func dropsFalseStart() {
        let (c, p, _) = plan(clip("The best way to | The best way to learn is to teach. | Try it."), .natural)
        #expect(said(c, p) == "The best way to learn is to teach. Try it.")
    }
    @Test func styleIsNotARetake() {
        let (c, p, _) = plan(clip("I want better change. I want better action. I want better work. We begin now."), .tight)
        #expect(said(c, p) == "I want better change. I want better action. I want better work. We begin now.")
    }
    @Test func removesUmsButNotInNatural() {
        let c = clip("Water in the um morning not the the evening.")
        let (a, p, _) = plan(c, .tight), (b, q, _) = plan(c, .natural)
        #expect(said(a, p) == "Water in the morning not the evening.")
        #expect(said(b, q).contains("um"))
    }
    @Test func veryShortWordsAreFullyCut() {
        var c = clip("Now let's talk about water."); c.words[1].end = 1.32; c.words[2] = Word("talk", 1.32, 1.38); c.words[3].start = 1.38
        for f in stride(from: 0, to: 0.034, by: 0.004) {
            var d = c; d.words = c.words.map { Word($0.text, $0.start + f, $0.end + f) }
            let r = FrameRate(num: 30, den: 1), s = CutBuilder.gap(words: 2..<4, clip: d, rate: r)
            #expect(s.contains(d.words[2].span.mid) && s.contains(d.words[3].span.mid) && !s.contains(d.words[1].span.mid) && !s.contains(d.words[4].span.mid))
        }
    }
    /// Times measured on a real voice: the usual recogniser put "because" 0.29 s too early, so cutting "videos" left half of it.
    @Test func closerTimesWinAndTheRestFitsBetween() {
        let heard = [Word("Your", 0.66, 0.96), Word("videos,", 0.96, 1.2), Word("because", 1.2, 1.68), Word("um", 1.68, 1.9), Word("editing", 1.9, 2.28)]
        let timed = [Word("your", 0.83, 0.97), Word("videos", 0.97, 1.49), Word("because", 1.49, 1.8), Word("editing", 1.95, 2.3)]
        let w = Word.retimed(heard, by: timed)
        #expect(w.map(\.text) == heard.map(\.text) && w[1].end == 1.49 && w[2].start == 1.49 && w[4].start == 1.95)
        #expect(w[3].start >= 1.8 && w[3].end <= 1.95 && w[3].end > w[3].start)
        #expect(Word.retimed(heard, by: []) == heard)
        // A repeat of the same word far away isn't the same moment.
        #expect(Word.retimed([Word("no", 1, 1.2)], by: [Word("no", 9, 9.2)]) == [Word("no", 1, 1.2)])
    }
    /// Word times come from a slowed copy, so a sound has to sit at exactly twice its time in it.
    @Test func slowedSoundKeepsItsPlace() throws {
        let f = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!, a = Analysis.tempFile("wav"), b = Analysis.tempFile("wav"); defer { for u in [a, b] { try? FileManager.default.removeItem(at: u) } }
        let n = 48000, x = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 48000)!; x.frameLength = 48000
        for i in 0..<n { let t = Double(i) / 16000; x.floatChannelData![0][i] = (0.5..<0.8).contains(t) || (2.0..<2.3).contains(t) ? Float(sin(2 * .pi * 180 * t)) * 0.5 : 0 }
        try { let o = try AVAudioFile(forWriting: a, settings: f.settings); try o.write(from: x) }()
        try Analysis.slowed(a, to: b, by: 0.5)
        let r = try AVAudioFile(forReading: b), y = AVAudioPCMBuffer(pcmFormat: r.processingFormat, frameCapacity: AVAudioFrameCount(r.length))!; try r.read(into: y)
        #expect(abs(Double(r.length) - 96000) < 1100)
        let on = (0..<Int(y.frameLength)).filter { abs(y.floatChannelData![0][$0]) > 0.25 }.map { Double($0) / 16000 }, second = on.filter { $0 > 3 }
        // Pieces blur an edge by up to half their length, so this allows 25 ms of the recording: 50 in the copy.
        #expect(abs(on.first! - 1.0) < 0.05 && abs(second.first! - 4.0) < 0.05 && abs(second.last! - 4.6) < 0.05)
    }
    @Test func noSliverOfADeletedWordStays() {
        var c = clip("You never finish your videos."); let r = FrameRate(num: 30, den: 1)
        for (i, t) in [0.0, 0.215, 0.482, 0.705, 0.95].enumerated() { c.words[i].start = t; c.words[i].end = [0.215, 0.482, 0.705, 0.95, 1.4][i] }
        c.levels = [Float](repeating: -20, count: 300); for i in 27...33 { c.levels[i] = -45 }   // the quiet "v" inside "never" is not where it starts
        let s = CutBuilder.gap(words: 1..<2, clip: c, rate: r)
        #expect(abs(s.start - 0.215) < 0.03 && abs(s.end - 0.482) < 0.03)
    }
    @Test func warnsWhenTakesDisagree() {
        let (c, _, _) = plan(clip("You can use forty litres a week. | You can use sixty litres a week. | Goodbye now friends."), .tight)
        #expect(c.removals.first { $0.kind == .retake }?.risk != nil)
    }
    @Test func warnsWhenADroppedLineQualifiesAKeptOne() {
        let c = clip("This works everywhere. | But only on weekdays. | Call us soon."), s = Script.sentences([c])
        var p = Planner.rules(s)[0]; p.dropLines[1] = .init(.tangent, "x")
        #expect(CutBuilder.build(p, project: Project(clips: [c]), sentences: s).removals.first { $0.kind == .tangent }?.risk != nil)
    }
}

struct EditTests {
    let r = FrameRate(num: 30, den: 1)
    func cut() -> (Cut, SourceClip) {
        let c = SourceClip(path: "/a", name: "a", duration: 30)
        return (Cut(kind: .story, segments: [Segment(source: c.id, start: 2, end: 6), Segment(source: c.id, start: 10, end: 14)]), c)
    }
    @Test func splitKeepsLength() { var (c, _) = cut(); let a = c.split(at: 1.01, rate: r); #expect(a); #expect(c.segments.count == 3); #expect(abs(c.duration - 8) < 1e-9); let b = c.split(at: 0, rate: r), d = c.split(at: 99, rate: r); #expect(!b && !d) }
    @Test func trimStopsAtTheFootageAndOneFrame() {
        var (c, s) = cut(); let id = c.segments[0].id
        c.trim(id, edge: .head, by: -5, clip: s, rate: r); #expect(c.segments[0].start == 0)
        c.trim(id, edge: .tail, by: 99, clip: s, rate: r); #expect(c.segments[0].end <= 30)
        c.trim(id, edge: .tail, by: -99, clip: s, rate: r); #expect(r.frames(c.segments[0].length) == 1)
    }
    @Test func removeThenRestoreIsTheSame() {
        var (c, s) = cut(); let was = c.segments.map(\.span)
        c.remove(source: s.id, span: TimeSpan(3, 4), rate: r); #expect(c.segments.count == 3); #expect(abs(c.duration - 7) < 1e-9)
        c.restore(source: s.id, span: TimeSpan(3, 4), rate: r); #expect(c.segments.map(\.span) == was)
    }
    @Test func restoreFillsAGapAndMerges() { var (c, s) = cut(); c.restore(source: s.id, span: TimeSpan(6, 10), rate: r); #expect(c.segments.map(\.span) == [TimeSpan(2, 14)]) }
    @Test func restoreAfterDeletingEverything() { var (c, s) = cut(); c.segments = []; c.restore(source: s.id, span: TimeSpan(1, 2), rate: r); #expect(c.duration == 1) }
    @Test func moveBothWays() {
        var (c, s) = cut(); c.segments.append(Segment(source: s.id, start: 20, end: 21)); let i = c.segments.map(\.id)
        c.move(i[0], toSlot: 2); #expect(c.segments.map(\.id) == [i[1], i[0], i[2]]); c.move(i[0], toSlot: 0); #expect(c.segments.map(\.id) == i)
    }
    @Test func randomEditsStayValid() {
        let s = SourceClip(path: "/a", name: "a", duration: 60), r = FrameRate(num: 30000, den: 1001)
        var g = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            var c = Cut(kind: .tight, segments: [Segment(source: s.id, start: 0, end: r.snap(50))])
            for _ in 0..<40 {
                let a = Double.random(in: 0..<58, using: &g), span = TimeSpan(a, a + .random(in: 0.05..<2, using: &g))
                switch Int.random(in: 0..<9, using: &g) {
                case 0: c.split(at: .random(in: 0...max(0.1, c.duration), using: &g), rate: r)
                case 1: c.remove(source: s.id, span: span, rate: r)
                case 2: c.restore(source: s.id, span: span, rate: r); #expect(c.missing(source: s.id, span: TimeSpan(r.snap(span.start), r.snap(span.end))).allSatisfy { $0.length <= r.frame * 1.01 })
                case 3: if let x = c.segments.randomElement() { c.trim(x.id, edge: Bool.random() ? .head : .tail, by: a - 29, clip: s, rate: r) }
                case 4: if let x = c.segments.randomElement() { c.setSpeed(x.id, [0.5, 1, 1.5, 2, 3.3].randomElement()!, rate: r) }
                case 5: if let i = c.segments.indices.randomElement(), c.segments[i].freeze == 0 { c.segments[i].reversed.toggle() }
                case 6: c.freeze(at: .random(in: 0...max(0.1, c.duration), using: &g), for: 1, rate: r)
                case 7: _ = c.duplicate(Set(c.segments.prefix(1).map(\.id)))
                default: if let x = c.segments.randomElement() { c.move(x.id, toSlot: .random(in: 0...c.segments.count, using: &g)) }
                }
                #expect(c.segments.allSatisfy { $0.start >= 0 && $0.end <= 60.001 && r.frames($0.length) >= 1 && abs($0.length * r.fps - Double(r.frames($0.length))) < 1e-4 })
                #expect(Set(c.segments.map(\.id)).count == c.segments.count)
            }
        }
    }
}

struct LayerTests {
    let r = FrameRate(num: 30, den: 1)
    let s = SourceClip(path: "/a", name: "a", duration: 30)
    func cut() -> Cut { Cut(kind: .story, segments: [Segment(source: s.id, start: 2, end: 6), Segment(source: s.id, start: 10, end: 14)]) }

    @Test func saysWhenALongSilentStretchIsLeftOut() {
        var s = SourceClip(path: "/a", name: "a.mov", duration: 90); s.words = [Word("Hello", 70, 70.5), Word("there.", 70.6, 71)]
        var p = Project(); p.clips = [s]
        let c = Cut(kind: .story, segments: [Segment(source: s.id, start: 69.8, end: 71.4)])
        let n = Reviewer.check(c, project: p).filter { $0.kind == .leftOut }
        #expect(n.count == 2); #expect(n.first?.text.contains("0:00 to 1:10 of a.mov") == true)
        #expect(Reviewer.check(Cut(kind: .story, segments: [Segment(source: s.id, start: 0, end: 90)]), project: p).allSatisfy { $0.kind != .leftOut })
    }
    @Test func lowerThirdsKeepClearOfCaptions() {
        var c = cut(); var t = Item(kind: .title, at: 0, length: 2, lane: 1), moved = t
        t.title = TitleText("Name", style: .lowerThird); t.look[.y] = TitleText.lowerThirdHeight(c.captions)
        moved.id = UUID(); moved.title = t.title; moved.look[.y] = 0.2; c.items = [t, moved]
        c.captions.on = true; #expect(c.items[0].look[.y] > t.look[.y] + 0.1); #expect(c.items[1].look[.y] == 0.2)
        c.captions.height = 0.24; #expect(abs(c.items[0].look[.y] + 0.06) < 1e-9)
        c.captions.on = false; #expect(c.items[0].look[.y] == t.look[.y])
    }
    @Test func speedChangesLengthNotFootage() {
        var c = cut(); let id = c.segments[0].id
        c.setSpeed(id, 2, rate: r); #expect(abs(c.duration - 6) < 1e-9); #expect(c.segments[0].span == TimeSpan(2, 6))
        #expect(abs(c.timelineTime(source: s.id, at: 4)! - 1) < 1e-9)
        c.split(at: 1, rate: r); #expect(abs(c.segments[0].end - 4) < 1e-9); #expect(abs(c.duration - 6) < 1e-9)
        c.setSpeed(id, 1, rate: r); #expect(c.segments[0].speed == 1)
    }
    @Test func reversedPiecesSplitAndTrimFromTheRightEnd() {
        var c = cut(); c.segments[0].reversed = true
        c.split(at: 1, rate: r); #expect(c.segments[0].span == TimeSpan(5, 6)); #expect(c.segments[1].span == TimeSpan(2, 5))
        c.trim(c.segments[0].id, edge: .head, by: 0.5, clip: s, rate: r); #expect(c.segments[0].span == TimeSpan(5, 5.5))
    }
    @Test func freezeAddsExactlyItsLength() { var c = cut(); let ok = c.freeze(at: 1, for: 2, rate: r); #expect(ok); #expect(c.segments.count == 4); #expect(abs(c.duration - 10) < 1e-9); #expect(c.segments[1].freeze == 2 && c.segments[1].start == 3) }
    @Test func titlesFollowTheirMoment() {
        var c = cut(); var t = Item(kind: .title, at: 5, length: 1); t.title = TitleText("x"); c.place(t)
        var music = Item(kind: .audio, source: s.id, at: 5, length: 1); music.pinned = true; c.place(music); c.markers = [Marker(time: 5)]
        let old = c; c.remove(source: s.id, span: TimeSpan(2, 4), rate: r); c.follow(from: old)
        #expect(abs(c.items[0].at - 3) < 1e-6); #expect(c.items[1].at == 5); #expect(abs(c.markers[0].time - 3) < 1e-6)
        let mid = c; c.move(c.segments[1].id, toSlot: 0); c.follow(from: mid); #expect(abs(c.items[0].at - 1) < 1e-6)
    }
    @Test func titlesStayOnTheirCopyOfRepeatedFootage() {
        // The same ten seconds twice, with a title over the second copy.
        func twice() -> Cut { var c = Cut(kind: .story, segments: [Segment(source: s.id, start: 0, end: 10), Segment(source: s.id, start: 0, end: 10)]); var t = Item(kind: .title, at: 18, length: 1); t.title = TitleText("x"); c.place(t); c.markers = [Marker(time: 18)]; return c }
        var c = twice(); let before = c; c.split(at: 15, rate: r); c.follow(from: before); #expect(abs(c.items[0].at - 18) < 1e-6 && abs(c.markers[0].time - 18) < 1e-6)
        c = twice(); let was = c; c.trim(c.segments[1].id, edge: .tail, by: -5, clip: s, rate: r); c.follow(from: was); #expect(c.items[0].at >= 15 - 1e-6)
        // Merging pieces back together keeps the moment too.
        c = cut(); var t = Item(kind: .title, at: 5, length: 1); t.title = TitleText("x"); c.place(t); let apart = c
        c.restore(source: s.id, span: TimeSpan(6, 10), rate: r); c.follow(from: apart); #expect(abs(c.items[0].at - 9) < 1e-6)
    }
    @Test func slowingAnOverlayKeepsItsLaneClear() {
        var c = cut(); c.items = [Item(kind: .audio, source: s.id, at: 0, length: 2), Item(kind: .audio, source: s.id, at: 2, length: 2)]
        c.setSpeed(c.items[0].id, 0.5, rate: r)
        #expect(c.items[0].length == 4 && c.items[0].lane != c.items[1].lane)
    }
    @Test func nothingSharesALane() {
        var c = cut(); for at in [0.0, 0.5, 1, 1.5, 4] { c.place(Item(kind: .title, at: at, length: 1)) }
        for a in c.items { for b in c.items where a.id != b.id && a.lane == b.lane { #expect(a.end <= b.at + 1e-6 || b.end <= a.at + 1e-6) } }
        #expect(c.items.last!.lane == 1)
    }
    @Test func itemTrimStopsAtTheFootage() {
        var c = cut(); let id = c.place(Item(kind: .audio, source: s.id, start: 1, at: 3, length: 5))
        c.trimItem(id, edge: .head, by: -9, clip: s, rate: r); #expect(c.items[0].at == 2 && c.items[0].start == 0 && c.items[0].length == 6)
        c.trimItem(id, edge: .tail, by: 99, clip: s, rate: r); #expect(abs(c.items[0].length - 30) < 0.04)
        c.trimItem(id, edge: .tail, by: -99, clip: s, rate: r); #expect(r.frames(c.items[0].length) == 1)
    }
    @Test func animationSurvivesASplit() {
        var c = cut(); c.segments[0].look.setKey(.scale, at: 0, 1); c.segments[0].look.setKey(.scale, at: 4, 2)
        let before = c.segments[0].look.value(.scale, at: 3); c.split(at: 2, rate: r)
        #expect(abs(c.segments[1].look.value(.scale, at: 2) - 2) < 1e-9); #expect(before > 1.5 && c.segments[1].look.value(.scale, at: 0) == 1.5)
    }
    @Test func detachKeepsSoundInPlace() { var c = cut(); let id = c.detachSound(c.segments[1].id)!; let i = c.items.first { $0.id == id }!; #expect(i.at == 4 && i.start == 10 && i.length == 4 && c.segments[1].muted) }
    @Test func sliceKeepsWhatsInside() {
        var c = cut(); var t = Item(kind: .title, at: 3, length: 2); t.title = TitleText("x"); c.place(t)
        let x = c.slice(3.5, 6, rate: r); #expect(abs(x.duration - 2.5) < 1e-6); #expect(x.items.count == 1 && x.items[0].at == 0 && abs(x.items[0].length - 1.5) < 1e-6)
    }
    @Test func badNumbersAreRefused() { var l = Look(); l[.scale] = .nan; #expect(l[.scale] == 1); l[.scale] = 1e9; #expect(l[.scale] == 5); l.setKey(.x, at: .infinity, 1); #expect(l.keys.isEmpty) }
}

struct ProjectTests {
    @Test func opensProjectsFromTheFirstVersion() throws {
        let a = UUID(), k = UUID()
        let j = """
        {"version":1,"clips":[{"id":"\(a)","path":"/x.mp4","name":"x.mp4","duration":10,"rate":{"num":30,"den":1},"hasVideo":true,"hasAudio":true,"width":1920,"height":1080,"words":[{"text":"Hi.","start":1,"end":2}],"levels":[-20]}],
        "cuts":[{"id":"\(k)","kind":"story","segments":[{"id":"\(UUID())","source":"\(a)","start":0,"end":5,"volumeDB":-3}],"removals":[],"notes":[],"reviewLog":[]}]}
        """
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).maniaic"); defer { try? FileManager.default.removeItem(at: u) }
        try Data(j.utf8).write(to: u)
        let p = try Project.load(u); #expect(p.cuts[0].segments[0].speed == 1 && p.cuts[0].segments[0].volumeDB == -3 && p.cuts[0].duration == 5 && p.cuts[0].items.isEmpty)
        var q = p; q.cuts[0].segments[0].look[.scale] = 2; q.cuts[0].mixer["voice"] = Channel(); q.faces[a] = []; try q.save(to: u); #expect(try Project.load(u) == q)
    }
    @Test func spellingFixesKeepTimesAndWhatWasHeard() {
        var c = clip("We met Elmonus today."); let a = c.words[2].start, b = c.words[2].end
        c.correct(2..<3, to: "L minus"); #expect(c.words.map(\.text) == ["We", "met", "L", "minus", "today."]); #expect(c.words[2].start == a && abs(c.words[3].end - b) < 1e-9)
        #expect(c.words[2].heard == "Elmonus" && c.words[3].heard == "")
    }
    @Test func shortsStartAndEndOnWholeLines() throws {
        let c = clip(["What makes bread rise in a cold kitchen on winter mornings?", "Salt slows yeast down, which gives flour time to build flavour.", "Water temperature matters more than any fancy oven you could buy.", "Steam keeps the crust soft long enough for a proper bloom.", "Why do bakers fold dough instead of kneading it forever?", "Folding traps air pockets while strengthening gluten without tearing anything.", "Rye behaves differently because its starch holds far more liquid.", "Scales beat cups every single time you measure ingredients.", "How long should a loaf rest before anybody slices it?", "Patience wins here, since crumbs keep setting for an hour."].joined(separator: " | ")), s = Script.sentences([c])
        let p = Project(clips: [c], cuts: Planner.rules(s).map { CutBuilder.build($0, project: Project(clips: [c]), sentences: s) }), base = p.cuts.first { $0.kind == .story }!
        let k = Shorts.find(s, in: base); #expect(!k.isEmpty)
        for x in k { let made = try Shorts.build(x, from: base, sentences: s, project: p), w = made.spokenWords(p); #expect(made.duration > 8 && made.duration < 55 && made.canvas.shape == .tall && made.captions.on); #expect(s.contains { $0.text.hasPrefix(w.first!.word.text + " ") } && [".", "?"].contains(String(w.last!.word.text.suffix(1)))) }
    }
}

struct ToolTests {
    func file() throws -> (String, Project) {
        let c = clip("One two three four. | Five six seven eight. | Nine ten eleven twelve."), s = Script.sentences([c])
        var p = Project(clips: [c]); p.cuts = Planner.rules(s).map { CutBuilder.build($0, project: p, sentences: s) }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).maniaic"); try p.save(to: u); return (u.path, p)
    }
    func text(_ r: Toolbox.Reply) -> String { if case .text(let t) = r { t } else { "" } }
    @Test func editsAndUndo() async throws {
        let (f, p) = try file(), b = Toolbox(); defer { try? FileManager.default.removeItem(atPath: f) }
        _ = try await b.call("edit_script", ["project": f, "cut_lines": [1]])
        #expect(try text(await b.call("get_script", ["project": f])).contains("[1] OUT Five"))
        _ = try await b.call("add_title", ["project": f, "text": "Hello", "time": 0, "seconds": 2])
        #expect(try text(await b.call("get_timeline", ["project": f])).contains("title “Hello”"))
        _ = try await b.call("undo", ["project": f]); _ = try await b.call("undo", ["project": f]); #expect(try Project.load(URL(fileURLWithPath: f)) == p)
    }
    @Test func titlesFillTheAreaDrawnForThem() async throws {
        let (f, _) = try file(), b = Toolbox(), u = URL(fileURLWithPath: f); defer { try? FileManager.default.removeItem(atPath: f) }
        _ = try await b.call("add_title", ["project": f, "text": "THE GATE", "time": 0, "seconds": 2, "y": 0.3])
        func now() throws -> Item { try #require(Project.load(u).cuts.first { !$0.items.isEmpty }).items[0] }
        /// Where the tools say the words are: left, right, bottom, top.
        func spot(_ t: String) throws -> [Double] { try #require(t.firstMatch(of: #/fills (-?[\d.]+) to ([\d.]+) across and (-?[\d.]+) to ([\d.]+) up/#).map { [$0.1, $0.2, $0.3, $0.4].compactMap { Double($0) } }) }
        let was = try now(), id = String(was.id.uuidString.prefix(8)).lowercased(), list = try text(await b.call("get_timeline", ["project": f])), old = try spot(list)
        #expect(list.contains("letter size 0.110"))
        for (l, r, d, t) in [(0.1, 0.9, 0.1, 0.5), (0.19, 0.81, 0.32, 0.6), (0.3, 0.7, 0.05, 0.12)] {
            let at = try spot(text(await b.call("set_title", ["project": f, "id": id, "area": ["left": l, "right": r, "bottom": d, "top": t]])))
            #expect(at[0] >= l - 0.011 && at[1] <= r + 0.011 && at[2] >= d - 0.011 && at[3] <= t + 0.011, "stays inside")
            #expect(at[1] - at[0] > (r - l) * 0.9 || at[3] - at[2] > (t - d) * 0.9, "as big as it can be. Titles wrap at 86% of the frame, so a very wide area is never quite filled")
            #expect(abs(at[0] + at[1] - l - r) < 0.025 && abs(at[2] + at[3] - d - t) < 0.025, "in the middle")
            if t > 0.2 { #expect(try now().title!.size > was.title!.size && at[1] - at[0] > old[1] - old[0]) }
        }
        _ = try await b.call("set_title", ["project": f, "id": id, "x": 0.1, "y": -0.2]); #expect(try now().look[.x] == 0.1 && now().look[.y] == -0.2)
        await #expect(throws: ManiaicError.self) { _ = try await b.call("set_title", ["project": f, "id": id, "area": ["left": 0.9, "right": 0.1, "bottom": 0.1, "top": 0.5]]) }
    }
    @Test func undoLeavesEditsMadeElsewhereAlone() async throws {
        let (f, _) = try file(), b = Toolbox(), u = URL(fileURLWithPath: f); defer { try? FileManager.default.removeItem(atPath: f) }
        _ = try await b.call("add_title", ["project": f, "text": "Hello", "time": 0, "seconds": 2])
        var p = try Project.load(u); p.cuts[0].markers = [Marker(time: 1)]; try p.save(to: u)
        await #expect(throws: ManiaicError.self) { _ = try await b.call("undo", ["project": f]) }
        #expect(try Project.load(u) == p)
    }
    @Test func scopedModeCantReachOtherFiles() async throws {
        let (f, p) = try file(), (g, _) = try file(), b = Toolbox(only: f, cut: p.cuts[1].id); defer { for x in [f, g] { try? FileManager.default.removeItem(atPath: x) } }
        #expect(!b.tools.contains { ["export", "add_media", "create_project", "list_projects", "view_frame"].contains($0.name) })
        await #expect(throws: ManiaicError.self) { _ = try await b.call("export", ["path": "/tmp/x.mp4", "format": "hd"]) }
        let was = try Data(contentsOf: URL(fileURLWithPath: g))
        _ = try await b.call("add_title", ["project": g, "cut": "tight", "text": "Hi", "time": 0, "seconds": 1])
        #expect(try Data(contentsOf: URL(fileURLWithPath: g)) == was); let q = try Project.load(URL(fileURLWithPath: f)); #expect(q.cuts[1].items.count == 1 && q.cuts[0].items.isEmpty)
    }
    @Test func badCallsExplainThemselvesAndChangeNothing() async throws {
        let (f, _) = try file(), b = Toolbox(), was = try Data(contentsOf: URL(fileURLWithPath: f)); defer { try? FileManager.default.removeItem(atPath: f) }
        for (n, a) in [("trim", ["id": "zzzz", "edge": "head", "seconds": 1]), ("split", ["time": 999]), ("set_clip", ["ids": ["all"], "settings": ["zoom": 2]]), ("edit_script", ["cut_lines": [0, 1, 2]]), ("set_canvas", ["shape": "round"]), ("cut_words", ["line": 0, "words": "nope"]), ("set_mixer", ["channel": "drums"]), ("nothing", [:])] as [(String, [String: Any])] {
            var a = a; a["project"] = f; await #expect(throws: ManiaicError.self, "\(n)") { _ = try await b.call(n, a) }
        }
        #expect(try Data(contentsOf: URL(fileURLWithPath: f)) == was)
    }
}

struct PlannerTests {
    let c = clip("One two three four. | Five six seven eight. | Nine ten eleven twelve.")
    func reply(_ j: String) throws -> Planner.Reply { try JSONDecoder().decode(Planner.Reply.self, from: Data(j.utf8)) }
    @Test func ignoresLinesThatDontExist() throws {
        let s = Script.sentences([c])
        let p = try Planner.validate(reply(#"{"cuts":[{"kind":"tight","opening":77,"drop":[{"line":1,"kind":"retake","reason":"r","usedInstead":99},{"line":500,"kind":"tangent","reason":"r"}]}]}"#), sentences: s, prefs: Preferences(), kinds: [.tight], base: nil)[0]
        #expect(Array(p.dropLines.keys) == [1]); #expect(p.opening == nil); #expect(p.dropLines[1]?.usedInstead == nil)
    }
    @Test func refusesAnEmptyCut() throws {
        let r = try reply(#"{"cuts":[{"kind":"tight","opening":-1,"drop":[{"line":0,"kind":"tangent","reason":""},{"line":1,"kind":"tangent","reason":""},{"line":2,"kind":"tangent","reason":""}]}]}"#)
        #expect(throws: ManiaicError.self) { try Planner.validate(r, sentences: Script.sentences([c]), prefs: Preferences(), kinds: [.tight], base: nil) }
    }
    @Test func movesTheOpeningLine() {
        let s = Script.sentences([c]); var p = EditPlan(kind: .story, pause: 0.4); p.opening = 2
        let pr = Project(clips: [c])
        #expect(said(CutBuilder.build(p, project: pr, sentences: s), pr) == "Nine ten eleven twelve. One two three four. Five six seven eight.")
    }
    @Test func learnsAfterThreeAndForgets() {
        var p = Preferences(); let got = (0..<3).map { _ in p.notePutBack(.pause) }; #expect(got == [nil, nil, .longerPauses])
        #expect(p.pauseScale > 1); p.forget(.longerPauses); #expect(p.pauseScale == 1)
    }
}

struct ExportTests {
    @Test func namesAreEscaped() throws {
        var c = clip("Hello there my friend."); c.name = "a & <b>.mov"; c.path = "/tmp/a & <b>.mov"
        let (cut, p, _) = plan(c, .tight)
        for x in [Exporter.fcpxml(cut, project: p, title: "T & \"Q\""), Exporter.premiereXML(cut, project: p, title: "T & <Q>")] { _ = try XMLDocument(xmlString: x) }
    }
    @Test func frameRates() { #expect(FrameRate(approx: 29.97) == FrameRate(num: 30000, den: 1001)); #expect(FrameRate(approx: 25) == FrameRate(num: 25, den: 1)); #expect(FrameRate(approx: 0).fps == 30) }
}
