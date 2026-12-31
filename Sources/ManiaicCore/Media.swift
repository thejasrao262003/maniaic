import Accelerate
import AVFoundation
import CoreImage
import CryptoKit
import ImageIO
import Vision

/// Files MANIAIC makes from footage and can always make again.
public enum Derived {
    /// Checks keep theirs with the rest of their own files.
    public static let folder = ProcessInfo.processInfo.environment["MANIAIC_CACHE"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("MANIAIC")
    static func url(_ clip: SourceClip, _ what: String, _ ext: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let a = try FileManager.default.attributesOfItem(atPath: clip.path)
        let stamp = "\(clip.path)|\(a[.size] ?? 0)|\((a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)|\(what)"
        return folder.appendingPathComponent(SHA256.hash(data: Data(stamp.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() + "." + ext)
    }
}

/// Still pictures and GIFs.
final class Still: @unchecked Sendable {
    let frames: [(CIImage, Double)]
    let total: Double
    let size: CGSize
    init?(_ url: URL) {
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(s) > 0 else { return nil }
        var f: [(CIImage, Double)] = []
        for i in 0..<min(CGImageSourceGetCount(s), 600) {
            let o: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: CGImageSourceGetCount(s) > 1 ? 1080 : 4096]
            guard let img = CGImageSourceCreateThumbnailAtIndex(s, i, o as CFDictionary) else { continue }
            let g = (CGImageSourceCopyPropertiesAtIndex(s, i, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let d = (g?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? (g?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
            f.append((CIImage(cgImage: img), max(0.02, d)))
        }
        guard let first = f.first else { return nil }
        frames = f; total = f.reduce(0) { $0 + $1.1 }; size = first.0.extent.size
    }
    func image(at t: Double) -> CIImage {
        guard frames.count > 1 else { return frames[0].0 }
        var x = max(0, t).truncatingRemainder(dividingBy: total)
        for (i, d) in frames { if x < d { return i }; x -= d }
        return frames[0].0
    }
}

/// Loaded tracks for the clips, so rebuilding after each edit is quick.
public actor MediaCache {
    struct Loaded: @unchecked Sendable {
        var video: AVAssetTrack?, audio: AVAssetTrack?
        var size = CGSize.zero, transform = CGAffineTransform.identity
        var videoRange = CMTimeRange.zero, audioRange = CMTimeRange.zero
        var keep: [AVAsset] = []
        var still: Still?
        var model: Model?
        var tone = Tone()
    }
    private var loaded: [String: Loaded] = [:]
    private var blankTrack: (AVAsset, AVAssetTrack)?
    private var photos: [String: Board.Photo] = [:]
    public init() {}

    /// One picture of a clip for a design to show: the photo itself, or a moment from the middle of footage.
    func photo(_ c: SourceClip) async -> Board.Photo? {
        if let p = photos[c.path] { return p }
        guard let f = try? await AutoColour.frame(c, at: c.isImage ? 0 : c.duration * 0.4, maxSide: 1600) else { return nil }
        let i = CIImage(cgImage: f), k = min(1, 1600 / max(i.extent.width, i.extent.height)), p = Board.Photo(key: "\(c.id)|\(c.path.hashValue)", image: k < 1 ? i.transformed(by: CGAffineTransform(scaleX: k, y: k), highQualityDownsample: true) : i); photos[c.path] = p; return p
    }

    static func open(_ url: URL) async throws -> Loaded {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        var l = Loaded(); l.keep = [asset]
        l.video = try await asset.loadTracks(withMediaType: .video).first; l.audio = try await asset.loadTracks(withMediaType: .audio).first
        if let v = l.video { (l.size, l.transform, l.videoRange) = try await v.load(.naturalSize, .preferredTransform, .timeRange); l.tone = await Tone.of(v) }
        if let a = l.audio { l.audioRange = try await a.load(.timeRange) }
        return l
    }

    func get(_ clip: SourceClip, wide: Bool = false, proxy: Bool = false) async throws -> Loaded {
        let small = proxy ? Proxy.url(clip) : nil
        let key = "\(clip.path)|\(clip.voice.rawValue)\(wide ? "|wide" : "")\(small == nil ? "" : "|small")"
        if let l = loaded[key] { return l }
        guard FileManager.default.fileExists(atPath: clip.path) else { throw ManiaicError("\(clip.name) has moved. Use Locate in the footage list.") }
        var l: Loaded
        if clip.isModel {
            l = Loaded(); l.model = try await Model.load(clip.url); l.size = CGSize(width: Model.side, height: Model.side)
        } else if clip.isImage {
            guard let s = Still(clip.url) else { throw ManiaicError("macOS can't open the picture \(clip.name).") }
            l = Loaded(); l.still = s; l.size = s.size
        } else {
            l = try await Self.open(clip.url)
            // Small copies are ordinary footage, so HDR footage plays from the original.
            if l.tone.hdr == nil, let small, let s = try? await Self.open(small), s.video != nil { l.video = s.video; l.videoRange = s.videoRange; l.transform = s.transform; l.keep += s.keep }
            if clip.voice != .off, l.audio != nil {
                let c = try await Self.open(try await VoiceCleaner.clean(clip))
                l.audio = c.audio; l.audioRange = c.audioRange; l.keep += c.keep
            }
        }
        if wide, let a = l.audio, let f = try await a.load(.formatDescriptions).first, (f.audioStreamBasicDescription?.mChannelsPerFrame ?? 2) == 1 {
            let c = try await Self.open(try await Widener.make(clip, a))
            l.audio = c.audio; l.audioRange = c.audioRange; l.keep += c.keep
        }
        loaded[key] = l
        return l
    }

    /// A stretch of a clip rendered backwards.
    func reversed(_ clip: SourceClip, _ span: TimeSpan) async throws -> Loaded {
        let key = String(format: "%@|rev|%.4f|%.4f|%@", clip.path, span.start, span.end, clip.voice.rawValue)
        if let l = loaded[key] { return l }
        let l = try await Self.open(try await Reverser.make(clip, span, from: try await get(clip)))
        loaded[key] = l
        return l
    }

    /// A stretch of a clip with extra frames drawn in between.
    func smoothed(_ clip: SourceClip, _ span: TimeSpan, times: Int) async throws -> Loaded {
        let key = String(format: "%@|smooth|%.4f|%.4f|%d", clip.path, span.start, span.end, times)
        if let l = loaded[key] { return l }
        let l = try await Self.open(try await Smoother.make(clip, span, times: times, from: try await get(clip)))
        loaded[key] = l
        return l
    }

    /// A stretch of a clip with the noise taken out, as a clip of its own, and where on the original's clock it starts.
    func quieted(_ clip: SourceClip, _ span: TimeSpan, amount: Double) async throws -> (clip: SourceClip, media: Loaded, from: Double) {
        let s = Quieter.padded(span, clip.duration), url = try await Quieter.make(clip, s, amount: amount, from: try await get(clip)), key = url.path + "|quiet"
        var c = clip; c.path = url.path; c.duration = s.length; c.voice = .off; c.nest = nil
        if let l = loaded[key] { return (c, l, s.start) }
        let l = try await Self.open(url); loaded[key] = l
        return (c, l, s.start)
    }

    /// Black frames that hold the timeline open where no footage plays.
    func blank() async throws -> AVAssetTrack {
        if let b = blankTrack { return b.1 }
        try FileManager.default.createDirectory(at: Derived.folder, withIntermediateDirectories: true)
        let url = Derived.folder.appendingPathComponent("blank-1.mp4")
        if !FileManager.default.fileExists(atPath: url.path) {
            let tmp = Analysis.tempFile("mp4"); defer { try? FileManager.default.removeItem(at: tmp) }
            let w = try AVAssetWriter(url: tmp, fileType: .mp4)
            let i = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64])
            let a = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64])
            w.add(i); w.startWriting(); w.startSession(atSourceTime: .zero)
            var pb: CVPixelBuffer?; CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &pb)
            CVPixelBufferLockBaseAddress(pb!, []); memset(CVPixelBufferGetBaseAddress(pb!), 0, CVPixelBufferGetDataSize(pb!)); CVPixelBufferUnlockBaseAddress(pb!, [])
            for n in 0..<60 { while !i.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }; a.append(pb!, withPresentationTime: CMTime(value: Int64(n), timescale: 30)) }
            i.markAsFinished(); await w.finishWriting()
            guard w.status == .completed else { throw w.error ?? ManiaicError("Couldn't prepare the timeline.") }
            try? FileManager.default.moveItem(at: tmp, to: url)
        }
        let l = try await Self.open(url)
        blankTrack = (l.keep[0], l.video!)
        return l.video!
    }

    public func forget(_ path: String) { loaded = loaded.filter { !$0.key.hasPrefix(path + "|") } }
}

/// Plays a stretch of footage backwards by writing it out in reverse.
enum Reverser {
    static func make(_ clip: SourceClip, _ span: TimeSpan, from l: MediaCache.Loaded) async throws -> URL {
        guard span.length <= Segment.longestReverse else { throw ManiaicError("Reverse works on clips up to two minutes long. Split this one first.") }
        let out = try Derived.url(clip, String(format: "rev %.4f %.4f %@", span.start, span.end, clip.voice.rawValue), "mov")
        if FileManager.default.fileExists(atPath: out.path) { return out }
        let tmp = Analysis.tempFile("mov"); defer { try? FileManager.default.removeItem(at: tmp) }
        let w = try AVAssetWriter(url: tmp, fileType: .mov)
        var vin: AVAssetWriterInput?, adaptor: AVAssetWriterInputPixelBufferAdaptor?, ain: AVAssetWriterInput?
        if l.video != nil {
            let i = AVAssetWriterInput(mediaType: .video, outputSettings: l.tone.copy(Int(l.size.width), Int(l.size.height)))
            i.transform = l.transform
            adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: nil); w.add(i); vin = i
        }
        var samples: [Int16] = []
        if let a = l.audio, let asset = a.asset {
            let r = try AVAssetReader(asset: asset), o = AVAssetReaderTrackOutput(track: a, outputSettings: Analysis.pcm(48000, 1))
            r.timeRange = CMTimeRange(start: CMTime(seconds: span.start, preferredTimescale: 48000), end: CMTime(seconds: span.end, preferredTimescale: 48000)); r.add(o); r.startReading()
            while let b = o.copyNextSampleBuffer() { samples += Analysis.int16(b) }
            samples.reverse()
            let i = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128000]); w.add(i); ain = i
        }
        guard w.startWriting() else { throw w.error ?? ManiaicError("Couldn't reverse this clip.") }
        w.startSession(atSourceTime: .zero)
        // Feed both inputs side by side; a writer waits for whichever is behind.
        async let sound: Void = {
            guard let ain else { return }
            var at = 0
            while at < samples.count {
                while !ain.isReadyForMoreMediaData { if w.status != .writing { return }; try await Task.sleep(for: .milliseconds(2)) }
                let n = min(4800, samples.count - at)
                if let b = Analysis.sampleBuffer(Array(samples[at..<(at + n)]), rate: 48000, at: at) { ain.append(b) }
                at += n
            }
            ain.markAsFinished()
        }()
        if let v = l.video, let asset = v.asset, let vin, let adaptor {
            var hi = span.end
            while hi > span.start + 1e-4 {
                try Task.checkCancellation()
                let lo = max(span.start, hi - 0.5)
                let r = try AVAssetReader(asset: asset), o = AVAssetReaderTrackOutput(track: v, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: l.tone.pixels])
                r.timeRange = CMTimeRange(start: CMTime(seconds: lo, preferredTimescale: 60000), end: CMTime(seconds: hi, preferredTimescale: 60000)); r.add(o); r.startReading()
                var part: [(CVPixelBuffer, Double)] = []
                while let b = o.copyNextSampleBuffer() { if let p = CMSampleBufferGetImageBuffer(b) { let t = CMSampleBufferGetPresentationTimeStamp(b).seconds; if t >= lo - 1e-4, t < hi - 1e-4 { part.append((p, t)) } } }
                let frame = part.count > 1 ? (part.last!.1 - part[0].1) / Double(part.count - 1) : 1.0 / 30
                for (p, t) in part.reversed() {
                    while !vin.isReadyForMoreMediaData { if w.status != .writing { throw w.error ?? ManiaicError("Couldn't reverse this clip.") }; try await Task.sleep(for: .milliseconds(2)) }
                    adaptor.append(p, withPresentationTime: CMTime(seconds: max(0, span.end - t - frame), preferredTimescale: 60000))
                }
                hi = lo
            }
            vin.markAsFinished()
        }
        try await sound
        await w.finishWriting()
        guard w.status == .completed else { throw w.error ?? ManiaicError("Couldn't reverse this clip.") }
        try? FileManager.default.moveItem(at: tmp, to: out)
        return out
    }
}

/// One-channel sound copied to two, so it can be panned.
enum Widener {
    static func make(_ clip: SourceClip, _ track: AVAssetTrack) async throws -> URL {
        let out = try Derived.url(clip, "wide \(clip.voice.rawValue)", "wav")
        if FileManager.default.fileExists(atPath: out.path) { return out }
        let tmp = Analysis.tempFile("wav"); defer { try? FileManager.default.removeItem(at: tmp) }
        _ = try await Analysis.extractAudio(track.asset!, rate: 48000, channels: 2, to: tmp)
        try? FileManager.default.moveItem(at: tmp, to: out)
        return out
    }
}

/// Removes background noise and evens out a voice with Apple's voice isolation, on this Mac.
public enum VoiceCleaner {
    public static func clean(_ clip: SourceClip) async throws -> URL {
        let out = try Derived.url(clip, "voice3 \(clip.voice.rawValue)", "caf")
        if FileManager.default.fileExists(atPath: out.path) { return out }
        let raw = Analysis.tempFile("wav"), mid = Analysis.tempFile("caf"), tmp = Analysis.tempFile("caf")
        defer { for f in [raw, mid, tmp] { try? FileManager.default.removeItem(at: f) } }
        _ = try await Analysis.extractAudio(AVURLAsset(url: clip.url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]), rate: 48000, to: raw)
        try render(raw, to: mid, strong: clip.voice == .strong)
        try match(mid, to: raw, writing: tmp)
        try? FileManager.default.moveItem(at: tmp, to: out)
        return out
    }

    /// Brings cleaned speech back to the loudness it had, so switching cleanup on never makes a cut louder or distorted.
    static func match(_ src: URL, to like: URL, writing out: URL) throws {
        /// Loudness and peak of the talking. Pauses and hiss fall under the gate.
        func level(_ u: URL) throws -> (rms: Double, peak: Double) {
            let f = try AVAudioFile(forReading: u), b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 19200)!
            var p: [Double] = [], top: Float = 0
            while f.framePosition < f.length {
                try f.read(into: b); guard b.frameLength > 0 else { break }
                var r: Float = 0, k: Float = 0
                vDSP_measqv(b.floatChannelData![0], 1, &r, vDSP_Length(b.frameLength)); vDSP_maxmgv(b.floatChannelData![0], 1, &k, vDSP_Length(b.frameLength))
                p.append(Double(r)); top = max(top, k)
            }
            let gate = (p.max() ?? 0) * 0.03, loud = p.filter { $0 > gate }
            return (loud.isEmpty ? 0 : (loud.reduce(0, +) / Double(loud.count)).squareRoot(), Double(top))
        }
        let a = try level(like), b = try level(src)
        var g = Float(b.rms > 1e-5 ? min(a.rms / b.rms, max(a.peak, 0.5) / max(b.peak, 1e-5), 8) : 1)
        let f = try AVAudioFile(forReading: src), buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 19200)!, w = try AVAudioFile(forWriting: out, settings: f.fileFormat.settings)
        while f.framePosition < f.length {
            try f.read(into: buf); guard buf.frameLength > 0 else { break }
            for c in 0..<Int(buf.format.channelCount) { vDSP_vsmul(buf.floatChannelData![c], 1, &g, buf.floatChannelData![c], 1, vDSP_Length(buf.frameLength)) }
            try w.write(from: buf)
        }
    }

    static func render(_ src: URL, to out: URL, strong: Bool) throws {
        let file = try AVAudioFile(forReading: src), f = file.processingFormat
        let engine = AVAudioEngine(), player = AVAudioPlayerNode()
        func apple(_ t: OSType, _ s: OSType) -> AVAudioUnitEffect { AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(componentType: t, componentSubType: s, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)) }
        let iso = apple(kAudioUnitType_Effect, 0x766f6973 /* 'vois' */), eq = AVAudioUnitEQ(numberOfBands: 3), comp = apple(kAudioUnitType_Effect, kAudioUnitSubType_DynamicsProcessor)
        iso.auAudioUnit.parameterTree?.allParameters.first { $0.address == 0 }?.value = strong ? 100 : 70
        eq.bands[0].filterType = .highPass; eq.bands[0].frequency = 80; eq.bands[0].bypass = false
        eq.bands[1].filterType = .parametric; eq.bands[1].frequency = 300; eq.bands[1].bandwidth = 1; eq.bands[1].gain = -2; eq.bands[1].bypass = false
        eq.bands[2].filterType = .parametric; eq.bands[2].frequency = 3800; eq.bands[2].bandwidth = 1.4; eq.bands[2].gain = strong ? 3 : 2; eq.bands[2].bypass = false
        for (p, v) in [(kDynamicsProcessorParam_Threshold, strong ? -26 : -20), (kDynamicsProcessorParam_HeadRoom, strong ? 6 : 9), (kDynamicsProcessorParam_AttackTime, 0.005), (kDynamicsProcessorParam_ReleaseTime, 0.12), (kDynamicsProcessorParam_OverallGain, strong ? 5 : 3)] as [(AudioUnitParameterID, Float)] {
            AudioUnitSetParameter(comp.audioUnit, p, kAudioUnitScope_Global, 0, v, 0)
        }
        for n in [player, iso, eq, comp] as [AVAudioNode] { engine.attach(n) }
        engine.connect(player, to: iso, format: f); engine.connect(iso, to: eq, format: f); engine.connect(eq, to: comp, format: f); engine.connect(comp, to: engine.mainMixerNode, format: f)
        try engine.enableManualRenderingMode(.offline, format: f, maximumFrameCount: 4096)
        try engine.start(); defer { engine.stop() }
        player.scheduleFile(file, at: nil); player.play()
        let w = try AVAudioFile(forWriting: out, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: f.sampleRate, AVNumberOfChannelsKey: f.channelCount, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false])
        let buf = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096)!
        // The isolation model delays sound; drop that much from the front so lips stay in sync.
        var skip = Int(((iso.auAudioUnit.latency + comp.auAudioUnit.latency) * f.sampleRate).rounded()), left = Int(file.length)
        while left > 0 {
            guard try engine.renderOffline(4096, to: buf) == .success else { throw ManiaicError("Couldn't clean up the voice.") }
            var n = Int(buf.frameLength), from = 0
            if skip > 0 { let k = min(skip, n); skip -= k; from = k; n -= k }
            n = min(n, left); guard n > 0 else { continue }
            let o = AVAudioPCMBuffer(pcmFormat: buf.format, frameCapacity: AVAudioFrameCount(n))!; o.frameLength = AVAudioFrameCount(n)
            for ch in 0..<Int(f.channelCount) { o.floatChannelData![ch].update(from: buf.floatChannelData![ch] + from, count: n) }
            try w.write(from: o); left -= n
        }
    }
}

/// Finds the speaker's face through a clip, for reframing and picture checks.
public enum FaceScan {
    static func face(_ img: CGImage, at t: Double) -> Face? {
        let r = VNDetectFaceLandmarksRequest()
        try? VNImageRequestHandler(cgImage: img).perform([r])
        guard let f = r.results?.max(by: { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }), f.boundingBox.height > 0.06 else { return nil }
        let b = f.boundingBox, shape = b.height * Double(img.height) / max(1, b.width * Double(img.width))
        func open(_ e: VNFaceLandmarkRegion2D?) -> Double? {
            guard let p = e?.normalizedPoints, p.count > 3 else { return nil }
            let xs = p.map(\.x), ys = p.map(\.y)
            return Double((ys.max()! - ys.min()!) / max(0.001, xs.max()! - xs.min()!)) * shape
        }
        let eyes = [open(f.landmarks?.leftEye), open(f.landmarks?.rightEye)].compactMap { $0 }
        return Face(time: t, x: b.minX, y: b.minY, w: b.width, h: b.height, eyes: eyes.isEmpty ? 1 : eyes.reduce(0, +) / Double(eyes.count))
    }

    public static func scan(_ clip: SourceClip, progress: (@Sendable (Double) -> Void)? = nil) async -> [Face] {
        guard clip.hasVideo, !clip.isImage else { return [] }
        let step = max(0.5, clip.duration / 500), g = AVAssetImageGenerator(asset: AVURLAsset(url: clip.url))
        g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 640, height: 640)
        g.requestedTimeToleranceBefore = CMTime(seconds: step / 3, preferredTimescale: 600); g.requestedTimeToleranceAfter = g.requestedTimeToleranceBefore
        let times = stride(from: 0.05, to: clip.duration, by: step).map { CMTime(seconds: $0, preferredTimescale: 600) }
        var out: [Face] = [], n = 0
        for await r in g.images(for: times) {
            if Task.isCancelled { return [] }
            n += 1; if n % 10 == 0 { progress?(Double(n) / Double(times.count)) }
            if case .success(_, let img, let at) = r, let f = face(img, at: at.seconds) { out.append(f) }
        }
        return out.sorted { $0.time < $1.time }
    }

    /// One exact frame, small.
    static func frame(_ g: AVAssetImageGenerator, at t: Double) async -> CGImage? { try? await g.image(at: .near(max(0, t))).image }

    /// How much fine detail a picture has. Only meaningful compared with others from the same clip.
    static func detail(_ img: CGImage, in box: Face) -> Double {
        let w = 160, h = 160
        let r = CGRect(x: box.x * Double(img.width), y: (1 - box.y - box.h) * Double(img.height), width: box.w * Double(img.width), height: box.h * Double(img.height)).integral
        guard let c = img.cropping(to: r), let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return 0 }
        ctx.draw(c, in: CGRect(x: 0, y: 0, width: w, height: h))
        let p = ctx.data!.bindMemory(to: UInt8.self, capacity: w * h)
        var sum = 0.0, sq = 0.0
        for y in 1..<(h - 1) { for x in 1..<(w - 1) { let i = y * w + x, l = 4 * Double(p[i]) - Double(p[i - 1]) - Double(p[i + 1]) - Double(p[i - w]) - Double(p[i + w]); sum += l; sq += l * l } }
        let n = Double((w - 2) * (h - 2))
        return sq / n - pow(sum / n, 2)
    }
}

public extension CMTime {
    /// The closest moment. `CMTime(seconds:)` always rounds down, which can land just before a frame, where the clip hasn't started yet.
    static func near(_ s: Double) -> CMTime { CMTime(value: CMTimeValue((s * 60000).rounded()), timescale: 60000) }
}
