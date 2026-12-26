import AVFoundation
import CoreImage
import Foundation
import Testing
@testable import DirectorCore

private let r = FrameRate(num: 30, den: 1)
private func source(_ d: Double = 60, name: String = "x.mov") -> SourceClip { SourceClip(path: "/" + name, name: name, duration: d, rate: r, width: 1920, height: 1080) }
private func near(_ a: Double, _ b: Double, _ e: Double = 1e-6) -> Bool { abs(a - b) < e }

struct PlacingTests {
    let s = source(), b = source(8, name: "b.mov")
    var p: Project { Project(clips: [s, b]) }
    func cut() -> Cut { Cut(kind: .story, segments: [Segment(source: s.id, start: 0, end: 4), Segment(source: s.id, start: 10, end: 14), Segment(source: s.id, start: 20, end: 24)]) }
    func new(_ a: Double, _ z: Double) -> Segment { Cut.piece(b, TimeSpan(a, z), rate: r) }

    @Test func insertPushesAlong() {
        var c = cut(); let n = new(1, 3); c.insert([n], at: 5, rate: r)
        #expect(near(c.duration, 14) && c.segments.map(\.id)[2] == n.id && near(c.placed[2].at, 5) && near(c.segments[3].start, 11))
        var d = cut(); d.insert([n], at: 4, rate: r); #expect(d.segments.count == 4 && d.segments[1].id == n.id)
        var e = cut(); e.insert([n], at: 99, rate: r); #expect(e.segments.last!.id == n.id && near(e.duration, 14)); var z = cut(); z.insert([n], at: 0, rate: r); #expect(z.segments[0].id == n.id)
    }
    @Test func overwriteMovesNothingElse() {
        var c = cut(); c.markers = [1, 5, 9, 11].map { Marker(time: $0) }; var t = Item(kind: .title, at: 5.5, length: 1); t.title = TitleText("Hi"); c.items = [t, { var x = t; x.id = UUID(); x.at = 9; return x }()]
        let old = c; c.overwrite([new(0, 2)], at: 5, rate: r); c.follow(from: old)
        #expect(near(c.duration, 12) && c.segments.count == 5 && near(c.placed[2].at, 5)); #expect(zip(c.markers, old.markers).allSatisfy { near($0.time, $1.time) } && zip(c.items, old.items).allSatisfy { near($0.at, $1.at) })
        // Over a join, and past the end
        var d = cut(); d.overwrite([new(0, 4)], at: 2, rate: r); #expect(near(d.duration, 12) && near(d.segments[2].start, 12))
        var e = cut(); e.markers = [Marker(time: 11.5)]; let was = e; e.overwrite([new(0, 8)], at: 11, rate: r); e.follow(from: was); #expect(near(e.duration, 19) && near(e.markers[0].time, 11.5))
    }
    @Test func replaceKeepsLengthAndLook() {
        var c = cut(); c.segments[1].look[.exposure] = 1; c.segments[1].volumeDB = 3; let id = c.segments[1].id
        let ok = c.replace(id, with: b, from: 7, rate: r); #expect(ok && near(c.duration, 12) && c.segments[1].source == b.id && near(c.segments[1].start, 4) && c.segments[1].look[.exposure] == 1 && c.segments[1].volumeDB == 3 && c.segments[1].id == id)
        let short = source(1); let no = c.replace(id, with: short, from: 0, rate: r); #expect(!no)
    }
    @Test func fitChangesSpeedToFill() {
        var c = cut(); let ok = c.fit(b, TimeSpan(0, 6), over: TimeSpan(4, 8), rate: r); #expect(ok && near(c.duration, 12)); let n = c.segments.first { $0.source == b.id }!; #expect(near(n.speed, 1.5) && near(n.length, 4))
        let no = c.fit(b, TimeSpan(0, 0.1), over: TimeSpan(0, 8), rate: r); #expect(!no)
    }
    @Test func liftLeavesAGapAndDeleteRangeCloses() throws {
        var q = p; let k = try q.solid(); #expect(k.isSolid && k.name == "Black"); _ = try q.solid(); #expect(q.clips.count == 3)
        var c = cut(); c.markers = [Marker(time: 5), Marker(time: 9)]; let old = c; c.lift([c.segments[1].id], leaving: k); c.follow(from: old)
        #expect(near(c.duration, 12) && c.segments[1].source == k.id && c.markers.map(\.time) == [5, 9])
        var d = cut(); d.lift(3, 5, leaving: k, rate: r); #expect(near(d.duration, 12) && d.segments.count == 4 && near(d.placed[1].at, 3) && near(d.segments[1].length, 2))
        var e = cut(); var t = Item(kind: .title, at: 3.5, length: 1); t.title = TitleText("Hi"); e.items = [t]; e.deleteRange(3, 5, rate: r); #expect(near(e.duration, 10) && e.items.isEmpty)
        #expect(Compositor.renderSize(Cut(kind: .story, segments: [Cut.piece(k, TimeSpan(0, 1), rate: r), cut().segments[0]]), q) == CGSize(width: 1920, height: 1080))
        #expect(Exporter.fcpxml(d, project: q, title: "x").contains("<gap offset=\"90/30s\"")); #expect(throws: DirectorError.self) { try SourceClip.solid("nope") }
    }
    @Test func trimToPlayheadAndExtend() {
        var c = cut(); let id = c.segments[1].id; var ok = c.trim(.head, to: 5, rate: r); #expect(ok && near(c.duration, 11) && c.segments[1].id == id && near(c.segments[1].start, 11))
        var d = cut(); ok = d.trim(.tail, to: 5, rate: r); #expect(ok && near(d.duration, 9) && d.segments[1].id == id || near(d.segments[1].end, 11)); ok = d.trim(.tail, to: 4, rate: r); #expect(!ok)
        var e = cut(); ok = e.extend(to: 5, project: p); #expect(ok && near(e.duration, 12) && near(e.placed[1].at, 5) && near(e.segments[1].start, 11))
    }
}

struct TrackTests {
    let s = source()
    func cut() -> Cut { var c = Cut(kind: .story, segments: [Segment(source: s.id, start: 0, end: 4), Segment(source: s.id, start: 10, end: 14)]); for (n, l) in [(1.0, 1), (5, 1), (1, 2)] { var t = Item(kind: .title, at: n, length: 1, lane: l); t.title = TitleText("T"); c.items.append(t) }; return c }
    @Test func lockedTracksStayPut() {
        var c = cut(); c.setTrack("overlay 1") { $0.locked = true }; var n = c
        n.items[0].at = 3; n.delete([n.items[1].id]); n.items[n.items.count - 1].look[.x] = 0.4; let hit = n.keepLocked(from: c)
        #expect(hit && n.items.filter { $0.lane == 1 } == c.items.filter { $0.lane == 1 } && n.items.first { $0.lane == 2 }!.look[.x] == 0.4)
        var m = c; let added = m.place(Item(kind: .adjust, at: 3, length: 1)); m.keepLocked(from: c); #expect(m.items.first { $0.id == added }!.lane == 2 && m.items.filter { $0.lane == 1 }.count == 2)
        // Main locked: nothing ripples
        var k = cut(); k.setTrack("main") { $0.locked = true }; var j = k; k.captions.lines = [Subtitle(start: 5, end: 6, text: "kept")]; k.markers = [Marker(time: 6)]; j = k; j.delete([j.segments[0].id]); let blocked = j.finish(from: k); #expect(blocked && j == k)
        // Unlocking is allowed
        var u = c; u.setTrack("overlay 1") { $0.locked = false }; u.items[0].at = 3; let free = u.keepLocked(from: c); #expect(!free && u.items[0].at == 3 && u.tracks.isEmpty)
    }
    @Test func offAndHiddenAreLeftOut() {
        var w = s; w.words = [Word("one", 1, 1.5), Word("two", 11, 11.5)]; let q = Project(clips: [w])
        var c = cut(); c.turnOff([c.segments[0].id, c.items[0].id], true); #expect(c.spokenWords(q).map(\.word.text) == ["two"] && c.visible.items.count == 2 && near(c.duration, 8))
        c.setTrack("overlay 2") { $0.hidden = true }; #expect(c.visible.items.count == 1); c.turnOff(Set(c.segments.map(\.id) + c.items.map(\.id)), false); #expect(c.items[0].off == nil && !c.segments[0].off)
    }
    @Test func oldProjectsStillOpenAndNewOnesRoundTrip() throws {
        var c = cut(); c.segments[0].off = true; c.setTrack("main") { $0.locked = true }; c.segments[1].look.pick = ColourPick(hue: 200); c.segments[1].look.denoise = 0.4; c.segments[1].look.setKey(.x, at: 0, 1); c.segments[1].look.setEase(.hold, near: 0); c.captions.lines = [Subtitle(start: 0, end: 1, text: "Hi")]; c.mixer["voice"] = { var x = Channel(); x.gate = 0.3; return x }()
        let d = try JSONEncoder().encode(c); #expect(try JSONDecoder().decode(Cut.self, from: d) == c)
        var o = try JSONSerialization.jsonObject(with: d) as! [String: Any]; o["tracks"] = nil; var g = o["segments"] as! [[String: Any]]; g[0]["off"] = nil; o["segments"] = g
        let old = try JSONDecoder().decode(Cut.self, from: JSONSerialization.data(withJSONObject: o)); #expect(old.tracks.isEmpty && !old.segments[0].off)
    }
    @Test func settingsCopyInParts() {
        var c = cut(); let a = c.segments[0].id, b = c.segments[1].id; c.segments[0].look[.exposure] = 1; c.segments[0].look[.scale] = 2; c.segments[0].look[.glow] = 0.5; c.segments[0].volumeDB = 4; c.segments[1].look[.rotation] = 9
        c.paste(c.settings(of: a)!, [.look(.colour)], to: [b], rate: r); #expect(c.segments[1].look[.exposure] == 1 && c.segments[1].look[.scale] == 1 && c.segments[1].look[.rotation] == 9 && c.segments[1].volumeDB == 0)
        c.paste(c.settings(of: a)!, Cut.Paste.usual, to: [b], rate: r); #expect(c.segments[1].look == c.segments[0].look && c.segments[1].volumeDB == 4 && c.segments[1].speed == 1)
    }
    @Test func levellingBringsClipsTogether() {
        var q = s; q.levels = (0..<6000).map { $0 < 1000 ? -30 : -12 }; var c = cut(); let n = c.level(Set(c.segments.map(\.id)), project: Project(clips: [q])); #expect(n == 2 && near(c.segments[0].volumeDB, 10) && near(c.segments[1].volumeDB, -8))
    }
}

struct KeyframeTests {
    @Test func easing() {
        var l = Look(); l.setKey(.x, at: 0, 0); l.setKey(.x, at: 2, 1); #expect(near(l.value(.x, at: 1), 0.5) && l.value(.x, at: 0.5) < 0.2)
        l.setEase(.linear, near: 0); #expect(near(l.value(.x, at: 0.5), 0.25)); l.setKey(.x, at: 0, 0); #expect(near(l.value(.x, at: 0.5), 0.25))   // changing a value keeps how it moves
        l.setEase(.hold, near: 0); #expect(l.value(.x, at: 1.9) == 0 && l.value(.x, at: 2) == 1); #expect(near(l.shifted(by: 1).value(.x, at: 0.5), 0)); l.setEase(.slowStart, near: 0); let early = l.value(.x, at: 1); l.setEase(.slowEnd, near: 0); #expect(early < 0.2 && l.value(.x, at: 1) > 0.8)
    }
    @Test func moving() {
        var l = Look(); for p in [Param.x, .y] { l.setKey(p, at: 1, 0.2) }; l.setKey(.x, at: 3, 1); #expect(l.keyTimes == [1, 3]); l.moveKeys(from: 1, to: 2); #expect(l.keyTimes == [2, 3] && l.keys[.y]!.count == 1); l.moveKeys(from: 2, to: 3); #expect(l.keyTimes == [3] && l.keys[.x]! == [Key(3, 0.2)])
    }
}

struct SubtitleTests {
    @Test func readsBothFormats() throws {
        let a = try Subtitles.parse("\u{FEFF}1\r\n00:00:01,500 --> 00:00:03,000\r\n<i>Hello</i>\r\nthere\r\n\r\n2\r\n01:00:00,000 --> 01:00:01,000\r\n{\\an8}Up top\r\n"); #expect(a.map(\.text) == ["Hello there", "Up top"] && a[0].start == 1.5 && a[1].start == 3600)
        let b = try Subtitles.parse("WEBVTT\n\nNOTE hi\n\nid\n00:01.000 --> 00:02.500 align:start\nA &amp; B\n"); #expect(b.count == 1 && b[0].text == "A & B" && b[0].end == 2.5); #expect(throws: DirectorError.self) { try Subtitles.parse("nothing here") }
    }
    @Test func editedLinesShowAndExport() throws {
        var s = source(); s.words = [Word("one", 0.2, 0.6), Word("two.", 0.8, 1.2), Word("three", 11, 11.4)]; let p = Project(clips: [s])
        var c = Cut(kind: .story, segments: [Segment(source: s.id, start: 0, end: 4), Segment(source: s.id, start: 10, end: 14)]); c.captions.on = true
        var l = CaptionMaker.editable(c, p); #expect(l.map(\.text) == ["one two.", "three"]); l[0].text = "1 & 2."; l[1].start += 1; l[1].end += 1; c.captions.lines = l
        let out = CaptionMaker.lines(c, project: p, maxCharacters: 40); #expect(out[0].words.map(\.text) == ["1", "&", "2."] && near(out[1].words[0].start, 6)); #expect(Exporter.srt(c, project: p).contains("1 & 2.")); #expect(Exporter.vtt(c, project: p).hasPrefix("WEBVTT\n\n00:00:00.200 --> ") && Exporter.vtt(c, project: p).contains("1 &amp; 2."))
        #expect(try Subtitles.parse(Exporter.vtt(c, project: p)).map(\.text) == ["1 & 2.", "three"])
        let old = c; c.delete([c.segments[0].id]); c.follow(from: old); #expect(c.captions.lines!.map(\.text) == ["three"] && near(c.captions.lines![0].start, l[1].start - 4, 0.03))
    }
    @Test func splitAndMerge() {
        var l = [Subtitle(start: 0, end: 4, text: "one two three four")]; l.split(l[0].id); #expect(l.map(\.text) == ["one two", "three four"] && l[0].end == l[1].start && l[1].end == 4); l.merge(l[0].id); #expect(l.map(\.text) == ["one two three four"] && l[0].end == 4)
    }
}

struct AutoColourTests {
    /// A grey ramp with a few coloured squares.
    func chart(_ cast: SIMD3<Double> = .init(1, 1, 1), _ gain: Double = 1) -> CGImage {
        let w = 160, h = 90; var b = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            var c = SIMD3<Double>(repeating: 0.03 + 0.88 * Double(x) / Double(w)); if y < 20 { c = [SIMD3(0.7, 0.2, 0.2), SIMD3(0.2, 0.6, 0.25), SIMD3(0.2, 0.3, 0.7)][x * 3 / w] }
            c = c * cast * gain; for k in 0..<3 { b[(y * w + x) * 4 + k] = UInt8(min(max(c[k], 0), 1) * 255) }
        } }
        return b.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: Grading.srgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()! }
    }
    func look(_ v: [Param: Double]) -> Look { var l = Look(); for (p, x) in v { l[p] = x }; return l }
    func seen(_ i: CGImage, _ l: Look) -> AutoColour.Sample { AutoColour.Sample(Renderer.treat(CIImage(cgImage: i), l, at: 0)) }
    @Test func removesACastAndLiftsADarkPicture() {
        let bad = chart(.init(1, 0.85, 0.62), 0.55), v = AutoColour.balance(bad), a = seen(bad, Look()).mean(), b = seen(bad, look(v)).mean(); func cast(_ m: SIMD3<Double>) -> Double { (m.max() - m.min()) / AutoColour.Sample.luma(m) }
        #expect(cast(b) < cast(a) * 0.45, "\(cast(a)) to \(cast(b)) with \(v)"); #expect(AutoColour.Sample.luma(b) > AutoColour.Sample.luma(a) * 1.3)
        let good = AutoColour.balance(chart()); #expect(abs(good[.exposure]!) < 0.4 && abs(good[.warmth]!) < 0.12 && abs(good[.tint]!) < 0.12, "\(good)")
    }
    @Test func matchComesClose() {
        let a = chart(.init(0.8, 0.9, 1), 0.6), goal = chart(.init(1, 0.92, 0.8), 0.95), v = AutoColour.match(a, Look(), to: goal), want = seen(goal, Look()).mean(); func off(_ l: Look) -> Double { let d = seen(a, l).mean() - want; return (d * d).sum().squareRoot() }
        #expect(off(look(v)) < off(Look()) * 0.3, "\(off(Look())) to \(off(look(v)))")
    }
    @Test func oneColourChangesAlone() {
        let c = chart(); var l = Look(); let k = ColourPick(sampling: c, at: CGPoint(x: 0.1, y: 0.95))!; #expect(k.hue < 5 || k.hue > 355); l.pick = k; l.pick!.turn = 120
        func at(_ l: Look, _ x: Int, _ y: Int) -> (Int, Int, Int) { let i = Swatch.image(c, l)!; var b = [UInt8](repeating: 0, count: 4); let g = CGContext(data: &b, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: Grading.srgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!; g.draw(i, in: CGRect(x: -x, y: y - 89, width: 160, height: 90)); return (Int(b[0]), Int(b[1]), Int(b[2])) }
        let red = at(l, 20, 5), blue = at(l, 140, 5), blue0 = at(Look(), 140, 5), grey = at(l, 80, 60), grey0 = at(Look(), 80, 60)
        #expect(red.1 > red.0 + 60, "\(red)"); #expect(abs(blue.2 - blue0.2) < 4 && abs(blue.0 - blue0.0) < 4 && abs(grey.0 - grey0.0) < 4, "\(blue) \(blue0) \(grey) \(grey0)")
        l.pick!.turn = 0; l.pick!.rest = 0; let b2 = at(l, 140, 5), r2 = at(l, 20, 5); #expect(abs(b2.0 - b2.2) < 6 && r2.0 > r2.1 + 60, "\(b2) \(r2)"); #expect(ColourPick(sampling: c, at: CGPoint(x: 0.5, y: 0.2)) == nil)
    }
    @Test func denoiseCalmsSpeckleAndKeepsEdges() {
        let w = 160, h = 90; var g = SystemRandomNumberGenerator(), b = [UInt8](repeating: 255, count: w * h * 4); for y in 0..<h { for x in 0..<w { let v = (x < 80 ? 70 : 170) + Int.random(in: -14...14, using: &g); for k in 0..<3 { b[(y * w + x) * 4 + k] = UInt8(v) } } }
        let i = CIImage(cgImage: b.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: Grading.srgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()! })
        func stats(_ i: CIImage) -> (Double, Double) { var o = [UInt8](repeating: 0, count: w * h * 4); Renderer.ctx.render(i, toBitmap: &o, rowBytes: w * 4, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBA8, colorSpace: Grading.srgb); func col(_ x: ClosedRange<Int>) -> [Double] { (10..<80).flatMap { y in x.map { Double(o[(y * w + $0) * 4]) } } }; let l = col(10...60), m = l.reduce(0, +) / Double(l.count), e = col(83...85), f = col(74...76); return ((l.reduce(0) { $0 + pow($1 - m, 2) } / Double(l.count)).squareRoot(), (e.reduce(0, +) - f.reduce(0, +)) / Double(e.count)) }
        let a = stats(i), n = stats(Grading.quiet(i, 1)), half = stats(Grading.quiet(i, 0.4)); #expect(n.0 < a.0 * 0.6 && n.1 > a.1 * 0.85, "noise \(a.0) to \(half.0) to \(n.0), edge \(a.1) to \(n.1)")
    }
}

struct StripTests {
    func run(_ x: [Float], _ f: (inout Channel) -> Void) -> [Float] {
        var c = Channel(); f(&c); let s = Strip("voice", c, nil); s.prepare(48000); var d = x
        d.withUnsafeMutableBufferPointer { p in var l = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(p.count * 4), mData: UnsafeMutableRawPointer(p.baseAddress!))); s.run(UnsafeMutableAudioBufferListPointer(&l), p.count, at: 0) }; return d
    }
    func rms(_ x: ArraySlice<Float>) -> Double { (x.reduce(0.0) { $0 + Double($1 * $1) } / Double(x.count)).squareRoot() }
    @Test func gateClosesOnRoomNoiseOnly() {
        var x = [Float](repeating: 0, count: 96000)
        for i in x.indices { let v: Double = sin(Double(i) * 0.03); x[i] = Float(v * (i < 48000 ? 0.3 : 0.002)) }
        let y = run(x) { $0.gate = 0.5 }
        #expect(rms(y[1000..<48000]) > rms(x[1000..<48000]) * 0.97); #expect(rms(y[80000...]) < rms(x[80000...]) * 0.12)
    }
    @Test func deessSoftensSNotVowels() {
        func tone(_ hz: Double) -> [Float] { let w: Double = 2 * Double.pi * hz / 48000; return (0..<48000).map { (i: Int) -> Float in Float(sin(Double(i) * w) * 0.3) } }
        let low = tone(300), hiss = tone(8000)
        #expect(rms(run(low) { $0.deess = 1 }[4000...]) > rms(low[4000...]) * 0.97); #expect(rms(run(hiss) { $0.deess = 1 }[4000...]) < rms(hiss[4000...]) * 0.5)
    }
}

struct SoundTrackTests {
    /// macOS can wait forever on a track that mixes sample rates and has a speed change, so each kind of sound gets its own.
    @Test func differentSoundsGetTheirOwnTracks() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func file(_ rate: Double) throws -> SourceClip {
            let u = dir.appendingPathComponent("\(Int(rate)).wav"), n = AVAudioFrameCount(rate * 8), f = try AVAudioFile(forWriting: u, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16])
            let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: n)!; b.frameLength = n; for i in 0..<Int(n) { b.floatChannelData![0][i] = 0.2 * sinf(Float(i) * 0.05) }; try f.write(from: b)
            return SourceClip(path: u.path, name: u.lastPathComponent, duration: 8, rate: r, width: 0, height: 0)
        }
        let a = try file(22050), b = try file(48000); var fast = Segment(source: b.id, start: 0, end: 6); fast.speed = 3
        let c = Cut(kind: .story, segments: [Segment(source: a.id, start: 0, end: 2), fast, Segment(source: a.id, start: 3, end: 6), Segment(source: b.id, start: 6, end: 8)])
        let p = try await Compositor.build(c, project: Project(clips: [a, b]), cache: MediaCache(), videoless: true)
        let tracks = try await p.composition.loadTracks(withMediaType: .audio)
        #expect(tracks.count == 2); for t in tracks { let f = try await t.load(.formatDescriptions); #expect(Set(f.map { $0.audioStreamBasicDescription?.mSampleRate ?? 0 }).count == 1) }
    }
}
