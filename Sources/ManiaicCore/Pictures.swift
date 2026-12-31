import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Exports that aren't one ordinary video file: a folder of PNG pictures, and GIFs.
extension Exporter {
    /// The longest GIF. Longer ones get huge, and most places refuse them.
    public static let longestGIF = 60.0

    /// Every finished frame of a stretch, in order.
    private static func frames(_ p: Playable, part: CMTimeRange, each f: (CGImage, Int) async throws -> Void) async throws {
        guard let vc = p.videoComposition else { throw ManiaicError("This cut has no picture.") }
        let r = try AVAssetReader(asset: p.composition), o = AVAssetReaderVideoCompositionOutput(videoTracks: try await p.composition.loadTracks(withMediaType: .video), videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        o.videoComposition = vc; o.alwaysCopiesSampleData = false; r.timeRange = part; r.add(o); defer { r.cancelReading() }
        guard r.startReading() else { throw r.error ?? ManiaicError("Couldn't read the cut.") }
        var n = 0
        while let b = o.copyNextSampleBuffer() {
            try Task.checkCancellation(); guard let px = CMSampleBufferGetImageBuffer(b) else { continue }
            let i = CIImage(cvPixelBuffer: px, options: [.colorSpace: Renderer.space as Any])   // knows from the buffer how see-through pixels are stored
            guard let g = Renderer.ctx.createCGImage(i, from: i.extent, format: .RGBA8, colorSpace: Renderer.space) else { throw ManiaicError("Couldn't draw frame \(n + 1).") }
            try await f(g, n); n += 1
        }
        guard r.status == .completed, n > 0 else { throw r.error ?? ManiaicError("The export stopped early.") }
    }

    private static func count(_ p: Playable, _ part: CMTimeRange) -> Double { max(1, part.duration.seconds / max(p.videoComposition?.frameDuration.seconds ?? 1 / 30, 0.001)) }

    /// 00001.png and so on, in a new folder.
    static func pictures(_ p: Playable, part: CMTimeRange, to dir: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); let all = count(p, part)
        try await withThrowingTaskGroup(of: Void.self) { g in
            var going = 0
            try await frames(p, part: part) { i, n in
                if going >= 6 { try await g.next(); going -= 1 }
                going += 1; let u = dir.appendingPathComponent(String(format: "%05d.png", n + 1))
                g.addTask {
                    guard let d = CGImageDestinationCreateWithURL(u as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw ManiaicError("Couldn't write \(u.lastPathComponent).") }
                    CGImageDestinationAddImage(d, i, nil); guard CGImageDestinationFinalize(d) else { throw ManiaicError("Couldn't write \(u.lastPathComponent). The disk may be full.") }
                }
                progress(min(1, Double(n + 1) / all))
            }
            try await g.waitForAll()
        }
    }

    /// GIFs count time in hundredths of a second, so each frame's wait is rounded without letting the error add up.
    static func waits(_ n: Int, _ frame: Double) -> [Int] { (0..<n).map { Int((Double($0 + 1) * frame * 100).rounded()) - Int((Double($0) * frame * 100).rounded()) } }

    static func gif(_ p: Playable, part: CMTimeRange, to url: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let all = count(p, part), frame = p.videoComposition?.frameDuration.seconds ?? 1 / 15, w = waits(Int(all.rounded(.up)) + 2, frame)
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, Int(all.rounded()), nil) else { throw ManiaicError("Couldn't write the GIF.") }
        CGImageDestinationSetProperties(d, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        try await frames(p, part: part) { i, n in
            let s = Double(n < w.count ? w[n] : Int((frame * 100).rounded())) / 100
            CGImageDestinationAddImage(d, i, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: s, kCGImagePropertyGIFUnclampedDelayTime: s]] as CFDictionary); progress(min(0.95, Double(n + 1) / all * 0.95))
        }
        guard CGImageDestinationFinalize(d) else { throw ManiaicError("Couldn't finish the GIF.") }
    }
}

public extension Cut {
    /// The cut without its main footage: titles, designs, captions, overlays and added sound.
    /// The voice channel goes quiet, not the clips: captions skip clips that are muted.
    var dressing: Cut { var c = self; c.setTrack("main") { $0.hidden = true }; var voice = Channel(); voice.mute = true; c.mixer["voice"] = voice; for i in c.items.indices { c.items[i].duck = false }; return c }
}
