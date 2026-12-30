import CoreImage
import CoreImage.CIFilterBuiltins

/// Effects with one strength from 0 to 1.
public enum Effect: String, Codable, CaseIterable, Hashable, Sendable, CodingKeyRepresentable {
    case glow, dreamy, starGlow, sunRays, lightLeaks, lensFlare, haze, spotlight, strobe, vignette
    case grain, oldFilm, superEight, vhs, scanlines, letterbox
    case glitch, colourSplit, pixelate, staticNoise, wobble
    case shake, pulse, sway, zoomBlur, motionBlur, spinBlur, tiltShift
    case comic, halftone, dots, sketch, neonEdges, painting, hexagons, crystals, posterise, thermal, nightVision, xray
    case fisheye, mirrorHalf, kaleidoscope, tiles, water
    case snow, rain, fog, confetti, sparks, dust, bubbles, hearts, stars, petals, fireflies
    case greenScreen, rounded, blurredBackdrop
    public enum Group: String, CaseIterable, Sendable { case light = "Light", film = "Film and tape", glitch = "Glitch", move = "Movement", art = "Art", lens = "Lens", air = "In the air", layout = "Layout" }
    public static let particles: [Effect] = [.snow, .rain, .confetti, .sparks, .dust, .bubbles, .hearts, .stars, .petals, .fireflies]
    public var title: String {
        switch self {
        case .greenScreen: "Green screen"; case .rounded: "Rounded corners"; case .blurredBackdrop: "Blurred backdrop"; case .pixelate: "Pixels"; case .starGlow: "Star glow"; case .sunRays: "Sun rays"; case .lightLeaks: "Light leaks"; case .lensFlare: "Lens flare"; case .strobe: "Flashing light"
        case .oldFilm: "Old film"; case .superEight: "Home movie"; case .vhs: "Video tape"; case .scanlines: "TV lines"; case .letterbox: "Cinema bars"; case .colourSplit: "Colour split"; case .staticNoise: "TV static"; case .shake: "Camera shake"; case .pulse: "Beat pulse"; case .zoomBlur: "Zoom blur"; case .motionBlur: "Motion blur"; case .spinBlur: "Spin blur"
        case .tiltShift: "Tiny world"; case .dots: "Newspaper"; case .neonEdges: "Neon lines"; case .posterise: "Poster"; case .thermal: "Heat camera"; case .nightVision: "Night vision"; case .xray: "X-ray"; case .mirrorHalf: "Mirror"; case .tiles: "Many screens"; case .water: "Under water"
        default: rawValue.prefix(1).uppercased() + rawValue.dropFirst()
        }
    }
    public var group: Group {
        switch self {
        case .glow, .dreamy, .starGlow, .sunRays, .lightLeaks, .lensFlare, .haze, .spotlight, .strobe, .vignette: .light
        case .grain, .oldFilm, .superEight, .vhs, .scanlines, .letterbox: .film
        case .glitch, .colourSplit, .pixelate, .staticNoise, .wobble: .glitch
        case .shake, .pulse, .sway, .zoomBlur, .motionBlur, .spinBlur, .tiltShift: .move
        case .comic, .halftone, .dots, .sketch, .neonEdges, .painting, .hexagons, .crystals, .posterise, .thermal, .nightVision, .xray: .art
        case .fisheye, .mirrorHalf, .kaleidoscope, .tiles, .water: .lens
        case .snow, .rain, .fog, .confetti, .sparks, .dust, .bubbles, .hearts, .stars, .petals, .fireflies: .air
        case .greenScreen, .rounded, .blurredBackdrop: .layout
        }
    }
    /// Other words people use for it.
    public var words: String {
        switch self {
        case .glow: "bloom"; case .dreamy: "soft focus romantic"; case .starGlow: "sparkle glint"; case .sunRays: "god rays beams"; case .lightLeaks: "film burn orange"; case .lensFlare: "sun anamorphic"; case .haze: "mist atmosphere"; case .strobe: "party club flash"; case .vignette: "dark edges"
        case .oldFilm: "scratches silent vintage retro"; case .superEight: "super 8 retro vintage"; case .vhs: "vhs retro 80s 90s cassette"; case .scanlines: "crt monitor retro"; case .letterbox: "black bars widescreen movie"; case .glitch: "digital broken"; case .colourSplit: "rgb chromatic aberration 3d"; case .pixelate: "mosaic censor blur"; case .staticNoise: "snow signal"
        case .wobble: "wave drunk"; case .shake: "handheld earthquake impact"; case .pulse: "zoom beat music bounce"; case .sway: "drift float"; case .zoomBlur: "speed rush"; case .motionBlur: "speed"; case .spinBlur: "radial twirl"; case .tiltShift: "miniature tilt shift model"; case .halftone: "print dots magazine"; case .dots: "black and white print"
        case .sketch: "pencil drawing lines"; case .neonEdges: "outline glow"; case .painting: "oil watercolour"; case .hexagons: "honeycomb"; case .crystals: "stained glass"; case .posterise: "pop art flat"; case .thermal: "predator infrared"; case .nightVision: "green military"; case .xray: "negative invert"; case .fisheye: "bulge wide gopro"; case .mirrorHalf: "symmetry reflect"
        case .kaleidoscope: "pattern trippy"; case .tiles: "grid split repeat"; case .water: "ripple sea"; case .snow: "winter christmas"; case .fog: "mist smoke clouds"; case .confetti: "party birthday celebrate"; case .sparks: "fire embers"; case .dust: "particles bokeh"; case .hearts: "love valentine"; case .stars: "sparkle magic"; case .petals: "flowers sakura wedding"; case .fireflies: "night magic lights"
        case .greenScreen: "chroma key remove background"; case .blurredBackdrop: "blur background fill"; default: "" }
    }
    /// The strength it starts with.
    public var usual: Double { switch self { case .rounded: 0.15; case .grain, .haze, .wobble, .shake, .sway, .fisheye, .colourSplit, .motionBlur: 0.4; case .mirrorHalf, .oldFilm, .superEight, .vhs, .comic, .dots, .sketch, .neonEdges, .thermal, .nightVision, .xray, .kaleidoscope, .painting: 1; default: 0.6 } }
}

enum Effects {
    /// The Mac has no filter that moves pixels along a wave, so this is one.
    nonisolated(unsafe) private static let bend = CIWarpKernel(source: "kernel vec2 bend(float a, float b, float u, float t) { vec2 d = destCoord(); vec2 p = d * u; return d + vec2(a * (sin(p.y * 14.0 - t * 3.1) + 0.5 * sin(p.y * 31.0 + t * 2.3)), b * (sin(p.x * 11.0 + t * 1.9) + 0.5 * sin(p.x * 23.0 - t * 2.7))); }")
    /// One effect over a picture, at a moment. The picture keeps its size.
    static func draw(_ e: Effect, _ i: CIImage, _ a: Double, at t: Double) -> CIImage {
        let r = i.extent, w = r.width, h = r.height, side = min(w, h), mid = CIVector(x: r.midX, y: r.midY)
        guard !r.isInfinite, w > 2, h > 2, a > 0 else { return i }
        func fill(_ c: (Double, Double, Double), _ o: Double = 1) -> CIImage { CIImage(color: CIColor(red: c.0, green: c.1, blue: c.2, alpha: o)).cropped(to: r) }
        func over(_ x: CIImage, _ y: CIImage) -> CIImage { x.composited(over: y).cropped(to: r) }
        func screen(_ x: CIImage, _ y: CIImage) -> CIImage { x.applyingFilter("CIScreenBlendMode", parameters: ["inputBackgroundImage": y]).cropped(to: r) }
        func add(_ x: CIImage, _ y: CIImage) -> CIImage { x.applyingFilter("CILinearDodgeBlendMode", parameters: ["inputBackgroundImage": y]).cropped(to: r) }
        func mix(_ x: CIImage, _ y: CIImage, _ k: Double) -> CIImage { k > 0.99 ? y.cropped(to: r) : over(Renderer.opacity(y.cropped(to: r), k), x) }
        func masked(_ x: CIImage, _ y: CIImage, _ m: CIImage) -> CIImage { x.applyingFilter("CIBlendWithMask", parameters: ["inputBackgroundImage": y, "inputMaskImage": m]).cropped(to: r) }
        func times(_ x: CIImage, _ v: (Double, Double, Double), plus b: Double = 0) -> CIImage { x.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: v.0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: v.1, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: v.2, w: 0), "inputBiasVector": CIVector(x: b, y: b, z: b, w: 0)]) }
        /// Moves the picture without showing its edges.
        func moved(_ x: CIImage, dx: Double = 0, dy: Double = 0, turn: Double = 0, grow: Double = 1) -> CIImage { x.clampedToExtent().transformed(by: CGAffineTransform(translationX: r.midX + dx, y: r.midY + dy).rotated(by: turn).scaledBy(x: grow, y: grow).translatedBy(x: -r.midX, y: -r.midY)).cropped(to: r) }
        /// A round light at a place given in shares of the frame, falling to nothing at its edge.
        func ball(_ x: Double, _ y: Double, _ size: Double, _ c: (Double, Double, Double), wide: Double = 1, tall: Double = 1) -> CIImage {
            CIFilter(name: "CIGaussianGradient", parameters: ["inputCenter": CIVector(x: 0, y: 0), "inputRadius": size * side, "inputColor0": CIColor(red: c.0, green: c.1, blue: c.2), "inputColor1": CIColor(red: 0, green: 0, blue: 0)])!.outputImage!.transformed(by: CGAffineTransform(translationX: r.minX + x * w, y: r.minY + y * h).scaledBy(x: wide, y: tall)).composited(over: CIImage(color: .black)).cropped(to: r)
        }
        /// Only what is brighter than a level.
        func bright(_ x: CIImage, _ level: Double) -> CIImage { times(x.applyingFilter("CIColorControls", parameters: ["inputSaturation": 0.35]), (1, 1, 1), plus: -level).applyingFilter("CIColorClamp") }
        func snow(_ size: Double, _ rate: Double, stretch: Double = 1) -> CIImage { let f = Double(Int(t * rate) % 97); return CIFilter.randomGenerator().outputImage!.transformed(by: CGAffineTransform(translationX: -f * 13, y: -f * 29)).transformed(by: CGAffineTransform(scaleX: size * stretch, y: size)).cropped(to: r) }
        func grey(_ x: CIImage, _ gain: Double, _ alpha: Double) -> CIImage { x.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0, y: gain, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: gain, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: gain, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: alpha)]) }
        func grain(_ x: CIImage, _ k: Double) -> CIImage { over(grey(snow(max(1, h / 720), 24), 1, 0.22 * k).applyingFilter("CISoftLightBlendMode", parameters: ["inputBackgroundImage": x]), x) }
        func edges(_ x: CIImage, _ k: Double, _ size: Double = 1) -> CIImage { x.applyingFilter("CIVignetteEffect", parameters: ["inputCenter": mid, "inputRadius": h * size * (1.1 - 0.5 * k), "inputIntensity": k, "inputFalloff": 0.5]) }
        func lines(_ every: Double, _ k: Double) -> CIImage { let s = CIFilter(name: "CIStripesGenerator", parameters: ["inputCenter": CIVector(x: 0, y: 0), "inputColor0": CIColor(red: 0, green: 0, blue: 0, alpha: k), "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0), "inputWidth": every, "inputSharpness": 0.6])!.outputImage!; return s.transformed(by: CGAffineTransform(rotationAngle: .pi / 2)).cropped(to: r) }
        /// Bends the picture in slow waves, sideways and up and down.
        func bent(_ x: CIImage, _ sideways: Double, _ upwards: Double) -> CIImage {
            Effects.bend?.apply(extent: r, roiCallback: { _, q in q.insetBy(dx: -sideways * 1.5 - 2, dy: -upwards * 1.5 - 2) }, image: x.clampedToExtent(), arguments: [sideways, upwards, 1 / h, t]) ?? x
        }
        /// Drifts like something held by hand.
        func drift(_ speed: Double, _ seed: Double) -> Double { let x = t * speed + seed * 17; return (sin(x) + 0.6 * sin(x * 2.17 + 1.3) + 0.35 * sin(x * 4.31 + seed)) / 1.95 }
        var dice = Dice(UInt64(max(0, Int(t * 13)) + 11))

        switch e {
        case .glow: return i.clampedToExtent().applyingFilter("CIBloom", parameters: ["inputRadius": h * 0.02, "inputIntensity": a]).cropped(to: r)
        case .vignette: return edges(i, a)
        case .dreamy: let s = i.clampedToExtent().applyingGaussianBlur(sigma: side * 0.022).cropped(to: r); return mix(i, screen(times(s, (0.62, 0.58, 0.6)), times(i, (0.82, 0.8, 0.82))), a)
        case .starGlow:
            let b = bright(i, 0.72), len = side * 0.16
            func ray(_ ang: Double, _ k: Double) -> CIImage { times(b.clampedToExtent().applyingFilter("CIMotionBlur", parameters: ["inputRadius": len * k, "inputAngle": ang]).cropped(to: r), (16 * a, 15.4 * a, 14.6 * a)).applyingFilter("CIColorClamp") }
            return [(0.0, 1.0), (.pi / 2, 1), (.pi / 4, 0.55), (-.pi / 4, 0.55)].reduce(i) { screen(ray($1.0, $1.1), $0) }
        case .sunRays:
            let from = CIVector(x: r.minX + w * (0.5 + 0.06 * sin(t * 0.3)), y: r.maxY + h * 0.15), b = bright(i, 0.32).applyingFilter("CIMultiplyCompositing", parameters: ["inputBackgroundImage": Crossing.clouds(r, dx: t * 0.02, dy: 0)])
            var s = b; for k in [22.0, 45] { s = s.clampedToExtent().applyingFilter("CIZoomBlur", parameters: ["inputCenter": from, "inputAmount": k]).cropped(to: r) }
            return screen(times(s, (6 * a, 5.6 * a, 4.6 * a)).applyingFilter("CIColorClamp"), i)
        case .lightLeaks:
            let g = pow(a, 0.6) * (0.8 + 0.2 * drift(1.1, 2)); var o = screen(ball(-0.02 + 0.12 * drift(0.5, 1), 0.7 + 0.2 * drift(0.4, 3), 0.62, (g, 0.55 * g, 0.12 * g), tall: 1.7), i)
            o = screen(ball(1.02 + 0.1 * drift(0.45, 4), 0.25 + 0.2 * drift(0.6, 5), 0.45, (g, 0.3 * g, 0.36 * g), tall: 1.8), o); return screen(ball(0.15 + 0.2 * drift(0.35, 6), 1.02, 0.3, (g, 0.78 * g, 0.4 * g), wide: 1.6), o)
        case .lensFlare:
            let x = 0.24 + 0.1 * drift(0.35, 1), y = 0.78 + 0.03 * drift(0.3, 2), g = a; var o = screen(ball(x, y, 0.34, (0.9 * g, 0.6 * g, 0.3 * g)), i); o = screen(ball(x, y, 0.09, (g, 0.97 * g, 0.88 * g)), o)
            o = screen(ball(x, y, 0.03, (0.35 * g, 0.62 * g, g), wide: 55, tall: 0.45), o)
            for (k, s, c) in [(0.55, 0.05, (0.12, 0.3, 0.22)), (0.95, 0.028, (0.35, 0.2, 0.08)), (1.35, 0.075, (0.1, 0.16, 0.34)), (1.7, 0.04, (0.3, 0.12, 0.22))] { o = screen(ball(x + (0.5 - x) * 2 * k, y + (0.5 - y) * 2 * k, s, (c.0 * g, c.1 * g, c.2 * g)), o) }; return o
        case .haze: let s = CIFilter(name: "CISmoothLinearGradient", parameters: ["inputPoint0": CIVector(x: r.midX, y: r.minY), "inputPoint1": CIVector(x: r.midX, y: r.maxY), "inputColor0": CIColor(red: 0.85, green: 0.86, blue: 0.88, alpha: 0.6 * a), "inputColor1": CIColor(red: 0.85, green: 0.86, blue: 0.88, alpha: 0.22 * a)])!.outputImage!.cropped(to: r); return over(s, i)
        case .spotlight:
            let m = CIFilter(name: "CIRadialGradient", parameters: ["inputCenter": CIVector(x: r.minX + w * (0.5 + 0.03 * drift(0.7, 1)), y: r.minY + h * (0.5 + 0.03 * drift(0.6, 2))), "inputRadius0": side * 0.27, "inputRadius1": side * 0.52, "inputColor0": CIColor.white, "inputColor1": CIColor.black])!.outputImage!.cropped(to: r); return masked(i, times(i, (1 - 0.93 * a, 1 - 0.93 * a, 1 - 0.92 * a)), m)
        // Kept under three flashes a second, which is the limit that's safe for people with photosensitive epilepsy.
        case .strobe: let p = pow(max(0, 1 - (t * 2.5).truncatingRemainder(dividingBy: 1) * 2.6), 1.5) * a; return times(i, (1 + p, 1 + p, 1 + p), plus: 0.35 * p).applyingFilter("CIColorClamp").cropped(to: r)

        case .grain: return grain(i, a)
        case .oldFilm:
            var o = mix(i, Filter.sepia.on(i, 1), a); o = moved(o, dx: dice.within(-1...1) * w * 0.0015, dy: dice.within(-1...1) * h * 0.004 * a, grow: 1.012)
            let f = 1 + dice.within(-0.16...0.08) * a; o = times(o, (f, f, f)); o = grain(o, 0.7 * a)
            return edges(over(Particles.scratches(r, a, Int(t * 16)), o), 0.75 * a, 1.15).cropped(to: r)
        case .superEight:
            var o = mix(i, Filter.sunday.on(Filter.seventies.on(i, 0.5), 1), a); o = moved(o, dx: drift(3, 1) * w * 0.003 * a, dy: drift(5, 2) * h * 0.005 * a, grow: 1.02); o = grain(o, 0.5 * a)
            let f = 1 + dice.within(-0.05...0.05) * a; o = edges(times(o, (f, f, f)), 0.6 * a, 1.2).cropped(to: r.insetBy(dx: w * 0.02 * a, dy: h * 0.02 * a)); return over(Renderer.rounded(o, 0.12), fill((0.015, 0.012, 0.01)))
        case .vhs:
            var o = Renderer.basic(i, contrast: 1 - 0.06 * a, saturation: 1 + 0.35 * a); let colour = o.clampedToExtent().applyingFilter("CIMotionBlur", parameters: ["inputRadius": w * 0.006 * a + 0.5, "inputAngle": 0]).cropped(to: r)
            o = colour.applyingFilter("CIColorBlendMode", parameters: ["inputBackgroundImage": o]).cropped(to: r); o = Crossing.split(o, w * 0.003 * a, r)
            // A torn band rolls up the picture, and the very bottom never settles.
            let y = r.minY + (t * 0.21).truncatingRemainder(dividingBy: 1) * h * 1.3 - h * 0.15, noise = grey(snow(max(1, h / 420), 24, stretch: 7), 1, 1)
            for (from, tall, push) in [(y, h * 0.05, 0.02), (y + h * 0.05, h * 0.012, -0.03), (r.minY, h * 0.028, 0.05)] { let band = CGRect(x: r.minX, y: from, width: w, height: tall); o = over(moved(o, dx: push * w * a * (0.7 + 0.3 * sin(t * 40))).cropped(to: band), o); o = over(Renderer.opacity(noise.cropped(to: band), 0.14 * a), o) }
            return over(lines(max(1.5, h / 360), 0.2 * a), over(Renderer.opacity(noise, 0.018 * a), o))
        case .scanlines: return edges(over(lines(max(2, h / 270), 0.55 * a), times(i, (1 + 0.28 * a, 1 + 0.3 * a, 1 + 0.3 * a))), 0.4 * a, 1.2).cropped(to: r)
        case .letterbox: let b = h * 0.213 * a; return over(fill((0, 0, 0)).cropped(to: CGRect(x: r.minX, y: r.minY, width: w, height: b)), over(fill((0, 0, 0)).cropped(to: CGRect(x: r.minX, y: r.maxY - b, width: w, height: b)), i))

        case .glitch:
            var burst = Dice(UInt64(max(0, Int(t * 2.2)) + 5)); let on = burst.unit() < 0.35 + 0.5 * a ? 1.0 : 0.12; var o = i
            if on > 0.5 { for _ in 0..<Int(3 + 7 * a) { let tall = dice.within(0.015...0.12) * h, y = r.minY + dice.unit() * (h - tall); o = over(moved(i, dx: dice.within(-0.12...0.12) * w * a).cropped(to: CGRect(x: r.minX, y: y, width: w, height: tall)), o) } }
            return Crossing.split(o, w * 0.012 * a * on * (dice.chance(0.5) ? 1 : -1), r)
        case .colourSplit: return Crossing.split(i, w * 0.022 * a, r)
        case .pixelate: return i.clampedToExtent().applyingFilter("CIPixellate", parameters: ["inputScale": max(2, h * 0.05 * a), "inputCenter": mid]).cropped(to: r)
        case .staticNoise: return over(Renderer.opacity(grey(snow(max(1, h / 360), 24, stretch: 2), 0.95, 1), 0.75 * a), i)
        case .wobble: return bent(i, w * 0.035 * a, 0)
        case .water: return times(bent(i, side * 0.018 * a, side * 0.014 * a), (1 - 0.35 * a, 1 - 0.02 * a, 1 + 0.12 * a)).cropped(to: r)

        case .shake: let f = 9.0; return moved(i, dx: drift(f, 1) * w * 0.022 * a, dy: drift(f * 1.1, 2) * h * 0.028 * a, turn: drift(f * 0.8, 3) * 0.022 * a, grow: 1 + 0.1 * a)
        case .pulse: let p = (t * 2).truncatingRemainder(dividingBy: 1); return moved(i, grow: 1 + 0.16 * a * pow(1 - p, 2.4))
        case .sway: return moved(i, dx: sin(t * 0.9) * w * 0.02 * a, turn: sin(t * 0.7 + 1) * 0.05 * a, grow: 1 + 0.16 * a)
        case .zoomBlur:
            let m = CIFilter(name: "CIRadialGradient", parameters: ["inputCenter": mid, "inputRadius0": side * 0.12, "inputRadius1": side * 0.55, "inputColor0": CIColor.black, "inputColor1": CIColor.white])!.outputImage!.cropped(to: r); return masked(i.clampedToExtent().applyingFilter("CIZoomBlur", parameters: ["inputCenter": mid, "inputAmount": 45 * a * h / 1080]).cropped(to: r), i, m)
        case .motionBlur: return i.clampedToExtent().applyingFilter("CIMotionBlur", parameters: ["inputRadius": w * 0.05 * a, "inputAngle": 0]).cropped(to: r)
        case .spinBlur: var o = i; let n = 16; for j in 1..<n { o = over(Renderer.opacity(moved(i, turn: 0.3 * a * (Double(j) / Double(n - 1) - 0.5)), 1 / Double(j + 1)), o) }; return o
        case .tiltShift:
            func half(_ up: Bool) -> CIImage { CIFilter(name: "CILinearGradient", parameters: ["inputPoint0": CIVector(x: r.midX, y: r.minY + h * (up ? 0.92 : 0.08)), "inputPoint1": CIVector(x: r.midX, y: r.minY + h * (up ? 0.58 : 0.42)), "inputColor0": CIColor.white, "inputColor1": CIColor.black])!.outputImage!.cropped(to: r) }
            let m = half(true).applyingFilter("CIAdditionCompositing", parameters: ["inputBackgroundImage": half(false)]).cropped(to: r); return Renderer.basic(i.clampedToExtent().applyingFilter("CIMaskedVariableBlur", parameters: ["inputMask": m, "inputRadius": side * 0.02 * a]).cropped(to: r), contrast: 1 + 0.1 * a, saturation: 1 + 0.4 * a)

        case .comic: return mix(i, i.applyingFilter("CIComicEffect"), a)
        case .halftone: return mix(i, i.applyingFilter("CICMYKHalftone", parameters: ["inputWidth": max(3, h / 160), "inputCenter": mid]), a)
        case .dots: return mix(i, times(Renderer.basic(i, contrast: 1.15, brightness: 0.12).applyingFilter("CILinearToSRGBToneCurve").applyingFilter("CIDotScreen", parameters: ["inputWidth": max(3, h / 150), "inputCenter": mid, "inputAngle": 0.6, "inputSharpness": 0.75]), (0.93, 0.9, 0.83)), a)
        case .sketch:
            // Dividing a grey picture by its own blur leaves only the lines, the way a pencil drawing does.
            let g = Renderer.basic(i, saturation: 0), n = g.applyingFilter("CIColorInvert").clampedToExtent().applyingGaussianBlur(sigma: max(1, h / 260)).cropped(to: r), d = n.applyingFilter("CIColorDodgeBlendMode", parameters: ["inputBackgroundImage": g]).cropped(to: r)
            return mix(i, times(d.applyingFilter("CIGammaAdjust", parameters: ["inputPower": 3.2]), (0.96, 0.945, 0.91)), a)
        case .neonEdges: let l = i.clampedToExtent().applyingFilter("CIEdges", parameters: ["inputIntensity": 9]).cropped(to: r).applyingFilter("CIColorControls", parameters: ["inputSaturation": 2.2]), g = l.clampedToExtent().applyingGaussianBlur(sigma: h / 180).cropped(to: r); return mix(i, over(add(times(g, (1.6, 1.4, 2)), add(l, times(i, (0.05, 0.05, 0.1)))), fill((0, 0, 0))), a)
        case .painting:
            let b = max(1, h / 300); var o = i.clampedToExtent().applyingFilter("CIMorphologyMaximum", parameters: ["inputRadius": b]).applyingFilter("CIMorphologyMinimum", parameters: ["inputRadius": b * 2]).applyingFilter("CIMorphologyMaximum", parameters: ["inputRadius": b]).cropped(to: r)
            o = o.clampedToExtent().applyingFilter("CIMedianFilter").applyingFilter("CIUnsharpMask", parameters: ["inputRadius": b * 2.5, "inputIntensity": 1.1]).cropped(to: r); return mix(i, Renderer.basic(o, contrast: 1.04, saturation: 1.35), a)
        case .hexagons: return i.clampedToExtent().applyingFilter("CIHexagonalPixellate", parameters: ["inputScale": max(3, h * 0.045 * a), "inputCenter": mid]).cropped(to: r)
        case .crystals: return i.clampedToExtent().applyingFilter("CICrystallize", parameters: ["inputRadius": max(3, h * 0.045 * a), "inputCenter": mid]).cropped(to: r)
        case .posterise: return i.applyingFilter("CILinearToSRGBToneCurve").applyingFilter("CIColorPosterize", parameters: ["inputLevels": (3 + 9 * (1 - a)).rounded()]).applyingFilter("CISRGBToneCurveToLinear").cropped(to: r)
        case .thermal: return mix(i, Filter.cube(i.clampedToExtent().applyingGaussianBlur(sigma: h / 400).cropped(to: r), "thermal") { x, y, z in Recipe.ramp([(0.02, 0, 0.12), (0.22, 0, 0.55), (0.75, 0.05, 0.5), (0.98, 0.4, 0.08), (1, 0.85, 0.2), (1, 1, 0.92)], 0.3 * x + 0.59 * y + 0.11 * z) }, a)
        case .nightVision: let g = Filter.cube(i, "night vision") { x, y, z in let l = pow(0.3 * x + 0.59 * y + 0.11 * z, 0.7); return Recipe.ramp([(0, 0.05, 0.01), (0.08, 0.55, 0.16), (0.75, 1, 0.75)], l) }; return mix(i, edges(over(lines(max(1.5, h / 360), 0.22), grain(over(Renderer.opacity(grey(snow(max(1, h / 540), 24), 0.7, 1), 0.02), g), 0.7)), 1, 1).cropped(to: r), a)
        case .xray: return mix(i, Filter.cube(i, "x-ray") { x, y, z in Recipe.ramp([(0.93, 0.98, 1), (0.42, 0.62, 0.78), (0.06, 0.12, 0.2), (0, 0.01, 0.03)], 0.3 * x + 0.59 * y + 0.11 * z) }, a)

        case .fisheye: return i.clampedToExtent().applyingFilter("CIBumpDistortion", parameters: ["inputCenter": mid, "inputRadius": hypot(w, h) * 0.55, "inputScale": 0.75 * a]).cropped(to: r)
        case .mirrorHalf: let m = i.transformed(by: CGAffineTransform(translationX: 2 * r.midX, y: 0).scaledBy(x: -1, y: 1)).cropped(to: CGRect(x: r.midX, y: r.minY, width: w / 2, height: h)); return mix(i, over(m, i), a)
        case .kaleidoscope: return mix(i, i.clampedToExtent().applyingFilter("CIKaleidoscope", parameters: ["inputCount": 6, "inputCenter": CIVector(x: r.minX + w * (0.5 + 0.05 * sin(t * 0.5)), y: r.midY), "inputAngle": t * 0.12]), a)
        case .tiles:
            let n = a < 0.45 ? 2.0 : a < 0.8 ? 3 : 4, s = i.transformed(by: CGAffineTransform(translationX: r.minX, y: r.minY).scaledBy(x: 1 / n, y: 1 / n).translatedBy(x: -r.minX, y: -r.minY)); var o = i
            for y in 0..<Int(n) { for x in 0..<Int(n) { o = over(s.transformed(by: CGAffineTransform(translationX: Double(x) * w / n, y: Double(y) * h / n)), o) } }; return o
        case .fog:
            let m = Crossing.clouds(r, dx: t * 0.018, dy: 0, zoom: 1.3).applyingFilter("CIMultiplyCompositing", parameters: ["inputBackgroundImage": times(Crossing.clouds(r, dx: -t * 0.011 + 0.4, dy: 0.3, zoom: 1.9), (1.7, 1.7, 1.7))]).cropped(to: r); return masked(mix(i, fill((0.8, 0.83, 0.87)), min(1, 1.15 * a)), i, times(m, (1.5, 1.5, 1.5)))
        case .snow, .rain, .confetti, .sparks, .dust, .bubbles, .hearts, .stars, .petals, .fireflies: return Particles.over(i, e, a, at: t)
        case .greenScreen: return Renderer.keyed(i, a)
        case .rounded, .blurredBackdrop: return i   // done where the picture is placed
        }
    }
}
