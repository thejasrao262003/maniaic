import AppKit
import CoreImage

/// What the letters of a title are made of.
public enum LetterStyle: String, Codable, CaseIterable, Sendable {
    case gold, roseGold, chrome, glass, balloon, neon, hollow, fire, ice, rainbow, sunset, hologram, retro, comic, sticker, candy, chalk
    public var title: String { switch self { case .roseGold: "Rose gold"; case .hollow: "Outline only"; case .candy: "Candy stripes"; default: rawValue.prefix(1).uppercased() + rawValue.dropFirst() } }
    /// Uses the title's own colour.
    public var tinted: Bool { [.glass, .balloon, .neon, .hollow, .retro, .comic, .sticker, .candy, .chalk].contains(self) }
    /// A colour that suits it, for the ones that take the title's own.
    public var colour: String { switch self { case .balloon: "#FF4F8B"; case .neon: "#38E1FF"; case .retro: "#FF3EA5"; case .comic: "#FFD23F"; case .sticker: "#FF5A3C"; case .candy: "#E8283C"; default: "#FFFFFF" } }
    /// Other words people use for it.
    public var words: String {
        switch self { case .gold: "metal rich luxury"; case .roseGold: "metal pink copper"; case .chrome: "metal silver steel mirror"; case .glass: "clear transparent"; case .balloon: "3d puffy foil inflated"; case .neon: "sign glow light"; case .hollow: "stroke empty"; case .fire: "flame hot burning"; case .ice: "frozen cold"; case .rainbow: "colourful pride"
        case .sunset: "gradient"; case .hologram: "iridescent foil shiny"; case .retro: "80s synthwave"; case .comic: "pop art cartoon"; case .sticker: "white border cut out"; case .candy: "stripes sweet christmas"; case .chalk: "blackboard school drawn" }
    }
}

enum Lettering {
    private static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    /// Room needed around the letters for glow and shadow, as a share of their size.
    static let pad = 0.62

    /// Gives plain white letters a material. `size` is the letters' height in points.
    static func paint(_ letters: CIImage, _ f: LetterStyle, size: Double, color hex: String, shadow: Bool) -> CIImage {
        let r = letters.extent, tint = RGBA(hex); guard r.width > 1, !r.isInfinite else { return letters }
        typealias RGB = (Double, Double, Double)
        let own: RGB = (tint.r, tint.g, tint.b)
        func flat(_ c: RGB, _ a: Double = 1) -> CIImage { CIImage(color: CIColor(red: c.0 * a, green: c.1 * a, blue: c.2 * a, alpha: a)).cropped(to: r) }
        func inside(_ x: CIImage, _ m: CIImage) -> CIImage { x.applyingFilter("CISourceInCompositing", parameters: ["inputBackgroundImage": m]).cropped(to: r) }
        func outside(_ x: CIImage, _ m: CIImage) -> CIImage { x.applyingFilter("CISourceOutCompositing", parameters: ["inputBackgroundImage": m]).cropped(to: r) }
        func over(_ x: CIImage, _ y: CIImage) -> CIImage { x.composited(over: y).cropped(to: r) }
        func fatter(_ m: CIImage, _ by: Double) -> CIImage { m.applyingFilter("CIMorphologyMaximum", parameters: ["inputRadius": max(1, by * size)]).applyingGaussianBlur(sigma: max(0.4, size * 0.004)).cropped(to: r) }
        func thinner(_ m: CIImage, _ by: Double) -> CIImage { m.applyingFilter("CIMorphologyMinimum", parameters: ["inputRadius": max(1, by * size)]).cropped(to: r) }
        func soft(_ m: CIImage, _ by: Double) -> CIImage { m.applyingGaussianBlur(sigma: max(0.5, by * size)).cropped(to: r) }
        func moved(_ m: CIImage, _ x: Double, _ y: Double) -> CIImage { m.transformed(by: CGAffineTransform(translationX: x * size, y: y * size)).cropped(to: r) }
        func dim(_ x: CIImage, _ a: Double) -> CIImage { Renderer.opacity(x, a) }
        func add(_ x: CIImage, _ y: CIImage) -> CIImage { x.applyingFilter("CIAdditionCompositing", parameters: ["inputBackgroundImage": y]).cropped(to: r) }
        func ramp(_ c: [RGB], down: Bool = true, over rows: Double? = nil) -> CIImage { gradient(c, r, down: down, inset: rows ?? pad * size) }
        /// Rounds the letters and lights them with a painted ball.
        func lit(_ ball: CIImage, round: Double, _ m: CIImage) -> CIImage {
            let h = m.composited(over: CIImage(color: .black)).cropped(to: r).applyingFilter("CIHeightFieldFromMask", parameters: ["inputRadius": max(1, round * size)])
            return inside(h.applyingFilter("CIShadedMaterial", parameters: ["inputShadingImage": ball, "inputScale": max(1, round * size * 1.3)]).cropped(to: r).composited(over: flat((0.5, 0.5, 0.5))), m)
        }
        func mix(_ a: RGB, _ b: RGB, _ k: Double) -> RGB { (a.0 + (b.0 - a.0) * k, a.1 + (b.1 - a.1) * k, a.2 + (b.2 - a.2) * k) }
        let m = letters, dark = dim(soft(moved(inside(flat((0, 0, 0)), m), 0.02, -0.05), 0.05), 0.75)
        func ground(_ x: CIImage) -> CIImage { shadow ? over(x, dark) : x }
        /// A hard rim keeps shiny letters readable on busy footage.
        func rim(_ x: CIImage, _ c: RGB, _ w: Double = 0.018) -> CIImage { over(x, inside(flat(c), fatter(m, w))) }

        switch f {
        case .gold: return ground(rim(lit(ball("gold", [(0.2, 0.09, 0.01), (0.55, 0.31, 0.05), (0.3, 0.15, 0.02), (0.88, 0.62, 0.16), (1, 0.86, 0.42), (1, 0.98, 0.82)], shine: 0.9), round: 0.075, m), (0.24, 0.12, 0.02)))
        case .roseGold: return ground(rim(lit(ball("rose", [(0.24, 0.08, 0.06), (0.6, 0.3, 0.25), (0.36, 0.14, 0.12), (0.88, 0.56, 0.48), (1, 0.8, 0.72), (1, 0.96, 0.92)], shine: 0.9), round: 0.075, m), (0.27, 0.1, 0.08)))
        case .chrome: return ground(rim(lit(ball("chrome", [(0.1, 0.11, 0.14), (0.44, 0.47, 0.53), (0.05, 0.06, 0.09), (0.9, 0.95, 1), (0.52, 0.64, 0.8), (0.97, 0.99, 1)], shine: 1), round: 0.075, m), (0.07, 0.08, 0.11)))
        case .balloon:
            let deep = mix(own, (0, 0, 0), 0.62); return ground(lit(ball("balloon\(hex)", [mix(own, (0, 0, 0), 0.72), deep, mix(own, (0, 0, 0), 0.18), own, mix(own, (1, 1, 1), 0.32), mix(own, (1, 1, 1), 0.55)], shine: 1.25), round: 0.17, fatter(m, 0.022)))
        case .glass:
            let edge = outside(m, thinner(m, 0.02)), body = lit(ball("glass", [(0.12, 0.14, 0.17), (0.3, 0.34, 0.38), (0.5, 0.54, 0.58), (0.62, 0.68, 0.74), (0.86, 0.9, 0.94), (1, 1, 1)], shine: 1.1), round: 0.1, m)
            let tinted = body.applyingFilter("CIMultiplyCompositing", parameters: ["inputBackgroundImage": flat(mix((1, 1, 1), own, 0.55))])
            return over(dim(inside(ramp([(1, 1, 1), (0.75, 0.8, 0.86)]), edge), 0.85), over(dim(inside(tinted, m), 0.52), dim(outside(dark, m), 0.6)))
        case .neon:
            let tube = outside(fatter(m, 0.012), thinner(m, 0.022)), glow = inside(flat(mix(own, (1, 1, 1), 0.08)), tube), core = inside(flat(mix(own, (1, 1, 1), 0.82)), outside(fatter(m, 0.002), thinner(m, 0.013)))
            var o = over(inside(flat(mix(own, (0, 0, 0), 0.75), 0.35), m), dim(soft(inside(flat((0, 0, 0)), fatter(m, 0.05)), 0.09), 0.45)); for (s, k) in [(0.22, 0.95), (0.1, 1), (0.04, 1)] { o = add(dim(soft(glow, s), k), o) }
            return over(soft(core, 0.004), over(glow, o))
        case .hollow: return over(inside(flat(own), outside(fatter(m, 0.012), thinner(m, 0.016))), shadow ? dim(soft(inside(flat((0, 0, 0)), outside(fatter(m, 0.02), thinner(m, 0.024))), 0.03), 0.8) : flat((0, 0, 0), 0))
        case .fire:
            let hot = inside(ramp([(0.8, 0.07, 0.01), (1, 0.36, 0.02), (1, 0.72, 0.1), (1, 0.97, 0.62)]), m), lick = moved(m, 0, 0.09).applyingFilter("CIMultiplyCompositing", parameters: ["inputBackgroundImage": Crossing.clouds(r, dx: 0.3, dy: 0.1, zoom: size / 300)])
            let halo = add(dim(soft(inside(flat((1, 0.3, 0.02)), fatter(m, 0.04)), 0.16), 0.8), dim(soft(inside(flat((1, 0.55, 0.08)), fatter(lick, 0.03)), 0.045), 0.9)); return over(hot, over(halo, ground(flat((0, 0, 0), 0))))
        case .ice:
            let body = lit(ball("ice", [(0.05, 0.2, 0.4), (0.2, 0.5, 0.75), (0.42, 0.72, 0.92), (0.68, 0.88, 0.98), (0.9, 0.98, 1), (1, 1, 1)], shine: 1), round: 0.09, m), frost = inside(Crossing.clouds(r, dx: 0.6, dy: 0.2, zoom: size / 260).applyingFilter("CIColorControls", parameters: ["inputContrast": 1.8, "inputBrightness": -0.05]), m)
            return ground(rim(inside(dim(frost, 0.5).applyingFilter("CIScreenBlendMode", parameters: ["inputBackgroundImage": body]), m), (0.08, 0.3, 0.52), 0.014))
        case .rainbow: return ground(inside(ramp([(1, 0.24, 0.3), (1, 0.6, 0.15), (1, 0.9, 0.25), (0.25, 0.85, 0.45), (0.2, 0.62, 1), (0.66, 0.36, 1)], down: false), m))
        case .sunset: return ground(inside(ramp([(1, 0.86, 0.36), (1, 0.47, 0.3), (0.86, 0.2, 0.52), (0.42, 0.16, 0.66)]), m))
        case .hologram:
            let sheen = ramp([(0.62, 0.95, 1), (0.86, 0.72, 1), (1, 0.78, 0.9), (1, 0.97, 0.75), (0.68, 1, 0.86), (0.66, 0.84, 1), (0.93, 0.74, 1)], down: false), body = lit(ball("holo", [(0.3, 0.3, 0.42), (0.6, 0.6, 0.7), (0.42, 0.42, 0.55), (0.85, 0.85, 0.92), (0.95, 0.95, 1), (1, 1, 1)], shine: 1), round: 0.06, m)
            return ground(rim(inside(sheen.applyingFilter("CIMultiplyCompositing", parameters: ["inputBackgroundImage": body]).applyingFilter("CIExposureAdjust", parameters: ["inputEV": 0.45]), m), (0.36, 0.3, 0.55), 0.012))
        case .retro:
            var o = flat((0, 0, 0), 0); let n = max(6, min(28, Int(size * 0.14))); for j in stride(from: n, through: 1, by: -1) { let k = Double(j) / Double(n); o = over(moved(inside(flat(mix(mix(own, (0.15, 0, 0.3), 0.55), (0.05, 0, 0.12), k)), fatter(m, 0.018)), 0.11 * k, -0.11 * k), o) }
            let face = inside(ramp([(1, 1, 1), mix(own, (1, 1, 1), 0.55), own, mix(own, (0.1, 0, 0.25), 0.62), mix(own, (1, 1, 1), 0.5), own]), m); return over(face, over(inside(flat((1, 1, 1)), fatter(m, 0.018)), shadow ? over(o, moved(dark, 0.1, -0.1)) : o))
        case .comic:
            let dots = CIFilter(name: "CIDotScreen", parameters: ["inputImage": ramp([(1, 1, 1), (0.95, 0.95, 0.95), (0.3, 0.3, 0.3)]).cropped(to: r), "inputWidth": max(3, size * 0.05), "inputAngle": 0.5, "inputSharpness": 0.9, "inputCenter": CIVector(x: r.midX, y: r.midY)])!.outputImage!.cropped(to: r)
            let face = inside(dots.applyingFilter("CIBlendWithMask", parameters: ["inputImage": flat(own), "inputBackgroundImage": flat(mix(own, (0.8, 0.05, 0), 0.5)), "inputMaskImage": dots]), m), ink = inside(flat((0.03, 0.02, 0.05)), fatter(m, 0.045)); return over(face, over(ink, moved(ink, 0.07, -0.07)))
        case .sticker: let edge = inside(flat((1, 1, 1)), fatter(m, 0.075)); return over(inside(flat(own.0 + own.1 + own.2 > 2.6 ? (0.08, 0.08, 0.1) : own), m), over(edge, dim(soft(moved(inside(flat((0, 0, 0)), edge), 0.015, -0.035), 0.03), 0.55)))
        case .candy:
            let s = CIFilter(name: "CIStripesGenerator", parameters: ["inputCenter": CIVector(x: 0, y: 0), "inputColor0": CIColor(red: 1, green: 1, blue: 1), "inputColor1": own.0 + own.1 + own.2 > 2.6 ? CIColor(red: 0.9, green: 0.1, blue: 0.16) : CIColor(red: own.0, green: own.1, blue: own.2), "inputWidth": size * 0.11, "inputSharpness": 0.96])!.outputImage!.transformed(by: CGAffineTransform(rotationAngle: -.pi / 4)).cropped(to: r)
            return ground(inside(s.applyingFilter("CIMultiplyCompositing", parameters: ["inputBackgroundImage": lit(ball("candy", [(0.45, 0.42, 0.46), (0.72, 0.7, 0.74), (0.9, 0.9, 0.92), (1, 1, 1), (1, 1, 1), (1, 1, 1)], shine: 1.2), round: 0.1, m)]), m))
        case .chalk:
            let g = CIFilter(name: "CIRandomGenerator")!.outputImage!.transformed(by: CGAffineTransform(scaleX: max(1, size / 90), y: max(1, size / 90))).cropped(to: r).applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 3.2, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: -0.75)]).applyingFilter("CIColorClamp")
            return dim(inside(inside(flat(own), g), over(m, dim(fatter(m, 0.012), 0.5))), 0.96)
        }
    }

    /// Colours from top to bottom, or left to right, evenly spaced.
    private static func gradient(_ c: [(Double, Double, Double)], _ r: CGRect, down: Bool, inset: Double) -> CIImage {
        let w = down ? 2 : 1024, h = down ? 1024 : 2
        guard let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let s = CGGradient(colorSpace: srgb, colorComponents: c.flatMap { [$0.0, $0.1, $0.2, 1] }, locations: c.indices.map { Double($0) / Double(c.count - 1) }, count: c.count) else { return CIImage(color: .white).cropped(to: r) }
        let long = down ? r.height : r.width, edge = min(0.45, inset / long) * 1024
        g.drawLinearGradient(s, start: down ? CGPoint(x: 0, y: 1024 - edge) : CGPoint(x: edge, y: 0), end: down ? CGPoint(x: 0, y: edge) : CGPoint(x: 1024 - edge, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        guard let i = g.makeImage() else { return CIImage(color: .white).cropped(to: r) }
        return CIImage(cgImage: i).transformed(by: CGAffineTransform(translationX: r.minX, y: r.minY).scaledBy(x: r.width / Double(w), y: r.height / Double(h))).clampedToExtent().cropped(to: r)
    }

    nonisolated(unsafe) private static let balls = NSCache<NSString, CIImage>()
    /// A ball of a material, seen from the front: its colours from underneath to the top, and a highlight. Letters are lit by looking their slope up on it.
    private static func ball(_ name: String, _ c: [(Double, Double, Double)], shine: Double) -> CIImage {
        if let i = balls.object(forKey: name as NSString) { return i }
        let n = 256; var p = [UInt8](repeating: 255, count: n * n * 4)
        for y in 0..<n { for x in 0..<n {
            let u = (Double(x) + 0.5) / Double(n) * 2 - 1, v = 1 - (Double(y) + 0.5) / Double(n) * 2, l = min(1, hypot(u, v)), k = l > 0 ? min(1, 1 / max(l, 1)) : 1
            let up = (v * k - 0.25 * u * k + 1) / 2, a = Recipe.ramp(c, up), d = hypot(u * k + 0.38, v * k - 0.45), s = shine * exp(-d * d / 0.035)
            let q = (y * n + x) * 4; p[q] = UInt8(min(1, a.0 + s) * 255); p[q + 1] = UInt8(min(1, a.1 + s) * 255); p[q + 2] = UInt8(min(1, a.2 + s) * 255)
        } }
        let i = CIImage(cgImage: CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4, space: srgb, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: CGDataProvider(data: Data(p) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!)
        balls.setObject(i, forKey: name as NSString); return i
    }
}
