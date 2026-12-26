import AVFoundation
import Testing
@testable import DirectorCore

struct RescueTests {
    static func light(_ i: CGImage) -> Double { var p: [UInt8] = [0, 0, 0, 0]; CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.itur_709)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.draw(i, in: CGRect(x: 0, y: 0, width: 1, height: 1)); return Double(p[1]) }

    /// In HEVC with an open GOP, which is what Apple's own encoder writes, macOS hands over no picture for a clip that starts just after a keyframe. Those frames used to come out black.
    /// The film is a grey that gets one step lighter with every frame, with keyframes at 0, 26, 54, 82 and 110:
    /// ffmpeg -f lavfi -i "color=gray:s=320x180:r=30:d=4,geq=lum='60+N':cb=128:cr=128" -c:v hevc_videotoolbox -b:v 800k -g 30 -bf 2 -tag:v hvc1 open-gop.mov
    @Test func clipsThatStartJustAfterAKeyframeAreNotBlack() async throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("rescue-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: d) }
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/open-gop.mov")
        let c = SourceClip(path: u.path, name: "open-gop.mov", duration: 4, width: 320, height: 180, hasAudio: false), cache = MediaCache()
        func film(_ cut: Cut, _ name: String) async throws -> AVAssetImageGenerator {
            let o = d.appendingPathComponent(name + ".mp4"); try await Exporter.movie(cut, project: Project(clips: [c], cuts: [cut]), cache: cache, to: o)
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: o)); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero; return g
        }
        func frame(_ g: AVAssetImageGenerator, _ n: Int) async throws -> Double { Self.light(try await g.image(at: CMTime(value: CMTimeValue(n), timescale: 30)).image) }
        let whole = try await film(Cut(kind: .story, segments: [Segment(source: c.id, start: 0, end: 4)]), "whole")
        for start in [20, 25, 26, 27, 28, 29, 54, 55, 56] {
            let s = Double(start) / 30, part = Segment(source: c.id, start: s, end: s + 0.3), cut = Cut(kind: .story, segments: [part, Segment(source: c.id, start: s, end: s + 0.3)]), p = Project(clips: [c], cuts: [cut])
            let g = try await film(cut, "\(start)")
            for at in [0, 1, 9, 10] {   // the start of the cut and the start of the join
                let want = try await frame(whole, start + at % 9), still = Self.light(try await Exporter.still(cut, project: p, cache: cache, at: Double(at) / 30)), got = try await frame(g, at)
                #expect(abs(still - want) <= 2 && abs(got - want) <= 2, "from \(start), frame \(at): still \(still), film \(got), wanted \(want)")
            }
        }
    }
}
