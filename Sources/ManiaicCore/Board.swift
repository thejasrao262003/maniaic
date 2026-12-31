import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// Where a design is drawn. The middle is 0, 0, up is positive, and 1 is the shorter side of the video, so designs fit any shape.
/// Words, shapes and pictures are painted once and kept; each frame only moves them.
final class Board {
    struct Photo { let key: String, image: CIImage }
    let u: Double, W: Double, H: Double, t: Double, length: Double, g: Graphic, photos: [Photo]
    private(set) var out = CIImage.empty()
    init(_ g: Graphic, unit: Double, size: CGSize, at t: Double, length: Double, photos: [Photo]) {
        self.g = g; u = unit; W = size.width / unit / 2; H = size.height / unit / 2; let p = max(0.25, g.pace ?? 1); self.t = max(0, t) * p; self.length = length * p; self.photos = photos
    }
    private static let kept: NSCache<NSString, CIImage> = { let c = NSCache<NSString, CIImage>(); c.countLimit = 900; c.totalCostLimit = 600_000_000; return c }()
    private static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

    // MARK: What it says
    func w(_ n: Int) -> String { g.words.indices.contains(n) ? g.words[n] : g.design.plan.words.indices.contains(n) ? g.design.plan.words[n].1 : "" }
    func c(_ n: Int) -> String { g.colours.indices.contains(n) ? g.colours[n] : g.design.plan.colours.indices.contains(n) ? g.design.plan.colours[n] : "#FFFFFF" }
    func lines(_ n: Int) -> [String] { w(n).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
    var bold: String { g.font ?? "Avenir Next Heavy" }
    var plain: String { g.font ?? "Avenir Next Demi Bold" }
    /// Black or white, whichever reads on this colour.
    static func ink(_ hex: String) -> String { let c = RGBA(hex); return 0.299 * c.r + 0.587 * c.g + 0.114 * c.b > 0.55 ? "#111113" : "#FFFFFF" }

    // MARK: When
    enum Ease { case out, back, both, line }
    static func ease(_ x: Double, _ e: Ease) -> Double {
        let k = min(max(x, 0), 1)
        switch e { case .line: return k; case .out: return 1 - pow(1 - k, 3); case .both: return k * k * (3 - 2 * k); case .back: return 1 + 2.7 * pow(k - 1, 3) + 1.7 * pow(k - 1, 2) }
    }
    /// How far something that starts at `at` has come, 0 to 1.
    func go(_ at: Double, _ d: Double = 0.5, _ e: Ease = .out) -> Double { Self.ease((t - at) / d, e) }
    /// 1 until the end is near, then down to 0.
    func bye(_ d: Double = 0.35) -> Double { let d = min(d, length / 3); return Self.ease((length - t) / d, .both) }

    // MARK: Drawing
    private func cg(_ hex: String, _ a: Double = 1) -> CGColor { let c = RGBA(hex); return CGColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a * a) }
    static func ci(_ hex: String, _ a: Double = 1) -> CIColor { let c = RGBA(hex); return CIColor(red: c.r, green: c.g, blue: c.b, alpha: c.a * a, colorSpace: srgb) ?? .white }

    /// A picture painted once, `w` by `h`, with room around it for shadows.
    func sprite(_ key: String, _ w: Double, _ h: Double, margin: Double = 0, _ f: (CGContext, CGRect) -> Void) -> CIImage {
        let pw = min(8000, max(1, (w + margin * 2) * u)).rounded(.up), ph = min(8000, max(1, (h + margin * 2) * u)).rounded(.up), k = "\(key)|\(Int(pw))x\(Int(ph))" as NSString
        if let i = Self.kept.object(forKey: k) { return i }
        guard let x = CGContext(data: nil, width: Int(pw), height: Int(ph), bitsPerComponent: 8, bytesPerRow: 0, space: Self.srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .empty() }
        x.setLineCap(.round); x.setLineJoin(.round); x.setShouldSmoothFonts(false); f(x, CGRect(x: margin * u, y: margin * u, width: w * u, height: h * u))
        let i = x.makeImage().map { CIImage(cgImage: $0) } ?? .empty(); Self.kept.setObject(i, forKey: k, cost: Int(pw * ph * 4)); return i
    }
    /// Puts a picture with its middle at a point.
    func put(_ i: CIImage, _ x: Double, _ y: Double, a: Double = 1, s: Double = 1, sx: Double = 1, sy: Double = 1, rot: Double = 0, tiltX: Double = 0, tiltY: Double = 0, clip: CGRect? = nil) {
        guard a > 0.004, s > 0.001, sx > 0.001, sy > 0.001, i.extent.width > 0, !i.extent.isInfinite else { return }
        let e = i.extent, p = CGPoint(x: (x + W) * u, y: (y + H) * u)
        var o = i.transformed(by: CGAffineTransform(translationX: p.x, y: p.y).rotated(by: -rot * .pi / 180).scaledBy(x: s * sx, y: s * sy).translatedBy(x: -e.midX, y: -e.midY), highQualityDownsample: s * min(sx, sy) < 0.7)
        if tiltX != 0 || tiltY != 0 { guard let z = Space.tilt(o, about: p, x: tiltX, y: tiltY, canvas: CGSize(width: max(1.6, W * 2) * u, height: u)) else { return }; o = z }
        if let c = clip { o = o.cropped(to: CGRect(x: (c.minX + W) * u, y: (c.minY + H) * u, width: c.width * u, height: c.height * u)); guard !o.extent.isEmpty else { return } }
        add(a < 0.996 ? Renderer.opacity(o, a) : o)
    }
    func add(_ i: CIImage) { out = out.extent.isEmpty ? i : i.composited(over: out) }

    /// A block of colour, with round corners if asked. Drawn afresh each time, so its size can move.
    func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ hex: String, r: Double = 0, a: Double = 1, rot: Double = 0, clip: CGRect? = nil) {
        guard w > 0.0005, h > 0.0005, a > 0.004 else { return }
        var q = CGRect(x: (x - w / 2 + W) * u, y: (y - h / 2 + H) * u, width: w * u, height: h * u)
        if let c = clip { q = q.intersection(CGRect(x: (c.minX + W) * u, y: (c.minY + H) * u, width: c.width * u, height: c.height * u)); guard !q.isEmpty else { return } }
        var i: CIImage
        if r > 0 { let f = CIFilter.roundedRectangleGenerator(); f.extent = q; f.radius = Float(min(r * u, q.width / 2, q.height / 2)); f.color = Self.ci(hex, a); i = f.outputImage ?? .empty() }
        else { i = CIImage(color: Self.ci(hex, a)).cropped(to: q) }
        if rot != 0 { i = i.transformed(by: CGAffineTransform(translationX: q.midX, y: q.midY).rotated(by: -rot * .pi / 180).translatedBy(x: -q.midX, y: -q.midY)) }
        add(i)
    }

    // MARK: Words
    private func string(_ s: String, _ size: Double, _ font: String, _ hex: String, _ track: Double, _ outline: Double) -> NSAttributedString {
        let f = TextPainter.font(font, max(4, size * u)); var a: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: TextPainter.color(hex), .kern: track * size * u]
        if outline > 0 { a[.strokeColor] = TextPainter.color(hex); a[.strokeWidth] = outline * 100; a[.foregroundColor] = NSColor.clear }
        return NSAttributedString(string: s.isEmpty ? " " : s, attributes: a)
    }
    /// How wide some words are.
    func wide(_ s: String, _ size: Double, _ font: String? = nil, track: Double = 0) -> Double { let l = CTLineCreateWithAttributedString(string(s, size, font ?? bold, "#FFFFFF", track, 0)); return CTLineGetTypographicBounds(l, nil, nil, nil) / u }
    /// The biggest size, up to `size`, at which the words are no wider than `room`.
    func fit(_ s: String, _ size: Double, _ room: Double, _ font: String? = nil, track: Double = 0) -> Double { let w = wide(s, size, font, track: track); return w > room ? size * room / w : size }
    enum Side { case left, middle, right }
    /// One line of words. `y` is the middle of a capital letter.
    func text(_ s: String, _ size: Double, _ x: Double, _ y: Double, _ hex: String, font: String? = nil, side: Side = .middle, track: Double = 0, outline: Double = 0, shadow: Bool = false, room: Double? = nil, a: Double = 1, s k: Double = 1, sx: Double = 1, sy: Double = 1, rot: Double = 0, tiltX: Double = 0, tiltY: Double = 0, clip: CGRect? = nil) {
        let font = font ?? bold, size = room.map { fit(s, size, $0, font, track: track) } ?? size, w = wide(s, size, font, track: track), m = size * 0.5
        guard a > 0.004, !s.isEmpty else { return }
        let i = sprite("t|\(s)|\(font)|\(Int(size * u * 4))|\(hex)|\(track)|\(outline)|\(shadow)", w, size, margin: m) { x, r in
            let str = string(s, size, font, hex, track, outline), f = TextPainter.font(font, max(4, size * u)); if shadow { x.setShadow(offset: CGSize(width: 0, height: -size * u * 0.04), blur: size * u * 0.16, color: CGColor(gray: 0, alpha: 0.6)) }
            x.textPosition = CGPoint(x: r.minX, y: r.midY - f.capHeight / 2); CTLineDraw(CTLineCreateWithAttributedString(str), x)
        }
        put(i, side == .left ? x + w / 2 : side == .right ? x - w / 2 : x, y, a: a, s: k, sx: sx, sy: sy, rot: rot, tiltX: tiltX, tiltY: tiltY, clip: clip)
    }
    /// Where the middle of each letter falls, from the left end.
    func letters(_ s: String, _ size: Double, _ font: String? = nil, track: Double = 0) -> [(String, Double)] {
        let l = CTLineCreateWithAttributedString(string(s, size, font ?? bold, "#FFFFFF", track, 0)), n = s as NSString; var o: [(String, Double)] = []
        n.enumerateSubstrings(in: NSRange(location: 0, length: n.length), options: .byComposedCharacterSequences) { c, r, _, _ in
            let a = CTLineGetOffsetForStringIndex(l, r.location, nil), b = CTLineGetOffsetForStringIndex(l, r.location + r.length, nil); o.append((c ?? "", (a + b) / 2 / self.u))
        }
        return o
    }
    /// Breaks words into lines no wider than `room`.
    func wrap(_ s: String, _ size: Double, _ room: Double, _ font: String? = nil, most: Int = 6) -> [String] {
        var o: [String] = []
        for p in s.split(separator: "\n", omittingEmptySubsequences: true) { var l = ""; for q in p.split(separator: " ") { let n = l.isEmpty ? String(q) : l + " " + q; if wide(n, size, font) > room, !l.isEmpty { o.append(l); l = String(q) } else { l = n } }; if !l.isEmpty { o.append(l) } }
        return Array(o.prefix(most))
    }

    // MARK: Shapes and pictures
    /// A shape filled with colour. The path is made for a box from 0, 0 to 1, 1.
    func shape(_ key: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ hex: String, line: Double = 0, shadow: Bool = false, a: Double = 1, s: Double = 1, sx: Double = 1, sy: Double = 1, rot: Double = 0, tiltX: Double = 0, tiltY: Double = 0, _ path: (CGRect) -> CGPath) {
        put(sprite("s|\(key)|\(hex)|\(line)|\(shadow)", w, h, margin: line + (shadow ? 0.06 : 0.004)) { x, r in
            if shadow { x.setShadow(offset: CGSize(width: 0, height: -0.012 * u), blur: 0.04 * u, color: CGColor(gray: 0, alpha: 0.4)) }
            x.addPath(path(r)); if line > 0 { x.setStrokeColor(cg(hex)); x.setLineWidth(line * u); x.strokePath() } else { x.setFillColor(cg(hex)); x.fillPath() }
        }, x, y, a: a, s: s, sx: sx, sy: sy, rot: rot, tiltX: tiltX, tiltY: tiltY)
    }
    /// A line that's drawn as if by hand: `k` is how much of it is there.
    func stroke(_ key: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ hex: String, line: Double, k: Double, dash: Double = 0, rot: Double = 0, a: Double = 1, s: Double = 1, _ path: (CGRect) -> CGPath) {
        let n = (min(max(k, 0), 1) * 90).rounded(); guard n > 0 else { return }
        put(sprite("l|\(key)|\(hex)|\(line)|\(n)|\(dash)", w, h, margin: line * 1.2) { x, r in
            let p = path(r); var len = 0.0, last = CGPoint.zero, first = CGPoint.zero
            p.flattened(threshold: 0.4).applyWithBlock { e in let q = e.pointee.points; if e.pointee.type == .addLineToPoint { len += hypot(q[0].x - last.x, q[0].y - last.y) }; if e.pointee.type == .moveToPoint { first = q[0] }; if e.pointee.type == .closeSubpath { len += hypot(first.x - last.x, first.y - last.y); last = first } else { last = q[0] } }
            x.setStrokeColor(cg(hex)); x.setLineWidth(line * u)
            if dash > 0 { let d = dash * u; var on = 0.0; var parts: [CGFloat] = []; let far = len * n / 90; while on < far { parts += [min(d, far - on), d * 0.9]; on += d * 1.9 }; parts[parts.count - 1] += len; if parts.count > 1 { x.setLineCap(.butt); x.setLineDash(phase: 0, lengths: parts) } }
            else if n < 90 { x.setLineDash(phase: 0, lengths: [max(0.1, len * n / 90), len * 2]) }
            x.addPath(p); x.strokePath()
        }, x, y, a: a, s: s, rot: rot)
    }
    /// A photo on a card: cut to fill, with round corners, a border and a shadow. Shows a drawn stand-in until there's a photo.
    func photo(_ n: Int, _ x: Double, _ y: Double, _ w: Double, _ h: Double, r: Double = 0.02, border: Double = 0, foot: Double = 0, shadow: Bool = true, a: Double = 1, s: Double = 1, sx: Double = 1, sy: Double = 1, rot: Double = 0, tiltX: Double = 0, tiltY: Double = 0, clip: CGRect? = nil) {
        let p = photos.isEmpty ? nil : photos[n % photos.count]
        put(sprite("p|\(p?.key ?? "none\(n % 8)")|\(r)|\(border)|\(foot)|\(shadow)", w, h, margin: shadow ? 0.06 : 0.002) { x, q in
            let card = CGPath(roundedRect: q, cornerWidth: min(r * u, q.width / 2), cornerHeight: min(r * u, q.height / 2), transform: nil)
            x.saveGState(); if shadow { x.setShadow(offset: CGSize(width: 0, height: -0.014 * u), blur: 0.045 * u, color: CGColor(gray: 0, alpha: 0.5)) }; x.addPath(card); x.setFillColor(cg(border > 0 ? "#FAF8F4" : "#22242A")); x.fillPath(); x.restoreGState()
            var i = q.insetBy(dx: border * u, dy: border * u); i.origin.y += foot * u; i.size.height -= foot * u; let e = border > 0 ? r * 0.4 : r
            x.addPath(CGPath(roundedRect: i, cornerWidth: min(e * u, i.width / 2), cornerHeight: min(e * u, i.height / 2), transform: nil)); x.clip()
            if let p, let c = Renderer.ctx.createCGImage(p.image, from: p.image.extent) {
                let k = max(i.width / Double(c.width), i.height / Double(c.height)), z = CGSize(width: Double(c.width) * k, height: Double(c.height) * k); x.interpolationQuality = .high
                x.draw(c, in: CGRect(x: i.midX - z.width / 2, y: i.midY - z.height / 2, width: z.width, height: z.height))
            } else { Self.standIn(n, x, i) }
        }, x, y, a: a, s: s, sx: sx, sy: sy, rot: rot, tiltX: tiltX, tiltY: tiltY, clip: clip)
    }
    private static func standIn(_ n: Int, _ x: CGContext, _ r: CGRect) {
        let sky = [["#FFB36B", "#E8506E"], ["#7FD6FF", "#3566D6"], ["#C9A2FF", "#5B3FC4"], ["#9BE8B0", "#1E8F88"], ["#FFD98A", "#F2784B"], ["#A6C4FF", "#46508F"], ["#FFA9C6", "#A9418F"], ["#B9F0E4", "#2C7DA0"]][n % 8].map { h -> CGColor in let c = RGBA(h); return CGColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1) }
        if let g = CGGradient(colorsSpace: srgb, colors: sky as CFArray, locations: [0, 1]) { x.drawLinearGradient(g, start: CGPoint(x: r.midX, y: r.maxY), end: CGPoint(x: r.midX, y: r.minY), options: []) }
        let s = min(r.width, r.height), sun = CGPoint(x: r.minX + r.width * (0.3 + 0.13 * Double(n % 4)), y: r.minY + r.height * 0.66)
        x.setFillColor(CGColor(gray: 1, alpha: 0.85)); x.fillEllipse(in: CGRect(x: sun.x - s * 0.11, y: sun.y - s * 0.11, width: s * 0.22, height: s * 0.22))
        for (k, a) in [(0.42, 0.18), (0.28, 0.3)] { x.setFillColor(CGColor(gray: 0, alpha: a)); x.move(to: CGPoint(x: r.minX, y: r.minY)); for i in 0...6 { x.addLine(to: CGPoint(x: r.minX + r.width * Double(i) / 6, y: r.minY + r.height * k * (0.55 + 0.45 * abs(sin(Double(i * 2 + n) * 1.3 + k * 9))))) }; x.addLine(to: CGPoint(x: r.maxX, y: r.minY)); x.fillPath() }
    }
}
