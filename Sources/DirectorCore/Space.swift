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
        if e == .sparks || e == .dust { return layer.applyingFilter("CIScreenBlendMode", parameters: ["inputBackgroundImage": i]).cropped(to: r) }
        return layer.composited(over: i).cropped(to: r)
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
        default: break
        }
    }
}
