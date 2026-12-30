import CoreImage

/// A colour treatment for the whole picture.
public enum Filter: String, Codable, CaseIterable, Sendable {
    case none
    case vivid, warm, cool, fresh, crisp, soft, golden
    case tealOrange, night, desert, forest, steel, bleach, thriller
    case film, faded, slide, expired, sunday, instant, sepia, seventies, eighties
    case mono, noir, silver, highKey, cyanotype
    case neon, sunset, candy, mint, violet, infrared, acid
    public enum Group: String, CaseIterable, Sendable { case everyday = "Everyday", cinema = "Cinema", film = "Film", mono = "One colour", bold = "Bold" }
    public var name: String {
        switch self { case .tealOrange: "Teal and orange"; case .night: "Day into night"; case .bleach: "Bleached"; case .slide: "Slide film"; case .expired: "Expired film"; case .mono: "Black and white"; case .highKey: "High key"; default: rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    }
    public var group: Group {
        switch self {
        case .none, .vivid, .warm, .cool, .fresh, .crisp, .soft, .golden: .everyday
        case .tealOrange, .night, .desert, .forest, .steel, .bleach, .thriller: .cinema
        case .film, .faded, .slide, .expired, .sunday, .instant, .sepia, .seventies, .eighties: .film
        case .mono, .noir, .silver, .highKey, .cyanotype: .mono
        case .neon, .sunset, .candy, .mint, .violet, .infrared, .acid: .bold
        }
    }
    /// Other words people use for it.
    public var words: String {
        switch self { case .tealOrange: "blockbuster movie"; case .night: "moon dark blue"; case .steel: "cold crime grey"; case .bleach: "war gritty contrast"; case .thriller: "green horror"; case .slide: "travel punchy"; case .expired: "pink lomo"; case .sunday: "family home warm"; case .instant: "photo snapshot"
        case .sepia: "old brown antique"; case .seventies: "retro yellow vintage"; case .eighties: "retro pink vintage"; case .mono, .noir, .silver, .highKey: "black and white grey bw"; case .cyanotype: "blue print"; case .neon: "cyberpunk club purple"; case .golden: "golden hour sunset"; case .infrared: "red trees dream"; case .faded: "matte vintage"; case .film: "vintage"; default: "" }
    }

    /// The recipe of the ones made here. The first seven are the Mac's own.
    fileprivate var tone: Recipe? {
        switch self {
        case .none, .mono, .noir, .faded, .warm, .cool, .film, .vivid: nil
        case .fresh: Recipe(contrast: 0.12, colour: 1.12, gamma: 0.9, dark: (-0.01, 0.015, 0.03), light: (-0.02, 0.01, 0.015))
        case .crisp: Recipe(contrast: 0.42, colour: 1.05)
        case .soft: Recipe(contrast: -0.16, colour: 0.9, gamma: 0.88, dark: (0.02, 0.015, 0.02), light: (0.015, 0.005, -0.01), low: 0.05)
        case .golden: Recipe(contrast: 0.15, colour: 1.08, gamma: 0.95, dark: (0.05, 0.01, -0.04), light: (0.06, 0.025, -0.1))
        case .tealOrange: Recipe(contrast: 0.3, colour: 1.1, dark: (-0.09, 0.02, 0.07), light: (0.08, 0.015, -0.09))
        case .night: Recipe(contrast: 0.2, colour: 0.45, gamma: 1.55, dark: (-0.03, 0.0, 0.07), light: (-0.2, -0.1, 0.08), high: 0.78)
        case .desert: Recipe(contrast: 0.22, colour: 0.82, dark: (0.05, 0.015, -0.03), light: (0.05, 0.02, -0.12), low: 0.02)
        case .forest: Recipe(contrast: 0.2, colour: 0.85, gamma: 1.06, dark: (-0.03, 0.03, 0.0), light: (0.01, 0.025, -0.06))
        case .steel: Recipe(contrast: 0.28, colour: 0.45, dark: (-0.03, 0.0, 0.05), light: (-0.04, 0.0, 0.035))
        case .bleach: Recipe(contrast: 0.6, colour: 0.4)
        case .thriller: Recipe(contrast: 0.3, colour: 0.7, gamma: 1.12, dark: (-0.03, 0.035, 0.01), light: (-0.02, 0.04, -0.07))
        case .slide: Recipe(contrast: 0.45, colour: 1.32, dark: (0.0, -0.005, 0.025), light: (0.02, 0.0, -0.02))
        case .expired: Recipe(contrast: 0.12, colour: 0.9, dark: (0.07, -0.02, 0.08), light: (0.03, -0.02, -0.05), low: 0.06, high: 0.97)
        case .sunday: Recipe(contrast: 0.1, colour: 0.95, gamma: 0.94, dark: (0.045, 0.01, 0.0), light: (0.03, 0.02, -0.07), low: 0.04, high: 0.97)
        case .instant: Recipe(contrast: 0.05, colour: 0.82, gamma: 0.92, dark: (0.0, 0.035, 0.055), light: (0.035, 0.015, -0.05), low: 0.08, high: 0.94)
        case .sepia: Recipe(contrast: 0.1, colour: 0, ramp: [(0.07, 0.04, 0.02), (0.55, 0.4, 0.26), (1, 0.94, 0.8)])
        case .seventies: Recipe(contrast: 0.06, colour: 0.88, dark: (0.08, 0.03, -0.03), light: (0.05, 0.02, -0.16), low: 0.06, high: 0.95)
        case .eighties: Recipe(contrast: 0.18, colour: 1.2, dark: (0.04, -0.02, 0.1), light: (0.05, -0.03, 0.03), low: 0.03)
        case .silver: Recipe(contrast: 0.18, colour: 0, low: 0.045, ramp: [(0.03, 0.03, 0.04), (0.5, 0.51, 0.53), (0.97, 0.98, 0.99)])
        case .highKey: Recipe(contrast: 0.12, colour: 0, gamma: 0.58)
        case .cyanotype: Recipe(contrast: 0.15, colour: 0, ramp: [(0.02, 0.07, 0.2), (0.2, 0.42, 0.62), (0.94, 0.97, 0.96)])
        case .neon: Recipe(contrast: 0.32, colour: 1.25, dark: (0.04, -0.03, 0.18), light: (0.08, -0.08, 0.1))
        case .sunset: Recipe(contrast: 0.2, colour: 1.15, dark: (0.07, -0.03, 0.09), light: (0.1, 0.0, -0.13))
        case .candy: Recipe(contrast: 0.02, colour: 1.15, gamma: 0.85, dark: (0.08, 0.0, 0.08), light: (0.05, -0.03, 0.02), low: 0.05)
        case .mint: Recipe(contrast: 0.05, colour: 0.9, gamma: 0.9, dark: (-0.03, 0.06, 0.05), light: (-0.05, 0.03, 0.0), low: 0.04)
        case .violet: Recipe(contrast: 0.2, colour: 0, ramp: [(0.09, 0.02, 0.2), (0.62, 0.2, 0.62), (1, 0.85, 0.72)])
        case .infrared: Recipe(contrast: 0.2, colour: 1.15, swap: true, dark: (0.02, -0.01, 0.02), light: (0.03, 0.0, 0.01))
        case .acid: Recipe(contrast: 0.3, colour: 0, ramp: [(0.03, 0.06, 0.14), (0.0, 0.62, 0.52), (0.93, 1, 0.3)])
        }
    }
    private nonisolated(unsafe) static let cubes = NSCache<NSString, NSData>()
    /// The picture through this filter, all of it or part of the way.
    func on(_ i: CIImage, _ amount: Double) -> CIImage {
        guard self != .none, amount > 0.001 else { return i }
        let full: CIImage = switch self {
        case .mono: i.applyingFilter("CIPhotoEffectMono")
        case .noir: i.applyingFilter("CIPhotoEffectNoir")
        case .faded: i.applyingFilter("CIPhotoEffectFade")
        case .warm: i.applyingFilter("CIPhotoEffectTransfer")
        case .cool: i.applyingFilter("CIPhotoEffectProcess")
        case .film: i.applyingFilter("CIPhotoEffectInstant")
        case .vivid: Renderer.basic(i.applyingFilter("CIVibrance", parameters: ["inputAmount": 0.7]), contrast: 1.08)
        default: tone.map { Filter.cube(i, rawValue, $0.colour(_:_:_:)) } ?? i
        }
        return amount > 0.995 ? full : i.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: full, kCIInputTimeKey: amount]).cropped(to: i.extent)
    }
    /// Sends every colour through a table worked out once.
    static func cube(_ i: CIImage, _ name: String, _ f: (Double, Double, Double) -> (Double, Double, Double)) -> CIImage {
        let n = 33, data: NSData = cubes.object(forKey: name as NSString) ?? {
            var v = [Float](); v.reserveCapacity(n * n * n * 4); let top = Double(n - 1)
            for b in 0..<n { for g in 0..<n { for r in 0..<n { let c = f(Double(r) / top, Double(g) / top, Double(b) / top); for x in [c.0, c.1, c.2] { v.append(Float(min(max(x, 0), 1))) }; v.append(1) } } }
            let d = v.withUnsafeBytes { NSData(bytes: $0.baseAddress!, length: $0.count) }; cubes.setObject(d, forKey: name as NSString); return d
        }()
        return i.applyingFilter("CIColorCubeWithColorSpace", parameters: ["inputCubeDimension": n, "inputCubeData": data, "inputColorSpace": CGColorSpace(name: CGColorSpace.sRGB)!])
    }
}

/// How a filter changes colour: contrast, richness, and a tint for the dark and the light parts.
struct Recipe {
    typealias RGB = (Double, Double, Double)
    var contrast = 0.0, colour = 1.0, gamma = 1.0, swap = false, dark: RGB = (0, 0, 0), light: RGB = (0, 0, 0), low = 0.0, high = 1.0
    /// Colours from dark to light that brightness is turned into.
    var ramp: [RGB] = []
    func colour(_ r: Double, _ g: Double, _ b: Double) -> RGB {
        var c = [r, g, b]; if swap { c = [min(1, g * 1.15), r * 0.55 + b * 0.35, b] }
        func bright() -> Double { 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2] }
        let y = bright(); c = c.map { min(1, max(0, y + ($0 - y) * colour)) }.map { pow($0, gamma) }
        c = c.map { contrast >= 0 ? $0 + (($0 * $0 * (3 - 2 * $0)) - $0) * contrast * 1.6 : 0.5 + ($0 - 0.5) * (1 + contrast) }
        let l = min(1, max(0, bright()))
        if !ramp.isEmpty { return Recipe.ramp(ramp, l) }
        let d = pow(1 - l, 1.6) * min(1, 0.35 + l * 4), h = pow(l, 1.2) * (1 - 0.55 * pow(l, 6))   // black and white stay nearly clean
        let a = [dark.0, dark.1, dark.2], e = [light.0, light.1, light.2]; c = (0..<3).map { low + (c[$0] + a[$0] * d + e[$0] * h) * (high - low) }
        return (c[0], c[1], c[2])
    }
    static func ramp(_ s: [RGB], _ l: Double) -> RGB { let p = min(max(l, 0), 1) * Double(s.count - 1), i = min(Int(p), s.count - 2), f = p - Double(i), a = s[i], b = s[i + 1]; return (a.0 + (b.0 - a.0) * f, a.1 + (b.1 - a.1) * f, a.2 + (b.2 - a.2) * f) }
}
