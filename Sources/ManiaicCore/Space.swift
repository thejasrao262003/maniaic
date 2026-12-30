import CoreImage
import CoreGraphics
import Foundation

/// Depth: tilting pictures and titles in space, letters with thickness, and turning transitions.
enum Space {
    /// Where the corners of a flat picture land once it's turned and seen from the front. `eye` is how far away the viewer is.
    static func turned(_ i: CIImage, about c: CGPoint, x: Double, y: Double, z: Double = 0, back: Double = 0, eye: Double) -> CIImage? {
        let e = i.extent; guard e.width > 0.5, e.height > 0.5, !e.isInfinite else { return nil }
        let a = x * .pi / 180, b = y * .pi / 180
        func at(_ p: CGPoint) -> CIVector? {
            let u = p.x - c.x, v = p.y - c.y
            // Around the upright axis, then the level one.
            let px = u * cos(b) + z * sin(b), z1 = -u * sin(b) + z * cos(b)
            let py = v * cos(a) + z1 * sin(a), pz = -v * sin(a) + z1 * cos(a) - back
            let k = eye / (eye - pz); guard eye - pz > eye * 0.05 else { return nil }
            return CIVector(x: c.x + px * k, y: c.y + py * k)
        }
        guard let tl = at(CGPoint(x: e.minX, y: e.maxY)), let tr = at(CGPoint(x: e.maxX, y: e.maxY)), let br = at(CGPoint(x: e.maxX, y: e.minY)), let bl = at(CGPoint(x: e.minX, y: e.minY)) else { return nil }
        // Seen edge-on there's nothing to draw.
        let area = (tr.x - tl.x) * (bl.y - tl.y) - (tr.y - tl.y) * (bl.x - tl.x)
        guard abs(area) > 1 else { return nil }
        return i.applyingFilter("CIPerspectiveTransform", parameters: ["inputTopLeft": tl, "inputTopRight": tr, "inputBottomRight": br, "inputBottomLeft": bl])
    }

    /// Tilts a layer that's already in its place on the canvas. `depth` pixels of thickness are drawn as darker copies behind it.
    static func tilt(_ i: CIImage, about c: CGPoint, x: Double, y: Double, depth: Double = 0, canvas: CGSize) -> CIImage? {
        let eye = max(canvas.width, canvas.height) * 1.3
        guard let front = turned(i, about: c, x: x, y: y, eye: eye) else { return nil }
        guard depth > 0.5 else { return front }
        let n = min(28, max(3, Int(depth / 1.5))), side = i.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0.42, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0.42, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0.42, w: 0)])
        var o: CIImage?
        for k in stride(from: n, through: 1, by: -1) {
            guard let s = turned(side, about: c, x: x, y: y, z: -depth * Double(k) / Double(n), eye: eye) else { continue }
            o = o.map { s.composited(over: $0) } ?? s
        }
        return o.map { front.composited(over: $0) } ?? front
    }

    /// One picture turns over to show the next on its back.
    static func flip(_ a: CIImage, _ b: CIImage, _ k: Double, _ r: CGRect, over black: CIImage) -> CIImage {
        let first = k < 0.5, angle = first ? -k * 180 : (1 - k) * 180, lift = sin(k * .pi) * r.width * 0.25
        return (turned(first ? a : b, about: CGPoint(x: r.midX, y: r.midY), x: 0, y: angle, back: lift, eye: r.width * 1.3)?.composited(over: black) ?? black).cropped(to: r)
    }
    /// Both pictures sit on neighbouring sides of a box that turns.
    static func cube(_ a: CIImage, _ b: CIImage, _ k: Double, _ r: CGRect, over black: CIImage) -> CIImage {
        let half = r.width / 2, back = half + sin(k * .pi) * r.width * 0.12, mid = CGPoint(x: r.midX, y: r.midY)
        let faces = [(a, -90 * k), (b, 90 - 90 * k)].sorted { abs($0.1) > abs($1.1) }
        return faces.reduce(black) { o, f in turned(f.0, about: mid, x: 0, y: f.1, z: half, back: back, eye: r.width * 1.3)?.composited(over: o) ?? o }.cropped(to: r)
    }
}

/// Snow, rain, confetti and the like. Everything comes from the time, so any frame looks the same each time it's drawn.
enum Particles {
    private static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    private static func random(_ i: Int, _ n: Int) -> Double {
        var z = UInt64(truncatingIfNeeded: i &* 7919 &+ n &* 104_729 &+ 1) &* 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB; z ^= z >> 31
        return Double(z >> 11) / Double(1 << 53)
    }
    private static func part(_ x: Double) -> Double { x - x.rounded(.down) }

    static func over(_ i: CIImage, _ e: Effect, _ a: Double, at t: Double) -> CIImage {
        let r = i.extent; guard r.width > 4, r.height > 4, !r.isInfinite else { return i }
        // Drawn no larger than 1080 lines; soft shapes don't need more.
        let k = min(1, 1080 / min(r.width, r.height)), w = Int(r.width * k), h = Int(r.height * k)
        guard let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return i }
        draw(e, a, t, Double(w), Double(h), g)
        guard let img = g.makeImage() else { return i }
        let layer = CIImage(cgImage: img).transformed(by: CGAffineTransform(scaleX: r.width / Double(w), y: r.height / Double(h))).transformed(by: CGAffineTransform(translationX: r.minX, y: r.minY))
        if [.sparks, .dust, .fireflies, .stars].contains(e) { return layer.applyingFilter("CIScreenBlendMode", parameters: ["inputBackgroundImage": i]).cropped(to: r) }
        return layer.composited(over: i).cropped(to: r)
    }

    /// Two across, centred on nothing.
    static let heart: CGPath = {
        let p = CGMutablePath(); p.move(to: CGPoint(x: 0, y: -0.95)); p.addCurve(to: CGPoint(x: -1, y: 0.35), control1: CGPoint(x: -0.45, y: -0.55), control2: CGPoint(x: -1, y: -0.2)); p.addCurve(to: CGPoint(x: 0, y: 0.5), control1: CGPoint(x: -1, y: 1), control2: CGPoint(x: -0.2, y: 1))
        p.addCurve(to: CGPoint(x: 1, y: 0.35), control1: CGPoint(x: 0.2, y: 1), control2: CGPoint(x: 1, y: 1)); p.addCurve(to: CGPoint(x: 0, y: -0.95), control1: CGPoint(x: 1, y: -0.2), control2: CGPoint(x: 0.45, y: -0.55)); return p
    }()
    private static func canvas(_ r: CGRect, _ w: Int, _ h: Int, _ paint: (CGContext) -> Void) -> CIImage {
        guard let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .empty() }
        paint(g); guard let i = g.makeImage() else { return .empty() }
        return CIImage(cgImage: i).transformed(by: CGAffineTransform(translationX: r.minX, y: r.minY).scaledBy(x: r.width / Double(w), y: r.height / Double(h)))
    }
    /// Lines and specks of worn film, different on every frame of it.
    static func scratches(_ r: CGRect, _ a: Double, _ f: Int) -> CIImage {
        let k = min(1, 720 / min(r.width, r.height)), w = Int(r.width * k), h = Int(r.height * k)
        return canvas(r, w, h) { g in
            for n in 0..<4 where random(n, f / 5) < 0.5 * a + 0.1 { let x = (random(n, f / 23 + 7) + 0.002 * random(n, f)) * Double(w), v = random(n, 3) < 0.6 ? 1.0 : 0; g.setFillColor(red: v, green: v, blue: v, alpha: 0.35 * a); g.fill(CGRect(x: x, y: 0, width: 1 + random(n, 9), height: Double(h))) }
            for n in 0..<Int(16 * a) { let d = Double(h) * (0.002 + 0.012 * pow(random(n, f + 400), 4)), v = random(n, f + 500) < 0.6 ? 0.03 : 0.95; g.setFillColor(red: v, green: v, blue: v, alpha: 0.75); g.fillEllipse(in: CGRect(x: random(n, f + 600) * Double(w), y: random(n, f + 700) * Double(h), width: d, height: d * (0.6 + random(n, f + 800)))) }
        }
    }

    private static func draw(_ e: Effect, _ a: Double, _ t: Double, _ w: Double, _ h: Double, _ g: CGContext) {
        let s = min(w, h), wide = max(1, w / h)
        func color(_ r: Double, _ gr: Double, _ b: Double, _ o: Double) { g.setFillColor(red: r, green: gr, blue: b, alpha: o) }
        func dot(_ x: Double, _ y: Double, _ d: Double) { g.fillEllipse(in: CGRect(x: x - d / 2, y: y - d / 2, width: d, height: d)) }
        switch e {
        case .snow:
            for n in 0..<Int(320 * a * wide) {
                let near = random(n, 1), d = s * (0.004 + 0.012 * near * near), fall = 0.05 + 0.12 * near
                let y = (1.05 - part(random(n, 2) + t * fall) * 1.1) * h, x = part(random(n, 3) + 0.02 * sin(t * (0.5 + random(n, 4)) + 9 * random(n, 5)) + t * 0.01) * w
                color(1, 1, 1, 0.45 + 0.5 * near); dot(x, y, d)
            }
        case .rain:
            g.setLineCap(.round)
            for n in 0..<Int(380 * a * wide) {
                let near = random(n, 1), l = s * (0.03 + 0.05 * near), y = (1.1 - part(random(n, 2) + t * (1.1 + 0.9 * near)) * 1.2) * h, x = (random(n, 3) * 1.15 - 0.05) * w + (h - y) * -0.08
                g.setStrokeColor(red: 0.82, green: 0.88, blue: 1, alpha: 0.16 + 0.3 * near); g.setLineWidth(s * (0.0008 + 0.0014 * near))
                g.move(to: CGPoint(x: x, y: y)); g.addLine(to: CGPoint(x: x + l * 0.08, y: y + l)); g.strokePath()
            }
        case .confetti:
            let tints: [(Double, Double, Double)] = [(1, 0.42, 0.37), (1, 0.82, 0.25), (0.35, 0.78, 0.98), (0.45, 0.85, 0.5), (0.78, 0.5, 0.98), (1, 0.6, 0.78)]
            for n in 0..<Int(260 * a * wide) {
                // Each piece starts above the picture, so it begins empty and fills.
                let fall = 0.22 + 0.2 * random(n, 1), gone = t * fall - random(n, 2) * 1.4; guard gone > 0 else { continue }
                let y = (1.05 - part(gone / 1.1) * 1.1) * h, x = (random(n, 3) + 0.03 * sin(t * 2 + 6 * random(n, 4))) * w, d = s * (0.012 + 0.012 * random(n, 5)), c = tints[n % tints.count]
                let turn = t * (2 + 4 * random(n, 6)) + 6 * random(n, 7), face = cos(t * (3 + 4 * random(n, 8)) + 6 * random(n, 9)), shade = 0.7 + 0.3 * abs(face)
                g.saveGState(); g.translateBy(x: x, y: y); g.rotate(by: turn); color(c.0 * shade, c.1 * shade, c.2 * shade, 1)
                g.fill(CGRect(x: -d / 2, y: -d * 0.3 * abs(face), width: d, height: max(1, d * 0.6 * abs(face)))); g.restoreGState()
            }
        case .sparks:
            for n in 0..<Int(170 * a * wide) {
                let life = 1.4 + 1.8 * random(n, 1), p = part(random(n, 2) + t / life), turn = Double(Int(random(n, 2) + t / life)), x = (random(n, 3 + Int(turn) % 50) + 0.06 * sin(p * 5 + 6 * random(n, 4)) * p) * w
                let y = p * (0.45 + 0.6 * random(n, 5)) * h, o = (1 - p) * (0.6 + 0.4 * sin(t * 30 + 9 * random(n, 6))), d = s * (0.003 + 0.004 * random(n, 7)) * (1 - 0.6 * p)
                color(1, 0.55, 0.15, o * 0.28); dot(x, y, d * 3.6); color(1, 0.82, 0.5, o); dot(x, y, d)
            }
        case .dust:
            for n in 0..<Int(110 * a * wide) {
                let near = random(n, 1), x = part(random(n, 2) + t * 0.012 * (random(n, 3) - 0.5) + 0.02 * sin(t * 0.4 + 6 * random(n, 4))) * w, y = part(random(n, 5) + t * 0.01 * (random(n, 6) - 0.3)) * h
                let d = s * (0.003 + 0.022 * near * near), o = (0.1 + 0.28 * (1 - near)) * (0.6 + 0.4 * sin(t * (0.6 + random(n, 7)) + 6 * random(n, 8)))
                color(1, 0.95, 0.85, o * 0.35); dot(x, y, d * 1.7); color(1, 0.95, 0.85, o); dot(x, y, d)
            }
        case .bubbles:
            for n in 0..<Int(60 * a * wide) {
                let near = random(n, 1), rise = 0.05 + 0.09 * near, y = (part(random(n, 2) + t * rise) * 1.2 - 0.1) * h, x = (random(n, 3) + 0.025 * sin(t * (0.8 + random(n, 4)) + 6 * random(n, 5))) * w, d = s * (0.012 + 0.06 * near * near)
                g.setStrokeColor(red: 0.9, green: 0.97, blue: 1, alpha: 0.5); g.setLineWidth(max(1, d * 0.035)); color(0.75, 0.9, 1, 0.09); dot(x, y, d); g.strokeEllipse(in: CGRect(x: x - d / 2, y: y - d / 2, width: d, height: d))
                g.addArc(center: CGPoint(x: x, y: y), radius: d * 0.36, startAngle: 1.9, endAngle: 2.8, clockwise: false); g.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.85); g.setLineWidth(max(1, d * 0.07)); g.strokePath()
            }
        case .hearts:
            for n in 0..<Int(46 * a * wide) {
                let near = random(n, 1), p = part(random(n, 2) + t * (0.09 + 0.1 * near)), y = (p * 1.2 - 0.1) * h, x = (random(n, 3) + 0.03 * sin(t * 1.4 + 6 * random(n, 4))) * w, d = s * (0.02 + 0.045 * near), red = 0.85 + 0.15 * random(n, 5)
                g.saveGState(); g.translateBy(x: x, y: y); g.rotate(by: 0.3 * sin(t * 1.7 + 6 * random(n, 6))); g.scaleBy(x: d / 2, y: d / 2); g.addPath(heart); color(red, 0.16 + 0.3 * random(n, 7), 0.32 + 0.25 * random(n, 8), min(1, (1 - p) * 2.4) * 0.92); g.fillPath(); g.restoreGState()
            }
        case .stars:
            for n in 0..<Int(90 * a * wide) {
                let life = 1.1 + 1.6 * random(n, 1), p = part(random(n, 2) + t / life), round = Int(random(n, 2) + t / life), x = random(n, 3 + round % 60) * w, y = random(n, 70 + round % 60) * h, o = sin(p * .pi), d = s * (0.012 + 0.04 * pow(random(n, 5), 3)) * (0.5 + 0.5 * o)
                g.saveGState(); g.translateBy(x: x, y: y); g.rotate(by: p * 0.6)
                for k in 0..<8 { let a = Double(k) * .pi / 4, q = k % 2 == 0 ? d : d * 0.16, c = CGPoint(x: cos(a) * q, y: sin(a) * q); if k == 0 { g.move(to: c) } else { g.addLine(to: c) } }
                color(1, 0.96, 0.82, o); g.fillPath(); color(1, 0.85, 0.5, o * 0.22); dot(0, 0, d * 1.1); g.restoreGState()
            }
        case .petals:
            for n in 0..<Int(70 * a * wide) {
                let near = random(n, 1), fall = 0.06 + 0.08 * near, gone = random(n, 2) + t * fall, y = (1.08 - part(gone) * 1.16) * h, x = (part(random(n, 3) + t * 0.03) * 1.1 - 0.05 + 0.05 * sin(t * (0.7 + random(n, 4)) + 6 * random(n, 5))) * w, d = s * (0.014 + 0.022 * near), face = 0.35 + 0.65 * abs(cos(t * (1 + random(n, 6)) + 6 * random(n, 7)))
                g.saveGState(); g.translateBy(x: x, y: y); g.rotate(by: t * (0.5 + random(n, 8)) + 6 * random(n, 9)); g.scaleBy(x: d, y: d * face)
                g.move(to: CGPoint(x: 0, y: -0.7)); g.addCurve(to: CGPoint(x: 0, y: 0.7), control1: CGPoint(x: 0.75, y: -0.35), control2: CGPoint(x: 0.6, y: 0.6)); g.addCurve(to: CGPoint(x: 0, y: -0.7), control1: CGPoint(x: -0.6, y: 0.6), control2: CGPoint(x: -0.75, y: -0.35)); color(1, 0.66 + 0.2 * random(n, 10), 0.76 + 0.14 * random(n, 11), 0.92); g.fillPath(); g.restoreGState()
            }
        case .fireflies:
            for n in 0..<Int(60 * a * wide) {
                let q = random(n, 1), x = (random(n, 2) + 0.06 * sin(t * (0.3 + 0.4 * random(n, 3)) + 6 * random(n, 4)) + 0.02 * sin(t * 1.3 + 6 * q)) * w, y = (random(n, 5) * 0.85 + 0.05 * sin(t * (0.4 + 0.3 * random(n, 6)) + 6 * random(n, 7))) * h, o = pow(max(0, sin(t * (0.8 + q) + 6 * random(n, 8))), 2), d = s * (0.006 + 0.008 * random(n, 9))
                for (k, v) in [(9.0, 0.05), (5, 0.12), (2.4, 0.35)] { color(0.85, 1, 0.3, o * v); dot(x, y, d * k) }; color(1, 1, 0.75, o); dot(x, y, d)
            }
        default: break
        }
    }
}
