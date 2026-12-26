import AVFoundation
import CryptoKit
import VideoToolbox

/// How a file's picture is stored, so copies Director makes keep its range of light.
struct Tone: Hashable, Sendable {
    /// The transfer function of HDR footage. Nil for ordinary footage.
    var hdr: String?
    static func of(_ t: AVAssetTrack) async -> Tone {
        guard let f = try? await t.load(.formatDescriptions).first, let x = CMFormatDescriptionGetExtension(f, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String else { return Tone() }
        return Tone(hdr: x == AVVideoTransferFunction_ITU_R_2100_HLG || x == AVVideoTransferFunction_SMPTE_ST_2084_PQ ? x : nil)
    }
    /// Reads 8 or 10 bits a colour, whichever the footage has.
    var pixels: OSType { hdr == nil ? kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange }
    /// Settings for a high-quality copy.
    func copy(_ w: Int, _ h: Int, quality: Double = 0.85) -> [String: Any] {
        var c: [String: Any] = [AVVideoQualityKey: quality], o: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: w, AVVideoHeightKey: h]
        if let hdr {
            c[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String
            o[AVVideoColorPropertiesKey] = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020, AVVideoTransferFunctionKey: hdr, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020]
        }
        o[AVVideoCompressionPropertiesKey] = c; return o
    }
}

/// Removes noise by comparing each frame with the ones around it, so still areas stop shimmering and moving ones don't smear.
enum Quieter {
    static let longest = 600.0, block = 10.0
    /// Footage is prepared in ten-second steps, so trimming a clip rarely means doing it again.
    static func padded(_ s: TimeSpan, _ duration: Double) -> TimeSpan {
        TimeSpan(max(0, ((s.start - 1.5) / block).rounded(.down) * block), min(duration, ((s.end + 1.5) / block).rounded(.up) * block))
    }
    static func make(_ clip: SourceClip, _ span: TimeSpan, amount: Double, from l: MediaCache.Loaded) async throws -> URL {
        guard span.length <= longest else { throw DirectorError("Noise reduction across frames works on clips up to ten minutes long. Split this one first.") }
        let out = try Derived.url(clip, String(format: "quiet1 %.3f %.3f %.2f", span.start, span.end, amount), "mov")
        if FileManager.default.fileExists(atPath: out.path) { return out }
        guard VTTemporalNoiseFilterConfiguration.isSupported else { throw DirectorError("Noise reduction across frames needs a newer Mac. Use the Noise slider instead.") }
        guard let v = l.video, let asset = v.asset else { throw DirectorError("There's no picture to clean up.") }
        // The filter only takes Apple's packed formats: 8 or 10 bits, video range.
        let w = Int(l.size.width), h = Int(l.size.height), kind: OSType = l.tone.hdr == nil ? kCVPixelFormatType_Lossless_420YpCbCr8BiPlanarVideoRange : kCVPixelFormatType_Lossless_420YpCbCr10PackedBiPlanarVideoRange
        guard let conf = VTTemporalNoiseFilterConfiguration(frameWidth: w, frameHeight: h, sourcePixelFormat: kind) else { throw DirectorError("This footage is too big or too small for noise reduction across frames.") }
        let proc = VTFrameProcessor(); try proc.startSession(configuration: conf); defer { proc.endSession() }
        let r = try AVAssetReader(asset: asset), o = AVAssetReaderTrackOutput(track: v, outputSettings: conf.sourcePixelBufferAttributes.merging([kCVPixelBufferPixelFormatTypeKey as String: kind]) { _, b in b })
        o.alwaysCopiesSampleData = false
        r.timeRange = CMTimeRange(start: CMTime(seconds: span.start, preferredTimescale: 60000), end: CMTime(seconds: span.end, preferredTimescale: 60000)); r.add(o)
        guard r.startReading() else { throw r.error ?? DirectorError("Couldn't read this clip.") }
        let tmp = Analysis.tempFile("mov"); defer { try? FileManager.default.removeItem(at: tmp) }
        let wr = try AVAssetWriter(url: tmp, fileType: .mov), i = AVAssetWriterInput(mediaType: .video, outputSettings: l.tone.copy(w, h, quality: 0.9))
        i.transform = l.transform
        let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: nil)
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, nil, conf.destinationPixelBufferAttributes.merging([kCVPixelBufferPixelFormatTypeKey as String: kind, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]]) { _, b in b } as CFDictionary, &pool)
        guard let pool else { throw DirectorError("Ran out of memory while cleaning this up.") }
        wr.add(i); guard wr.startWriting() else { throw wr.error ?? DirectorError("Couldn't clean up this clip.") }; wr.startSession(atSourceTime: .zero)
        let ahead = min(2, conf.nextFrameCount ?? 1), behind = min(2, conf.previousFrameCount ?? 1)
        var frames: [VTFrameProcessorFrame] = [], at = 0, ended = false, first = true
        while true {
            try Task.checkCancellation()
            while !ended, frames.count <= at + ahead {
                guard let s = o.copyNextSampleBuffer() else { ended = true; break }
                if let b = CMSampleBufferGetImageBuffer(s), let f = VTFrameProcessorFrame(buffer: b, presentationTimeStamp: CMSampleBufferGetPresentationTimeStamp(s)) { frames.append(f) }
            }
            guard at < frames.count else { break }
            let now = frames[at], t = now.presentationTimeStamp.seconds
            var made: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
            guard let made else { throw DirectorError("Ran out of memory while cleaning this up.") }
            CVBufferPropagateAttachments(now.buffer, made)
            let next = Array(frames[(at + 1)...].prefix(ahead)), prev = Array(frames[max(0, at - behind)..<at])
            if next.isEmpty, prev.isEmpty { try await put(now.buffer, t) }   // a single frame has nothing to compare with
            else {
                guard let d = VTFrameProcessorFrame(buffer: made, presentationTimeStamp: now.presentationTimeStamp),
                      let q = VTTemporalNoiseFilterParameters(sourceFrame: now, nextFrames: next, previousFrames: prev, destinationFrame: d, filterStrength: Float(min(max(amount, 0.05), 1)), hasDiscontinuity: first) else { throw DirectorError("Couldn't clean up this clip.") }
                _ = try await proc.process(parameters: q); try await put(made, t)
            }
            first = false; at += 1
            if at > behind { frames.removeFirst(at - behind); at = behind }
        }
        func put(_ b: CVPixelBuffer, _ t: Double) async throws {
            while !i.isReadyForMoreMediaData { if wr.status != .writing { throw wr.error ?? DirectorError("Couldn't clean up this clip.") }; try await Task.sleep(for: .milliseconds(2)) }
            ad.append(b, withPresentationTime: CMTime(seconds: max(0, t - span.start), preferredTimescale: 60000))
        }
        guard r.status == .completed else { throw r.error ?? DirectorError("Couldn't read this clip.") }
        i.markAsFinished(); await wr.finishWriting()
        guard wr.status == .completed else { throw wr.error ?? DirectorError("Couldn't clean up this clip.") }
        try? FileManager.default.moveItem(at: tmp, to: out)
        return out
    }
}

// MARK: Nested clips

/// A nested clip shows another cut of the project as if it were footage.
extension Project {
    /// Everything a cut's nested clips lead to, however deep.
    func nested(in cut: Cut) -> [Cut] {
        var out: [Cut] = [], todo = [cut]
        while let c = todo.popLast() {
            for id in Set(c.segments.map(\.source) + c.items.compactMap(\.source)) { if let n = clip(id)?.nest, let k = cuts.first(where: { $0.id == n }), !out.contains(where: { $0.id == n }) { out.append(k); todo.append(k) } }
        }
        return out
    }
    /// Changes whenever what a nested clip shows does.
    func nestKey(_ c: SourceClip) -> Int? {
        guard let n = c.nest, let inner = cuts.first(where: { $0.id == n }) else { return nil }
        var h = Hasher(); for k in [inner] + nested(in: inner) { h.combine(k.picture) }
        return h.finalize()
    }

    /// Turns clips on the main track, or overlays or sounds, into one clip. Returns the new piece's id.
    @discardableResult
    public mutating func nest(_ ids: Set<UUID>, in cutID: UUID, name: String? = nil) throws -> UUID {
        guard let i = cuts.firstIndex(where: { $0.id == cutID }) else { throw DirectorError("That cut is gone.") }
        var c = cuts[i]; let was = c, picked = c.placed.filter { ids.contains($0.segment.id) }
        var inner = Cut(kind: .nest, segments: []), from = 0.0, to = 0.0, items: [Item]
        if let lo = picked.first, let hi = picked.last {
            guard hi.index - lo.index == picked.count - 1 else { throw DirectorError("Select clips that sit next to each other.") }
            from = lo.at; to = hi.end
            items = c.items.filter { ids.contains($0.id) && $0.at > from - 0.02 && $0.end < to + 0.02 }
            inner.segments = picked.map(\.segment); inner.segments[0].transition = nil; inner.segments[0].lead = 0
        } else {
            items = c.items.filter { ids.contains($0.id) }
            guard !items.isEmpty else { throw DirectorError("Select the clips to nest first.") }
            guard !items.contains(where: { $0.kind == .adjust }) || items.contains(where: { $0.kind != .adjust && !$0.isSound }) else { throw DirectorError("An adjustment layer changes what's under it, so it can't be nested on its own.") }
            from = items.map(\.at).min()!; to = items.map(\.end).max()!
            let seen = items.filter { !$0.isSound && $0.kind != .adjust }.map(\.end).max()
            if let seen, seen < to - 0.02 { throw DirectorError("The sound runs past the pictures. Nest it separately, or trim it first.") }
        }
        guard !Set(items.map(\.track) + (picked.isEmpty ? [] : ["main"])).contains(where: c.isLocked) else { throw DirectorError("That track is locked.") }
        inner.items = items.map { var x = $0; x.at -= from; return x }
        inner.canvas = c.canvas
        let size = Compositor.renderSize(c, self); inner.canvas.fixed = [Double(size.width), Double(size.height)]
        for (k, v) in c.mixer where k != "voice" { if inner.items.contains(where: { $0.track == k }) { inner.mixer[k] = v } }
        let base = name.map { String($0.prefix(60)) } ?? "Nested clip"; var title = base, n = 2
        while cuts.contains(where: { $0.name?.lowercased() == title.lowercased() }) { title = "\(base) \(n)"; n += 1 }
        inner.name = title; inner.square(rate)
        var clip = SourceClip(path: "", name: title, duration: rate.snap(inner.fullLength(self)), rate: rate, width: Int(size.width), height: Int(size.height)); clip.nest = inner.id; clip.extra = true
        cuts.append(inner); clips.append(clip); refreshNest(clips.count - 1)
        clip = clips[clips.count - 1]
        let new: UUID
        if let lo = picked.first {
            var s = Segment(source: clip.id, start: 0, end: clip.duration); s.transition = lo.segment.transition; new = s.id
            c.segments.replaceSubrange(lo.index...picked.last!.index, with: [s]); let gone = Set(items.map(\.id)); c.items.removeAll { gone.contains($0.id) }
        } else {
            let gone = Set(items.map(\.id)), sound = !clip.hasVideo; c.items.removeAll { gone.contains($0.id) }
            var it = Item(kind: sound ? .audio : .video, source: clip.id, at: from, length: clip.duration, lane: items.filter { $0.isSound == sound }.map(\.lane).min() ?? 1); it.pinned = items.allSatisfy(\.pinned)
            new = c.place(it)
        }
        if !picked.isEmpty { c.follow(from: was) }
        cuts[i] = c; return new
    }

    /// Puts what's inside a nested clip back on the timeline. Returns what was lost, in words.
    @discardableResult
    public mutating func unnest(_ id: UUID, in cutID: UUID) throws -> String? {
        guard let i = cuts.firstIndex(where: { $0.id == cutID }) else { throw DirectorError("That cut is gone.") }
        var c = cuts[i]; let was = c, usual = DirectorError("Set its speed to 1× and turn off reverse first.")
        let look: Look, at: Double, inner: Cut
        func open(_ source: UUID) throws -> Cut { guard let n = clip(source)?.nest, let k = cuts.first(where: { $0.id == n }) else { throw DirectorError("That isn't a nested clip.") }; return k }
        if let p = c.placed.first(where: { $0.segment.id == id }) {
            let s = p.segment, k = try open(s.source); guard s.steady, s.speed == 1 else { throw usual }
            guard !c.isLocked("main") else { throw DirectorError("That track is locked.") }
            inner = k.slice(s.start, s.end, rate: rate); look = s.look; at = p.at
            guard !inner.segments.isEmpty else { throw DirectorError("There's nothing on its main track to put back.") }
            var back = inner.segments; back[0].transition = s.transition
            c.segments.replaceSubrange(p.index...p.index, with: back)
            c.follow(from: was)
        } else if let it = c.items.first(where: { $0.id == id }), let s = it.source {
            let k = try open(s); guard it.speed == 1 else { throw usual }; guard !c.isLocked(it.track) else { throw DirectorError("That track is locked.") }
            guard k.segments.isEmpty else { throw DirectorError("It has a main track of its own, which can't be laid over another one. Open it instead.") }
            var part = k; part.items = k.items.compactMap { x in
                let a = max(x.at, it.start), b = min(x.end, it.start + it.length); guard b - a > 0.05 else { return nil }
                var n = x; n.start += (a - x.at) * x.speed; n.look = x.look.shifted(by: a - x.at); n.at = a - it.start; n.length = b - a; return n
            }
            inner = part; look = it.look; at = it.at; c.items.removeAll { $0.id == id }
        } else { throw DirectorError("That clip is gone.") }
        for x in inner.items { var n = x; n.id = UUID(); n.at += at; c.place(n) }
        cuts[i] = c
        return look.isPlain ? nil : "Its own colour, position and effects were dropped."
    }

    /// Brings every nested clip up to date with the cut inside it, and the cuts that use it.
    public mutating func syncNests() {
        guard clips.contains(where: { $0.nest != nil }) else { return }
        for _ in 0..<8 {   // a change can travel up through several levels
            var moved = false
            for n in clips.indices where clips[n].nest != nil {
                let old = clips[n].duration; guard refreshNest(n) else { continue }
                let new = clips[n].duration, id = clips[n].id; moved = true
                guard old != new else { continue }
                for i in cuts.indices {
                    let was = cuts[i]
                    for k in cuts[i].segments.indices where cuts[i].segments[k].source == id && cuts[i].segments[k].freeze == 0 {
                        let s = cuts[i].segments[k], whole = s.start < rate.frame / 2 && abs(s.end - old) < rate.frame / 2
                        // A clip that showed all of it still does. Others only lose what no longer exists.
                        if whole, s.speed == 1, s.rampTo == nil { cuts[i].segments[k].end = new }
                        else if s.end > new { cuts[i].segments[k].end = new; cuts[i].segments[k].start = min(s.start, max(0, new - rate.frame)) }
                    }
                    for k in cuts[i].items.indices where cuts[i].items[k].source == id {
                        let x = cuts[i].items[k], whole = x.start < rate.frame / 2 && abs(x.length * x.speed - old) < rate.frame / 2
                        if whole || (x.start + x.length * x.speed) > new { cuts[i].items[k].start = min(x.start, max(0, new - rate.frame)); cuts[i].items[k].length = max(rate.frame, (new - cuts[i].items[k].start) / x.speed) }
                    }
                    if cuts[i].segments != was.segments { cuts[i].square(rate); cuts[i].follow(from: was) } else if cuts[i].items != was.items { cuts[i].settle() }
                }
            }
            if !moved { return }
        }
    }
    /// True when something about the clip changed.
    @discardableResult
    private mutating func refreshNest(_ n: Int) -> Bool {
        guard let id = clips[n].nest, let k = cuts.first(where: { $0.id == id }) else { return false }
        var c = clips[n]
        c.name = k.title; c.duration = max(rate.frame, rate.snap(k.fullLength(self))); c.rate = rate
        c.hasVideo = k.items.contains { !$0.isSound } || k.segments.contains { clip($0.source)?.hasVideo == true }
        c.hasAudio = k.segments.contains { !$0.muted && !$0.off && $0.freeze == 0 && clip($0.source)?.hasAudio == true } || k.items.contains { $0.source.flatMap(clip)?.hasAudio == true }
        c.words = k.spokenWords(self).map(\.word); c.levels = k.loudness(self)
        guard c != clips[n] else { return false }
        clips[n] = c; return true
    }
    func contains(_ cut: UUID, in clip: SourceClip) -> Bool { guard let n = clip.nest, let k = cuts.first(where: { $0.id == n }) else { return false }; return n == cut || nested(in: k).contains { $0.id == cut } }
    /// False when putting this clip in that cut would make it show itself.
    public func mayUse(_ clip: SourceClip, in cut: UUID?) -> Bool { cut.map { !contains($0, in: clip) } ?? true }

    /// A cut with the main track of its nested clips laid open, for telling what's said in it. Nested clips that play backwards or change speed as they go stay shut.
    public func opened(_ cut: Cut) -> Cut {
        guard cut.segments.contains(where: { clip($0.source)?.nest != nil }) else { return cut }
        var c = cut
        for _ in 0..<8 {
            guard c.segments.contains(where: { clip($0.source)?.nest != nil }) else { break }
            c.segments = c.segments.flatMap { s -> [Segment] in
                guard let n = clip(s.source)?.nest, n != cut.id, let k = cuts.first(where: { $0.id == n }), s.steady else { return [s] }
                return k.slice(s.start, s.end, rate: rate).segments.map { x in
                    var x = x; x.speed *= s.speed; x.rampTo = x.rampTo.map { $0 * s.speed }; x.freeze /= s.speed; x.lead /= s.speed
                    x.volumeDB += s.volumeDB; x.muted = x.muted || s.muted; x.off = x.off || s.off; return x
                }
            }
        }
        return c
    }
}

extension Cut {
    /// Only what can be seen or heard, for telling whether a prepared copy is still right.
    var picture: Cut { var c = self; c.id = Cut.nobody; c.notes = []; c.reviewLog = []; c.reviewedSegments = nil; c.removals = []; c.markers = []; c.name = nil; for k in c.tracks.keys { c.tracks[k]!.locked = false }; c.tracks = c.tracks.filter { $0.value != Track() }; return c }
    private static let nobody = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
    func fullLength(_ p: Project) -> Double {
        let seen = segments.contains { p.clip($0.source)?.hasVideo == true } || items.contains { !$0.isSound }
        return seen ? fullDuration : max(duration, items.map(\.end).max() ?? 0)
    }
    /// Loudness every 10 ms, put together from the footage inside.
    func loudness(_ p: Project) -> [Float] {
        let n = Int(fullLength(p) * 100); guard n > 0, n < 3_000_000 else { return [] }
        var o = [Float](repeating: -90, count: n)
        func add(_ c: SourceClip?, _ a: Double, _ b: Double, _ db: Double, _ at: (Double) -> Double) {
            guard let c, c.hasAudio, !c.levels.isEmpty, db > -59 else { return }
            for i in max(0, Int(a * 100))..<max(0, max(Int(a * 100), min(n, Int(b * 100)))) { o[i] = max(o[i], c.level(at: at(Double(i) / 100 - a)) + Float(db)) }
        }
        for x in placed where !x.segment.muted && !x.segment.off && x.segment.freeze == 0 { let s = x.segment; add(p.clip(s.source), x.at, x.end, s.volumeDB) { s.source(at: $0) } }
        for i in items where shows(i) && i.kind != .title { add(i.source.flatMap(p.clip), i.at, i.end, i.volumeDB) { i.start + $0 * i.speed } }
        return o
    }
}

/// Writes nested clips out as footage, so they can be trimmed, slowed and reversed like any other clip.
public enum Nests {
    /// The project with a real file behind every nested clip this cut uses. Files are made the first time and after a change.
    public static func ready(_ project: Project, for cut: Cut, cache: MediaCache) async throws -> Project {
        let used = Set(cut.segments.map(\.source) + cut.items.compactMap(\.source)), n = project.clips.indices.filter { project.clips[$0].nest != nil && used.contains(project.clips[$0].id) }
        guard !n.isEmpty else { return project }
        var p = project
        for i in n {
            guard let inner = project.cuts.first(where: { $0.id == project.clips[i].nest }) else { throw DirectorError("What's inside \(project.clips[i].name) is missing.") }
            guard !project.nested(in: inner).contains(where: { $0.id == inner.id }) else { throw DirectorError("\(inner.title) contains itself.") }
            p.clips[i].path = try await make(inner, project, cache: cache).path
        }
        return p
    }

    private static func make(_ inner: Cut, _ project: Project, cache: MediaCache) async throws -> URL {
        // Named after everything that goes into it, so an old copy is never mistaken for a new one.
        let all = [inner] + project.nested(in: inner), e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        var h = SHA256(); h.update(data: Data("nest2 \(project.rate)".utf8))
        for c in all {
            h.update(data: try e.encode(c.picture))
            for id in Set(c.segments.map(\.source) + c.items.compactMap(\.source)).sorted(by: { $0.uuidString < $1.uuidString }) {
                guard let s = project.clip(id), s.nest == nil else { continue }
                h.update(data: Data("\(id)|\(s.voice)|\(try Derived.url(s, "in", "").lastPathComponent)".utf8))
            }
        }
        for t in project.translations.keys.sorted() where inner.captions.on { h.update(data: try e.encode(project.translations[t])) }
        try FileManager.default.createDirectory(at: Derived.folder, withIntermediateDirectories: true)
        let out = Derived.folder.appendingPathComponent("nest-" + h.finalize().prefix(16).map { String(format: "%02x", $0) }.joined() + ".mov")
        if FileManager.default.fileExists(atPath: out.path) { return out }
        // With nothing on its main track, whatever is under it shows through.
        let clear = inner.segments.isEmpty
        let p = try await Compositor.build(inner, project: project, cache: cache, clear: clear)
        guard p.length > 0 else { throw DirectorError("\(inner.title) is empty.") }
        let tmp = Analysis.tempFile("mov"); defer { try? FileManager.default.removeItem(at: tmp) }
        let size = p.videoComposition?.renderSize ?? .zero
        try await Exporter.encode(p, part: CMTimeRange(start: .zero, duration: CMTime(seconds: p.length, preferredTimescale: 60000)), picture: Int(size.width * size.height * project.rate.fps * 0.5), sound: 320_000,
                                  as: clear ? .clear : inner.canvas.hdr == true ? .hdr : .hevc, type: .mov, to: tmp) { _ in }
        if !FileManager.default.fileExists(atPath: out.path) { try FileManager.default.moveItem(at: tmp, to: out) }
        return out
    }
}

extension Exporter {
    /// What a timeline file for another editor should hold: nested main clips laid open, and nested overlays as films of their own beside the file.
    public static func forOthers(_ cut: Cut, project: Project, cache: MediaCache, beside url: URL) async throws -> (Cut, Project) {
        let c = project.opened(cut); var p = try await Nests.ready(project, for: c, cache: cache)
        let used = Set(c.segments.map(\.source) + c.items.compactMap(\.source)), dir = url.deletingPathExtension().appendingPathExtension("media")
        for i in p.clips.indices where p.clips[i].nest != nil && used.contains(p.clips[i].id) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let safe = p.clips[i].name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-"), to = dir.appendingPathComponent("\(safe) \(p.clips[i].id.uuidString.prefix(4)).mov")
            try? FileManager.default.removeItem(at: to); try FileManager.default.copyItem(atPath: p.clips[i].path, toPath: to.path); p.clips[i].path = to.path
        }
        return (c, p)
    }
}
