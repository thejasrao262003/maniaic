import AVFoundation
import CoreImage
import VideoToolbox
import Vision

/// Works out how a camera moved, so the picture can be held steady.
public enum Steadier {
    /// Movement between neighbouring frames, in shares of the frame. Kept in ten-second parts so trimming a clip never starts over.
    struct Step: Codable { var t: Float, x: Float, y: Float }
    static let part = 10.0

    static func steps(_ clip: SourceClip, _ span: TimeSpan, progress: (@Sendable (Double) -> Void)? = nil) async throws -> [Step] {
        let a = Int(max(0, span.start) / part), b = max(a, Int((min(span.end, clip.duration) - 1e-6) / part))
        var out: [Step] = []
        for k in a...b {
            try Task.checkCancellation()
            let u = try Derived.url(clip, "steady1 \(k)", "json")
            if let d = try? Data(contentsOf: u), let s = try? JSONDecoder().decode([Step].self, from: d) { out += s }
            else { let s = try await measure(clip, k); try JSONEncoder().encode(s).write(to: u, options: .atomic); out += s }
            progress?(Double(k - a + 1) / Double(b - a + 1))
        }
        return out
    }
    /// Does the slow part ahead of time.
    public static func prepare(_ clip: SourceClip, _ span: TimeSpan, progress: (@Sendable (Double) -> Void)? = nil) async throws { _ = try await steps(clip, span, progress: progress) }

    private static func measure(_ clip: SourceClip, _ k: Int) async throws -> [Step] {
        let asset = AVURLAsset(url: clip.url)
        guard let v = try await asset.loadTracks(withMediaType: .video).first else { return [] }
        let (size, tf) = try await v.load(.naturalSize, .preferredTransform)
        let s = 320 / max(size.width, size.height), W = Int(size.width * s / 2) * 2, H = Int(size.height * s / 2) * 2
        let r = try AVAssetReader(asset: asset), o = AVAssetReaderTrackOutput(track: v, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelBufferWidthKey as String: W, kCVPixelBufferHeightKey as String: H])
        o.alwaysCopiesSampleData = false
        // One frame earlier, so the first step has something to compare with.
        let from = Double(k) * part, lead = from > 0 ? clip.rate.frame * 1.5 : 0
        r.timeRange = CMTimeRange(start: CMTime(seconds: from - lead, preferredTimescale: 60000), duration: CMTime(seconds: part + lead, preferredTimescale: 60000)); r.add(o); r.startReading()
        var out: [Step] = [], prev: CVPixelBuffer?
        while let b = o.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let p = CMSampleBufferGetImageBuffer(b) else { continue }
            let t = CMSampleBufferGetPresentationTimeStamp(b).seconds; defer { prev = p }
            guard t >= from - 1e-4, t < from + part - 1e-4 else { continue }
            var x = 0.0, y = 0.0
            if let q = prev {
                let req = VNTranslationalImageRegistrationRequest(targetedCVPixelBuffer: q)
                try? VNImageRequestHandler(cvPixelBuffer: p).perform([req])
                if let a = (req.results?.first as? VNImageTranslationAlignmentObservation)?.alignmentTransform, abs(a.tx) < Double(W) / 6, abs(a.ty) < Double(H) / 6 { x = a.tx / Double(W); y = a.ty / Double(H) }
            }
            // Turned footage was measured on its side.
            let up = CGPoint(x: x, y: y).applying(CGAffineTransform(a: tf.a, b: -tf.b, c: -tf.c, d: tf.d, tx: 0, ty: 0))
            out.append(Step(t: Float(t), x: Float(up.x), y: Float(up.y)))
        }
        return out
    }

    /// The nudge for each frame that turns the real path into a smooth one.
    static func path(_ s: [Step], amount: Double) -> (zoom: Double, shift: @Sendable (Double) -> CGPoint) {
        guard s.count > 2 else { return (1, { _ in .zero }) }
        var x = 0.0, y = 0.0, p: [(Double, Double)] = []
        for v in s { x += Double(v.x); y += Double(v.y); p.append((x, y)) }   // where the scene has drifted to since the first frame
        let fps = Double(s.count - 1) / max(0.01, Double(s.last!.t - s[0].t)), w = max(2, Int(fps * (0.3 + 0.9 * amount)))
        let most = 0.02 + 0.06 * amount
        var fix: [CGPoint] = []; var peak = 0.0
        for i in p.indices {
            var sx = 0.0, sy = 0.0, k = 0.0
            for j in max(0, i - w)...min(p.count - 1, i + w) { let g = exp(-pow(Double(j - i) / Double(w) * 2, 2)); sx += p[j].0 * g; sy += p[j].1 * g; k += g }
            let dx = min(max(sx / k - p[i].0, -most), most), dy = min(max(sy / k - p[i].1, -most), most)
            peak = max(peak, abs(dx), abs(dy)); fix.append(CGPoint(x: dx, y: dy))
        }
        let t = s.map { Double($0.t) }, shifts = fix
        return (1 + 2 * peak + 0.002, { at in
            var lo = 0, hi = t.count; while lo < hi { let m = (lo + hi) / 2; if t[m] < at - 0.002 { lo = m + 1 } else { hi = m } }
            // The frame on screen is the last one at or before this moment.
            let i = min(lo < t.count && t[lo] <= at + 0.002 ? lo : max(0, lo - 1), t.count - 1); return shifts[i]
        })
    }
}

/// Follows something through the picture.
public enum Tracker {
    /// Follows what's inside `box` (shares of the finished frame, from the bottom left) in the cut's own picture. Returns how far its middle moved at each moment.
    public static func follow(_ box: CGRect, in cut: Cut, project: Project, cache: MediaCache, from: Double, to: Double, progress: (@Sendable (Double) -> Void)? = nil) async throws -> [(time: Double, x: Double, y: Double)] {
        // Watch the footage alone: no captions, titles or the thing that will do the following.
        var bare = cut; bare.items.removeAll { $0.kind == .title || $0.kind == .adjust || $0.kind == .graphic }; bare.captions.on = false
        let p = try await Compositor.build(bare, project: project, cache: cache, short: 540, from: from)
        guard let vc = p.videoComposition else { throw ManiaicError("There's no picture to follow here.") }
        let tracks = try await p.composition.loadTracks(withMediaType: .video)
        let r = try AVAssetReader(asset: p.composition), o = AVAssetReaderVideoCompositionOutput(videoTracks: tracks, videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        o.videoComposition = vc; r.add(o)
        r.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 60000), end: CMTime(seconds: min(to, p.length), preferredTimescale: 60000))
        guard r.startReading() else { throw r.error ?? ManiaicError("Couldn't read the picture.") }
        let frame = CGRect(x: 0, y: 0, width: 1, height: 1), start = box.intersection(frame)
        guard start.width > 0.01, start.height > 0.01 else { throw ManiaicError("Put the box over something in the picture first.") }
        let seq = VNSequenceRequestHandler()
        var last = VNDetectedObjectObservation(boundingBox: start), out: [(Double, Double, Double)] = [(from, 0, 0)], first = true, lost = 0
        while let b = o.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let px = CMSampleBufferGetImageBuffer(b) else { continue }
            let t = CMSampleBufferGetPresentationTimeStamp(b).seconds
            let q = VNTrackObjectRequest(detectedObjectObservation: last); q.trackingLevel = .accurate
            try seq.perform([q], on: px)
            guard let n = q.results?.first as? VNDetectedObjectObservation else { break }
            if first { first = false; last = n; continue }
            if n.confidence < 0.3 { lost += 1; if lost > 8 { break }; continue }
            lost = 0; last = n; out.append((t, n.boundingBox.midX - start.midX, n.boundingBox.midY - start.midY))
            progress?((t - from) / max(0.1, to - from))
        }
        guard out.count > 2 else { throw ManiaicError("Couldn't follow that. Try a bigger box around something with clear edges.") }
        return out.map { (time: $0.0, x: $0.1, y: $0.2) }
    }
}

extension Item {
    /// Rides along with tracked movement, using as few position keys as it takes.
    public mutating func ride(_ path: [(time: Double, x: Double, y: Double)]) {
        let x0 = look.value(.x, at: (path.first?.time ?? at) - at), y0 = look.value(.y, at: (path.first?.time ?? at) - at)
        // Following again from further on keeps the part already followed.
        let from = (path.first?.time ?? at) - at - 0.02, before = [Param.x, .y].map { p in (p, (look.keys[p] ?? []).filter { $0.time < from }) }
        for (p, k) in before { look.clearKeys(p); k.forEach { look.setKey(p, at: $0.time, $0.value) } }
        var kept: [Int] = path.isEmpty ? [] : [0]
        for i in path.indices.dropFirst() { if path[i].time - path[kept.last!].time >= 0.12 || i == path.count - 1 { kept.append(i) } }
        for i in kept { look.setKey(.x, at: path[i].time - at, x0 + path[i].x); look.setKey(.y, at: path[i].time - at, y0 + path[i].y) }
    }
}

/// Draws the frames in between, so slow motion looks smooth.
enum Smoother {
    static func make(_ clip: SourceClip, _ span: TimeSpan, times factor: Int, from l: MediaCache.Loaded) async throws -> URL {
        guard span.length <= Segment.longestSmooth else { throw ManiaicError("Smooth slow motion works on clips up to a minute long. Split this one first.") }
        let out = try Derived.url(clip, String(format: "smooth1 %.4f %.4f %d", span.start, span.end, factor), "mov")
        if FileManager.default.fileExists(atPath: out.path) { return out }
        guard VTFrameRateConversionConfiguration.isSupported else { throw ManiaicError("Smooth slow motion needs a Mac with Apple silicon.") }
        guard let v = l.video, let asset = v.asset else { throw ManiaicError("There's no picture to slow down.") }
        let w = Int(l.size.width), h = Int(l.size.height)
        guard let conf = VTFrameRateConversionConfiguration(frameWidth: w, frameHeight: h, usePrecomputedFlow: false, qualityPrioritization: .normal, revision: VTFrameRateConversionConfiguration.defaultRevision) else { throw ManiaicError("This footage is too big for smooth slow motion.") }
        let proc = VTFrameProcessor(); try proc.startSession(configuration: conf); defer { proc.endSession() }
        let half = kCVPixelFormatType_64RGBAHalf
        let r = try AVAssetReader(asset: asset), o = AVAssetReaderTrackOutput(track: v, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: half, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]])
        r.timeRange = CMTimeRange(start: CMTime(seconds: span.start, preferredTimescale: 60000), end: CMTime(seconds: span.end, preferredTimescale: 60000)); r.add(o)
        guard r.startReading() else { throw r.error ?? ManiaicError("Couldn't read this clip.") }
        let tmp = Analysis.tempFile("mov"); defer { try? FileManager.default.removeItem(at: tmp) }
        let wr = try AVAssetWriter(url: tmp, fileType: .mov), i = AVAssetWriterInput(mediaType: .video, outputSettings: l.tone.copy(w, h))
        i.transform = l.transform
        let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: half, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]])
        wr.add(i); guard wr.startWriting() else { throw wr.error ?? ManiaicError("Couldn't make smooth slow motion.") }; wr.startSession(atSourceTime: .zero)
        func put(_ b: CVPixelBuffer, _ t: Double) async throws {
            while !i.isReadyForMoreMediaData { if wr.status != .writing { throw wr.error ?? ManiaicError("Couldn't make smooth slow motion.") }; try await Task.sleep(for: .milliseconds(2)) }
            ad.append(b, withPresentationTime: CMTime(seconds: max(0, t - span.start), preferredTimescale: 60000))
        }
        let phases = (1..<factor).map { Float($0) / Float(factor) }
        var prev: (CVPixelBuffer, Double)?
        while let s = o.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let b = CMSampleBufferGetImageBuffer(s) else { continue }
            let t = CMSampleBufferGetPresentationTimeStamp(s).seconds
            if let (a, ta) = prev {
                var mids: [CVPixelBuffer] = []
                for _ in phases { var p: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, ad.pixelBufferPool!, &p); guard let p else { throw ManiaicError("Ran out of memory while slowing this down.") }; CVBufferPropagateAttachments(a, p); mids.append(p) }
                let time = { (x: Double) in CMTime(seconds: x, preferredTimescale: 60000) }
                guard let fa = VTFrameProcessorFrame(buffer: a, presentationTimeStamp: time(ta)), let fb = VTFrameProcessorFrame(buffer: b, presentationTimeStamp: time(t)),
                      let q = VTFrameRateConversionParameters(sourceFrame: fa, nextFrame: fb, opticalFlow: nil, interpolationPhase: phases, submissionMode: .sequential, destinationFrames: zip(mids, phases).compactMap { VTFrameProcessorFrame(buffer: $0, presentationTimeStamp: time(ta + (t - ta) * Double($1))) }) else { throw ManiaicError("Couldn't make smooth slow motion from this footage.") }
                _ = try await proc.process(parameters: q)
                for (m, p) in zip(mids, phases) { try await put(m, ta + (t - ta) * Double(p)) }
            }
            try await put(b, t); prev = (b, t)
        }
        i.markAsFinished(); await wr.finishWriting()
        guard wr.status == .completed else { throw wr.error ?? ManiaicError("Couldn't make smooth slow motion.") }
        try? FileManager.default.moveItem(at: tmp, to: out)
        return out
    }
}

/// Small copies of big footage, for editing without stutter. Exports always use the originals.
public enum Proxy {
    public static func helps(_ c: SourceClip) -> Bool { c.hasVideo && !c.isImage && c.nest == nil && min(c.width, c.height) > 1080 }
    static func url(_ c: SourceClip) -> URL? { (try? Derived.url(c, "proxy1", "mov")).flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } }
    public static func ready(_ c: SourceClip) -> Bool { url(c) != nil }
    /// The small copy, when there is one.
    public static func small(_ c: SourceClip) -> URL? { helps(c) ? url(c) : nil }
    public static func make(_ c: SourceClip, progress: (@Sendable (Double) -> Void)? = nil) async throws {
        guard helps(c), url(c) == nil else { return }
        let to = try Derived.url(c, "proxy1", "mov"), tmp = Analysis.tempFile("mov"); defer { try? FileManager.default.removeItem(at: tmp) }
        guard let s = AVAssetExportSession(asset: AVURLAsset(url: c.url), presetName: AVAssetExportPreset1280x720) else { throw ManiaicError("Couldn't make a small copy of \(c.name).") }
        let watch = Task { for await st in s.states(updateInterval: 0.3) { if case .exporting(let p) = st { progress?(p.fractionCompleted) } } }; defer { watch.cancel() }
        try await s.export(to: tmp, as: .mov)
        try? FileManager.default.moveItem(at: tmp, to: to)
    }
}
