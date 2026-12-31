import AVFoundation
import CoreImage
import VideoToolbox

public enum Exporter {
    public enum Preset: String, CaseIterable, Sendable {
        case source, hd, uhd, hevc, webm, prores, alpha, webmClear, frames, gif, sound
        public var title: String {
            switch self {
            case .source: "Same as footage (H.264)"
            case .hd: "1080p for YouTube, TikTok, Reels"
            case .uhd: "4K for YouTube"
            case .hevc: "4K, smaller file (HEVC)"
            case .webm: "WebM, for websites"
            case .prores: "ProRes, for more editing"
            case .alpha: "ProRes 4444, see-through (MOV)"
            case .webmClear: "WebM, see-through, for websites and OBS"
            case .frames: "PNG pictures, see-through (folder)"
            case .gif: "GIF, small and silent"
            case .sound: "Sound only (M4A)"
            }
        }
        public var ext: String { switch self { case .prores, .alpha: "mov"; case .sound: "m4a"; case .webm, .webmClear: "webm"; case .gif: "gif"; case .frames: ""; default: "mp4" } }
        public var short: Double? { switch self { case .hd: 1080; case .uhd, .hevc: 2160; case .webm, .webmClear: 1080; case .gif: 480; default: nil } }
        /// The shorter side for a cut of this size. Pictures for websites are made smaller, never bigger.
        public func short(for own: CGSize) -> Double? { [.webm, .webmClear, .gif].contains(self) ? min(short!, own.width, own.height) : short }
        /// Written by our own code, in ordinary brightness.
        public var isWebM: Bool { self == .webm || self == .webmClear }
        /// Can be held under a size by lowering its quality.
        public var canLimit: Bool { [.source, .hd, .uhd, .hevc, .webm, .webmClear, .sound].contains(self) }
        /// Where there's no picture, the frame stays empty instead of black.
        public var isClear: Bool { self == .alpha || self == .webmClear || self == .frames }
    }

    /// Choices on top of a preset.
    public struct Options: Hashable, Sendable {
        /// Only this part of the cut.
        public var range: TimeSpan?
        /// Frames per second. Nil keeps the footage's own.
        public var fps: Double?
        /// Keeps the file under about this many megabytes.
        public var megabytes: Double?
        /// Leaves out the main footage and its sound: only titles, designs, captions and overlays.
        public var bare = false
        public init(range: TimeSpan? = nil, fps: Double? = nil, megabytes: Double? = nil, bare: Bool = false) { self.range = range; self.fps = fps; self.megabytes = megabytes; self.bare = bare }
    }

    public static func movie(_ cut: Cut, project: Project, cache: MediaCache, to url: URL, preset: Preset = .source, options: Options = Options(), progress: (@Sendable (Double) -> Void)? = nil) async throws {
        guard cut.fullDuration > 0 else { throw ManiaicError("This cut is empty.") }
        if options.bare, !cut.captions.on, !cut.visible.items.contains(where: { !$0.isSound }) { throw ManiaicError("There are no titles, captions or overlays in this cut to export on their own.") }
        var cut = options.bare ? cut.dressing : cut; if preset.isClear || preset == .gif || preset == .webm { cut.canvas.hdr = nil }
        if preset == .frames, FileManager.default.fileExists(atPath: url.path) { throw ManiaicError("There's already something called \(url.lastPathComponent) there. Choose another name.") }
        let short = preset.short(for: Compositor.renderSize(cut, project))
        let p = try await Compositor.build(cut, project: project, cache: cache, videoless: preset == .sound, short: short, clear: preset.isClear, from: options.range?.start ?? 0)
        let sound = !p.hasPicture
        let name = sound ? AVAssetExportPresetAppleM4A : preset == .prores ? AVAssetExportPresetAppleProRes422LPCM : preset == .hevc ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHighestQuality
        let begin = max(0, options.range?.start ?? 0), finish = min(options.range?.end ?? p.length, p.length)
        guard finish - begin > project.rate.frame / 2 else { throw ManiaicError("The marked range is outside the cut.") }
        let part = CMTimeRange(start: .near(begin), end: .near(finish))
        if preset.isClear || preset == .gif || preset == .webm, sound { throw ManiaicError("This cut has no picture.") }
        if preset == .gif, finish - begin > longestGIF + 0.01 { throw ManiaicError("A GIF can be up to \(Int(longestGIF)) seconds. Mark a shorter part, or export a video.") }
        if let f = options.fps.map({ preset == .gif ? min($0, 50) : $0 }) ?? (preset == .gif ? min(15, project.rate.fps) : nil), let vc = p.videoComposition { let r = FrameRate(approx: min(max(f, 1), 120)); vc.frameDuration = CMTime(value: CMTimeValue(r.den), timescale: CMTimeScale(r.num)) }
        let type: AVFileType = sound ? .m4a : preset == .prores || preset == .alpha ? .mov : .mp4
        // Write beside the target, then swap, so a failed export never destroys an older file.
        let draft = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).\(sound ? "m4a" : preset.ext)")
        defer { try? FileManager.default.removeItem(at: draft) }
        let hdr = cut.canvas.hdr == true && !sound
        if preset == .frames { try await pictures(p, part: part, to: draft) { progress?($0) } }
        else if preset == .gif { try await gif(p, part: part, to: draft) { progress?($0) } }
        else if preset == .alpha { try await encode(p, part: part, picture: 0, sound: 1, as: .clear, type: .mov, pcm: true, to: draft) { progress?($0) } }
        else if let mb = options.megabytes, mb > 0, preset.canLimit {
            try await fit(cut, project: project, cache: cache, plan: p, preset: preset, part: part, fps: options.fps, megabytes: mb, type: type, to: draft) { progress?($0) }
        } else if preset.isWebM {
            try await webm(p, part: part, clear: preset.isClear, picture: nil, sound: 128_000, to: draft) { progress?($0) }
        } else if hdr, preset != .prores, let size = p.videoComposition?.renderSize {
            // Only HEVC carries HDR well, whichever preset was asked for.
            try await encode(p, part: part, picture: Int(size.width * size.height * (options.fps ?? project.rate.fps) * 0.2), sound: 256_000, as: .hdr, type: type, to: draft) { progress?($0) }
        } else {
            guard let s = AVAssetExportSession(asset: p.composition, presetName: name) else { throw ManiaicError("macOS can't export this footage.") }
            if options.range != nil { s.timeRange = part }
            s.audioMix = p.audioMix; s.videoComposition = p.videoComposition; s.audioTimePitchAlgorithm = .spectral
            s.shouldOptimizeForNetworkUse = type == .mp4
            try await run(s, to: draft, as: type) { progress?($0) }
        }
        if FileManager.default.fileExists(atPath: url.path) { _ = try FileManager.default.replaceItemAt(url, withItemAt: draft) } else { try FileManager.default.moveItem(at: draft, to: url) }
        progress?(1)
    }

    /// Encodes to a size. The bitrate comes from the length, and the picture shrinks when there aren't enough bits to keep it clean.
    private static func fit(_ cut: Cut, project: Project, cache: MediaCache, plan: Playable, preset: Preset, part: CMTimeRange, fps: Double?, megabytes: Double, type: AVFileType, to url: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let most = megabytes * 1_000_000, seconds = part.duration.seconds, tooSmall = ManiaicError("\(megabytes.formatted()) MB is too small for \(Int(seconds.rounded())) seconds. Try a larger size or a shorter range.")
        var budget = most * 8 * 0.95 / seconds
        for _ in 0..<4 {
            var p = plan; let hasSound = !p.layout.audio.isEmpty
            let sound = !hasSound ? 0 : p.hasPicture ? (budget > 1_200_000 ? 128_000 : 64_000) : min(256_000, max(64_000, (budget / 16_000).rounded(.down) * 16_000)), picture = budget - sound
            guard p.hasPicture ? picture > 80_000 : budget > 60_000 else { throw tooSmall }
            if p.hasPicture, let full = p.videoComposition {
                let rate = fps ?? project.rate.fps, now = full.renderSize, side = min(now.width, now.height), need = preset == .hevc || preset.isWebM ? 0.022 : 0.035
                let small = [1080.0, 720, 540, 360, 270].filter { $0 < side }.map { ($0, $0 / side) }
                if picture / (now.width * now.height * rate) < need, let pick = small.first(where: { picture / (now.width * now.height * $0.1 * $0.1 * rate) >= need }) ?? small.last {
                    p = Compositor.restyle(p, cut, project: project, short: pick.0)
                }
                if let fps, let vc = p.videoComposition { let r = FrameRate(approx: min(max(fps, 1), 120)); vc.frameDuration = CMTime(value: CMTimeValue(r.den), timescale: CMTimeScale(r.num)) }
            }
            try? FileManager.default.removeItem(at: url)
            if preset.isWebM { try await webm(p, part: part, clear: preset.isClear, picture: Int(picture), sound: Int(sound), to: url, progress: progress) }
            else { try await encode(p, part: part, picture: Int(picture), sound: Int(sound), as: cut.canvas.hdr == true && p.hasPicture ? .hdr : preset == .hevc ? .hevc : .h264, type: type, to: url, progress: progress) }
            let size = Double((try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0)
            if size <= most { return }
            budget *= most / size * 0.95
        }
        throw tooSmall
    }

    /// How the picture is written. `clear` keeps see-through parts.
    enum Film { case h264, hevc, hdr, clear }
    static func encode(_ p: Playable, part: CMTimeRange, picture: Int, sound: Int, as film: Film, type: AVFileType, pcm: Bool = false, to url: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        nonisolated(unsafe) let reader = try AVAssetReader(asset: p.composition), writer = try AVAssetWriter(outputURL: url, fileType: type)
        reader.timeRange = part; writer.shouldOptimizeForNetworkUse = type == .mp4
        nonisolated(unsafe) var lines: [(AVAssetReaderOutput, AVAssetWriterInput)] = []
        if let vc = p.videoComposition {
            let o = AVAssetReaderVideoCompositionOutput(videoTracks: try await p.composition.loadTracks(withMediaType: .video), videoSettings: [AVVideoAllowWideColorKey: film == .hdr, kCVPixelBufferPixelFormatTypeKey as String: film == .hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : film == .clear ? kCVPixelFormatType_32BGRA : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
            o.videoComposition = vc
            let fps = 1 / max(vc.frameDuration.seconds, 0.001)
            var bits: [String: Any] = [AVVideoAverageBitRateKey: picture, AVVideoExpectedSourceFrameRateKey: Int(fps.rounded()), AVVideoMaxKeyFrameIntervalDurationKey: 4]
            if film == .hdr { bits[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String }
            var set: [String: Any] = [AVVideoCodecKey: film == .h264 ? AVVideoCodecType.h264 : film == .clear ? .proRes4444 : .hevc, AVVideoWidthKey: Int(vc.renderSize.width), AVVideoHeightKey: Int(vc.renderSize.height),
                AVVideoColorPropertiesKey: film == .hdr ? [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020] : [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]]
            if film != .clear { set[AVVideoCompressionPropertiesKey] = bits }
            let i = AVAssetWriterInput(mediaType: .video, outputSettings: set)
            lines.append((o, i))
        }
        let tracks = try await p.composition.loadTracks(withMediaType: .audio)
        if !tracks.isEmpty, sound > 0 {
            let o = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: Analysis.pcm(48000, 2)); o.audioMix = p.audioMix; o.audioTimePitchAlgorithm = .spectral
            lines.append((o, AVAssetWriterInput(mediaType: .audio, outputSettings: pcm ? [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false] : [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: sound])))
        }
        for (o, i) in lines { o.alwaysCopiesSampleData = false; i.expectsMediaDataInRealTime = false; reader.add(o); writer.add(i) }
        guard writer.startWriting() else { throw writer.error ?? ManiaicError("Couldn't write the file.") }
        guard reader.startReading() else { writer.cancelWriting(); throw reader.error ?? ManiaicError("Couldn't read the cut.") }
        writer.startSession(atSourceTime: part.start)
        await withTaskCancellationHandler {
            await withTaskGroup(of: Void.self) { g in
                for n in lines.indices {
                    nonisolated(unsafe) let (o, i) = lines[n]
                    g.addTask {
                        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                            nonisolated(unsafe) var over = false
                            i.requestMediaDataWhenReady(on: DispatchQueue(label: "maniaic.encode.\(n)")) {
                                while !over, i.isReadyForMoreMediaData {
                                    guard reader.status == .reading, writer.status == .writing, let b = o.copyNextSampleBuffer(), i.append(b) else { over = true; i.markAsFinished(); done.resume(); return }
                                    if n == 0 { progress(min(1, (CMSampleBufferGetPresentationTimeStamp(b) - part.start).seconds / part.duration.seconds)) }
                                }
                            }
                        }
                    }
                }
            }
        } onCancel: { reader.cancelReading() }
        if Task.isCancelled { writer.cancelWriting(); throw CancellationError() }
        guard reader.status == .completed else { writer.cancelWriting(); throw reader.error ?? writer.error ?? ManiaicError("The export stopped early.") }
        writer.endSession(atSourceTime: part.end)
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? ManiaicError("Couldn't finish the file.") }
    }

    /// Exports, and gives up with a message when nothing has moved for a while.
    private static func run(_ s: AVAssetExportSession, to url: URL, as type: AVFileType, patience: Double = 120, progress: @escaping @Sendable (Double) -> Void) async throws {
        nonisolated(unsafe) let session = s
        let job = Task { try await session.export(to: url, as: type) }
        let stuck = Task { () -> Bool in
            var last = -1.0, since = Date()
            for await st in session.states(updateInterval: 0.2) {
                guard case .exporting(let pr) = st else { since = Date(); continue }
                if pr.fractionCompleted != last { last = pr.fractionCompleted; since = Date(); progress(last) }
                if Date().timeIntervalSince(since) > patience { job.cancel(); return true }
            }
            return false
        }
        do { try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() } }
        catch {
            stuck.cancel()
            if !Task.isCancelled, await stuck.value { throw ManiaicError("The export stopped moving, so MANIAIC ended it. Try again, or export a shorter range.") }
            throw error
        }
        stuck.cancel()
    }

    /// One finished frame, as a picture.
    public static func still(_ cut: Cut, project: Project, cache: MediaCache, at t: Double, maxSide: Double = 1280) async throws -> CGImage {
        var cut = cut; cut.canvas.hdr = nil   // a still picture has the ordinary range of light
        let p = try await Compositor.build(cut, project: project, cache: cache, short: 1080, from: project.rate.snap(t))
        guard let vc = p.videoComposition else { throw ManiaicError("This cut has no picture.") }
        // Read it the way an export does. AVAssetImageGenerator never hands HEVC footage to a renderer of our own, which leaves the picture black.
        let end = max(0, p.layout.total - project.rate.frame), at = CMTime.near(min(max(0, project.rate.snap(t)), end))
        let r = try AVAssetReader(asset: p.composition), o = AVAssetReaderVideoCompositionOutput(videoTracks: try await p.composition.loadTracks(withMediaType: .video), videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        o.videoComposition = vc; o.alwaysCopiesSampleData = false; r.timeRange = CMTimeRange(start: at, duration: CMTime(seconds: project.rate.frame * 2, preferredTimescale: 60000)); r.add(o)
        guard r.startReading(), let b = o.copyNextSampleBuffer().flatMap(CMSampleBufferGetImageBuffer) else { throw r.error ?? ManiaicError("There's no picture there.") }
        defer { r.cancelReading() }
        var i = CIImage(cvPixelBuffer: b, options: [.colorSpace: Renderer.space as Any]); let k = min(1, maxSide / max(i.extent.width, i.extent.height))
        if k < 1 { i = i.transformed(by: CGAffineTransform(scaleX: k, y: k), highQualityDownsample: true) }
        guard let g = Renderer.ctx.createCGImage(i, from: CGRect(x: 0, y: 0, width: (i.extent.width).rounded(.down), height: (i.extent.height).rounded(.down)), format: .RGBA8, colorSpace: Renderer.space) else { throw ManiaicError("There's no picture there.") }
        return g
    }

    /// Things in a cut that timeline files for other editors leave out.
    public static func leftOut(_ cut: Cut, open: Bool = false) -> [String] {
        var o: [String] = []
        if !open, cut.segments.contains(where: { $0.speed != 1 || $0.rampTo != nil || $0.reversed || $0.freeze > 0 }) { o.append("speed changes and still frames") }
        if cut.segments.contains(where: { $0.transition != nil }) { o.append("transitions") }
        if cut.segments.indices.contains(where: { cut.lead($0) != 0 }) { o.append("early or late sound at joins") }
        if cut.segments.contains(where: { !$0.look.isPlain }) { o.append("colour, effects and zooms") }
        if open ? cut.items.contains(where: { $0.source == nil }) : !cut.items.isEmpty { o.append(open ? "titles and adjustment layers" : "titles, overlays and added sound") }
        if cut.captions.on { o.append("captions") }
        if !cut.mixer.isEmpty { o.append("mixer settings") }
        if cut.segments.contains(where: \.off) { o.append("clips that are turned off") }
        return o
    }
    /// Main-track pieces at normal speed, which is what other editors can read back reliably.
    static func basic(_ cut: Cut, _ project: Project) -> [Segment] { cut.segments.filter { $0.freeze == 0 || isGap($0, project) }.map { var s = $0; s.speed = 1; s.rampTo = nil; s.reversed = false; return s } }
    /// Black, a colour or a clip that's off: other editors get an empty space of the same length.
    static func isGap(_ s: Segment, _ p: Project) -> Bool { s.off || p.clip(s.source)?.isSolid == true }

    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Final Cut Pro, also read by DaVinci Resolve.
    public static func fcpxml(_ cut: Cut, project: Project, title: String) -> String {
        let r = project.rate, segments = basic(cut, project)
        func t(_ frames: Int) -> String { "\(frames * r.den)/\(r.num)s" }
        let used = project.clips.filter { c in segments.contains { $0.source == c.id && !isGap($0, project) } }
        let base = used.first(where: \.hasVideo)
        var x = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE fcpxml>\n<fcpxml version=\"1.10\">\n  <resources>\n"
        x += "    <format id=\"r0\" frameDuration=\"\(r.den)/\(r.num)s\" width=\"\(base?.width ?? 1920)\" height=\"\(base?.height ?? 1080)\"/>\n"
        for (i, c) in used.enumerated() {
            x += "    <asset id=\"a\(i)\" name=\"\(esc(c.name))\" start=\"0s\" duration=\"\(t(r.frames(c.duration)))\"\(c.hasVideo ? " hasVideo=\"1\" format=\"r0\"" : "")\(c.hasAudio ? " hasAudio=\"1\" audioSources=\"1\" audioChannels=\"2\"" : "")>\n"
            x += "      <media-rep kind=\"original-media\" src=\"\(esc(c.url.absoluteString))\"/>\n    </asset>\n"
        }
        x += "  </resources>\n  <library>\n    <event name=\"\(esc(title))\">\n      <project name=\"\(esc(title))\">\n"
        x += "        <sequence format=\"r0\" duration=\"\(t(segments.reduce(0) { $0 + r.frames($1.length) }))\" tcStart=\"0s\" tcFormat=\"NDF\">\n          <spine>\n"
        var at = 0
        for s in segments {
            if isGap(s, project) { let n = r.frames(s.length); x += "            <gap offset=\"\(t(at))\" start=\"0s\" duration=\"\(t(n))\"/>\n"; at += n; continue }
            guard let i = used.firstIndex(where: { $0.id == s.source }) else { continue }
            let n = r.frames(s.length)
            x += "            <asset-clip ref=\"a\(i)\" name=\"\(esc(used[i].name))\" offset=\"\(t(at))\" start=\"\(t(r.frames(s.start)))\" duration=\"\(t(n))\"\(s.muted ? " srcEnable=\"video\"" : "")"
            x += s.volumeDB != 0 ? "><adjust-volume amount=\"\(s.volumeDB)dB\"/></asset-clip>\n" : "/>\n"
            at += n
        }
        return x + "          </spine>\n        </sequence>\n      </project>\n    </event>\n  </library>\n</fcpxml>\n"
    }

    /// Final Cut 7 XML, which Premiere Pro imports.
    public static func premiereXML(_ cut: Cut, project: Project, title: String) -> String {
        let segments = basic(cut, project), r = project.rate, base = Int(r.fps.rounded()), rate = "<rate><timebase>\(base)</timebase><ntsc>\(r.den == 1001 ? "TRUE" : "FALSE")</ntsc></rate>"
        let used = project.clips.filter { c in segments.contains { $0.source == c.id && !isGap($0, project) } }
        let v = used.first(where: \.hasVideo), total = segments.reduce(0) { $0 + r.frames($1.length) }
        var defined: Set<UUID> = []
        func items(_ audio: Bool) -> String {
            var at = 0, out = ""
            for (k, s) in segments.enumerated() {
                if isGap(s, project) { at += r.frames(s.length); continue }
                guard let i = used.firstIndex(where: { $0.id == s.source }) else { continue }
                let c = used[i], n = r.frames(s.length), a = r.frames(s.start)
                defer { at += n }
                guard audio ? c.hasAudio && !s.muted : c.hasVideo else { continue }
                out += "<clipitem id=\"\(audio ? "a" : "v")\(k)\"><name>\(esc(c.name))</name><duration>\(r.frames(c.duration))</duration>\(rate)<start>\(at)</start><end>\(at + n)</end><in>\(a)</in><out>\(a + n)</out>"
                if defined.insert(c.id).inserted {
                    out += "<file id=\"f\(i)\"><name>\(esc(c.name))</name><pathurl>\(esc(c.url.absoluteString))</pathurl>\(rate)<duration>\(r.frames(c.duration))</duration><media>"
                    if c.hasVideo { out += "<video><samplecharacteristics><width>\(c.width)</width><height>\(c.height)</height></samplecharacteristics></video>" }
                    if c.hasAudio { out += "<audio><channelcount>2</channelcount></audio>" }
                    out += "</media></file>"
                } else { out += "<file id=\"f\(i)\"/>" }
                if audio {
                    out += "<sourcetrack><mediatype>audio</mediatype><trackindex>1</trackindex></sourcetrack>"
                    if s.volumeDB != 0 { out += "<filter><effect><name>Audio Levels</name><effectid>audiolevels</effectid><effecttype>audiolevels</effecttype><mediatype>audio</mediatype><parameter><parameterid>level</parameterid><name>Level</name><value>\(pow(10, s.volumeDB / 20))</value></parameter></effect></filter>" }
                }
                out += "</clipitem>\n"
            }
            return out
        }
        let video = items(false), audio = items(true)
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE xmeml>
        <xmeml version="4"><sequence id="s1"><name>\(esc(title))</name><duration>\(total)</duration>\(rate)<media>
        <video><format><samplecharacteristics>\(rate)<width>\(v?.width ?? 1920)</width><height>\(v?.height ?? 1080)</height></samplecharacteristics></format><track>
        \(video)</track></video>
        <audio><track>
        \(audio)</track></audio>
        </media></sequence></xmeml>

        """
    }

    /// Lines with their times. With two languages, a sentence is one cue with both.
    private static func cues(_ cut: Cut, _ p: Project) -> [(Double, Double, String)] {
        if cut.captions.both == true, cut.captions.lines == nil, let l = cut.captions.language, let book = p.translations[l] {
            return CaptionMaker.sentences(cut, project: p).map { s in let d = cut.captions.shift ?? 0, t = CaptionMaker.join(s); return (max(0, s[0].start + d), s.last!.end + d, t + (book[t].map { "\n" + $0 } ?? "")) }
        }
        return CaptionMaker.shifted(CaptionMaker.lines(cut, project: p, maxCharacters: 42), cut.captions.shift).map { ($0.start, $0.end, CaptionMaker.join($0.words)) }
    }
    public static func srt(_ cut: Cut, project: Project) -> String {
        func stamp(_ s: Double) -> String { let ms = Int((s * 1000).rounded()); return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, ms / 60000 % 60, ms / 1000 % 60, ms % 1000) }
        return cues(cut, project).enumerated().map { i, l in
            "\(i + 1)\n\(stamp(l.0)) --> \(stamp(l.1))\n\(l.2)\n"
        }.joined(separator: "\n")
    }
    /// The subtitle format browsers use.
    public static func vtt(_ cut: Cut, project: Project) -> String {
        func stamp(_ s: Double) -> String { let ms = Int((s * 1000).rounded()); return String(format: "%02d:%02d:%02d.%03d", ms / 3_600_000, ms / 60000 % 60, ms / 1000 % 60, ms % 1000) }
        return "WEBVTT\n\n" + cues(cut, project).map { "\(stamp($0.0)) --> \(stamp($0.1))\n\($0.2.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;"))\n" }.joined(separator: "\n")
    }
}
