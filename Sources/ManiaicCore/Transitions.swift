import AVFoundation
import CoreImage

/// How one clip gives way to the next.
public struct Transition: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case dissolve, black, white, blur, brights, ink
        case push, slide, reveal, whip, zoom, crash, pullBack, spin, bounce, split
        case wipe, softWipe, circle, diamond, heart, star, clock, blinds, checker, slats
        case flash, leak, burn
        case glitch, pixels, signal, ripple
        case flip, cube, doors, curl
        public var title: String {
            switch self {
            case .black: "Through black"; case .white: "Through white"; case .brights: "Bright parts first"; case .pullBack: "Pull back"; case .crash: "Crash zoom"; case .softWipe: "Soft wipe"
            case .leak: "Light leak"; case .burn: "Film burn"; case .signal: "Lost signal"; case .curl: "Page curl"; case .doors: "Double doors"; case .whip: "Whip pan"; case .clock: "Clock hand"
            default: rawValue.prefix(1).uppercased() + rawValue.dropFirst()
            }
        }
        public var group: Group {
            switch self {
            case .dissolve, .black, .white, .blur, .brights, .ink: .soft
            case .push, .slide, .reveal, .whip, .zoom, .crash, .pullBack, .spin, .bounce, .split: .move
            case .wipe, .softWipe, .circle, .diamond, .heart, .star, .clock, .blinds, .checker, .slats: .shape
            case .flash, .leak, .burn: .light
            case .glitch, .pixels, .signal, .ripple: .digital
            case .flip, .cube, .doors, .curl: .depth
            }
        }
        /// Other words people use for it.
        public var words: String {
            switch self {
            case .dissolve: "fade cross"; case .black: "fade dip"; case .white: "fade dip"; case .blur: "soft focus"; case .brights: "luma"; case .ink: "smoke clouds paint"; case .whip: "swish fast pan"; case .crash: "punch in fast"; case .pullBack: "zoom out"
            case .spin: "rotate turn"; case .bounce: "drop fall spring"; case .split: "tear open halves"; case .circle: "iris"; case .clock: "radial"; case .blinds: "stripes"; case .slats: "diagonal stripes"; case .flash: "camera photo"; case .leak: "film sun orange"; case .burn: "fire film"
            case .glitch: "digital rgb"; case .pixels: "mosaic retro game"; case .signal: "tv static noise vhs"; case .ripple: "water wave"; case .curl: "paper book"; case .doors: "open 3d"; case .cube: "3d box"; case .flip: "3d card"; default: "" }
        }
        /// Whether it can go more than one way.
        public var turns: Bool { [.push, .slide, .reveal, .whip, .wipe, .softWipe, .bounce].contains(self) }
        /// Where the new clip comes from when nobody says.
        public var usual: Way { switch self { case .wipe: .left; case .bounce: .top; default: .right } }
        /// The length that suits it.
        public var length: Double { switch self { case .flash, .crash, .glitch: 0.4; case .whip, .signal: 0.45; case .ink, .leak, .burn, .curl, .ripple: 1; case .bounce, .cube, .flip, .doors, .brights: 0.8; default: 0.5 } }
        /// The library sound that suits it.
        public var sound: String? {
            switch self {
            case .dissolve, .black, .white, .brights: nil; case .blur, .softWipe, .ink: "Long sweep"; case .push, .slide, .wipe, .reveal: "Soft whoosh"; case .whip: "Fast whoosh"; case .zoom, .pullBack, .circle, .clock: "Deep whoosh"; case .crash: "Whip"; case .spin: "Double swish"
            case .bounce: "Boing"; case .split, .doors, .cube, .flip: "Soft whoosh"; case .diamond, .heart, .star: "Sparkle"; case .blinds, .slats, .checker: "Swipe"; case .flash: "Camera shutter"; case .leak: "Long sweep"; case .burn: "Fire whoosh"
            case .glitch: "Glitch"; case .pixels: "Digital blip"; case .signal: "Static"; case .ripple: "Bubbles"; case .curl: "Page turn"
            }
        }
        /// How far through its picture shows best, for a still.
        public var rest: Double { switch self { case .black, .white, .flip: 0.3; case .flash, .crash: 0.4; case .bounce: 0.22; case .pixels: 0.36; case .spin, .whip: 0.4; default: 0.5 } }
    }
    public enum Group: String, CaseIterable, Sendable { case soft = "Soft", move = "Moving", shape = "Shapes", light = "Light", digital = "Glitch", depth = "3D" }
    /// The side the new clip comes from.
    public enum Way: String, Codable, CaseIterable, Sendable { case right, left, top, bottom; public var title: String { "From the \(rawValue)" } }
    public var kind: Kind
    public var duration: Double
    // Added later, so optional: older projects open without them.
    public var way: Way?
    /// The library sound played with it, by name, and how loud.
    public var sound: String?
    public var soundDB: Double?
    public init(_ kind: Kind, _ duration: Double = 0.5, way: Way? = nil, sound: String? = nil) { self.kind = kind; self.duration = min(max(duration, 0.1), 3); self.way = way; self.sound = sound }
}

extension Cut {
    /// Adds the sounds of the transitions as clips of their own, on channels nobody sees. They're put in as the film is made, so they always follow their join.
    func withTransitionSounds(_ project: Project) -> (Cut, Project) {
        guard segments.contains(where: { $0.transition?.sound != nil }) else { return (self, project) }
        var c = self, p = project; let rate = project.rate
        for x in placed where x.index > 0 {
            guard let t = x.segment.transition, let n = t.sound, let (clip, lead) = TransitionSounds.clip(n) else { continue }
            if p.clip(clip.id) == nil { p.clips.append(clip) }
            let at = max(0, x.at - lead), len = min(clip.duration, duration - at); guard len > 0.03 else { continue }
            var i = Item(kind: .audio, source: clip.id, at: rate.snap(at), length: max(rate.frame, rate.snap(len))); i.id = TransitionSounds.id("\(x.segment.id) \(n)"); i.lane = 900 + x.index % 4; i.volumeDB = min(max(t.soundDB ?? -6, -60), 12)
            c.items.append(i)
        }
        return (c, p)
    }
}

enum TransitionSounds {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var known: [String: (SourceClip, Double)] = [:]
    /// The same name always gives the same clip, so nothing is laid out again for no reason.
    static func clip(_ name: String) -> (SourceClip, Double)? {
        lock.lock(); defer { lock.unlock() }
        if let k = known[name], FileManager.default.fileExists(atPath: k.0.path) { return k }
        let made = SoundEffect.named(name); guard let u = made.flatMap({ try? $0.file() }) ?? LibraryTrack.named(name).flatMap({ try? $0.copy() }), let f = try? AVAudioFile(forReading: u) else { return nil }
        var c = SourceClip(id: id(name), path: u.path, name: name, duration: Double(f.length) / f.processingFormat.sampleRate, hasVideo: false); c.extra = true
        known[name] = (c, made?.lead ?? 0); return known[name]
    }
    static func id(_ s: String) -> UUID { var d = Dice(s); let a = d.next(), b = d.next(); return UUID(uuid: withUnsafeBytes(of: (a, b)) { $0.load(as: uuid_t.self) }) }
}

/// Draws the moment between two clips. `k` runs from 0, all the first, to 1, all the second.
enum Crossing {
    static func draw(_ t: Transition, _ one: CIImage, _ two: CIImage, _ k: Double, _ r: CGRect) -> CIImage {
        let e = k * k * (3 - 2 * k), black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: r), a = one.cropped(to: r), b = two.cropped(to: r)
        if k <= 0 { return a }; if k >= 1 { return b }
        /// Which way things travel: the new clip comes from here.
        let d: (x: Double, y: Double) = switch t.way ?? t.kind.usual { case .right: (1, 0); case .left: (-1, 0); case .top: (0, 1); case .bottom: (0, -1) }
        func move(_ i: CIImage, _ s: Double) -> CIImage { i.transformed(by: CGAffineTransform(translationX: s * d.x * r.width, y: s * d.y * r.height)) }
        func grow(_ i: CIImage, _ s: Double, turn: Double = 0) -> CIImage { i.transformed(by: CGAffineTransform(translationX: r.midX, y: r.midY).rotated(by: turn).scaledBy(x: s, y: s).translatedBy(x: -r.midX, y: -r.midY)) }
        func fade(_ i: CIImage, _ o: Double) -> CIImage { Renderer.opacity(i, o) }
        func mix(_ x: CIImage, _ y: CIImage, _ m: CIImage) -> CIImage { x.applyingFilter("CIBlendWithMask", parameters: ["inputBackgroundImage": y, "inputMaskImage": m]) }   // x where the mask is white
        func soft(_ i: CIImage, _ s: Double) -> CIImage { s < 0.3 ? i : i.clampedToExtent().applyingGaussianBlur(sigma: s).cropped(to: r) }
        func light(_ i: CIImage, _ v: Double) -> CIImage { i.applyingFilter("CIColorMatrix", parameters: ["inputBiasVector": CIVector(x: v, y: v, z: v, w: 0)]).cropped(to: r) }
        let mid = 1 - abs(2 * k - 1), step = Int(k * 13), short = min(r.width, r.height)
        /// Steadier than the middle of `e`: quick in, quick out.
        func snap(_ x: Double) -> Double { x < 0.5 ? 8 * x * x * x * x : 1 - pow(-2 * x + 2, 4) / 2 }

        switch t.kind {
        case .dissolve: return fade(b, e).composited(over: a)
        case .black: return k < 0.5 ? fade(a, 1 - e * 2).composited(over: black) : fade(b, e * 2 - 1).composited(over: black)
        case .white:
            let white = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: r); return k < 0.5 ? fade(white, e * 2).composited(over: a) : fade(white, 2 - e * 2).composited(over: b)
        case .blur: return fade(soft(b, short * 0.045 * (1 - e)), min(1, max(0, (k - 0.25) * 2))).composited(over: soft(a, short * 0.045 * e))
        case .brights: return mix(b, a, threshold(a.applyingFilter("CIColorControls", parameters: ["inputSaturation": 0]), 1.15 - 1.4 * k, 4.5, r))
        case .ink: return mix(b, a, threshold(clouds(r), 1.1 - 1.3 * e, 6, r))

        case .push: return move(b, 1 - e).composited(over: move(a, -e)).composited(over: black)
        case .slide: return move(b, 1 - e).composited(over: shade(a, 1 - 0.45 * e, r)).cropped(to: r)
        case .reveal: return move(a, -e).composited(over: shade(b, 0.55 + 0.45 * e, r)).cropped(to: r)
        case .whip:
            let s = snap(k), fast = sin(k * .pi) * r.width * 0.075, i = move(b, 1 - s).composited(over: move(a, -s)).composited(over: black).cropped(to: r)
            return fast < 1 ? i : i.clampedToExtent().applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: fast, kCIInputAngleKey: d.x != 0 ? 0 : Double.pi / 2]).cropped(to: r)
        case .zoom: return fade(grow(b, 1.25 - 0.25 * e), e).composited(over: grow(a, 1 + 0.35 * e)).composited(over: black)
        case .crash, .pullBack:
            let into = t.kind == .crash, x = k < 0.5 ? pow(k * 2, 3) : 1 - pow(2 - 2 * k, 3), s = k < 0.5 ? (into ? 1 + 1.6 * x : 1 - 0.45 * x) : (into ? 0.62 + 0.38 * x : 1.9 - 0.9 * x)
            let i = grow((k < 0.5 ? a : b).clampedToExtent(), s).cropped(to: r); return i.clampedToExtent().applyingFilter("CIZoomBlur", parameters: [kCIInputCenterKey: CIVector(x: r.midX, y: r.midY), kCIInputAmountKey: 34 * pow(mid, 2) * Double(r.width) / 1920]).cropped(to: r)
        case .spin:
            let s = snap(k), first = k < 0.5, turn = first ? -s * .pi : (1 - s) * .pi, i = (first ? a : b), zoom = 1 + 0.9 * pow(sin(k * .pi), 0.7), n = 14, smear = pow(mid, 1.6) * 0.26
            var o = black; for j in 0..<n { o = fade(grow(i.clampedToExtent(), zoom, turn: turn + smear * (Double(j) / Double(n - 1) - 0.5)).cropped(to: r), 1 / Double(j + 1)).composited(over: o) }; return o.cropped(to: r)
        case .bounce:
            let x = k, n = 7.5625, y = x < 1 / 2.75 ? n * x * x : x < 2 / 2.75 ? n * pow(x - 1.5 / 2.75, 2) + 0.75 : x < 2.5 / 2.75 ? n * pow(x - 2.25 / 2.75, 2) + 0.9375 : n * pow(x - 2.625 / 2.75, 2) + 0.984375
            return b.transformed(by: CGAffineTransform(translationX: d.x * (1 - y) * r.width, y: d.y * (1 - y) * r.height)).composited(over: shade(a, 1 - 0.4 * y, r)).cropped(to: r)
        case .split:
            let up = a.cropped(to: CGRect(x: r.minX, y: r.midY, width: r.width, height: r.height / 2)), down = a.cropped(to: CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height / 2)), m = e * r.height / 2
            return up.transformed(by: CGAffineTransform(translationX: 0, y: m)).composited(over: down.transformed(by: CGAffineTransform(translationX: 0, y: -m))).composited(over: shade(grow(b, 1.12 - 0.12 * e).cropped(to: r), 0.6 + 0.4 * e, r)).cropped(to: r)

        case .wipe:
            let w = d.x != 0 ? r.width * e : r.width, h = d.y != 0 ? r.height * e : r.height; return b.cropped(to: CGRect(x: d.x > 0 ? r.maxX - w : r.minX, y: d.y > 0 ? r.maxY - h : r.minY, width: w, height: h)).composited(over: a)
        case .softWipe:
            let long = d.x != 0 ? r.width : r.height, band = long * 0.3, p = -band + (long + band) * e, from = d.x > 0 ? r.maxX : d.x < 0 ? r.minX : d.y > 0 ? r.maxY : r.minY
            let g = CIFilter(name: "CISmoothLinearGradient", parameters: ["inputPoint0": CIVector(x: r.midX * abs(d.y) + (from - d.x * p) * abs(d.x), y: r.midY * abs(d.x) + (from - d.y * p) * abs(d.y)), "inputPoint1": CIVector(x: r.midX * abs(d.y) + (from - d.x * (p + band)) * abs(d.x), y: r.midY * abs(d.x) + (from - d.y * (p + band)) * abs(d.y)), "inputColor0": CIColor.white, "inputColor1": CIColor.black])!.outputImage!.cropped(to: r)
            return mix(b, a, g)
        case .circle, .diamond, .heart, .star, .clock, .blinds, .checker, .slats: return mix(b, a, stencil(t.kind, e, r))

        case .flash:
            let p = k < 0.5 ? pow(k * 2, 5) : pow(2 - 2 * k, 2.4), i = grow(k < 0.5 ? a : b, 1 + 0.06 * p).applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 3.2 * p]).cropped(to: r); return light(i, p * p)
        case .leak:
            func glow(_ x: Double, _ y: Double, _ size: Double, _ c: (Double, Double, Double)) -> CIImage { CIFilter(name: "CIRadialGradient", parameters: ["inputCenter": CIVector(x: r.minX + x * r.width, y: r.minY + y * r.height), "inputRadius0": 0, "inputRadius1": size * r.width, "inputColor0": CIColor(red: c.0, green: c.1, blue: c.2), "inputColor1": CIColor(red: 0, green: 0, blue: 0)])!.outputImage!.cropped(to: r) }
            func add(_ x: CIImage, _ y: CIImage) -> CIImage { x.applyingFilter("CIAdditionCompositing", parameters: ["inputBackgroundImage": y]).cropped(to: r) }
            let g = pow(sin(k * .pi), 1.3), x = -0.15 + 1.3 * k; var l = glow(x, 0.75, 0.55, (1 * g, 0.42 * g, 0.08 * g)); l = add(glow(x - 0.25, 0.2, 0.42, (0.9 * g, 0.15 * g, 0.22 * g)), l); l = add(glow(x + 0.12, 0.5, 0.2, (1 * g, 0.85 * g, 0.5 * g)), l)
            return add(l, fade(b, min(1, max(0, (k - 0.3) / 0.4))).composited(over: a))
        case .burn:
            // The picture darkens, glows orange, then almost white, right before the hole reaches it.
            let c = clouds(r), at = 1.12 - 1.32 * e, hole = threshold(c, at, 22, r)
            func ring(_ i: CIImage, _ off: Double, _ steep: Double, _ v: (Double, Double, Double)) -> CIImage {
                CIImage(color: CIColor(red: v.0, green: v.1, blue: v.2)).cropped(to: r).applyingFilter("CIMultiplyCompositing", parameters: ["inputBackgroundImage": threshold(c, at - off, steep, r)]).applyingFilter("CIAdditionCompositing", parameters: ["inputBackgroundImage": i]).cropped(to: r)
            }
            let char = mix(black, a, threshold(c, at - 0.1, 7, r)); let warm = ring(ring(char, 0.05, 9, (0.85, 0.2, 0.02)), 0.018, 24, (0.5, 0.6, 0.3))
            return mix(b, warm, hole).cropped(to: r)

        case .glitch:
            var d = Dice(UInt64(step + 31)), i = (d.unit() < e ? b : a); let amount = 0.25 + mid
            for _ in 0..<7 { let h = d.within(0.03...0.16) * r.height, y = r.minY + d.unit() * (r.height - h), s = d.within(-0.13...0.13) * r.width * amount; i = (d.unit() < k ? b : a).cropped(to: CGRect(x: r.minX, y: y, width: r.width, height: h)).transformed(by: CGAffineTransform(translationX: s, y: 0)).composited(over: i) }
            return split(i.cropped(to: r), r.width * 0.012 * amount * (d.chance(0.5) ? 1 : -1), r)
        case .pixels:
            let s = max(1, short * 0.11 * pow(mid, 1.5)), i = k < 0.5 ? a : b; return s < 1.5 ? i : i.clampedToExtent().applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: s, kCIInputCenterKey: CIVector(x: r.midX, y: r.midY)]).cropped(to: r)
        case .signal:
            var d = Dice(UInt64(step + 77)); let roll = (d.unit() - 0.5) * 0.5 * mid * r.height, i = k < 0.5 ? a : b, rolled = i.transformed(by: CGAffineTransform(translationX: 0, y: roll)).composited(over: i.transformed(by: CGAffineTransform(translationX: 0, y: roll > 0 ? roll - r.height : roll + r.height)))
            let size = max(1.5, short / 360), snow = CIFilter(name: "CIRandomGenerator")!.outputImage!.transformed(by: CGAffineTransform(scaleX: size * 2.4, y: size)).transformed(by: CGAffineTransform(translationX: -Double(step % 7) * 311, y: -Double(step) * 173)).applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0.9, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0.9, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 1, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)]).cropped(to: r)
            return fade(snow, min(0.94, pow(mid, 0.8) * 1.05)).composited(over: split(rolled.cropped(to: r), r.width * 0.01 * mid, r)).cropped(to: r)
        case .ripple:
            return CIFilter(name: "CIRippleTransition", parameters: [kCIInputImageKey: a.clampedToExtent(), kCIInputTargetImageKey: b.clampedToExtent(), "inputShadingImage": CIImage(color: .clear).cropped(to: r), kCIInputCenterKey: CIVector(x: r.midX, y: r.midY), kCIInputExtentKey: CIVector(cgRect: r), kCIInputTimeKey: k, kCIInputWidthKey: short * 0.22, kCIInputScaleKey: short * 0.1])?.outputImage?.cropped(to: r) ?? fade(b, e).composited(over: a)

        case .flip: return Space.flip(a, b, e, r, over: black)
        case .cube: return Space.cube(a, b, e, r, over: black)
        case .doors:
            var o = shade(grow(b, 0.86 + 0.14 * e), 0.4 + 0.6 * e, r).composited(over: black)
            for left in [true, false] {
                let half = a.cropped(to: CGRect(x: left ? r.minX : r.midX, y: r.minY, width: r.width / 2, height: r.height)), hinge = CGPoint(x: left ? r.minX : r.maxX, y: r.midY)
                if e < 0.99, let door = Space.turned(half, about: hinge, x: 0, y: (left ? 1 : -1) * e * 88, eye: r.width * 1.3) { o = shade(door, 1 - 0.5 * e, door.extent).composited(over: o) }
            }
            return o.cropped(to: r)
        case .curl:
            return CIFilter(name: "CIPageCurlWithShadowTransition", parameters: [kCIInputImageKey: a, kCIInputTargetImageKey: b, "inputBacksideImage": light(a, 0.35), kCIInputExtentKey: CIVector(cgRect: r), "inputShadowExtent": CIVector(cgRect: r), kCIInputTimeKey: e, kCIInputAngleKey: 0.35, kCIInputRadiusKey: short * 0.11, "inputShadowSize": 0.5, "inputShadowAmount": 0.6])?.outputImage?.cropped(to: r) ?? fade(b, e).composited(over: a)
        }
    }

    private static func shade(_ i: CIImage, _ v: Double, _ r: CGRect) -> CIImage { let c = { (x: Double, y: Double, z: Double) in CIVector(x: x * v, y: y * v, z: z * v, w: 0) }; return i.applyingFilter("CIColorMatrix", parameters: ["inputRVector": c(1, 0, 0), "inputGVector": c(0, 1, 0), "inputBVector": c(0, 0, 1)]) }
    /// White where the picture is brighter than a level, black where it's darker, with a slope between.
    private static func threshold(_ i: CIImage, _ level: Double, _ steep: Double, _ r: CGRect) -> CIImage {
        let v = CIVector(x: steep, y: 0, z: 0, w: 0), b = 0.5 - level * steep
        return i.applyingFilter("CIColorMatrix", parameters: ["inputRVector": v, "inputGVector": v, "inputBVector": v, "inputBiasVector": CIVector(x: b, y: b, z: b, w: 0)]).applyingFilter("CIColorClamp").cropped(to: r)
    }
    /// Red and blue pulled apart.
    private static func split(_ i: CIImage, _ s: Double, _ r: CGRect) -> CIImage {
        func only(_ x: Double, _ y: Double, _ z: Double) -> CIImage { i.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: x, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: y, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: z, w: 0)]) }
        func at(_ j: CIImage, _ d: Double) -> CIImage { j.clampedToExtent().transformed(by: CGAffineTransform(translationX: d, y: 0)).cropped(to: r) }
        let g = only(0, 1, 0), red = at(only(1, 0, 0), s), blue = at(only(0, 0, 1), -s)
        return red.applyingFilter("CILinearDodgeBlendMode", parameters: ["inputBackgroundImage": blue.applyingFilter("CILinearDodgeBlendMode", parameters: ["inputBackgroundImage": g])]).cropped(to: r)
    }

    private static let grey = CGColorSpace(name: CGColorSpace.linearGray)!
    /// Shapes that open to let the next clip through, white inside.
    private static func stencil(_ kind: Transition.Kind, _ e: Double, _ r: CGRect) -> CIImage {
        let k = min(1, 1280 / max(r.width, r.height)), w = Int(r.width * k), h = Int(r.height * k), W = Double(w), H = Double(h)
        guard w > 1, h > 1, let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: grey, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return CIImage(color: .white).cropped(to: r) }
        g.setFillColor(gray: 0, alpha: 1); g.fill(CGRect(x: 0, y: 0, width: w, height: h)); g.setFillColor(gray: 1, alpha: 1)
        let c = CGPoint(x: W / 2, y: H / 2), far = hypot(W, H) / 2
        switch kind {
        case .circle: g.fillEllipse(in: CGRect(x: c.x - far * e, y: c.y - far * e, width: far * e * 2, height: far * e * 2))
        case .diamond: let s = (W + H) / 2 * e; g.move(to: CGPoint(x: c.x, y: c.y + s)); g.addLine(to: CGPoint(x: c.x + s, y: c.y)); g.addLine(to: CGPoint(x: c.x, y: c.y - s)); g.addLine(to: CGPoint(x: c.x - s, y: c.y)); g.fillPath()
        case .heart:
            let s = far * 1.9 * e, p = CGMutablePath(); p.move(to: CGPoint(x: 0, y: -0.95)); p.addCurve(to: CGPoint(x: -1, y: 0.35), control1: CGPoint(x: -0.45, y: -0.55), control2: CGPoint(x: -1, y: -0.2)); p.addCurve(to: CGPoint(x: 0, y: 0.5), control1: CGPoint(x: -1, y: 1), control2: CGPoint(x: -0.2, y: 1))
            p.addCurve(to: CGPoint(x: 1, y: 0.35), control1: CGPoint(x: 0.2, y: 1), control2: CGPoint(x: 1, y: 1)); p.addCurve(to: CGPoint(x: 0, y: -0.95), control1: CGPoint(x: 1, y: -0.2), control2: CGPoint(x: 0.45, y: -0.55)); g.translateBy(x: c.x, y: c.y); g.scaleBy(x: max(s, 0.01), y: max(s, 0.01)); g.addPath(p); g.fillPath()
        case .star:
            let s = far * 2.75 * e; for j in 0..<10 { let a = Double(j) * .pi / 5 + .pi / 2 + e * 0.7, q = j % 2 == 0 ? s : s * 0.42, p = CGPoint(x: c.x + cos(a) * q, y: c.y + sin(a) * q); if j == 0 { g.move(to: p) } else { g.addLine(to: p) } }; g.fillPath()
        case .clock: g.move(to: c); g.addArc(center: c, radius: far * 1.1, startAngle: .pi / 2, endAngle: .pi / 2 - e * 2 * .pi, clockwise: true); g.fillPath()
        case .blinds: let n = 9, s = H / Double(n); for j in 0..<n { let t = min(1, max(0, e * 1.6 - Double(j) / Double(n) * 0.6)); g.fill(CGRect(x: 0, y: H - Double(j + 1) * s, width: W, height: t < 1 ? s * t : s + 1)) }
        case .checker: let s = H / 6, cols = Int(W / s) + 1; for y in 0..<6 { for x in 0..<cols { let t = min(1, max(0, e * 2 - ((x + y) % 2 == 0 ? 0 : 1))); let q = t < 1 ? s * t : s + 1; g.fill(CGRect(x: (Double(x) + 0.5) * s - q / 2, y: (Double(y) + 0.5) * s - q / 2, width: q, height: q)) } }
        case .slats: let n = 12, span = W + H, s = span / Double(n); for j in 0..<n { let t = min(1, max(0, e * 1.8 - Double(j) / Double(n) * 0.8)), x = Double(j) * s - H, q = t < 1 ? s * t : s + 1; g.move(to: CGPoint(x: x, y: 0)); g.addLine(to: CGPoint(x: x + q, y: 0)); g.addLine(to: CGPoint(x: x + q + H, y: H)); g.addLine(to: CGPoint(x: x + H, y: H)); g.fillPath() }
        default: break
        }
        guard let i = g.makeImage() else { return CIImage(color: .white).cropped(to: r) }
        return CIImage(cgImage: i, options: [.colorSpace: NSNull()]).transformed(by: CGAffineTransform(scaleX: r.width / W, y: r.height / H)).transformed(by: CGAffineTransform(translationX: r.minX, y: r.minY))
    }
    /// Soft uneven clouds, the same every time.
    private static let cloud: CIImage = {
        let w = 480, h = 480; var v = [UInt8](repeating: 0, count: w * h), f = [Double](repeating: 0, count: w * h), dice = Dice(9); var low = 9.0, high = -9.0
        for (cells, weight) in [(4, 1.0), (8, 0.55), (17, 0.26), (36, 0.1), (80, 0.035)] {
            let g = (0...(cells + 1) * (cells + 1)).map { _ in dice.unit() }
            for y in 0..<h { let fy = Double(y) / Double(h) * Double(cells), iy = Int(fy), ty = fy - Double(iy), sy = ty * ty * (3 - 2 * ty)
                for x in 0..<w { let fx = Double(x) / Double(w) * Double(cells), ix = Int(fx), tx = fx - Double(ix), sx = tx * tx * (3 - 2 * tx), q = iy * (cells + 1) + ix
                    f[y * w + x] += weight * ((g[q] * (1 - sx) + g[q + 1] * sx) * (1 - sy) + (g[q + cells + 1] * (1 - sx) + g[q + cells + 2] * sx) * sy) } }
        }
        for x in f { low = min(low, x); high = max(high, x) }; for i in f.indices { v[i] = UInt8(255 * (f[i] - low) / (high - low)) }
        let p = CGDataProvider(data: Data(v) as CFData)!; return CIImage(cgImage: CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: grey, bitmapInfo: CGBitmapInfo(rawValue: 0), provider: p, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!, options: [.colorSpace: NSNull()])
    }()
    private static func clouds(_ r: CGRect) -> CIImage { let s = max(r.width, r.height) / 480; return cloud.transformed(by: CGAffineTransform(scaleX: s, y: s)).transformed(by: CGAffineTransform(translationX: r.midX - 240 * s, y: r.midY - 240 * s)).cropped(to: r) }
}
