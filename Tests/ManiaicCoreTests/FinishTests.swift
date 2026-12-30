import CoreImage
import Foundation
import Testing
@testable import ManiaicCore

private let r = FrameRate(num: 30, den: 1)
private func source(_ d: Double = 60) -> SourceClip { SourceClip(path: "/x.mov", name: "x.mov", duration: d, rate: r, width: 1920, height: 1080) }
private func whole(_ v: Double) -> Bool { abs(v * 30 - (v * 30).rounded()) < 1e-6 }

struct RampTests {
    let s = source()
    func cut() -> Cut { Cut(kind: .story, segments: [Segment(source: s.id, start: 10, end: 16)]) }
    @Test func offsetsGoBothWays() {
        var c = cut(); c.setRamp(c.segments[0].id, from: 1, to: 3, rate: r)
        var p = c.segments[0]; #expect(abs(p.length - 3) < 0.02 && whole(p.length))
        for rev in [false, true] { p.reversed = rev; for o in stride(from: 0, through: p.length, by: 0.1) { #expect(abs(p.offset(of: p.source(at: o)) - o) < 1e-6) } }
        #expect(abs(p.source(at: 0) - 16) < 1e-6 && abs(p.source(at: p.length) - 10) < 1e-6)
    }
    @Test func splitKeepsThePace() {
        var c = cut(); c.setRamp(c.segments[0].id, from: 0.5, to: 2, rate: r); let was = c.segments[0], l = c.duration
        c.split(at: 1, rate: r); let (a, b) = (c.segments[0], c.segments[1])
        #expect(abs(c.duration - l) < 1e-6 && abs(a.length - 1) < 1e-6); #expect(abs(a.rampTo! - b.speed) < 1e-9 && b.rampTo == was.rampTo)
        #expect(abs(a.source(at: 0.5) - was.source(at: 0.5)) < 1e-6 && abs(b.source(at: 0.5) - was.source(at: 1.5)) < 1e-6)
    }
    @Test func trimmingAndCuttingWordsStayOnFrames() {
        var c = cut(); let id = c.segments[0].id; c.setRamp(id, from: 1, to: 2, rate: r)
        c.trim(id, edge: .tail, by: -0.5, clip: s, rate: r); #expect(whole(c.duration)); c.trim(id, edge: .head, by: 0.3, clip: s, rate: r); #expect(whole(c.duration))
        c.trim(id, edge: .tail, by: 500, clip: s, rate: r); #expect(c.segments[0].end <= 60.001 && whole(c.duration))
        c.remove(source: s.id, span: TimeSpan(13, 14), rate: r); #expect(c.segments.count == 2 && c.segments.allSatisfy { whole($0.length) } && !c.covers(s.id, 13.5))
        c.setSpeed(c.segments[0].id, 1, rate: r); #expect(c.segments[0].rampTo == nil)
    }
    @Test func middleEases() { var c = cut(); let ok = c.rampMiddle(c.segments[0].id, to: 0.25, rate: r); #expect(ok && c.segments.count == 3 && c.duration > 9); #expect(c.segments[1].speed < 0.27 && c.segments[1].rampTo == nil && c.segments[2].rampTo != nil) }
}

struct TrimModeTests {
    let s = source()
    var p: Project { Project(clips: [s]) }
    func cut() -> Cut { Cut(kind: .story, segments: [Segment(source: s.id, start: 0, end: 4), Segment(source: s.id, start: 10, end: 14), Segment(source: s.id, start: 20, end: 24)]) }
    @Test func rollMovesOnlyTheJoin() {
        var c = cut(); c.roll(c.segments[1].id, by: 1, project: p); #expect(c.duration == 12 && c.segments[0].end == 5 && c.segments[1].start == 11 && c.segments[2].start == 20)
        c.roll(c.segments[1].id, by: 99, project: p); #expect(abs(c.duration - 12) < 1e-9 && c.segments[1].length > 0)
        var d = cut(); d.roll(d.segments[1].id, by: -99, project: p); #expect(abs(d.duration - 12) < 1e-9 && d.segments[0].length > 0 && d.segments[1].start >= 0)
    }
    @Test func slipKeepsPlaceAndLength() { var c = cut(); c.slip(c.segments[0].id, by: -3, project: p); #expect(c.segments[0].start == 0); c.slip(c.segments[1].id, by: 2, project: p); #expect(c.segments[1].start == 12 && c.duration == 12); c.slip(c.segments[1].id, by: 999, project: p); #expect(c.segments[1].end == 60) }
    @Test func slideMovesBetweenNeighbours() { var c = cut(); c.slide(c.segments[1].id, by: 1, project: p); #expect(c.duration == 12 && c.placed[1].at == 5 && c.segments[1].start == 10 && c.segments[2].start == 21) }
    @Test func earlySoundMovesWordsNotPictures() {
        var c = cut(); var w = s; w.words = [Word("late", 3.6, 3.9), Word("early", 9.5, 9.9), Word("mid", 11, 11.5)]; let q = Project(clips: [w])
        #expect(c.spokenWords(q).map(\.word.text) == ["late", "mid"])
        c.segments[1].lead = 1; #expect(c.lead(1) == 1 && c.duration == 12); #expect(c.soundSpan(0) == TimeSpan(0, 3) && c.soundSpan(1) == TimeSpan(-1, 4))
        let x = c.spokenWords(q); #expect(x.map(\.word.text) == ["early", "mid"] && abs(x[0].word.start - 3.5) < 1e-9)
        c.segments[1].lead = -1; #expect(c.soundSpan(0) == TimeSpan(0, 5) && c.soundSpan(1) == TimeSpan(1, 4)); c.segments[1].lead = 50; #expect(c.lead(1) == 2)
    }
    @Test func adoptBringsOneStretchAcross() {
        var a = cut(); let b = Cut(kind: .tight, segments: [Segment(source: s.id, start: 10, end: 11), Segment(source: s.id, start: 13, end: 14)])
        let took = a.adopt(s.id, TimeSpan(10, 14), from: b, rate: r); #expect(took && a.segments.map(\.start) == [0, 10, 13, 20] && a.duration == 10)
        let none = a.adopt(s.id, TimeSpan(40, 44), from: b, rate: r); #expect(!none && a.duration == 10)
    }
}

struct GradeTests {
    func pixel(_ i: CIImage) -> [Int] { var p = [UInt8](repeating: 0, count: 4); Renderer.ctx.render(i, toBitmap: &p, rowBytes: 4, bounds: CGRect(x: 2, y: 2, width: 1, height: 1), format: .RGBA8, colorSpace: Grading.srgb); return p.map(Int.init) }
    func flat(_ r: Double, _ g: Double, _ b: Double) -> CIImage { CIImage(color: CIColor(red: r, green: g, blue: b, colorSpace: Grading.srgb)!).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8)) }
    @Test func curvesPassThroughTheirPoints() { var g = Grade(); g.curves[.all] = [.init(0, 0), .init(0.5, 0.7), .init(1, 1)]; #expect(abs(g.curve(.all, 0.5) - 0.7) < 1e-9 && g.curve(.red, 0.3) == 0.3); let v = (0...100).map { g.curve(.all, Double($0) / 100) }; #expect(zip(v, v.dropFirst()).allSatisfy { $0 <= $1 + 1e-9 }) }
    @Test func gradingChangesTheRightThing() {
        let gray = flat(0.5, 0.5, 0.5); #expect(pixel(Grading.grade(gray, Grade())) == pixel(gray))
        var g = Grade(); g.curves[.red] = [.init(0, 0), .init(1, 0)]; let p = pixel(Grading.grade(gray, g)); #expect(p[0] < 3 && abs(p[1] - 128) < 4)
        var w = Grade(); w.mids = .init(x: 1); let q = pixel(Grading.grade(gray, w)); #expect(q[0] > q[1] + 20 && q[0] > q[2] + 20)
    }
    @Test func readsCubeFiles() throws {
        let u = Analysis.tempFile("cube"); defer { try? FileManager.default.removeItem(at: u) }
        var t = "TITLE \"swap\"\nLUT_3D_SIZE 2\n"; for b in 0...1 { for g in 0...1 { for r in 0...1 { t += "\(b) \(g) \(r)\n" } } }; try t.write(to: u, atomically: true, encoding: .utf8)   // swaps red and blue
        let p = pixel(Grading.lut(flat(1, 0, 0), LUT(u.path))); #expect(p[0] < 5 && p[2] > 250); let h = pixel(Grading.lut(flat(1, 0, 0), LUT(u.path, strength: 0))); #expect(h[0] > 250)
        try "LUT_3D_SIZE 9\n0 0 0\n".write(to: u, atomically: true, encoding: .utf8); #expect(throws: ManiaicError.self) { try Grading.read(u) }
    }
    @Test func masksKeepWhatTheyShould() {
        let box = CGRect(x: 0, y: 0, width: 100, height: 100); func at(_ m: Mask, _ x: Double, _ y: Double) -> Int { var p = [UInt8](repeating: 0, count: 4); Renderer.ctx.render(Grading.mask(m, in: box), toBitmap: &p, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8, colorSpace: Grading.srgb); return Int(p[0]) }
        for s in [Mask.Shape.oval, .box] { let m = Mask(s); #expect(at(m, 50, 50) > 250 && at(m, 3, 3) < 5); var n = m; n.inverted = true; #expect(at(n, 50, 50) < 5 && at(n, 3, 3) > 250) }
        #expect(at(Mask(.split), 50, 90) > 250 && at(Mask(.split), 50, 10) < 5)
    }
}

struct RhythmTests {
    @Test func findsASteadyBeat() {
        let fps = 86.13; var o = [Float](repeating: 0.05, count: Int(fps * 20)); for i in o.indices { o[i] += Float.random(in: 0...0.2) }
        for k in 0..<39 { let at = 0.3 + Double(k) * 0.5; o[Int(at * fps)] += 4 }
        let b = Beat.track(o, fps: fps); #expect(b.count >= 36); let gaps = zip(b, b.dropFirst()).map { $1 - $0 }; #expect(gaps.allSatisfy { abs($0 - 0.5) < 0.04 })
        #expect(Beat.track([Float](repeating: 0.1, count: 2000), fps: fps).isEmpty)
    }
    @Test func linesUpTwoRecordings() {
        var g = SystemRandomNumberGenerator(); let base = (0..<6000).map { _ in Float.random(in: -50 ... -10, using: &g) }
        var a = source(), b = source(); a.levels = Array(base[0..<5000]); b.levels = base[730..<6000].map { $0 - 6 + Float.random(in: -3...3, using: &g) }
        #expect(abs(Sync.offset(a, b)! - 7.3) < 0.021); #expect(abs(Sync.offset(b, a)! + 7.3) < 0.021)
        b.levels = (0..<5000).map { _ in Float.random(in: -50 ... -10, using: &g) }; #expect(Sync.offset(a, b) == nil)
    }
    @Test func joinsLandOnBeats() {
        let s = source(), p = Project(clips: [s]); var c = Cut(kind: .story, segments: (0..<4).map { Segment(source: s.id, start: Double($0) * 12, end: Double($0) * 12 + 3.2) })
        let beats = stride(from: 0.0, to: 20, by: 0.5).map { $0 }; let n = c.cutToBeat(beats, project: p); #expect(n == 3)
        for x in c.placed.dropLast() { #expect(beats.contains { abs($0 - x.end) < 0.02 }) }
    }
    @Test func montageUsesEveryClipOnTheBeat() {
        let v = (0..<3).map { n in SourceClip(path: "/\(n).mov", name: "\(n)", duration: 20, rate: r, width: 1920, height: 1080) }, m = SourceClip(path: "/m.m4a", name: "m", duration: 12, hasVideo: false)
        let c = Cut.montage(v, music: m, beats: (0..<24).map { Double($0) * 0.5 }, project: Project(clips: v + [m]))!
        #expect(Set(c.segments.map(\.source)).count == 3 && c.segments.allSatisfy { abs($0.length - 2) < 0.04 && $0.muted && $0.end <= 20 } && c.items.count == 1)
        for x in v { let own = c.segments.filter { $0.source == x.id }.sorted { $0.start < $1.start }; #expect(zip(own, own.dropFirst()).allSatisfy { $0.end <= $1.start + 1e-6 }) }
    }
}

struct WordingTests {
    func project(_ t: String) -> Project { var c = source(); c.words = t.split(separator: " ").enumerated().map { Word(String($1), Double($0) * 0.4 + 1, Double($0) * 0.4 + 1.3) }; var p = Project(clips: [c]); p.cuts = [Cut(kind: .story, segments: [Segment(source: c.id, start: 0, end: 60)])]; return p }
    @Test func replaceKeepsPunctuationAndCapitals() {
        var p = project("Cube are nets is great. I love cube are nets, really."); #expect(p.find("cube are nets").count == 2)
        let n = p.replace("cube are nets", with: "kubernetes"), m = p.replace("missing", with: "x"); #expect(n == 2 && m == 0); #expect(p.clips[0].words.map(\.text).joined(separator: " ") == "Kubernetes is great. I love kubernetes, really.")
    }
    @Test func speakersNameThemselvesOnce() {
        var p = project("Hello there friend. Hi you too."); let id = p.clips[0].id; p.setSpeaker("Ana", clip: id, words: 0..<3); p.setSpeaker("Bo", clip: id, words: 3..<6); #expect(p.speakers == ["Ana", "Bo"])
        var c = p.cuts[0]; let a = c.nameSpeakers(p), b = c.nameSpeakers(p); #expect(a == 2 && b == 0); p.renameSpeaker("Bo", to: "Ben"); #expect(p.speakers == ["Ana", "Ben"])
        #expect(CaptionMaker.lines(c, project: p, maxCharacters: 99).count == 2)
    }
    @Test func translatedCaptionsKeepTheirSentencesTime() {
        var p = project("Good morning everyone. See you soon."); p.translations["es"] = ["Good morning everyone.": "Buenos días a todos."]; var c = p.cuts[0]; c.captions.language = "es"
        let l = CaptionMaker.lines(c, project: p, maxCharacters: 40); #expect(l.map { $0.words.map(\.text).joined(separator: " ") } == ["Buenos días a todos.", "See you soon."]); #expect(abs(l[0].start - 1) < 1e-6); #expect(Translator.missing(c, p, to: "es") == ["See you soon."])
    }
    @Test func chaptersFollowTheRules() { let c = PostKit.tidy([.init(4, "A"), .init(9, "too close"), .init(30, "B"), .init(60, "C"), .init(118, "too late")], total: 120); #expect(c.map(\.time) == [0, 30, 60] && c[0].title == "A"); #expect(PostKit.tidy([.init(0, "A"), .init(20, "B")], total: 60).isEmpty) }
    @Test func searchFindsWordsAndSights() {
        var p = project("We baked bread in the oven today."); var b = source(8); b.name = "dog park.mov"; b.extra = true; b.id = UUID(); p.clips.append(b); p.sights[b.id] = [Sight(time: 1, labels: ["loaf", "bakery"], text: "OPEN DAILY")]
        #expect(Finder.search("bread", in: p).contains { $0.why == .said }); #expect(Finder.search("open daily", in: p).first?.why == .written); #expect(Finder.search("dog", in: p).first?.clip == b.id); #expect(Finder.search("spaceship", in: p).isEmpty)
        let i = Finder.broll(p.cuts[0], p); #expect(i.count == 1 && i[0].clip == b.id && i[0].length > 0.8)
    }
    @Test func styleSetsThePauses() { var p = Preferences(); #expect(p.pauseScale == 1); p.style = EditStyle(name: "x", pause: 0.21, wordsPerMinute: 160, shotsPerMinute: 10, fillersPer100: 3); #expect(abs(p.pauseScale - 0.5) < 1e-9 && p.keepFillers) }
}

struct KitTests {
    @Test func templatesFitOtherLengths() {
        let s = source(); var a = Cut(kind: .story, segments: [Segment(source: s.id, start: 0, end: 20)]); a.canvas.shape = .tall; a.captions.on = true
        for at in [1.0, 16] { var t = Item(kind: .title, at: at, length: 3); t.title = TitleText("x"); a.place(t) }
        a.segments[0].look.filter = .film; a.segments[0].look[.scale] = 2; let t = SavedTemplate("T", from: a)
        var b = Cut(kind: .story, segments: [Segment(source: s.id, start: 0, end: 50)]); t.apply(to: &b); #expect(b.items.map(\.at).sorted() == [1, 46] && b.canvas.shape == .tall && b.captions.on && b.segments[0].look.filter == .film && b.segments[0].look[.scale] == 1)
    }
    @Test func openTimelineIsValidAndAddsUp() throws {
        let s = source(); var c = Cut(kind: .story, segments: [Segment(source: s.id, start: 0, end: 4), Segment(source: s.id, start: 10, end: 14)]); c.setSpeed(c.segments[1].id, 2, rate: r); c.place(Item(kind: .video, source: s.id, start: 5, at: 2, length: 1)); c.markers = [Marker(time: 1, text: "here")]
        let o = try JSONSerialization.jsonObject(with: Data(Exporter.otio(c, project: Project(clips: [s]), title: "T").utf8)) as! [String: Any], t = (o["tracks"] as! [String: Any])["children"] as! [[String: Any]]
        #expect(t.map { $0["name"] as! String } == ["Main", "Overlay 1", "Voice"]); func len(_ x: [String: Any]) -> Double { ((x["source_range"] as! [String: Any])["duration"] as! [String: Any])["value"] as! Double }
        func lens(_ k: Int) -> [Double] { (t[k]["children"] as! [[String: Any]]).map(len) }
        #expect(lens(0).reduce(0, +) == 180); #expect(lens(1) == [60, 30])
    }
    @Test func newFieldsSurviveSaving() throws {
        let s = source(); var c = Cut(kind: .story, segments: [Segment(source: s.id, start: 0, end: 4)]); c.segments[0].smooth = true; c.segments[0].lead = 0.2; c.segments[0].rampTo = 2
        c.segments[0].look.grade = { var g = Grade(); g.curves[.blue] = [.init(0, 0.1), .init(1, 1)]; return g }(); c.segments[0].look.mask = Mask(.box); c.segments[0].look.backdrop = Backdrop(.blur); c.segments[0].look.blend = .screen; c.segments[0].look.steady = 0.5
        var p = Project(clips: [s], cuts: [c]); p.versions = [Version("First", cuts: [c], date: Date(timeIntervalSince1970: 100))]; p.translations["fr"] = ["a": "b"]; p.sights[s.id] = [Sight(time: 0, labels: ["dog"])]
        let u = Analysis.tempFile("maniaic"); defer { try? FileManager.default.removeItem(at: u) }; try p.save(to: u); #expect(try Project.load(u) == p)
    }
}

struct BeatSpeechTests {
    @Test func beatsNeverClipWords() {
        var s = source(); s.words = [Word("One", 0.2, 0.6), Word("two.", 2.4, 2.9), Word("Three", 3.4, 3.8), Word("four.", 5, 5.6)]; let p = Project(clips: [s])
        var c = Cut(kind: .story, segments: [Segment(source: s.id, start: 0, end: 3.1), Segment(source: s.id, start: 3.2, end: 6), Segment(source: s.id, start: 6, end: 8)])
        let was = c.spokenWords(p).map(\.word.text); _ = c.cutToBeat(stride(from: 0.0, to: 20, by: 0.25).map { $0 }, project: p)
        #expect(c.spokenWords(p).map(\.word.text) == was); for x in c.placed.dropLast() { let w = s.words.last { x.segment.span.contains($0.span.mid) }!; #expect(x.segment.end >= w.end) }
    }
}

struct TitleLayoutTests {
    /// How wide the letters are in the top or bottom half of a two-line title.
    func ink(_ text: String, _ size: Double, top: Bool) -> Int {
        var t = TitleText(text, style: .headline); t.font = "Avenir Next Heavy"; t.size = size; t.outline = 0; t.shadow = false
        let i = TextPainter.title(t, canvas: CGSize(width: 1080, height: 1920)), w = Int(i.extent.width), h = Int(i.extent.height)
        guard let g = CIContext().createCGImage(i, from: i.extent), let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return -1 }
        c.draw(g, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = c.data!.assumingMemoryBound(to: UInt8.self)   // first row is the top one
        let x = (0..<w).filter { col in (top ? 0..<h / 2 : h / 2..<h).contains { px[($0 * w + col) * 4 + 3] > 128 } }
        return (x.last ?? 0) - (x.first ?? 0)
    }
    /// A long first line used to lose its last letter to a line of its own.
    @Test(arguments: [0.10, 0.112, 0.12, 0.128, 0.14]) func aLongFirstLineKeepsItsLastLetter(size: Double) {
        for word in ["CRITICAL", "INHERENT", "FLOWING"] { #expect(abs(ink(word + "\nSTEP", size, top: true) - ink("STEP\n" + word, size, top: false)) < 4, "\(word) at \(size)") }
    }
}

@Suite struct PartsOffTests {
    @Test func aPartSwitchedOffKeepsItsSettings() throws {
        var l = Look(); l.filter = .noir; l[.exposure] = 0.5; l[.scale] = 1.4; l[.glow] = 0.6
        #expect(l.resting == nil && l.uses(.colour) && l.uses(.effects) && !l.uses(.mask))
        l.turn(.colour, on: false)
        #expect(!l.isOn(.colour) && l.isOn(.effects) && l.filter == .noir && l.values[.exposure] == 0.5)
        #expect(l.awake.filter == Filter.none && l.awake.values[.exposure] == nil && l.awake.values[.scale] == 1.4 && l.awake.effects == [.glow: 0.6])
        let back = try JSONDecoder().decode(Look.self, from: JSONEncoder().encode(l))
        #expect(back == l && !back.isOn(.colour))
        l.turn(.colour, on: true)
        #expect(l.resting == nil && l.awake == l)
    }
    @Test func clearingAPartTurnsItBackOn() {
        var l = Look(); l[.vignette] = 0.3; l.turn(.effects, on: false); l.clear(.effects)
        #expect(l.effects.isEmpty && l.isOn(.effects) && !l.uses(.effects))
    }
}
