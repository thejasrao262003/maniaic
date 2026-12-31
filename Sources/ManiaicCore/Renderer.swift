import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins

/// Everything drawn on screen, frozen at the moment the timeline was built. Safe to read from any thread.
final class Show: @unchecked Sendable {
    var laid: [CMPersistentTrackID: [Laid]] = [:]
    struct Layer {
        enum What { case footage(CMPersistentTrackID), still(Still), model(Model), title(TitleText), adjust
            case graphic(Graphic, [Board.Photo])
            /// Something already drawn onto a frame of this size.
            case drawn(CIImage, CGSize)
        }
        var what: What
        /// When it is on screen, including the overlap a transition needs.
        var begin: Double, end: Double
        /// When the piece itself starts, for keyframes.
        var from: Double
        var look: Look
        var size: CGSize
        var transform = CGAffineTransform.identity
        var isMain = false
        var length = 0.0
        var fadeIn = 0.0, fadeOut = 0.0
        /// How it arrives: kind, start and length.
        var arrive: (Transition, Double, Double)?
        var footageTime: (@Sendable (Double) -> Double)?
        var faces: [Face] = []
        /// How far to nudge a shaky frame at a moment, and how much to zoom in to hide the edges.
        var steady: (zoom: Double, shift: @Sendable (Double) -> CGPoint)?
        /// The head of whoever is in the footage, when something is worn on it.
        var head: HeadPath?
        /// The main track is 0, and overlays count up from it.
        var row = 0
    }
    var layers: [Layer] = []
    var captions = Captions()
    var lines: [CaptionLine] = [], under: [CaptionLine] = []
    var canvas = Canvas()
    var shape = 16.0 / 9
    /// Leaves out the black behind everything.
    var clear = false
}

/// A stretch of footage on a track. Until `early`, another frame stands in for the real ones.
struct Laid: @unchecked Sendable { let track: AVAssetTrack, asset: AVAsset, at: Double, length: Double, from: Double, footage: Double, early: Double }

extension AVAssetTrack {
    /// How long after `t` the keyframe comes that the frame at `t` is stored behind. Zero for most frames.
    /// In HEVC with an open GOP, the last frames before a keyframe are stored after it, and need frames from before it.
    func lead(at t: CMTime) -> CMTime {
        let shown = samplePresentationTime(forTrackTime: t) + CMTime(value: 1, timescale: 1000)
        guard canProvideSampleCursors, shown.isNumeric, let c = makeSampleCursor(presentationTimeStamp: shown) else { return .zero }
        for _ in 0..<17 {   // no more frames than that can be stored out of order
            if c.currentSampleSyncInfo.sampleIsFullSync.boolValue { return c.presentationTimeStamp > shown ? c.presentationTimeStamp - shown + CMTime(value: 1, timescale: 1000) : .zero }
            if c.stepInDecodeOrder(byCount: -1) != -1 { break }
        }
        return .zero
    }
}

extension Show {
    /// A frame macOS didn't deliver. In HEVC the frames just after a keyframe can need the ones before it, and a clip that starts there would open on black.
    /// Decoding from half a second earlier gives them.
    func missing(_ id: CMPersistentTrackID, at t: Double, early: Bool = false) -> CVPixelBuffer? {
        guard let l = laid[id]?.last(where: { t >= $0.at - 1e-4 && t < $0.at + $0.length - 1e-4 }), !early || t < l.early - 1e-4 else { return nil }
        return Rescue.shared.frame(l, l.from + (t - l.at) * l.footage / max(l.length, 1e-9))
    }
}
final class Rescue: @unchecked Sendable {
    static let shared = Rescue()
    private let lock = NSLock()
    private var kept: [(track: ObjectIdentifier, from: Double, to: Double, frame: CVPixelBuffer)] = []
    func frame(_ l: Laid, _ want: Double) -> CVPixelBuffer? {
        lock.lock(); defer { lock.unlock() }
        let who = ObjectIdentifier(l.track); func have() -> CVPixelBuffer? { kept.last { $0.track == who && want >= $0.from - 1e-3 && want < $0.to - 1e-3 }?.frame }
        if let f = have() { return f }
        let deep = (l.track.formatDescriptions.first.map { CMFormatDescriptionGetExtension($0 as! CMFormatDescription, extensionKey: kCMFormatDescriptionExtension_BitsPerComponent) } as? NSNumber)?.intValue ?? 8 > 8
        guard let r = try? AVAssetReader(asset: l.asset) else { return nil }
        let o = AVAssetReaderTrackOutput(track: l.track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: deep ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelBufferMetalCompatibilityKey as String: true])
        o.alwaysCopiesSampleData = false; guard r.canAdd(o) else { return nil }; r.add(o)
        var begin = CMTime(seconds: max(0, want - 0.5), preferredTimescale: 60000); begin = begin + l.track.lead(at: begin)
        r.timeRange = CMTimeRange(start: begin, end: CMTime(seconds: want + 0.2, preferredTimescale: 60000)); guard r.startReading() else { return nil }
        var run: [(Double, CVPixelBuffer)] = []
        while let b = o.copyNextSampleBuffer() { if let p = CMSampleBufferGetImageBuffer(b) { run.append((CMSampleBufferGetPresentationTimeStamp(b).seconds, p)) } }
        let first = max(0, (run.lastIndex { $0.0 <= want + 1e-3 } ?? 0))
        for k in run.indices where k >= first { kept.append((who, run[k].0, k + 1 < run.count ? run[k + 1].0 : run[k].0 + 1e-2 + (k > 0 ? run[k].0 - run[k - 1].0 : 0.03), run[k].1)) }
        if kept.count > 24 { kept.removeFirst(kept.count - 24) }
        return have()
    }
}

final class Direction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange, enablePostProcessing = false, containsTweening = true, passthroughTrackID = kCMPersistentTrackID_Invalid
    let requiredSourceTrackIDs: [NSValue]?
    let show: Show, use: [Int]
    init(_ r: CMTimeRange, _ show: Show, _ use: [Int], _ tracks: [CMPersistentTrackID]) { timeRange = r; self.show = show; self.use = use; requiredSourceTrackIDs = tracks.map { NSNumber(value: $0) } }
}

class Renderer: NSObject, AVVideoCompositing, @unchecked Sendable {
    var sourcePixelBufferAttributes: [String: any Sendable]? { [kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_32BGRA], kCVPixelBufferMetalCompatibilityKey as String: true] }
    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] { [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferMetalCompatibilityKey as String: true] }
    static let ctx = CIContext(options: [.cacheIntermediates: false, .name: "MANIAIC"])
    /// The space macOS reads ordinary video in. The one named itur_709 has a different curve, and writing with it would brighten every picture.
    static let space = CVImageBufferCreateColorSpaceFromAttachments([kCVImageBufferColorPrimariesKey: kCVImageBufferColorPrimaries_ITU_R_709_2, kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_ITU_R_709_2, kCVImageBufferYCbCrMatrixKey: kCVImageBufferYCbCrMatrix_ITU_R_709_2] as CFDictionary)!.takeRetainedValue()
    /// Footage arrives as it was filmed. macOS would convert it first, and gets the first frame of a run wrong.
    var canConformColorOfSourceFrames: Bool { true }
    var supportsWideColorSourceFrames: Bool { true }
    var supportsHDRSourceFrames: Bool { true }
    /// Footage that doesn't say how its colours are stored is taken as ordinary video, as players do. HDR footage is fitted into the ordinary range unless `wide`.
    static func read(_ b: CVPixelBuffer, wide: Bool = false) -> CIImage {
        guard let t = CVBufferCopyAttachment(b, kCVImageBufferTransferFunctionKey, nil) as! CFString? else { return CVBufferHasAttachment(b, kCVImageBufferCGColorSpaceKey) ? CIImage(cvPixelBuffer: b) : CIImage(cvPixelBuffer: b, options: [.colorSpace: space]) }
        let hdr = t == kCVImageBufferTransferFunction_ITU_R_2100_HLG || t == kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ
        return hdr && !wide ? CIImage(cvPixelBuffer: b, options: [.toneMapHDRtoSDR: true]) : CIImage(cvPixelBuffer: b)
    }
    /// True when this draws in HDR.
    var wide: Bool { false }
    private let queue = DispatchQueue(label: "maniaic.render", qos: .userInteractive)
    private var stopped = 0, lock = NSLock()

    func renderContextChanged(_ c: AVVideoCompositionRenderContext) {}
    func cancelAllPendingVideoCompositionRequests() { lock.withLock { stopped += 1 } }

    func startRequest(_ r: AVAsynchronousVideoCompositionRequest) {
        let ticket = lock.withLock { stopped }
        queue.async { [self] in
            autoreleasepool {
                if lock.withLock({ stopped }) != ticket { r.finishCancelledRequest(); return }
                guard let d = r.videoCompositionInstruction as? Direction, let out = r.renderContext.newPixelBuffer() else { r.finish(with: ManiaicError("Couldn't draw this frame.")); return }
                let size = r.renderContext.size
                let img = Self.picture(d, at: r.compositionTime.seconds, size: size) { self.footage($0, r, d.show).map { Self.read($0, wide: self.wide) } }
                if d.show.clear { clear(img, out, size) }
                else { finish(img, out, size) }
                r.finish(withComposedVideoFrame: out)
            }
        }
    }

    private func footage(_ id: CMPersistentTrackID, _ r: AVAsynchronousVideoCompositionRequest, _ show: Show) -> CVPixelBuffer? {
        let t = r.compositionTime.seconds
        return show.missing(id, at: t, early: true) ?? r.sourceFrame(byTrackID: id) ?? show.missing(id, at: t)
    }

    /// Draws the picture and says how its colours are stored.
    func finish(_ img: CIImage, _ out: CVPixelBuffer, _ size: CGSize) {
        Self.ctx.render(img, to: out, bounds: CGRect(origin: .zero, size: size), colorSpace: Self.space); label(out)
    }
    /// Keeps see-through parts. Video files hold the full colour of such pixels, not multiplied, and macOS writes whatever it's given without changing it.
    private func clear(_ img: CIImage, _ out: CVPixelBuffer, _ size: CGSize) {
        let d = CIRenderDestination(pixelBuffer: out); d.alphaMode = .unpremultiplied; d.colorSpace = Self.space
        if let j = try? Self.ctx.startTask(toRender: img, from: CGRect(origin: .zero, size: size), to: d, at: .zero) { _ = try? j.waitUntilCompleted() }
        CVBufferSetAttachment(out, kCVImageBufferAlphaChannelModeKey, kCVImageBufferAlphaChannelMode_StraightAlpha, .shouldPropagate); label(out)
    }
    private func label(_ out: CVPixelBuffer) {
        CVBufferSetAttachment(out, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(out, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(out, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
    }

    static func picture(_ d: Direction, at t: Double, size: CGSize, frame: (CMPersistentTrackID) -> CIImage?) -> CIImage {
        let full = CGRect(origin: .zero, size: size), show = d.show
        let black = CIImage(color: show.clear ? .clear : CIColor(red: 0, green: 0, blue: 0)).cropped(to: full)
        let live = d.use.map { show.layers[$0] }.filter { t >= $0.begin - 1e-4 && t < $0.end - 1e-4 }
        func draw(_ l: Show.Layer) -> CIImage? {
            guard case .model(let m) = l.what, let w = l.look.model?.worn else { return place(l, at: t, show: show, canvas: size, frame: frame) }
            return live.last { $0.head != nil && $0.row < l.row && t >= $0.from - 1e-4 }.flatMap { worn(m, w, l, on: $0, at: t, show: show, canvas: size, frame: frame) }
        }
        var out = black
        let main = live.filter(\.isMain)
        if let b = main.last, let (kind, t0, len) = b.arrive, t < t0 + len {
            let k = min(max((t - t0) / len, 0), 1), from = (main.count > 1 ? draw(main[0]) : nil)?.composited(over: black) ?? black
            out = blend(kind, from, (draw(b) ?? black).composited(over: black), k, full)
        } else if let b = main.last { out = (draw(b) ?? black).composited(over: black) }
        for l in live where !l.isMain {
            if case .adjust = l.what { out = adjusted(out, l, at: t, full); continue }
            guard var i = draw(l) else { continue }
            if let c = l.look.behind, let m = Grading.person(out.cropped(to: full), c) { i = Grading.masked(i, by: m.applyingFilter("CIColorInvert")) }
            if let b = l.look.blend { out = i.applyingFilter(b.filter, parameters: ["inputBackgroundImage": out]).cropped(to: full) } else { out = i.composited(over: out) }
        }
        if show.captions.on {
            func now(_ l: [CaptionLine]) -> CaptionLine? { l.last { t >= $0.start - 1e-4 }.flatMap { t < $0.end ? $0 : nil } }
            func put(_ i: CIImage, _ y: Double) { out = i.transformed(by: CGAffineTransform(translationX: ((size.width - i.extent.width) / 2).rounded(), y: y.rounded())).composited(over: out) }
            let c = show.captions, main = now(show.lines).map { l in c.style.moves ? CaptionPainter.draw(l, at: t, c, canvas: size) : TextPainter.caption(l, active: l.words.lastIndex { $0.start <= t + 0.02 }, c, canvas: size) }
            let second = now(show.under).map { l in TextPainter.caption(l, active: nil, c.underneath, canvas: size) }
            // Together they sit around the chosen height, and neither jumps when the other comes or goes.
            let high = main?.extent.height ?? c.size * min(size.width, size.height) * 1.3, room = second.map { $0.extent.height + 4 } ?? 4, y = min(max(size.height * c.height - high / 2, room), size.height - high - 4)
            if let main { put(main, y) }; if let second { put(second, y - second.extent.height) }
        }
        return out.cropped(to: full)
    }

    /// Changes everything drawn so far, inside the mask if there is one. Moving the layer moves the mask.
    static func adjusted(_ under: CIImage, _ l: Show.Layer, at t: Double, _ full: CGRect) -> CIImage {
        let local = t - l.from, look = l.look
        var fade = look.value(.opacity, at: local)
        if l.fadeIn > 0 { fade *= min(max(local / l.fadeIn, 0), 1) }
        if l.fadeOut > 0 { fade *= min(max((l.length - local) / l.fadeOut, 0), 1) }
        guard fade > 0.001 else { return under }
        let flat = under.cropped(to: full)
        var i = treat(flat, look, at: local)
        if let m = look.mask { i = Grading.masked(i, by: Grading.mask(m, in: full, move: CGPoint(x: look.value(.x, at: local), y: look.value(.y, at: local)), scale: look.value(.scale, at: local))) }
        return opacity(i, fade).composited(over: flat).cropped(to: full)
    }

    /// Every colour step, in the order a person would expect: balance, table, wheels and curves, filter, effects.
    static func treat(_ i: CIImage, _ look: Look, at t: Double) -> CIImage {
        var o = look.denoise.map { Grading.quiet(i, $0) } ?? i
        o = colour(o) { look.value($0, at: t) }
        if let l = look.lut { o = Grading.lut(o, l) }
        if let g = look.grade { o = Grading.grade(o, g) }
        o = look.filter.on(o, look.filterAmount ?? 1)
        if let p = look.pick { o = Grading.pick(o, p) }
        return effects(o, look, at: t)
    }

    static func blend(_ t: Transition, _ a: CIImage, _ b: CIImage, _ k: Double, _ r: CGRect) -> CIImage { Crossing.draw(t, a, b, k, r) }

    static func opacity(_ i: CIImage, _ o: Double) -> CIImage {
        if o >= 0.999 { return i }
        let v = CIVector(x: 0, y: 0, z: 0, w: CGFloat(max(0, o)))
        return i.applyingFilter("CIColorMatrix", parameters: ["inputAVector": v])
    }

    /// Draws a model onto the head of someone in the footage under it, then moves it exactly as that footage is moved.
    static func worn(_ m: Model, _ w: Worn, _ l: Show.Layer, on under: Show.Layer, at t: Double, show: Show, canvas: CGSize, frame: (CMPersistentTrackID) -> CIImage?) -> CIImage? {
        let local = t - l.from, below = t - under.from; guard let path = under.head, let pose = path.pose(at: under.footageTime?(below) ?? below) else { return nil }
        let r = CGRect(origin: .zero, size: under.size).applying(under.transform), size = CGSize(width: abs(r.width), height: abs(r.height)); guard size.width > 0, size.height > 0 else { return nil }
        let k = min(4, max(canvas.width / size.width, canvas.height / size.height) * under.look.value(.scale, at: below))
        guard let (i, _) = m.image(at: local, on: path, pose, w, look: l.look, local: local, frame: size, scale: k) else { return nil }
        var fade = l.look.value(.opacity, at: local); if l.fadeIn > 0 { fade *= min(max(local / l.fadeIn, 0), 1) }; if l.fadeOut > 0 { fade *= min(max((l.length - local) / l.fadeOut, 0), 1) }
        guard fade > 0.001 else { return nil }
        // Only where the footage is, never how it's coloured.
        var on = under, g = Look(); g.take([.position], from: under.look); on.look = g; on.what = .drawn(treat(i, l.look, at: local), size); on.fadeIn = 0; on.fadeOut = 0
        return place(on, at: t, show: show, canvas: canvas, frame: frame).map { opacity($0, fade) }
    }

    static func place(_ l: Show.Layer, at t: Double, show: Show, canvas: CGSize, frame: (CMPersistentTrackID) -> CIImage?) -> CIImage? {
        let local = t - l.from, look = l.look
        func v(_ p: Param) -> Double { look.value(p, at: local) }
        var fade = v(.opacity)
        let moves: Bool = { if case .title(let t) = l.what { t.motion != nil } else { false } }()   // moving text times its own fades
        if l.fadeIn > 0, !moves { fade *= min(max(local / l.fadeIn, 0), 1) }
        if l.fadeOut > 0, !moves { fade *= min(max((l.length - local) / l.fadeOut, 0), 1) }
        guard fade > 0.001 else { return nil }

        var img: CIImage, words = CGRect.zero, lean = (x: v(.tiltX), y: v(.tiltY)), thick = 0.0
        switch l.what {
        case .adjust: return nil
        case .title(let text):
            let m = Moving(text, local, l, canvas); guard m.fade > 0.001 else { return nil }
            // A soft shadow would be drawn again on every slice of the letters.
            var flat = text; if (text.depth ?? 0) > 0 { flat.shadow = false; flat.depth = nil }
            let still = TextPainter.title(flat, canvas: canvas, shown: m.shown); lean.y += m.turn
            thick = (text.depth ?? 0) * text.size * min(canvas.width, canvas.height) * 0.55 * v(.scale)
            words = still.extent; img = m.apply(still); fade *= m.fade
        case .still(let s): img = s.image(at: local)
        case .drawn(let i, _): img = i
        case .graphic(let g, let photos):
            // Drawn bigger when it's been made bigger, so its edges stay sharp.
            let most = look.keys[.scale]?.map(\.value).max() ?? look[.scale], z = min(4, pow(2, (log2(max(1, most)) * 2).rounded(.up) / 2)), s = g.design.size(canvas)
            img = Graphics.draw(g, at: local, length: l.length, size: CGSize(width: s.width * z, height: s.height * z), unit: g.design.unit(canvas) * z, photos: photos); words = CGRect(origin: .zero, size: s)
            guard !img.extent.isEmpty else { return nil }; if z != 1 { img = img.transformed(by: CGAffineTransform(scaleX: 1 / z, y: 1 / z)) }
        case .model(let m):
            // Drawn at the size it will be seen, so it stays sharp however big it gets.
            let fit = look.fit == .fill ? max(canvas.width, canvas.height) : min(canvas.width, canvas.height)
            guard let i = m.image(at: local, yaw: v(.turn) + lean.y, pitch: v(.tip) + lean.x, look.model ?? ModelLook(), side: Int((fit * v(.scale)).rounded(.up))) else { return nil }
            img = i; lean = (0, 0)
        case .footage(let id):
            guard let f = frame(id) else { return nil }
            img = upright(f, l.transform)
        }
        guard img.extent.width > 0, img.extent.height > 0 else { return nil }
        let isText: Bool = { switch l.what { case .title, .graphic: true; default: false } }()
        let whole: CGSize? = { if case .drawn(_, let s) = l.what { s } else { nil } }()
        if !isText, whole == nil { img = img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY)) }
        let box = isText ? words : CGRect(origin: .zero, size: whole ?? img.extent.size)
        if let s = l.steady {
            let d = s.shift(local)
            img = img.clampedToExtent().transformed(by: CGAffineTransform(translationX: box.midX + d.x * box.width, y: box.midY + d.y * box.height).scaledBy(x: s.zoom, y: s.zoom).translatedBy(x: -box.midX, y: -box.midY)).cropped(to: box)
        }
        let person = !isText && look.backdrop != nil ? Grading.person(img, look.backdrop?.cut ?? Cutout()) : nil
        if look.mirrored { img = img.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: box.width, ty: 0)) }
        img = treat(img, look, at: local)
        if let b = look.backdrop, var m = person {
            if look.mirrored { m = m.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: box.width, ty: 0)) }
            img = Grading.backdrop(img, b, person: m)
        }
        if let m = look.mask { img = Grading.masked(img, by: Grading.mask(m, in: box)) }
        let crop = CGRect(x: box.width * v(.cropLeft), y: box.height * v(.cropBottom), width: box.width * max(0.02, 1 - v(.cropLeft) - v(.cropRight)), height: box.height * max(0.02, 1 - v(.cropTop) - v(.cropBottom)))
        if crop != box { img = img.cropped(to: crop) }
        if look[.rounded] > 0 { img = rounded(img, look[.rounded]) }

        var k = 1.0, dx = 0.0, dy = 0.0
        if !isText {
            let fit = min(canvas.width / box.width, canvas.height / box.height), fill = max(canvas.width / box.width, canvas.height / box.height)
            let wantsFill = look.fit == .fill || (look.fit == .auto && l.isMain && fill / fit < 1.01) || (look.fit == .auto && l.isMain && show.canvas.shape != .source)
            k = wantsFill ? fill : fit
            if wantsFill, l.isMain, show.canvas.followFace, let f = Framing.face(l.faces, at: l.footageTime?(local) ?? local) {
                let w = box.width * k, h = box.height * k, fx = look.mirrored ? 1 - f.midX : f.midX
                dx = min(max((0.5 - fx) * w, -(w - canvas.width) / 2), (w - canvas.width) / 2)
                dy = min(max((0.5 - f.midY) * h + canvas.height * 0.08, -(h - canvas.height) / 2), (h - canvas.height) / 2)
            }
        }
        let s = k * v(.scale)
        func tilted(_ i: CIImage) -> CIImage? {
            guard lean.x != 0 || lean.y != 0 else { return i }
            return Space.tilt(i, about: CGPoint(x: canvas.width * (0.5 + v(.x)) + dx, y: canvas.height * (0.5 + v(.y)) + dy), x: lean.x, y: lean.y, depth: thick, canvas: canvas)
        }
        if l.isMain || l.length > 0, look[.blurredBackdrop] > 0, !isText {
            let big = max(canvas.width / box.width, canvas.height / box.height) * 1.1
            let back = img.transformed(by: CGAffineTransform(translationX: canvas.width / 2, y: canvas.height / 2).scaledBy(x: big, y: big).translatedBy(x: -box.midX, y: -box.midY))
                .clampedToExtent().applyingGaussianBlur(sigma: canvas.height * 0.045 * look[.blurredBackdrop]).cropped(to: CGRect(origin: .zero, size: canvas))
            let front = tilted(img.transformed(by: at(canvas, box, s, v, dx, dy))) ?? CIImage.empty()
            return opacity(front.composited(over: basic(back, brightness: -0.1)), fade)
        }
        return tilted(img.transformed(by: at(canvas, box, s, v, dx, dy))).map { opacity($0, fade) }
    }

    private static func at(_ canvas: CGSize, _ box: CGRect, _ s: Double, _ v: (Param) -> Double, _ dx: Double, _ dy: Double) -> CGAffineTransform {
        CGAffineTransform(translationX: canvas.width * (0.5 + v(.x)) + dx, y: canvas.height * (0.5 + v(.y)) + dy).rotated(by: -v(.rotation) * .pi / 180).scaledBy(x: s, y: s).translatedBy(x: -box.midX, y: -box.midY)
    }

    /// Footage transforms count from the top left; Core Image counts from the bottom left.
    static func upright(_ i: CIImage, _ t: CGAffineTransform) -> CIImage {
        if t.isIdentity { return i }
        let h = i.extent.height, r = CGRect(origin: .zero, size: i.extent.size).applying(t)
        let a = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h).concatenating(t).concatenating(CGAffineTransform(translationX: -r.minX, y: -r.minY)).concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: r.height))
        return i.transformed(by: a)
    }

    static func colour(_ i: CIImage, _ v: (Param) -> Double) -> CIImage {
        var o = i
        let ev = v(.exposure), c = v(.contrast), s = v(.saturation), w = v(.warmth), t = v(.tint), hi = v(.highlights), lo = v(.shadows), sh = v(.sharpness), b = v(.blur)
        if ev != 0 { o = o.applyingFilter("CIExposureAdjust", parameters: ["inputEV": ev]) }
        if w != 0 || t != 0 { o = o.applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 6500 + w * 2500, y: t * 80), "inputTargetNeutral": CIVector(x: 6500, y: 0)]) }
        if hi != 0 || lo != 0 { o = o.applyingFilter("CIToneCurve", parameters: ["inputPoint0": CIVector(x: 0, y: max(0, lo * 0.06)), "inputPoint1": CIVector(x: 0.25, y: 0.25 + lo * 0.12), "inputPoint2": CIVector(x: 0.5, y: 0.5), "inputPoint3": CIVector(x: 0.75, y: 0.75 + hi * 0.12), "inputPoint4": CIVector(x: 1, y: min(1, 1 + hi * 0.1))]) }
        if c != 1 || s != 1 { o = basic(o, contrast: c, saturation: s) }
        if sh > 0 { o = o.applyingFilter("CISharpenLuminance", parameters: ["inputSharpness": sh * 1.6, "inputRadius": 1.7]) }
        if b > 0 { o = o.clampedToExtent().applyingGaussianBlur(sigma: b * i.extent.height * 0.05) }
        return o.cropped(to: i.extent)
    }

    /// Contrast and brightness as the eye sees them. Core Image works in linear light, where the same maths crushes shadows.
    static func basic(_ i: CIImage, contrast: Double = 1, saturation: Double = 1, brightness: Double = 0) -> CIImage {
        i.applyingFilter("CILinearToSRGBToneCurve").applyingFilter("CIColorControls", parameters: ["inputContrast": contrast, "inputSaturation": saturation, "inputBrightness": brightness]).applyingFilter("CISRGBToneCurveToLinear")
    }

    static func effects(_ i: CIImage, _ l: Look, at t: Double) -> CIImage {
        l.effects.sorted { $0.key.rawValue < $1.key.rawValue }.reduce(i) { Effects.draw($1.key, $0, $1.value, at: t).cropped(to: i.extent) }
    }

    static func rounded(_ i: CIImage, _ a: Double) -> CIImage {
        let r = i.extent, m = CIFilter.roundedRectangleGenerator()
        m.extent = r; m.radius = Float(min(r.width, r.height) / 2 * a); m.color = .white
        return i.applyingFilter("CIBlendWithAlphaMask", parameters: ["inputMaskImage": m.outputImage!, "inputBackgroundImage": CIImage.empty()])
    }

    private static let cubes = NSCache<NSNumber, NSData>()
    /// Makes green see-through. Higher strength accepts a wider range of greens.
    static func keyed(_ i: CIImage, _ a: Double) -> CIImage {
        let q = NSNumber(value: Int(a * 20)), n = 32
        let data: NSData = cubes.object(forKey: q) ?? {
            var f = [Float](); f.reserveCapacity(n * n * n * 4)
            for b in 0..<n { for g in 0..<n { for r in 0..<n {
                let R = Double(r) / 31, G = Double(g) / 31, B = Double(b) / 31, other = max(R, B)
                let excess = G - other, lo = 0.22 - 0.16 * a
                let alpha = 1 - min(max((excess - lo) / 0.12, 0), 1), g2 = min(G, other + min(excess, lo) * alpha)
                f += [Float(R * alpha), Float(g2 * alpha), Float(B * alpha), Float(alpha)]
            } } }
            let d = f.withUnsafeBufferPointer { NSData(bytes: $0.baseAddress!, length: $0.count * 4) }
            cubes.setObject(d, forKey: q); return d
        }()
        return i.applyingFilter("CIColorCubeWithColorSpace", parameters: ["inputCubeDimension": n, "inputCubeData": data, "inputColorSpace": CGColorSpace(name: CGColorSpace.sRGB)!])
    }
}

/// Draws in HDR: ten bits a colour, brighter than white where the footage is. Titles and ordinary footage keep their usual white.
final class WideRenderer: Renderer, @unchecked Sendable {
    static let context = CIContext(options: [.cacheIntermediates: false, .name: "MANIAIC HDR", .workingFormat: CIFormat.RGBAh, .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearITUR_2020)!])
    static let hlg = CGColorSpace(name: CGColorSpace.itur_2100_HLG)!
    override var sourcePixelBufferAttributes: [String: any Sendable]? { [kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_32BGRA], kCVPixelBufferMetalCompatibilityKey as String: true] }
    override var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] { [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelBufferMetalCompatibilityKey as String: true] }
    override var wide: Bool { true }
    override func finish(_ img: CIImage, _ out: CVPixelBuffer, _ size: CGSize) {
        // Core Image picks the matrix from the buffer's own labels, so they go on first.
        CVBufferSetAttachment(out, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
        CVBufferSetAttachment(out, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_2100_HLG, .shouldPropagate)
        CVBufferSetAttachment(out, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
        Self.context.render(img, to: out, bounds: CGRect(origin: .zero, size: size), colorSpace: Self.hlg)
    }
}

/// Where moving text is on its way in or out.
struct Moving {
    var shown: Int?, fade = 1.0
    /// Degrees still to turn, for titles that swing in.
    var turn = 0.0
    private var kind: TextMotion?, e = 1.0, leaving = false, canvas: CGSize
    init(_ t: TitleText, _ local: Double, _ l: Show.Layer, _ canvas: CGSize) {
        self.canvas = canvas
        guard let k = t.motion else { return }
        kind = k
        let n = t.text.count
        if k == .typewriter || k == .words {
            // Types at a readable pace, and is done well before the title goes.
            let pace = min(k == .typewriter ? 0.045 : 0.06, l.length * 0.5 / Double(max(1, n))), typed = Int(local / pace) + 1
            if typed < n { shown = k == .typewriter ? typed : { let i = t.text.index(t.text.startIndex, offsetBy: typed); return t.text[..<i].lastIndex(where: \.isWhitespace).map { t.text.distance(from: t.text.startIndex, to: $0) } ?? t.text.distance(from: t.text.startIndex, to: t.text[i...].firstIndex(where: \.isWhitespace) ?? t.text.endIndex) }() }
            fade = min(1, max(0, (l.length - local) / 0.2)); return
        }
        let inn = min(max(l.fadeIn, 0.45), l.length / 2), out = min(max(l.fadeOut, 0.35), l.length / 2)
        if local < inn { e = max(0, local / inn) } else if local > l.length - out { e = max(0, (l.length - local) / out); leaving = true }
        fade = k == .wipe ? 1 : min(1, e * (k == .pop || k == .turn ? 3 : 1.6))
        if k == .turn { turn = (leaving ? 1 : -1) * 88 * pow(1 - e, 3) }
    }
    /// Offset, size and reveal, applied around the text's own middle.
    func apply(_ i: CIImage) -> CIImage {
        guard let kind, e < 1 else { return i }
        let r = i.extent, out = 1 - pow(1 - e, 3)   // fast start, gentle landing
        switch kind {
        case .rise: return moved(i, r, x: 0, y: (leaving ? 1 : -1) * (1 - out) * canvas.height * 0.07)
        case .slide: return moved(i, r, x: (leaving ? 1 : -1) * (1 - out) * canvas.width * 0.18, y: 0)
        case .pop:
            let s = leaving ? 0.8 + 0.2 * e : 1 + 2.7 * pow(e - 1, 3) + 1.7 * pow(e - 1, 2)
            return i.transformed(by: CGAffineTransform(translationX: r.midX, y: r.midY).scaledBy(x: max(0.01, s), y: max(0.01, s)).translatedBy(x: -r.midX, y: -r.midY)).composited(over: CIImage(color: .clear).cropped(to: r)).cropped(to: r.insetBy(dx: -r.width * 0.15, dy: -r.height * 0.15))
        case .blur: return i.applyingGaussianBlur(sigma: (1 - out) * canvas.height * 0.03)
        case .wipe: return i.cropped(to: CGRect(x: leaving ? r.maxX - r.width * out : r.minX, y: r.minY, width: max(1, r.width * out), height: r.height)).composited(over: CIImage(color: .clear).cropped(to: r))
        case .typewriter, .words, .turn: return i
        }
    }
    private func moved(_ i: CIImage, _ r: CGRect, x: Double, y: Double) -> CIImage { i.transformed(by: CGAffineTransform(translationX: x, y: y)) }
}

/// Small pictures and measurements for the app's panels.
public enum Swatch {
    public static func image(_ i: CGImage, _ look: Look) -> CGImage? {
        var o = CIImage(cgImage: i)
        o = Renderer.treat(o, look, at: 0)
        return Renderer.ctx.createCGImage(o, from: CGRect(x: 0, y: 0, width: i.width, height: i.height))
    }

    /// An effect on a still, some way through a short run of it.
    public static func effect(_ i: CGImage, _ e: Effect, at t: Double) -> CGImage? {
        let r = CGRect(x: 0, y: 0, width: i.width, height: i.height); var o = CIImage(cgImage: i), l = Look(); l[e] = e == .rounded ? 0.3 : max(0.7, e.usual)
        if e == .blurredBackdrop {
            let small = o.transformed(by: CGAffineTransform(translationX: r.midX, y: r.midY).scaledBy(x: 0.72, y: 0.72).translatedBy(x: -r.midX, y: -r.midY))
            o = small.composited(over: Renderer.basic(o.clampedToExtent().applyingGaussianBlur(sigma: r.height * 0.05).cropped(to: r), brightness: -0.1))
        } else if e == .rounded { o = Renderer.rounded(o.cropped(to: r.insetBy(dx: r.width * 0.08, dy: r.height * 0.08)), 0.3) }
        else { o = Renderer.effects(o, l, at: 1 + t * 1.4) }
        return Renderer.ctx.createCGImage(o, from: r)
    }
    /// A title as it looks on footage, or on dark grey.
    public static func title(_ t: TitleText, on back: CGImage? = nil, width: Int = 300, height: Int = 160) -> CGImage? {
        let size = CGSize(width: width, height: height), r = CGRect(origin: .zero, size: size), i = TextPainter.title(t, canvas: size)
        var b = CIImage(color: CIColor(red: 0.2, green: 0.215, blue: 0.25)).cropped(to: r); if let back { let k = CIImage(cgImage: back), s = max(size.width / k.extent.width, size.height / k.extent.height); b = k.transformed(by: CGAffineTransform(translationX: r.midX, y: r.midY).scaledBy(x: s, y: s).translatedBy(x: -k.extent.midX, y: -k.extent.midY)).cropped(to: r) }
        return Renderer.ctx.createCGImage(i.transformed(by: CGAffineTransform(translationX: ((size.width - i.extent.width) / 2).rounded(), y: ((size.height - i.extent.height) / 2).rounded())).composited(over: b).cropped(to: r), from: r)
    }
    /// A design part of the way through, filling a small picture. `photos` are pictures to show in it, each with a name of its own.
    public static func graphic(_ g: Graphic, _ part: Double, photos: [(String, CGImage)] = [], width: Int = 300, height: Int = 160) -> CGImage? {
        let r = CGRect(x: 0, y: 0, width: width, height: height), full = CGSize(width: 320, height: 180), s = g.design.size(full), fills = g.design.fillsFrame, k = fills ? max(r.width / s.width, r.height / s.height) : min(r.width * 0.9 / s.width, r.height * 0.86 / s.height), z = CGSize(width: s.width * k, height: s.height * k), len = g.design.plan.seconds
        let i = Graphics.draw(g, at: len * part, length: len, size: z, unit: g.design.unit(full) * k, photos: photos.map { Board.Photo(key: $0.0, image: CIImage(cgImage: $0.1)) })
        let back = CIImage(color: CIColor(red: 0.2, green: 0.215, blue: 0.25)).cropped(to: r)
        return Renderer.ctx.createCGImage(i.transformed(by: CGAffineTransform(translationX: ((r.width - z.width) / 2).rounded(), y: ((r.height - z.height) / 2).rounded())).composited(over: back).cropped(to: r), from: r)
    }
    /// A few words in a caption style, some way through being said.
    public static func caption(_ c: Captions, at t: Double, width: Int = 300, height: Int = 160) -> CGImage? {
        let size = CGSize(width: width, height: height), r = CGRect(origin: .zero, size: size); var c = c; c.size = c.style == .stack ? 0.135 : 0.17; c.words = nil
        let l = CaptionLine(words: [Word("say", 0.05, 0.35), Word("it", 0.35, 0.6), Word("well", 0.6, 1.1)], start: 0, end: 1.6), now = t * 1.35
        let i = c.style.moves ? CaptionPainter.draw(l, at: now, c, canvas: size) : TextPainter.caption(l, active: l.words.lastIndex { $0.start <= now }, c, canvas: size)
        let back = CIFilter(name: "CILinearGradient", parameters: ["inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 0, y: size.height), "inputColor0": CIColor(red: 0.13, green: 0.14, blue: 0.17), "inputColor1": CIColor(red: 0.27, green: 0.29, blue: 0.34)])!.outputImage!.cropped(to: r)
        return Renderer.ctx.createCGImage(i.transformed(by: CGAffineTransform(translationX: ((size.width - i.extent.width) / 2).rounded(), y: ((size.height - i.extent.height) / 2).rounded())).composited(over: back).cropped(to: r), from: r)
    }
    /// A transition between two stills, `k` of the way through.
    public static func transition(_ t: Transition, _ a: CGImage, _ b: CGImage, _ k: Double) -> CGImage? {
        let r = CGRect(x: 0, y: 0, width: a.width, height: a.height)
        var to = CIImage(cgImage: b); let s = max(r.width / to.extent.width, r.height / to.extent.height)
        to = to.transformed(by: CGAffineTransform(translationX: r.midX, y: r.midY).scaledBy(x: s, y: s).translatedBy(x: -to.extent.midX, y: -to.extent.midY)).cropped(to: r)
        return Renderer.ctx.createCGImage(Renderer.blend(t, CIImage(cgImage: a), to, k, r).cropped(to: r), from: r)
    }

    /// Where a piece sits in the frame at a moment: its box before rotation, in shares of the frame from the bottom left.
    /// A title's box hugs its letters, unless `whole` asks for its picture with the clear margin.
    public static func box(_ id: UUID, _ cut: Cut, _ project: Project, at t: Double, whole: Bool = false) -> (rect: CGRect, rotation: Double)? {
        let canvas = Compositor.renderSize(cut, project, short: 1080)
        let look: Look, local: Double, size: CGSize, main: Bool
        if let p = cut.placed.first(where: { $0.segment.id == id }), let c = project.clip(p.segment.source), c.width > 0, t >= p.at, t < p.end { (look, local, size, main) = (p.segment.look, t - p.at, CGSize(width: c.width, height: c.height), true) }
        else if let i = cut.items.first(where: { $0.id == id }), !i.isSound, t >= i.at, t < i.end {
            if i.kind == .adjust {
                let m = i.look.mask, l = t - i.at, s = i.look.value(.scale, at: l), w = (m?.w ?? 1) * s, h = (m?.h ?? 1) * s
                return (CGRect(x: 0.5 + (m?.x ?? 0) + i.look.value(.x, at: l) - w / 2, y: 0.5 + (m?.y ?? 0) + i.look.value(.y, at: l) - h / 2, width: w, height: h), m?.rotation ?? 0)
            }
            if let g = i.graphic { size = g.design.size(canvas) } else if let title = i.title { size = whole ? TextPainter.title(title, canvas: canvas).extent.size : TextPainter.reach(title, canvas: canvas) } else if let c = i.source.flatMap(project.clip), c.width > 0 { size = CGSize(width: c.width, height: c.height) } else { return nil }
            // What someone wears moves with them, so there's no box to drag.
            if i.look.model?.worn != nil { return nil }
            (look, local, main) = (i.look, t - i.at, false)
        } else { return nil }
        guard size.width > 0, size.height > 0 else { return nil }
        let text = cut.items.first { $0.id == id }.map { $0.title != nil || $0.graphic != nil } ?? false
        let a = canvas.width / size.width, b = canvas.height / size.height
        let k = text ? 1 : look.fit == .fill || (look.fit == .auto && main && (cut.canvas.shape != .source || max(a, b) / min(a, b) < 1.01)) ? max(a, b) : min(a, b)
        let s = k * look.value(.scale, at: local)
        let full = CGSize(width: size.width * s, height: size.height * s), cl = look[.cropLeft], cb = look[.cropBottom]
        let r = CGRect(x: canvas.width * (0.5 + look.value(.x, at: local)) - full.width / 2 + full.width * cl, y: canvas.height * (0.5 + look.value(.y, at: local)) - full.height / 2 + full.height * cb,
                       width: full.width * max(0.02, 1 - cl - look[.cropRight]), height: full.height * max(0.02, 1 - cb - look[.cropTop]))
        return (CGRect(x: r.minX / canvas.width, y: r.minY / canvas.height, width: r.width / canvas.width, height: r.height / canvas.height), look.value(.rotation, at: local))
    }
}
