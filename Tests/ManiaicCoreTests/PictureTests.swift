import AVFoundation
import Testing
@testable import ManiaicCore

struct PictureTests {
    /// The four channels at a point, from 0 to 1 across and up.
    private func at(_ i: CGImage, _ x: Double, _ y: Double) -> [Int] {
        var p = [UInt8](repeating: 0, count: 4); let c = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(i, in: CGRect(x: -x * Double(i.width), y: -y * Double(i.height), width: Double(i.width), height: Double(i.height))); return p.map(Int.init)
    }
    private func picture(_ u: URL, _ n: Int = 0) throws -> CGImage { try #require(CGImageSourceCreateWithURL(u as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, n, nil) }) }

    /// Grey footage with a red square in the middle.
    @Test func seeThroughFramesAndGIFs() async throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("pictures-\(UUID())"); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: d) }
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/open-gop.mov"), c = SourceClip(path: u.path, name: "open-gop.mov", duration: 4, width: 320, height: 180, hasAudio: false), cache = MediaCache()
        var cut = Cut(kind: .story, segments: [Segment(source: c.id, start: 0, end: 4)]); var g = Graphic(.square); g.colours = ["#FF0000"]
        var i = Item.graphic(g, at: 0, seconds: 4); i.look[.x] = 0; i.look[.y] = 0; cut.place(i); let p = Project(clips: [c], cuts: [cut])
        func out(_ n: String, _ q: Exporter.Preset, _ o: Exporter.Options) async throws -> URL { let u = d.appendingPathComponent(n); try await Exporter.movie(cut, project: p, cache: cache, to: u, preset: q, options: o); return u }
        let part = TimeSpan(1.5, 2)

        let all = try await out("all", .frames, .init(range: part)), bare = try await out("bare", .frames, .init(range: part, bare: true)), names = try FileManager.default.contentsOfDirectory(atPath: bare.path).sorted()
        #expect(names.count == 15 && names.first == "00001.png" && names.last == "00015.png")
        let full = try picture(all.appendingPathComponent("00008.png")), see = try picture(bare.appendingPathComponent("00008.png"))
        #expect(full.width == 320 && at(full, 0.05, 0.05)[3] == 255 && at(see, 0.05, 0.05) == [0, 0, 0, 0], "footage is there unless it's left out: \(at(full, 0.05, 0.05)) \(at(see, 0.05, 0.05))")
        for x in [full, see] { let m = at(x, 0.5, 0.5); #expect(m[0] > 230 && m[1] < 40 && m[3] == 255, "\(m)") }
        await #expect(throws: ManiaicError.self) { _ = try await out("bare", .frames, .init(range: part)) }; #expect(try FileManager.default.contentsOfDirectory(atPath: bare.path).count == 15)

        let film = try await out("a.mov", .alpha, .init(range: part, bare: true)), a = AVURLAsset(url: film), t = try #require(try await a.loadTracks(withMediaType: .video).first), kind = try #require(try await t.load(.formatDescriptions).first)
        #expect(kind.mediaSubType == .proRes4444); let still = try await AVAssetImageGenerator(asset: a).image(at: CMTime(seconds: 0.2, preferredTimescale: 600)).image
        #expect(at(still, 0.05, 0.05)[3] == 0 && at(still, 0.5, 0.5)[3] > 250 && at(still, 0.5, 0.5)[0] > 230, "\(at(still, 0.05, 0.05)) \(at(still, 0.5, 0.5))")

        let anim = try await out("a.gif", .gif, .init(range: TimeSpan(0, 2))), s = try #require(CGImageSourceCreateWithURL(anim as CFURL, nil)); #expect(CGImageSourceGetCount(s) == 30)
        let wait = (0..<30).compactMap { ((CGImageSourceCopyPropertiesAtIndex(s, $0, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFUnclampedDelayTime] as? Double }.reduce(0, +); #expect(abs(wait - 2) < 0.011, "a 2 second GIF lasts \(wait)")
        let red = at(try picture(anim, 12), 0.5, 0.5); #expect(red[0] > 225 && red[1] < 50, "\(red)")
    }
    /// Half see-through white, laid over the footage: straight from the cut, and again from its own see-through film, looks the same.
    @Test func softEdgesSurviveTheTrip() async throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("soft-\(UUID())"); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: d) }
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/open-gop.mov"), c = SourceClip(path: u.path, name: "open-gop.mov", duration: 4, width: 320, height: 180, hasAudio: false), cache = MediaCache()
        var cut = Cut(kind: .story, segments: [Segment(source: c.id, start: 0, end: 4)]); let plain = cut; var g = Graphic(.square); g.colours = ["#FFAA33"]
        var i = Item.graphic(g, at: 0, seconds: 4); i.look[.x] = 0; i.look[.y] = 0; i.look[.opacity] = 0.5; cut.place(i); let film = d.appendingPathComponent("a.mov"), p = Project(clips: [c], cuts: [cut])
        try await Exporter.movie(cut, project: p, cache: cache, to: film, preset: .alpha, options: .init(bare: true))
        // The file itself holds the full colour, as other editors expect.
        let r = try AVAssetReader(asset: AVURLAsset(url: film)), o = AVAssetReaderTrackOutput(track: try #require(try await r.asset.loadTracks(withMediaType: .video).first), outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]); r.add(o); r.startReading(); for _ in 0..<30 { _ = o.copyNextSampleBuffer() }
        let b = try #require(o.copyNextSampleBuffer().flatMap(CMSampleBufferGetImageBuffer)); CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        let px = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self) + 90 * CVPixelBufferGetBytesPerRow(b) + 160 * 4; #expect(px[2] > 240 && abs(Int(px[3]) - 128) < 4, "\(px[2]) \(px[3])")
        var back = SourceClip(path: film.path, name: "a.mov", duration: 4, width: 320, height: 180, hasAudio: false); back.hasVideo = true
        var again = plain; again.place(Item(kind: .video, source: back.id, start: 0, at: 0, length: 4)); let q = Project(clips: [c, back], cuts: [again])
        let a = at(try await Exporter.still(cut, project: p, cache: cache, at: 1), 0.5, 0.5), z = at(try await Exporter.still(again, project: q, cache: cache, at: 1), 0.5, 0.5)
        let dir = d.appendingPathComponent("png"); try await Exporter.movie(cut, project: p, cache: cache, to: dir, preset: .frames, options: .init(range: TimeSpan(1, 1.1), bare: true)); let half = at(try picture(dir.appendingPathComponent("00001.png")), 0.5, 0.5)
        #expect(abs(half[3] - 128) < 4 && abs(half[0] - 128) < 6 && abs(half[2] - 26) < 6, "half of #FFAA33: \(half)")
        #expect(zip(a, z).allSatisfy { abs($0 - $1) <= 4 }, "straight from the cut \(a), from its film \(z)")
    }
    /// They used to vanish, because silencing the footage also silenced its words.
    @Test func captionsStayWithoutTheFootage() async throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("bare-\(UUID())"); defer { try? FileManager.default.removeItem(at: d) }
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/open-gop.mov"); var c = SourceClip(path: u.path, name: "open-gop.mov", duration: 4, width: 320, height: 180, hasAudio: false); c.words = [Word("Hello", 0.2, 1), Word("there.", 1, 2)]
        var cut = Cut(kind: .story, segments: [Segment(source: c.id, start: 0, end: 4)]); cut.captions.on = true; let p = Project(clips: [c], cuts: [cut])
        #expect(CaptionMaker.lines(cut.dressing, project: p, maxCharacters: 40).map { CaptionMaker.join($0.words) } == CaptionMaker.lines(cut, project: p, maxCharacters: 40).map { CaptionMaker.join($0.words) } && cut.dressing.mixer["voice"]?.mute == true)
        try await Exporter.movie(cut, project: p, cache: MediaCache(), to: d, preset: .frames, options: .init(range: TimeSpan(1, 1.1), bare: true)); let i = try picture(d.appendingPathComponent("00001.png")); var seen = 0
        for x in stride(from: 0.02, to: 1, by: 0.02) { for y in stride(from: 0.02, to: 1, by: 0.02) where at(i, x, y)[3] > 200 { seen += 1 } }; #expect(seen > 20 && at(i, 0.05, 0.95)[3] == 0, "\(seen) solid points")
    }
    @Test func whatCantBeExported() async throws {
        let c = SourceClip(path: "/x.mov", name: "x", duration: 100, width: 320, height: 180), cut = Cut(kind: .story, segments: [Segment(source: c.id, start: 0, end: 100)]), u = FileManager.default.temporaryDirectory.appendingPathComponent("no-\(UUID())")
        let e = await #expect(throws: ManiaicError.self) { try await Exporter.movie(cut, project: Project(clips: [c], cuts: [cut]), cache: MediaCache(), to: u, preset: .alpha, options: .init(bare: true)) }
        #expect(e?.localizedDescription.contains("no titles") == true && !FileManager.default.fileExists(atPath: u.path))
        #expect(Exporter.waits(30, 1 / 15.0).reduce(0, +) == 200 && Set(Exporter.waits(30, 1 / 15.0)) == [6, 7])
    }

    /// 65 frames at 30 a second is 2.1666…, which used to be rounded to just before the join, where there's no clip yet.
    @Test func joinsAreNeverBlack() async throws {
        let r = FrameRate(num: 30, den: 1); for k in 0..<36000 { let t = CMTime.near(r.seconds(k)); #expect(t.value == Int64(k) * 2000) }
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/open-gop.mov"), c = SourceClip(path: u.path, name: "open-gop.mov", duration: 4, width: 320, height: 180, hasAudio: false)
        let cut = Cut(kind: .story, segments: [Segment(source: c.id, start: 0, end: r.seconds(65)), Segment(source: c.id, start: 3, end: 4)]), p = Project(clips: [c], cuts: [cut])
        for k in [64, 65, 66] { let i = try await Exporter.still(cut, project: p, cache: MediaCache(), at: r.seconds(k)); #expect(at(i, 0.5, 0.5).prefix(3).reduce(0, +) > 60, "frame \(k): \(at(i, 0.5, 0.5))") }
    }
}
