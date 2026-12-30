import Foundation
import Testing
@testable import ManiaicCore

private let r = FrameRate(num: 30, den: 1)

@Suite struct SoundTests {
    /// 40 seconds at 120 beats a minute: a kick on every beat, chords that go round every 8 seconds, and a long last note.
    static let song: (Stereo, [Double]) = {
        var s = Stereo(40); let kick = Synth.sine(0.12, { 50 + 90 * exp(-$0 / 0.02) }, Synth.fade(0.05)), beats = (0..<76).map { Double($0) * 0.5 }
        for t in beats { s.add(kick, at: t, 0.6, grow: false) }
        for k in 0..<19 { for n in [[57.0, 60, 64], [53, 57, 60], [48, 52, 55], [55, 59, 62]][k % 4] { s.add(Synth.shape(Synth.wave(.saw, 2, { _ in Synth.note(n) }), Synth.fade(1.2)), at: Double(k) * 2, 0.1, grow: false) } }
        s.add(Synth.sine(2, { _ in 880 }, Synth.fade(0.7)), at: 38, 0.5, grow: false)
        return (s, beats)
    }()
    private func ending(_ a: Stereo, _ b: Stereo) -> Double {
        var ab = 0.0, aa = 0.0, bb = 0.0; for k in 1...Synth.count(1.2) { let x = Double(a.l[a.count - k]), y = Double(b.l[b.count - k]); ab += x * y; aa += x * x; bb += y * y }; return ab / max(1e-9, (aa * bb).squareRoot())
    }

    @Test func musicCanBeMadeShorterAndLonger() {
        let (s, b) = Self.song
        for want in [16.0, 24, 72, 130] {
            let j = Refit.jumps(s, to: want, beats: b), made = s.refit(to: want, beats: b)
            #expect(!j.isEmpty && abs(made.seconds - want) < 0.001, "\(want)")
            #expect(ending(s, made) > 0.98, "keeps its own ending at \(want): \(ending(s, made))")
            // The chords go round every 8 seconds, so a good join skips a whole number of rounds when it can.
            for x in j { #expect(abs((x.to - x.from) / 0.5 - ((x.to - x.from) / 0.5).rounded()) < 0.01) }
        }
        #expect(abs(Refit.jumps(s, to: 24, beats: b)[0].to - Refit.jumps(s, to: 24, beats: b)[0].from - 16) < 0.01)
    }
    @Test func everySoundHasItsOwnNameAndCanBeFound() {
        #expect(SoundEffect.all.count >= 100 && Set(SoundEffect.all.map(\.id)).count == SoundEffect.all.count)
        #expect(SoundEffect.named("Fast whoosh") != nil && SoundEffect.named("fast-whoosh")?.title == "Fast whoosh" && SoundEffect.named("nope") == nil)
        #expect(SoundLibrary.find("whoosh", music: false).prefix(3).allSatisfy { $0.title.lowercased().contains("whoosh") })
        #expect(SoundLibrary.find("some epic trailer music", effects: false).first?.group == "Epic")
        #expect(SoundLibrary.find("zzzz").isEmpty)
    }
    @Test func theSoundsThatComeWithTheAppAreAllThereAndCredited() {
        #expect(LibraryTrack.music.count >= 20)
        for t in LibraryTrack.all { #expect(t.preview.map { FileManager.default.fileExists(atPath: $0.path) } == true, "\(t.title)"); #expect(!t.by.isEmpty && t.source.hasPrefix("https://") && t.seconds > 0) }
    }
    @Test func shortSoundsAreAudibleAndNeverClip() {
        for n in ["Click", "Pop", "Fast whoosh", "Coin", "Punch", "Ding"] {
            let s = SoundEffect.named(n)!.sound(), top = zip(s.l, s.r).map { max(abs($0), abs($1)) }.max()!
            #expect(top > 0.05 && top < 0.9 && abs(s.l[0]) < 0.01 && abs(s.l.last!) < 0.01, "\(n) \(top)")
        }
    }
    @Test func soundsLandOnTheCuts() {
        let v = SourceClip(path: "/v.mov", name: "v", duration: 60, rate: r, width: 1920, height: 1080), w = SourceClip(path: "/w.wav", name: "w", duration: 0.6, rate: r, width: 0, height: 0)
        var c = Cut(kind: .story, segments: [Segment(source: v.id, start: 0, end: 0.1), Segment(source: v.id, start: 10, end: 14), Segment(source: v.id, start: 20, end: 23)])
        #expect(c.sound(w, atCuts: 0.3, rate: r) == 2)
        let i = c.items.sorted { $0.at < $1.at }
        #expect(i[0].at == 0 && abs(i[0].start - 0.2) < 1e-6)   // starts part-way in, so it still hits on the cut
        #expect(abs(i[1].at + 0.3 - 4.1) < 0.034)
        #expect(c.sound(w, hitting: [-1, 99], lead: 0, rate: r, volume: 0) == 0)
    }
}
