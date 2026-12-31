import Foundation

/// Everything about how a piece looks and sounds that a person can set or animate, by name.
public enum Param: String, Codable, CaseIterable, Hashable, Sendable, CodingKeyRepresentable {
    case scale, x, y, rotation, opacity
    /// Leans the picture back or turns it sideways, with perspective.
    case tiltX, tiltY
    /// Tips a 3D model forward and turns it around. A full turn is 360, and it can go round many times.
    case tip, turn
    case cropLeft, cropRight, cropTop, cropBottom
    case exposure, contrast, saturation, warmth, tint, highlights, shadows, sharpness, blur
    case volume

    public var neutral: Double { switch self { case .scale, .opacity, .contrast, .saturation: 1; default: 0 } }
    public var range: ClosedRange<Double> {
        switch self {
        case .scale: 0.05...5
        case .x, .y: -1.5...1.5
        case .rotation: -180...180
        case .tiltX, .tiltY: -85...85
        case .tip: -180...180
        case .turn: -3600...3600
        case .opacity: 0...1
        case .cropLeft, .cropRight, .cropTop, .cropBottom: 0...0.9
        case .exposure: -3...3
        case .contrast: 0.5...1.5
        case .saturation: 0...2
        case .warmth, .tint, .highlights, .shadows: -1...1
        case .sharpness, .blur: 0...1
        case .volume: -60...24
        }
    }
    public var title: String {
        switch self {
        case .x: "Left / right"
        case .y: "Down / up"
        case .scale: "Size"
        case .tiltX: "Lean back"
        case .tiltY: "Turn sideways"
        case .tip: "Tip forward"
        case .turn: "Turn around"
        case .cropLeft: "Crop left"
        case .cropRight: "Crop right"
        case .cropTop: "Crop top"
        case .cropBottom: "Crop bottom"
        default: rawValue.prefix(1).uppercased() + rawValue.dropFirst()
        }
    }
}

public struct Key: Codable, Hashable, Sendable {
    /// Seconds from where the piece starts on the timeline.
    public var time: Double
    public var value: Double
    /// How it gets from here to the next one. Nil is smooth.
    public var ease: Ease?
    public init(_ time: Double, _ value: Double, _ ease: Ease? = nil) { self.time = time; self.value = value; self.ease = ease }
}

/// The way a setting moves between two keyframes.
public enum Ease: String, Codable, CaseIterable, Sendable {
    case smooth, linear, slowStart, slowEnd, quick, windUp, overshoot, spring, bounce, hold
    public var title: String { switch self { case .smooth: "Smooth"; case .linear: "Steady"; case .slowStart: "Slow start"; case .slowEnd: "Slow end"; case .quick: "Fast in the middle"; case .windUp: "Wind up first"; case .overshoot: "Overshoot"; case .spring: "Spring"; case .bounce: "Bounce"; case .hold: "Jump" } }
    func shape(_ f: Double) -> Double { switch self { case .smooth: f * f * (3 - 2 * f); case .linear: f; case .slowStart: f * f * f; case .slowEnd: 1 - pow(1 - f, 3); case .hold: 0
        case .quick: f < 0.5 ? 8 * pow(f, 4) : 1 - pow(2 - 2 * f, 4) / 2
        case .windUp: 2.7 * pow(f, 3) - 1.7 * pow(f, 2)
        case .overshoot: 1 + 2.7 * pow(f - 1, 3) + 1.7 * pow(f - 1, 2)
        case .spring: 1 - exp(-6 * f) * cos(f * 4 * .pi) * (1 - f * f)
        case .bounce: { var x = f; let n = 7.5625, d = 2.75
            if x < 1 / d { return n * x * x }; if x < 2 / d { x -= 1.5 / d; return n * x * x + 0.75 }; if x < 2.5 / d { x -= 2.25 / d; return n * x * x + 0.9375 }; x -= 2.625 / d; return n * x * x + 0.984375 }()
        } }
}

public enum Fit: String, Codable, CaseIterable, Sendable { case auto, fit, fill }

public struct Look: Codable, Hashable, Sendable {
    public private(set) var values: [Param: Double] = [:]
    public private(set) var keys: [Param: [Key]] = [:]
    public var filter = Filter.none
    /// How much of the filter shows, 0 to 1. Nil is all of it.
    public var filterAmount: Double?
    public private(set) var effects: [Effect: Double] = [:]
    public var mirrored = false
    public var fit = Fit.auto
    // Added later, so all optional: older projects open without them.
    public var lut: LUT?
    public var grade: Grade?
    public var mask: Mask?
    /// Overlays and titles: drawn behind whoever is in the picture under them.
    public var behind: Cutout?
    public var blend: Blend?
    public var backdrop: Backdrop?
    /// Steadies shaky footage, 0 to 1.
    public var steady: Double?
    /// Smooths away grain and speckle, 0 to 1.
    public var denoise: Double?
    /// Removes noise by comparing each frame with its neighbours, 0 to 1. Footage is prepared first, so it takes a moment.
    public var clean: Double?
    /// Changes one range of colours and leaves the rest.
    public var pick: ColourPick?
    /// Light, surface and movement of a 3D model. Nil for everything else.
    public var model: ModelLook?
    /// Parts switched off for now. Their settings stay, ready to come back.
    public var resting: Set<Rest>?
    public init() {}

    public subscript(p: Param) -> Double {
        get { values[p] ?? p.neutral }
        set {
            let v = newValue.isFinite ? min(max(newValue, p.range.lowerBound), p.range.upperBound) : p.neutral
            values[p] = v == p.neutral ? nil : v
        }
    }
    public subscript(e: Effect) -> Double {
        get { effects[e] ?? 0 }
        set { let v = newValue.isFinite ? min(max(newValue, 0), 1) : 0; effects[e] = v == 0 ? nil : v }
    }
    public mutating func setKey(_ p: Param, at t: Double, _ v: Double) {
        guard t.isFinite, v.isFinite else { return }
        let was = keys[p]?.last { abs($0.time - t) <= 0.02 }?.ease
        var k = (keys[p] ?? []).filter { abs($0.time - t) > 0.02 }
        k.append(Key(max(0, t), min(max(v, p.range.lowerBound), p.range.upperBound), was ?? k.last { $0.time < t }?.ease)); k.sort { $0.time < $1.time }
        keys[p] = k
    }
    public mutating func clearKeys(_ p: Param) { keys[p] = nil }
    public mutating func removeKey(_ p: Param, near t: Double) { keys[p]?.removeAll { abs($0.time - t) < 0.05 }; if keys[p]?.isEmpty == true { keys[p] = nil } }
    public func value(_ p: Param, at t: Double) -> Double {
        guard let k = keys[p], let first = k.first, let last = k.last else { return self[p] }
        if t <= first.time { return first.value }
        if t >= last.time { return last.value }
        let i = k.firstIndex { $0.time > t }!, a = k[i - 1], b = k[i]
        let f = (t - a.time) / max(1e-6, b.time - a.time)
        // Some movements go past their end on the way, but never past what the setting allows.
        return min(max(a.value + (b.value - a.value) * (a.ease ?? .smooth).shape(f), min(p.range.lowerBound, a.value, b.value)), max(p.range.upperBound, a.value, b.value))
    }
    /// Every moment with a keyframe, in order.
    public var keyTimes: [Double] { keys.values.flatMap { $0.map(\.time) }.sorted().reduce(into: []) { o, t in if o.last.map({ t - $0 > 0.02 }) ?? true { o.append(t) } } }
    /// Moves every keyframe at one moment to another.
    public mutating func moveKeys(from a: Double, to b: Double) {
        guard b.isFinite else { return }
        for (p, k) in keys where k.contains(where: { abs($0.time - a) <= 0.02 }) {
            let moved = k.filter { abs($0.time - a) <= 0.02 }.map { Key(max(0, b), $0.value, $0.ease) }.prefix(1)
            keys[p] = (k.filter { abs($0.time - a) > 0.02 && abs($0.time - b) > 0.02 } + moved).sorted { $0.time < $1.time }
        }
    }
    public mutating func setEase(_ e: Ease, near t: Double, _ only: Param? = nil) {
        for p in Array(keys.keys) where only == nil || only == p { for i in keys[p]!.indices where abs(keys[p]![i].time - t) < 0.05 { keys[p]![i].ease = e == .smooth ? nil : e } }
    }
    /// A part that can be switched off without losing what it's set to.
    public enum Rest: String, Codable, CaseIterable, Sendable { case colour, effects, background, mask }
    public func isOn(_ r: Rest) -> Bool { resting?.contains(r) != true }
    public mutating func turn(_ r: Rest, on: Bool) { var s = resting ?? []; if on { s.remove(r) } else { s.insert(r) }; resting = s.isEmpty ? nil : s }
    /// Whether a part has been changed from how it starts.
    public func uses(_ r: Rest) -> Bool {
        switch r {
        case .colour: filter != .none || lut != nil || grade != nil || pick != nil || Part.colour.params.contains { values[$0] != nil || keys[$0] != nil }
        case .effects: !effects.isEmpty
        case .background: backdrop != nil
        case .mask: mask != nil
        }
    }
    /// Puts a part back to how it starts.
    public mutating func clear(_ r: Rest) {
        switch r {
        case .colour: filter = .none; filterAmount = nil; lut = nil; grade = nil; pick = nil; for p in Part.colour.params { values[p] = nil; keys[p] = nil }
        case .effects: effects = [:]
        case .background: backdrop = nil
        case .mask: mask = nil
        }
        turn(r, on: true)
    }
    /// The look as it's drawn: without the parts that are switched off.
    var awake: Look { guard let resting else { return self }; var l = self; for r in resting { l.clear(r) }; return l }
    public enum Part: String, CaseIterable, Sendable { case colour, position, effects
        public var title: String { switch self { case .colour: "Colour"; case .position: "Position and size"; case .effects: "Effects and masks" } }
        var params: [Param] { switch self { case .colour: [.exposure, .contrast, .saturation, .warmth, .tint, .highlights, .shadows]; case .position: [.scale, .x, .y, .rotation, .tiltX, .tiltY, .tip, .turn, .opacity, .cropLeft, .cropRight, .cropTop, .cropBottom]; case .effects: [.sharpness, .blur] } }
    }
    /// Takes over some of another look, and leaves the rest alone.
    public mutating func take(_ parts: Set<Part>, from o: Look) {
        for p in parts.flatMap(\.params) { values[p] = o.values[p]; keys[p] = o.keys[p] }
        if let m = o.model, let mine = model { var n = parts.contains(.colour) ? m : mine; if parts.contains(.position) { n.spin = m.spin; n.lens = m.lens } else { n.spin = mine.spin; n.lens = mine.lens }; n.from = mine.from; model = n }
        if parts.contains(.colour) { filter = o.filter; filterAmount = o.filterAmount; lut = o.lut; grade = o.grade; pick = o.pick; turn(.colour, on: o.isOn(.colour)) }
        if parts.contains(.position) { mirrored = o.mirrored; fit = o.fit }
        if parts.contains(.effects) { effects = o.effects; mask = o.mask; blend = o.blend; backdrop = o.backdrop; steady = o.steady; denoise = o.denoise; clean = o.clean; for r in [Rest.effects, .background, .mask] { turn(r, on: o.isOn(r)) } }
    }
    /// The same animation, seen from a piece that starts later (or earlier, when negative).
    public func shifted(by d: Double) -> Look {
        guard d != 0, !keys.isEmpty || model != nil else { return self }
        var l = self; l.model?.from += d
        for (p, k) in keys {
            var n = k.map { Key($0.time - d, $0.value, $0.ease) }
            if let before = n.last(where: { $0.time < 0 }) { n = [Key(0, value(p, at: d), before.ease)] + n.filter { $0.time > 0.001 } }
            l.keys[p] = n
        }
        return l
    }
    public var isPlain: Bool { values.isEmpty && keys.isEmpty && effects.isEmpty && filter == .none && !mirrored && lut == nil && grade == nil && mask == nil && behind == nil && blend == nil && backdrop == nil && steady == nil && denoise == nil && clean == nil && pick == nil && (model == nil || model == ModelLook()) }
}

/// A colour table from a .cube file.
public struct LUT: Codable, Hashable, Sendable {
    public var path: String
    public var strength: Double
    public init(_ path: String, strength: Double = 1) { self.path = path; self.strength = min(max(strength, 0), 1) }
    public var name: String { URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent }
}

/// One range of colours to change, such as a red shirt or the sky.
public struct ColourPick: Codable, Hashable, Sendable {
    /// Degrees around the colour wheel: 0 red, 120 green, 240 blue.
    public var hue = 0.0
    /// How far either side of the hue it reaches.
    public var width = 25.0
    /// Duller colours than this are left alone, which keeps greys and most skin out.
    public var minSaturation = 0.2
    public var dark = 0.0, light = 1.0
    public var soft = 0.4
    public var turn = 0.0, saturation = 1.0, brightness = 0.0
    /// Saturation of everything outside the range. 0 leaves only the picked colour in colour.
    public var rest = 1.0
    public init(hue: Double = 0) { self.hue = hue }
    var isPlain: Bool { turn == 0 && saturation == 1 && brightness == 0 && rest == 1 }
}

/// Colour wheels and curves.
public struct Grade: Codable, Hashable, Sendable {
    /// x and y push towards a colour (red is right, green up and left, blue down and left); level is brightness. All -1 to 1.
    public struct Wheel: Codable, Hashable, Sendable {
        public var x = 0.0, y = 0.0, level = 0.0
        public init(x: Double = 0, y: Double = 0, level: Double = 0) {
            func c(_ v: Double) -> Double { v.isFinite ? min(max(v, -1), 1) : 0 }
            self.x = c(x); self.y = c(y); self.level = c(level)
        }
        var rgb: (Double, Double, Double) { (x, -0.5 * x + 0.866 * y, -0.5 * x - 0.866 * y) }
    }
    public struct Point: Codable, Hashable, Sendable {
        public var x: Double, y: Double
        public init(_ x: Double, _ y: Double) { self.x = min(max(x, 0), 1); self.y = min(max(y, 0), 1) }
    }
    public enum Curve: String, Codable, CaseIterable, Sendable, CodingKeyRepresentable { case all, red, green, blue }
    public var shadows = Wheel(), mids = Wheel(), highlights = Wheel()
    public var curves: [Curve: [Point]] = [:]
    public init() {}
    public var isPlain: Bool { self == Grade() }

    /// Smooth line through the points that never overshoots between them.
    public func curve(_ c: Curve, _ x: Double) -> Double {
        guard let p = curves[c]?.sorted(by: { $0.x < $1.x }), let a = p.first, let b = p.last else { return x }
        if x <= a.x { return a.y }; if x >= b.x { return b.y }
        let i = p.firstIndex { $0.x > x }!, h = max(1e-6, p[i].x - p[i - 1].x)
        func slope(_ k: Int) -> Double {
            func d(_ j: Int) -> Double { (p[j + 1].y - p[j].y) / max(1e-6, p[j + 1].x - p[j].x) }
            if k == 0 { return d(0) }; if k == p.count - 1 { return d(k - 1) }
            let u = d(k - 1), v = d(k); return u * v <= 0 ? 0 : 2 * u * v / (u + v)
        }
        let t = (x - p[i - 1].x) / h, t2 = t * t, t3 = t2 * t
        return min(max((2 * t3 - 3 * t2 + 1) * p[i - 1].y + (t3 - 2 * t2 + t) * h * slope(i - 1) + (3 * t2 - 2 * t3) * p[i].y + (t3 - t2) * h * slope(i), 0), 1)
    }
}

/// Shows only part of a picture. Positions are shares of the picture, from its middle.
public struct Mask: Codable, Hashable, Sendable {
    public enum Shape: String, Codable, CaseIterable, Sendable { case oval, box, split, triangle, diamond, hexagon, star, heart, drawn
        public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
        public var symbol: String { switch self { case .oval: "oval"; case .box: "rectangle"; case .split: "rectangle.bottomhalf.filled"; case .triangle: "triangle"; case .diamond: "diamond"; case .hexagon: "hexagon"; case .star: "star"; case .heart: "heart"; case .drawn: "lasso" } } }
    public var shape = Shape.oval
    public var x = 0.0, y = 0.0, w = 0.5, h = 0.5
    public var feather = 0.1
    public var rotation = 0.0
    public var inverted = false
    /// The outline of a drawn mask, and whether it has straight sides instead of a smooth line.
    public var points: [Spot]?
    public var corners: Bool?
    public init(_ shape: Shape = .oval) { self.shape = shape }
}

public enum Blend: String, Codable, CaseIterable, Sendable {
    case multiply, screen, overlay, softLight, add, darken, lighten, difference
    public var title: String { self == .softLight ? "Soft light" : rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    var filter: String {
        switch self {
        case .multiply: "CIMultiplyBlendMode"; case .screen: "CIScreenBlendMode"; case .overlay: "CIOverlayBlendMode"; case .softLight: "CISoftLightBlendMode"
        case .add: "CILinearDodgeBlendMode"; case .darken: "CIDarkenBlendMode"; case .lighten: "CILightenBlendMode"; case .difference: "CIDifferenceBlendMode"
        }
    }
}

/// How a person is told apart from what's behind them.
public struct Cutout: Codable, Hashable, Sendable {
    /// Looks closer at hair and fingers. Slower.
    public var fine = false
    /// Moves the edge in (below 0) or out (above 0), and how soft it is.
    public var edge = 0.0, soft = 0.0
    public init(fine: Bool = false, edge: Double = 0, soft: Double = 0) { self.fine = fine; self.edge = min(max(edge, -1), 1); self.soft = min(max(soft, 0), 1) }
}
/// What happens behind a person.
public struct Backdrop: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case remove, blur, color
        public var title: String { switch self { case .remove: "Remove"; case .blur: "Blur"; case .color: "Colour" } } }
    public var kind: Kind
    public var amount = 0.5
    public var color = "#24465A"
    /// Nil is the usual edge.
    public var cut: Cutout?
    public init(_ kind: Kind) { self.kind = kind }
}

public struct TitleText: Codable, Hashable, Sendable {
    /// Typefaces every Mac has that read well on video.
    public static let fonts = ["Avenir Next Heavy", "Avenir Next Bold", "Avenir Next Demi Bold", "Helvetica Neue", "Futura", "Georgia", "Didot", "American Typewriter", "Marker Felt", "Impact", "Menlo"]
    public enum Style: String, Codable, CaseIterable, Sendable {
        case headline, lowerThird, boxed, plain
        public var title: String { switch self { case .headline: "Headline"; case .lowerThird: "Lower third"; case .boxed: "Boxed"; case .plain: "Plain" } }
    }
    public enum Align: String, Codable, CaseIterable, Sendable { case left, center, right }
    public var text: String
    public var style: Style
    public var font: String
    /// Share of the picture's shorter side.
    public var size: Double
    public var color: String
    public var outline: Double
    public var shadow: Bool
    public var box: String?
    public var align: Align
    /// How the words arrive and leave.
    public var motion: TextMotion?
    /// A strip of colour down the left edge.
    public var bar: String?
    /// Thickness of the letters, 0 to 1. Seen once the title is tilted or turned.
    public var depth: Double?
    /// What the letters are made of. Nil is plain colour.
    public var finish: LetterStyle?
    public init(_ text: String, style: Style = .headline) {
        self.text = text; self.style = style; color = "#FFFFFF"; align = .center; outline = 0; shadow = true; box = nil
        switch style {
        case .headline: font = "Avenir Next Heavy"; size = 0.11
        case .lowerThird: font = "Avenir Next Demi Bold"; size = 0.05; align = .left; box = "#111113CC"; shadow = false
        case .boxed: font = "Avenir Next Bold"; size = 0.07; color = "#111113"; box = "#FFFFFF"; shadow = false
        case .plain: font = "Helvetica Neue"; size = 0.06
        }
    }
}

public enum TextMotion: String, Codable, CaseIterable, Sendable {
    case rise, slide, pop, typewriter, words, blur, wipe, turn
    public var title: String { self == .words ? "Word by word" : self == .turn ? "Turn in" : rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

/// Something placed on top of, or alongside, the main track.
public struct Item: Codable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case video, image, title, audio
        /// Changes the colour and effects of everything underneath it.
        case adjust
        /// A template, shape, sticker or background drawn by the app.
        case graphic
    }
    public var id: UUID
    public var kind: Kind
    public var source: UUID?
    /// Where in the source it begins.
    public var start: Double
    /// Where on the timeline it begins, and for how long.
    public var at: Double
    public var length: Double
    /// 1 is nearest the main track. Overlays stack upwards, sound downwards.
    public var lane: Int
    public var volumeDB = 0.0
    public var speed = 1.0
    public var look = Look()
    public var fadeIn = 0.0
    public var fadeOut = 0.0
    public var title: TitleText?
    public var graphic: Graphic?
    /// Gets quieter while someone speaks on the main track.
    public var duck = false
    /// Stays at its time when the main track changes. Otherwise it moves with the moment it sits on.
    public var pinned = false
    /// Set when it's switched off: it keeps its place but isn't seen or heard.
    public var off: Bool?
    /// Another camera's picture, put there by switching cameras.
    public var angle: Bool?
    public init(id: UUID = UUID(), kind: Kind, source: UUID? = nil, start: Double = 0, at: Double, length: Double, lane: Int = 1) {
        self.id = id; self.kind = kind; self.source = source; self.start = start; self.at = at; self.length = length; self.lane = lane
    }
    public var end: Double { at + length }
    public var isSound: Bool { kind == .audio }
    public var track: String { "\(isSound ? "sound" : "overlay") \(lane)" }
}

public struct Track: Codable, Hashable, Sendable {
    public var locked = false, hidden = false
    public init() {}
}

public struct Marker: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var time: Double
    public var text: String
    /// #RRGGBB. Nil is the usual blue.
    public var color: String?
    public var note: String?
    public init(id: UUID = UUID(), time: Double, text: String = "") { self.id = id; self.time = time; self.text = text }
}

public struct Canvas: Codable, Hashable, Sendable {
    public enum Shape: String, Codable, CaseIterable, Sendable {
        case source, wide = "16:9", tall = "9:16", square = "1:1", portrait = "4:5"
        public var title: String { self == .source ? "Same as footage" : rawValue }
        public var ratio: Double? { switch self { case .source: nil; case .wide: 16.0 / 9; case .tall: 9.0 / 16; case .square: 1; case .portrait: 4.0 / 5 } }
    }
    public var shape = Shape.source
    /// When the picture is cropped to fit, keep the speaker's face in frame.
    public var followFace = true
    /// Keeps the full range of light of HDR footage, in the preview and in exports.
    public var hdr: Bool?
    /// Pixel size to use instead of the footage's own, for the inside of a nested clip.
    var fixed: [Double]?
    public init(_ shape: Shape = .source) { self.shape = shape }
}

extension TitleText {
    /// Where a lower third sits, measured from the middle: near the bottom, or just above the captions.
    public static func lowerThirdHeight(_ c: Captions) -> Double { c.on ? min(c.height - 0.3, 0.4) : -0.33 }
}

/// One subtitle that someone can edit.
public struct Subtitle: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var start: Double, end: Double
    public var text: String
    /// When each word is said, kept for as long as the text matches.
    public var words: [Word]?
    public init(start: Double, end: Double, text: String, words: [Word]? = nil) { self.start = start; self.end = end; self.text = text; self.words = words }
}

public struct Captions: Codable, Hashable, Sendable {
    public enum Style: String, Codable, CaseIterable, Sendable {
        case clean, bold, highlight, box
        case pop, marker, karaoke, build, bounce, typewriter, neon, spotlight, stack, underline, film
        public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
        /// Drawn word by word, with movement.
        public var moves: Bool { ![.clean, .bold, .highlight, .box].contains(self) }
        /// Uses the second colour.
        public var accents: Bool { ![.clean, .bold, .box, .build, .spotlight, .film].contains(self) }
        /// Words that suit it best at a time. Nil shows whole lines.
        public var words: Int? { switch self { case .pop, .bounce: 4; case .stack: 3; default: nil } }
    }
    public var on = false
    public var style = Style.highlight
    public var size = 0.055
    /// Height of the caption's middle, from the bottom (0) to the top (1).
    public var height = 0.16
    public var color = "#FFFFFF"
    public var accent = "#FFD23F"
    public var uppercase = false
    /// Show a translation instead of the words as spoken, such as "es".
    public var language: String?
    /// Lines someone has edited or imported. Nil shows the words as spoken.
    public var lines: [Subtitle]?
    // Added later, so optional: older projects open without them.
    /// Words shown at once. Nil leaves it to the style, 0 shows whole lines.
    public var words: Int?
    /// Seconds later than the voice, or earlier when negative.
    public var shift: Double?
    /// A typeface other than the style's own.
    public var font: String?
    /// The words as spoken, with the translation smaller underneath.
    public var both: Bool?
    public init() {}
}

public enum VoiceCleanup: String, Codable, CaseIterable, Sendable {
    case off, light, strong
    public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

/// What the person is making, asked before the first cut.
public struct Brief: Codable, Hashable, Sendable {
    public var minutes: Double?
    public var audience = ""
    public var keep = ""
    public init() {}
    public var isEmpty: Bool { minutes == nil && audience.trimmingCharacters(in: .whitespaces).isEmpty && keep.trimmingCharacters(in: .whitespaces).isEmpty }
    var prompt: String {
        var s = ""
        if let minutes { s += String(format: "Aim for about %.1f minutes in the Story cut. ", minutes) }
        if !audience.isEmpty { s += "Audience: \(audience). " }
        if !keep.isEmpty { s += "Be sure to keep: \(keep). " }
        return s
    }
}

/// The main face in one frame, in shares of the frame from its bottom left.
public struct Face: Codable, Hashable, Sendable {
    public var time: Double
    public var x: Double, y: Double, w: Double, h: Double
    public var eyes: Double
    public init(time: Double, x: Double, y: Double, w: Double, h: Double, eyes: Double) { self.time = time; self.x = x; self.y = y; self.w = w; self.h = h; self.eyes = eyes }
    public var midX: Double { x + w / 2 }
    public var midY: Double { y + h / 2 }
}

public struct RGBA: Sendable {
    public var r = 1.0, g = 1.0, b = 1.0, a = 1.0
    /// "#RRGGBB" or "#RRGGBBAA". Anything else is white.
    public init(_ hex: String) {
        let h = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard [6, 8].contains(h.count), let v = UInt64(h, radix: 16) else { return }
        let x = h.count == 8 ? v : v << 8 | 255
        r = Double(x >> 24 & 255) / 255; g = Double(x >> 16 & 255) / 255; b = Double(x >> 8 & 255) / 255; a = Double(x & 255) / 255
    }
    public static func hex(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> String {
        func c(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", c(r), c(g), c(b)) + (a < 0.999 ? String(format: "%02X", c(a)) : "")
    }
}

/// One strip of the mixer.
public struct Channel: Codable, Hashable, Sendable {
    public var gainDB = 0.0
    public var pan = 0.0
    public var low = 0.0, mid = 0.0, high = 0.0
    /// 0 is off, 1 is heavy.
    public var compress = 0.0
    public var mute = false
    public var solo = false
    /// Turns down everything quieter than speech, 0 to 1. Higher closes on louder sounds.
    public var gate: Double?
    /// Softens harsh S sounds, 0 to 1.
    public var deess: Double?
    /// Audio Units, in the order the sound goes through them.
    public var plugins: [PlugIn]?
    public init() {}
    var shapes: Bool { plugins?.contains { !$0.off } == true || eq }
    /// Any of MANIAIC's own controls is in use.
    var eq: Bool { pan != 0 || low != 0 || mid != 0 || high != 0 || compress > 0 || (gate ?? 0) > 0 || (deess ?? 0) > 0 }
}
