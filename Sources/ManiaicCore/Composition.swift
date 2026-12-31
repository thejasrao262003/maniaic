import AVFoundation

/// A cut ready to play or export.
public struct Playable: @unchecked Sendable {
    public let composition: AVMutableComposition
    public let audioMix: AVMutableAudioMix?
    public let videoComposition: AVMutableVideoComposition?
    /// Changes when footage has to be laid out again. Colour, position, titles and volume don't change it.
    public let layoutKey: String
    let layout: Compositor.Layout
    public var hasPicture: Bool { videoComposition != nil }
    public var length: Double { layout.total }
    public func item() -> AVPlayerItem {
        let i = AVPlayerItem(asset: composition)
        i.audioMix = audioMix; i.videoComposition = videoComposition
        i.audioTimePitchAlgorithm = .spectral
        return i
    }
}

public enum Compositor {
    static let fade = 0.008

    struct Layout: @unchecked Sendable {
        struct Picture { var what: Show.Layer.What; var size: CGSize; var transform: CGAffineTransform }
        /// By segment or item id.
        var pictures: [UUID: Picture] = [:]
        var audio: [(channel: String, track: AVMutableCompositionTrack)] = []
        var total = 0.0
        var hasPicture = false
        var baseTrack = kCMPersistentTrackID_Invalid
        /// Which footage sits where, to fetch frames macOS leaves out.
        var laid: [CMPersistentTrackID: [Laid]] = [:]
        /// Camera movement, by segment or item id.
        var steps: [UUID: [Steadier.Step]] = [:]
        /// Heads that wear something, by the id of the segment or item they're in.
        var heads: [UUID: HeadPath] = [:]
        /// Photos that designs show, by the clip they come from.
        var photos: [UUID: Board.Photo] = [:]
        /// Nothing behind the picture, for nested overlays.
        var clear = false
    }

    public static func layoutKey(_ cut: Cut, _ project: Project) -> String {
        var k = "\(project.rate)"
        for s in cut.segments { k += "|\(s.id)\(s.source)\(s.start),\(s.end),\(s.speed),\(s.reversed),\(s.freeze),\(s.muted),\(s.transition?.duration ?? 0)\(s.transition?.sound ?? ""),\(s.rampTo ?? -1),\(s.smooth),\(s.lead),\(s.look.steady != nil),\(s.off),\(s.look.clean ?? 0)" }
        for i in cut.items where cut.shows(i) { k += "|\(i.id)\(i.kind)\(i.source?.uuidString ?? "")\(i.start),\(i.at),\(i.length),\(i.speed),\(i.lane),\(i.look.steady != nil),\(i.look.clean ?? 0)" }
        for i in cut.items where cut.shows(i) && i.look.model?.worn != nil { k += "|worn \(i.id)\(i.at),\(i.length)" }
        k += "|\(cut.mixer.filter { $0.value.pan != 0 }.keys.sorted())|\(cut.canvas.hdr == true)|\(cut.mixer.keys.sorted().map { cut.mixer[$0]!.plugins?.map(\.id) ?? [] })"
        for i in cut.items where cut.shows(i) { if let p = i.graphic?.photos, !p.isEmpty { k += "|photos \(i.id)\(p)" } }
        // A nested clip's file changes name with its content, so the content is what counts.
        for c in project.clips { if c.nest == nil { k += "|\(c.path)\(c.voice)" } else if let n = project.nestKey(c) { k += "|\(c.id)\(n)\(c.voice)" } }
        return k
    }

    public static func build(_ segments: [Segment], project: Project, cache: MediaCache, videoless: Bool = false) async throws -> Playable {
        try await build(Cut(kind: .story, segments: segments), project: project, cache: cache, videoless: videoless)
    }

    /// Size in pixels for a cut whose shorter side is `short`. Nil keeps the footage's own size.
    public static func renderSize(_ cut: Cut, _ project: Project, short: Double? = nil) -> CGSize {
        let first = cut.segments.lazy.compactMap { project.clip($0.source) }.first { $0.hasVideo && $0.width > 0 && !$0.isSolid }
        var own = CGSize(width: first?.width ?? 1920, height: first?.height ?? 1080)
        if let f = cut.canvas.fixed, f.count == 2 { own = CGSize(width: f[0], height: f[1]) }
        var ratio = cut.canvas.shape.ratio ?? own.width / own.height
        // Footage a pixel or two off a standard shape exports at the standard size.
        let standard: [Double] = [16.0 / 9, 9.0 / 16, 1, 4.0 / 3, 4.0 / 5]
        if short != nil, let near = standard.first(where: { abs($0 / ratio - 1) < 0.01 }) { ratio = near }
        let side = short ?? min(own.width, own.height, 2160)
        let s = ratio >= 1 ? CGSize(width: side * ratio, height: side) : CGSize(width: side, height: side / ratio)
        return CGSize(width: max(2, (s.width / 2).rounded() * 2), height: max(2, (s.height / 2).rounded() * 2))
    }

    /// Half a transition's length, no longer than either neighbour allows.
    static func half(_ cut: Cut, _ i: Int, _ rate: FrameRate) -> Double {
        guard i > 0, i < cut.segments.count, let t = cut.segments[i].transition else { return 0 }
        return rate.snapDown(min(t.duration / 2, cut.segments[i].length / 2, cut.segments[i - 1].length / 2))
    }

    /// `from` is where reading will start, when it isn't the beginning.
    public static func build(_ cut: Cut, project: Project, cache: MediaCache, videoless: Bool = false, short: Double? = nil, meters: Meters? = nil, proxies: Bool = false, clear: Bool = false, from entry: Double = 0) async throws -> Playable {
        let key = layoutKey(cut.visible, project), ready = try await Nests.ready(project, for: cut.visible, cache: cache)
        let (cut, project) = cut.visible.withTransitionSounds(ready), comp = AVMutableComposition(), rate = project.rate
        let scale = CMTimeScale(rate.num * 20)
        func time(_ s: Double) -> CMTime { CMTime(value: CMTimeValue((s * Double(scale)).rounded()), timescale: scale) }
        func track(_ m: AVMediaType) -> AVMutableCompositionTrack { comp.addMutableTrack(withMediaType: m, preferredTrackID: kCMPersistentTrackID_Invalid)! }
        var layout = Layout(); layout.clear = clear
        let visual = cut.items.filter { !$0.isSound }
        let picture = !visual.isEmpty || cut.segments.contains { project.clip($0.source)?.hasVideo == true }
        layout.hasPicture = !videoless && picture
        // Music shouldn't leave a long black tail behind the picture, and the sound on its own is as long as the video.
        layout.total = picture ? cut.fullDuration : max(cut.duration, cut.items.filter { $0.kind == .audio || $0.kind == .video }.map(\.end).max() ?? 0)

        /// The mixer waits forever on some tracks that hold two kinds of sound (44.1 and 48 kHz, say) and a speed change, so each kind gets its own.
        var tones: [String: AVMutableCompositionTrack] = [:]
        func voiceTrack(_ channel: String, _ src: AVAssetTrack) async throws -> AVMutableCompositionTrack {
            let f = try await src.load(.formatDescriptions).first?.audioStreamBasicDescription, key = "\(channel)|\(f?.mSampleRate ?? 0)|\(f?.mChannelsPerFrame ?? 0)"
            if let t = tones[key] { return t }
            let t = track(.audio); tones[key] = t; layout.audio.append((channel, t)); return t
        }
        var ends: [CMPersistentTrackID: CMTime] = [:]
        /// Lays footage at a time, holding the nearest real frame wherever the footage runs out.
        func lay(_ src: AVAssetTrack, _ avail: CMTimeRange, from: Double, footage: Double, at: Double, length: Double, on t: AVMutableCompositionTrack, hold: Bool) throws {
            let limit = time(layout.total), begin = time(at), len = min(time(length), limit - begin)
            guard len > .zero else { return }
            func insert(_ r: CMTimeRange, at: CMTime, over d: CMTime) throws {
                try t.insertTimeRange(r, of: src, at: at); if r.duration != d { t.scaleTimeRange(CMTimeRange(start: at, duration: r.duration), toDuration: d) }
            }
            func put(_ r: CMTimeRange, at: CMTime, over d: CMTime) throws {
                guard t.mediaType == .video, let a = src.asset else { try insert(r, at: at, over: d); return }
                // Footage can't start on a frame stored behind the keyframe after it: macOS 27 leaves such frames out and macOS 26 waits for them forever.
                // The keyframe stands in, and the renderer fetches the real ones.
                let key = r.start + src.lead(at: r.start), into = time(entry) - at; var start = at
                // Reading that starts part-way is the same as footage that starts there.
                if into > .zero, into < d {
                    let half = time(into.seconds * r.duration.seconds / d.seconds)
                    if half > .zero, half < r.duration, src.lead(at: r.start + half) > .zero {
                        try put(CMTimeRange(start: r.start, duration: half), at: at, over: into)
                        try put(CMTimeRange(start: r.start + half, end: r.end), at: at + into, over: d - into); return
                    }
                }
                if key > r.start {
                    let early = key < r.end ? time((key - r.start).seconds * d.seconds / r.duration.seconds) : d
                    try insert(CMTimeRange(start: key, duration: min(time(rate.frame), avail.end - key)), at: at, over: early); start = at + early
                }
                if start < at + d { try insert(CMTimeRange(start: key, end: r.end), at: start, over: at + d - start) }
                layout.laid[t.trackID, default: []].append(Laid(track: src, asset: a, at: at.seconds, length: d.seconds, from: r.start.seconds, footage: r.duration.seconds, early: start.seconds))
            }
            let gap = begin - (ends[t.trackID] ?? .zero)
            if gap > .zero { t.insertEmptyTimeRange(CMTimeRange(start: ends[t.trackID] ?? .zero, duration: gap)) }
            ends[t.trackID] = begin + len
            let want = CMTimeRange(start: time(from), duration: max(time(footage * len.seconds / max(length, 1e-9)), CMTime(value: 1, timescale: scale)))
            let real = want.intersection(avail), speed = max(1e-6, want.duration.seconds / len.seconds)
            guard real.duration > .zero else {
                if hold { let f = time(rate.frame), p = min(max(want.start, avail.start), max(avail.start, avail.end - f)); try put(CMTimeRange(start: p, duration: min(f, avail.duration)), at: begin, over: len) }
                else { t.insertEmptyTimeRange(CMTimeRange(start: begin, duration: len)) }
                return
            }
            var at = begin
            func pad(_ d: CMTime, _ from: CMTime) throws {
                guard d > .zero else { return }
                if hold { let f = min(time(rate.frame), avail.duration); try put(CMTimeRange(start: from, duration: f), at: at, over: d) }
                else { t.insertEmptyTimeRange(CMTimeRange(start: at, duration: d)) }
                at = at + d
            }
            let headPad = time((real.start - want.start).seconds / speed), tailPad = time((want.end - real.end).seconds / speed)
            try pad(headPad, avail.start)
            let mid = len - headPad - tailPad
            guard mid > .zero else { return }
            try put(real, at: at, over: mid)
            at = at + mid
            try pad(tailPad, max(avail.start, avail.end - time(rate.frame)))
        }

        // Main track. Neighbours sit on alternating tracks so they can overlap during a transition.
        let hasMainVideo = layout.hasPicture && cut.segments.contains { project.clip($0.source).map { $0.hasVideo && !$0.isImage } ?? false }
        let ab = hasMainVideo ? [track(.video), track(.video)] : []
        /// Panning needs two channels to move between, and phone and lapel recordings often have one.
        func wide(_ ch: String) -> Bool { (cut.mixer[ch]?.pan ?? 0) != 0 }
        var at = 0.0
        for (i, s) in cut.segments.enumerated() {
            defer { at += s.length }
            guard !s.off, let clip = project.clip(s.source) else { continue }
            var l = try await cache.get(clip, wide: wide("voice"), proxy: proxies), from = s.start
            if let still = l.still { layout.pictures[s.id] = .init(what: .still(still), size: l.size, transform: .identity); continue }
            if let model = l.model { layout.pictures[s.id] = .init(what: .model(model), size: l.size, transform: .identity); continue }
            if s.look.steady != nil, layout.hasPicture, !clip.isImage { layout.steps[s.id] = try await Steadier.steps(clip, TimeSpan(s.start, s.end)) }
            // The picture can come from a cleaned-up copy with a clock of its own; the sound is always the original.
            var film = clip, span = TimeSpan(s.start, s.end), clean: MediaCache.Loaded?
            if let k = s.look.clean, k > 0, layout.hasPicture, l.video != nil {
                let q = try await cache.quieted(clip, TimeSpan(s.start, max(s.end, s.start + rate.frame)), amount: k)
                film = q.clip; span = TimeSpan(s.start - q.from, s.end - q.from); clean = q.media
            }
            if s.reversed, s.freeze == 0 {
                l = try await cache.reversed(clip, TimeSpan(s.start, s.end)); from = 0
                if clean != nil { clean = try await cache.reversed(film, span) }
            }
            if let clean { l.video = clean.video; l.videoRange = clean.videoRange; l.transform = clean.transform; l.keep += clean.keep }
            var vfrom = s.reversed && s.freeze == 0 ? 0 : span.start
            let slowest = min(s.speed, s.rampTo ?? s.speed)
            if s.smooth, !s.reversed, s.freeze == 0, slowest < 0.95, layout.hasPicture, l.video != nil {
                let m = try await cache.smoothed(film, span, times: min(8, max(2, Int((1 / slowest).rounded(.up)))))
                l.video = m.video; l.videoRange = m.videoRange; vfrom = 0
            }
            /// Lays a stretch of this piece. A changing speed goes down as short steps.
            func pour(_ src: AVAssetTrack, _ avail: CMTimeRange, _ begin: Double, _ o1: Double, _ o2: Double, on t: AVMutableCompositionTrack, hold: Bool) throws {
                func foot(_ o: Double) -> Double { (s.reversed ? s.end - s.source(at: o) : s.source(at: o) - s.start) + begin }
                guard s.rampTo != nil else { try lay(src, avail, from: begin + o1 * s.speed, footage: (o2 - o1) * s.speed, at: at + o1, length: o2 - o1, on: t, hold: hold); return }
                let step = rate.frame * 2, n = max(1, Int(((o2 - o1) / step).rounded()))
                for k in 0..<n { let x = o1 + (o2 - o1) * Double(k) / Double(n), y = o1 + (o2 - o1) * Double(k + 1) / Double(n); try lay(src, avail, from: foot(x), footage: foot(y) - foot(x), at: at + x, length: y - x, on: t, hold: hold) }
            }
            if layout.hasPicture, let v = l.video {
                let a = half(cut, i, rate), b = half(cut, i + 1, rate), t = ab[i % 2]
                if s.freeze > 0 {
                    let p = min(max(span.start, l.videoRange.start.seconds), l.videoRange.end.seconds - rate.frame)
                    try lay(v, CMTimeRange(start: time(p), duration: time(rate.frame)), from: p - 10, footage: 0.0001, at: at - a, length: s.length + a + b, on: t, hold: true)
                } else { try pour(v, l.videoRange, vfrom, -a, s.length + b, on: t, hold: true) }
                layout.pictures[s.id] = .init(what: .footage(t.trackID), size: l.size, transform: l.transform)
            }
            if let a = l.audio, !s.muted, s.freeze == 0 { let w = cut.soundSpan(i); try pour(a, l.audioRange, from, w.start, w.end, on: try await voiceTrack("voice", a), hold: false) }
        }

        // Overlays and sound, one track per lane.
        for sound in [false, true] {
            for lane in Set(cut.items.filter { $0.isSound == sound }.map(\.lane)).sorted() {
                var v: AVMutableCompositionTrack?
                for it in cut.items.filter({ $0.isSound == sound && $0.lane == lane }).sorted(by: { $0.at < $1.at }) {
                    guard let id = it.source, let clip = project.clip(id) else { continue }
                    if videoless, !clip.hasAudio { continue }
                    var l = try await cache.get(clip, wide: wide("\(sound ? "sound" : "overlay") \(lane)"), proxy: proxies), vfrom = it.start
                    if let k = it.look.clean, k > 0, layout.hasPicture, !sound, l.video != nil { let q = try await cache.quieted(clip, TimeSpan(it.start, it.start + it.length * it.speed), amount: k); l.video = q.media.video; l.videoRange = q.media.videoRange; l.transform = q.media.transform; l.keep += q.media.keep; vfrom -= q.from }
                    if it.look.steady != nil, layout.hasPicture, !sound, l.still == nil, l.model == nil { layout.steps[it.id] = try await Steadier.steps(clip, TimeSpan(it.start, it.start + it.length * it.speed)) }
                    if let still = l.still { layout.pictures[it.id] = .init(what: .still(still), size: l.size, transform: .identity); continue }
                    if let model = l.model { layout.pictures[it.id] = .init(what: .model(model), size: l.size, transform: .identity); continue }
                    if layout.hasPicture, !sound, let src = l.video {
                        if v == nil { v = track(.video) }
                        try lay(src, l.videoRange, from: vfrom, footage: it.length * it.speed, at: it.at, length: it.length, on: v!, hold: true)
                        layout.pictures[it.id] = .init(what: .footage(v!.trackID), size: l.size, transform: l.transform)
                    }
                    if let src = l.audio {
                        try lay(src, l.audioRange, from: it.start, footage: it.length * it.speed, at: it.at, length: it.length, on: try await voiceTrack("\(sound ? "sound" : "overlay") \(lane)", src), hold: false)
                    }
                }
            }
        }
        if layout.hasPicture {
            for id in Set(cut.items.flatMap { $0.graphic?.photos ?? [] }) { try Task.checkCancellation(); if let c = project.clip(id), let i = await cache.photo(c) { layout.photos[id] = i } }
            for it in cut.items where it.look.model?.worn != nil {
                for u in Heads.under(it, cut, project) where layout.pictures[u.id] != nil && layout.heads[u.id] == nil { try Task.checkCancellation(); layout.heads[u.id] = try? await Heads.path(u.clip, u.span) }
            }
        }
        if layout.hasPicture, layout.total > 0 {
            let b = track(.video), src = try await cache.blank(), range = CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1))
            try b.insertTimeRange(range, of: src, at: .zero); b.scaleTimeRange(range, toDuration: time(layout.total)); layout.baseTrack = b.trackID
        }
        return restyle(Playable(composition: comp, audioMix: nil, videoComposition: nil, layoutKey: key, layout: layout), cut, project: project, short: short, meters: meters)
    }

    /// Applies looks, titles, captions and volume to footage that's already laid out. Cheap enough to run while a slider moves.
    public static func restyle(_ p: Playable, _ cut: Cut, project: Project, short: Double? = nil, meters: Meters? = nil) -> Playable {
        let (cut, project) = cut.visible.withTransitionSounds(project)
        return Playable(composition: p.composition, audioMix: mix(p.layout, cut, project, meters), videoComposition: p.layout.hasPicture ? direct(p.layout, cut, project, short) : nil, layoutKey: p.layoutKey, layout: p.layout)
    }

    private static func direct(_ layout: Layout, _ cut: Cut, _ project: Project, _ short: Double?) -> AVMutableVideoComposition {
        let rate = project.rate, size = renderSize(cut, project, short: short), show = Show()
        show.canvas = cut.canvas; show.captions = cut.captions; show.captions.lines = nil; show.shape = size.width / size.height; show.clear = layout.clear; show.laid = layout.laid
        if cut.captions.on { let n = show.shape < 1 ? 20 : show.shape < 1.2 ? 26 : 40; show.lines = CaptionMaker.shown(cut, project: project, maxCharacters: n); show.under = CaptionMaker.under(cut, project: project, maxCharacters: n * 7 / 5) }
        for p in cut.placed where cut.tracks["main"]?.hidden != true {
            let s = p.segment
            guard let pic = layout.pictures[s.id] else { continue }
            let a = half(cut, p.index, rate), b = half(cut, p.index + 1, rate)
            var l = Show.Layer(what: pic.what, begin: p.at - a, end: p.end + b, from: p.at, look: s.look.awake, size: pic.size, transform: pic.transform, isMain: true, length: s.length)
            if let t = s.transition { l.arrive = p.index == 0 ? (t.kind == .black ? Transition(.dissolve, t.duration) : t, 0, min(t.duration, s.length)) : a > 0 ? (t, p.at - a, a * 2) : nil }
            l.faces = project.faces[s.source] ?? []
            l.footageTime = { s.source(at: $0) }; l.head = layout.heads[s.id]
            if let k = s.look.steady, let st = layout.steps[s.id] { let p = Steadier.path(st, amount: k); l.steady = (p.zoom, { p.shift(s.source(at: $0)) }) }
            show.layers.append(l)
        }
        for it in cut.items.filter({ !$0.isSound }).sorted(by: { ($0.lane, $0.at) < ($1.lane, $1.at) }) {
            let what: Show.Layer.What, sz: CGSize, tf: CGAffineTransform
            if it.kind == .adjust { what = .adjust; sz = .zero; tf = .identity } else if let g = it.graphic { what = .graphic(g, (g.photos ?? []).compactMap { layout.photos[$0] }); sz = .zero; tf = .identity } else if let t = it.title { what = .title(t); sz = .zero; tf = .identity } else if let pic = layout.pictures[it.id] { what = pic.what; sz = pic.size; tf = pic.transform } else { continue }
            var l = Show.Layer(what: what, begin: it.at, end: it.end, from: it.at, look: it.look.awake, size: sz, transform: tf, length: it.length)
            l.fadeIn = it.fadeIn; l.fadeOut = it.fadeOut; l.row = it.lane
            if let h = layout.heads[it.id] { l.head = h; let a = it.start, v = it.speed; l.footageTime = { a + $0 * v } }
            if let k = it.look.steady, let st = layout.steps[it.id] { let p = Steadier.path(st, amount: k), a = it.start, v = it.speed; l.steady = (p.zoom, { p.shift(a + $0 * v) }) }
            show.layers.append(l)
        }
        // One instruction for each stretch that needs the same footage.
        let total = rate.frames(layout.total)
        var marks: Set<Int> = [0, total]
        for l in show.layers { for t in [l.begin, l.end] { marks.insert(min(max(rate.frames(t), 0), total)) } }
        func tm(_ f: Int) -> CMTime { CMTime(value: CMTimeValue(f * rate.den * 20), timescale: CMTimeScale(rate.num * 20)) }
        let m = marks.sorted(), order = show.layers.indices.sorted { show.layers[$0].begin < show.layers[$1].begin }
        var next = 0, live: [Int] = []
        let vc = AVMutableVideoComposition()
        vc.instructions = zip(m, m.dropFirst()).map { a, b in
            let mid = rate.seconds(a) + rate.seconds(b - a) / 2
            while next < order.count, show.layers[order[next]].begin <= mid { live.append(order[next]); next += 1 }
            live.removeAll { show.layers[$0].end <= mid }
            let use = live.sorted()
            let tracks = use.compactMap { i -> CMPersistentTrackID? in if case .footage(let t) = show.layers[i].what { t } else { nil } }
            return Direction(CMTimeRange(start: tm(a), end: tm(b)), show, use, Array(Set(tracks)))
        }
        let hdr = cut.canvas.hdr == true
        vc.customVideoCompositorClass = hdr ? WideRenderer.self : Renderer.self
        vc.renderSize = size; vc.frameDuration = CMTime(value: CMTimeValue(rate.den), timescale: CMTimeScale(rate.num))
        if hdr { vc.colorPrimaries = AVVideoColorPrimaries_ITU_R_2020; vc.colorTransferFunction = AVVideoTransferFunction_ITU_R_2100_HLG; vc.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_2020 }
        else { vc.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2; vc.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2; vc.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2 }
        return vc
    }

    /// Stretches where someone is talking on the main track, joined across short breaths.
    static func speech(_ cut: Cut, _ project: Project) -> [TimeSpan] {
        var out: [TimeSpan] = []
        for (w, _) in cut.spokenWords(project) { if let l = out.last, w.start - l.end < 0.9 { out[out.count - 1].end = max(l.end, w.end) } else { out.append(w.span) } }
        return out
    }

    private static func mix(_ layout: Layout, _ cut: Cut, _ project: Project, _ meters: Meters?) -> AVMutableAudioMix? {
        guard !layout.audio.isEmpty else { return nil }
        let rate = project.rate, solo = layout.audio.contains { cut.mixer[$0.0]?.solo == true }   // a channel that's gone can't silence the rest
        func amp(_ db: Double) -> Double { db <= -59.9 ? 0 : pow(10, db / 20) }
        let talk = cut.items.contains { $0.duck } ? speech(cut, project) : []
        let mix = AVMutableAudioMix()
        mix.inputParameters = layout.audio.enumerated().map { slot, line in
            let (name, track) = line
            let p = AVMutableAudioMixInputParameters(track: track), ch = cut.mixer[name] ?? Channel()
            p.audioTimePitchAlgorithm = .spectral
            let base = ch.mute || (solo && !ch.solo) ? 0 : amp(ch.gainDB) * amp(cut.gainDB)
            var pts: [(Double, Double)] = []   // time and gain, straight lines between
            func keys(_ look: Look, _ from: Double, _ len: Double) -> [Double] {
                guard let k = look.keys[.volume] else { return [] }
                // Sample curves finely enough that they still sound smooth.
                return k.map(\.time).filter { $0 > 0 && $0 < len } + (k.count > 1 ? Array(stride(from: max(0, k[0].time), to: min(len, k[k.count - 1].time), by: 0.1)) : [])
            }
            func piece(_ a: Double, _ b: Double, _ inn: Double, _ out: Double, _ at: [Double], _ g: (Double) -> Double) {
                let ts = Set([a, a + inn, b - out, b] + at.filter { $0 > a + inn && $0 < b - out }).sorted()
                for t in ts { pts.append((t, (t <= a && inn > 0) || (t >= b && out > 0) ? 0 : g(t))) }
            }
            if name == "voice" {
                let pl = cut.placed
                for x in pl where !x.segment.muted && x.segment.freeze == 0 {
                    let s = x.segment, i = x.index
                    let prev = i > 0 && cut.segments[i - 1].runs(into: s, rate: rate) && cut.segments[i - 1].volumeDB == s.volumeDB, next = i + 1 < pl.count && s.runs(into: cut.segments[i + 1], rate: rate) && cut.segments[i + 1].volumeDB == s.volumeDB
                    let f = min(fade, s.length / 3), w = cut.soundSpan(i)
                    piece(x.at + w.start, x.at + w.end, prev ? 0 : f, next ? 0 : f, keys(s.look, x.at, s.length).map { $0 + x.at }) { base * amp(s.volumeDB + (s.look.keys[.volume] == nil ? 0 : s.look.value(.volume, at: $0 - x.at))) }
                }
            } else {
                let sound = name.hasPrefix("sound"), lane = Int(name.split(separator: " ").last ?? "") ?? 1
                for it in cut.items.filter({ $0.isSound == sound && $0.lane == lane && $0.source != nil }).sorted(by: { $0.at < $1.at }) {
                    let end = min(it.end, layout.total), len = end - it.at
                    guard len > 0.01 else { continue }
                    let near = it.duck ? talk.filter { $0.end > it.at - 1 && $0.start < end + 1 } : []
                    func dip(_ t: Double) -> Double { near.reduce(0) { m, s in max(m, t < s.start ? 1 - (s.start - t) / 0.35 : t > s.end ? 1 - (t - s.end) / 0.6 : 1) } }
                    let ks = near.flatMap { [$0.start - 0.35, $0.start, $0.end, $0.end + 0.6] } + keys(it.look, it.at, len).map { $0 + it.at }
                    let fi = min(max(it.fadeIn, fade), len / 2), fo = min(max(end < it.end ? 0.8 : it.fadeOut, fade), len / 2)
                    piece(it.at, end, fi, fo, ks) { base * amp(it.volumeDB + (it.look.keys[.volume] == nil ? 0 : it.look.value(.volume, at: $0 - it.at)) - 14 * dip($0)) }
                }
            }
            p.setVolume(Float(pts.first?.1 ?? base), at: .zero)
            for (a, b) in zip(pts, pts.dropFirst()) where b.0 - a.0 > 1e-4 {
                p.setVolumeRamp(fromStartVolume: Float(a.1), toEndVolume: Float(b.1), timeRange: CMTimeRange(start: CMTime(seconds: a.0, preferredTimescale: 48000), end: CMTime(seconds: b.0, preferredTimescale: 48000)))
            }
            if ch.shapes || meters != nil || cut.gainDB > 0 { p.audioTapProcessor = Strip(name, ch, meters, curve: pts, limit: cut.gainDB > 0, slot: slot).tap() }
            return p
        }
        return mix
    }
}
