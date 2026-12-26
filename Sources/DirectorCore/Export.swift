import AVFoundation

public enum Exporter {
    public enum Preset: String, CaseIterable, Sendable {
        case source, hd, uhd, hevc, prores, sound
        public var title: String {
            switch self {
            case .source: "Same as footage (H.264)"
            case .hd: "1080p for YouTube, TikTok, Reels"
            case .uhd: "4K for YouTube"
            case .hevc: "4K, smaller file (HEVC)"
            case .prores: "ProRes, for more editing"
            case .sound: "Sound only (M4A)"
            }
        }
        public var ext: String { switch self { case .prores: "mov"; case .sound: "m4a"; default: "mp4" } }
        public var short: Double? { switch self { case .hd: 1080; case .uhd, .hevc: 2160; default: nil } }
    }

    public static func movie(_ cut: Cut, project: Project, cache: MediaCache, to url: URL, preset: Preset = .source, progress: (@Sendable (Double) -> Void)? = nil) async throws {
        guard cut.fullDuration > 0 else { throw DirectorError("This cut is empty.") }
        let p = try await Compositor.build(cut, project: project, cache: cache, videoless: preset == .sound, short: preset.short)
        let sound = !p.hasPicture
        let name = sound ? AVAssetExportPresetAppleM4A : preset == .prores ? AVAssetExportPresetAppleProRes422LPCM : preset == .hevc ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHighestQuality
        guard let s = AVAssetExportSession(asset: p.composition, presetName: name) else { throw DirectorError("macOS can't export this footage.") }
        s.audioMix = p.audioMix; s.videoComposition = p.videoComposition; s.audioTimePitchAlgorithm = .spectral
        let type: AVFileType = sound ? .m4a : preset == .prores ? .mov : .mp4
        s.shouldOptimizeForNetworkUse = type == .mp4
        // Write beside the target, then swap, so a failed export never destroys an older file.
        let part = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).\(sound ? "m4a" : preset.ext)")
        let watch = Task { for await st in s.states(updateInterval: 0.2) { if case .exporting(let pr) = st { progress?(pr.fractionCompleted) } } }
        defer { watch.cancel(); try? FileManager.default.removeItem(at: part) }
        try await s.export(to: part, as: type)
        if FileManager.default.fileExists(atPath: url.path) { _ = try FileManager.default.replaceItemAt(url, withItemAt: part) } else { try FileManager.default.moveItem(at: part, to: url) }
        progress?(1)
    }

    /// One finished frame, as a picture.
    public static func still(_ cut: Cut, project: Project, cache: MediaCache, at t: Double, maxSide: Double = 1280) async throws -> CGImage {
        let p = try await Compositor.build(cut, project: project, cache: cache, short: 1080)
        guard let vc = p.videoComposition else { throw DirectorError("This cut has no picture.") }
        let g = AVAssetImageGenerator(asset: p.composition); g.videoComposition = vc; g.maximumSize = CGSize(width: maxSide, height: maxSide)
        g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        let end = max(0, p.layout.total - project.rate.frame)
        return try await g.image(at: CMTime(seconds: min(max(0, project.rate.snap(t)), end), preferredTimescale: 60000)).image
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
        return o
    }
    /// Main-track pieces at normal speed, which is what other editors can read back reliably.
    static func basic(_ cut: Cut) -> [Segment] { cut.segments.filter { $0.freeze == 0 }.map { var s = $0; s.speed = 1; s.rampTo = nil; s.reversed = false; return s } }

    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Final Cut Pro, also read by DaVinci Resolve.
    public static func fcpxml(_ cut: Cut, project: Project, title: String) -> String {
        let r = project.rate, segments = basic(cut)
        func t(_ frames: Int) -> String { "\(frames * r.den)/\(r.num)s" }
        let used = project.clips.filter { c in segments.contains { $0.source == c.id } }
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
        let segments = basic(cut), r = project.rate, base = Int(r.fps.rounded()), rate = "<rate><timebase>\(base)</timebase><ntsc>\(r.den == 1001 ? "TRUE" : "FALSE")</ntsc></rate>"
        let used = project.clips.filter { c in segments.contains { $0.source == c.id } }
        let v = used.first(where: \.hasVideo), total = segments.reduce(0) { $0 + r.frames($1.length) }
        var defined: Set<UUID> = []
        func items(_ audio: Bool) -> String {
            var at = 0, out = ""
            for (k, s) in segments.enumerated() {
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

    public static func srt(_ cut: Cut, project: Project) -> String {
        func stamp(_ s: Double) -> String { let ms = Int((s * 1000).rounded()); return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, ms / 60000 % 60, ms / 1000 % 60, ms % 1000) }
        return CaptionMaker.lines(cut, project: project, maxCharacters: 42).enumerated().map { i, l in
            "\(i + 1)\n\(stamp(l.start)) --> \(stamp(l.end))\n\(l.words.map(\.text).joined(separator: " "))\n"
        }.joined(separator: "\n")
    }
}
