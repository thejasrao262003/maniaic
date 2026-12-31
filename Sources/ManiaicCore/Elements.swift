import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// Paths for shapes, each made to fit a box.
enum Outline {
    private static func path(_ r: CGRect, _ p: [(Double, Double)], close: Bool = true) -> CGPath { let o = CGMutablePath(); for (i, q) in p.enumerated() { let z = CGPoint(x: r.minX + q.0 * r.width, y: r.minY + q.1 * r.height); if i == 0 { o.move(to: z) } else { o.addLine(to: z) } }; if close { o.closeSubpath() }; return o }
    private static func at(_ r: CGRect, _ x: Double, _ y: Double) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
    static func around(_ n: Int, _ turn: Double = 0, _ f: (Int) -> Double = { _ in 1 }) -> [(Double, Double)] { (0..<n).map { i in let a = (Double(i) / Double(n) * 360 + turn) * .pi / 180; return (0.5 + sin(a) * 0.5 * f(i), 0.5 + cos(a) * 0.5 * f(i)) } }
    static func star(_ r: CGRect, _ n: Int, _ inner: Double) -> CGPath { path(r, around(n * 2) { $0 % 2 == 0 ? 1 : inner }) }
    static func polygon(_ r: CGRect, _ n: Int, _ turn: Double = 0) -> CGPath { path(r, around(n, turn)) }
    static func triangle(_ r: CGRect) -> CGPath { path(r, [(0.5, 1), (1, 0), (0, 0)]) }
    static func slant(_ r: CGRect, _ by: Double) -> CGPath { let d = min(0.4, by * r.height / r.width); return path(r, [(d, 1), (1, 1), (1 - d, 0), (0, 0)]) }
    static func lean(_ r: CGRect, _ by: Double, right: Bool) -> CGPath { path(r, right ? [(0, 1), (1, 1), (1 - 2 * by, 0), (0, 0)] : [(2 * by, 1), (1, 1), (1, 0), (0, 0)]) }
    static func heart(_ r: CGRect) -> CGPath {
        let o = CGMutablePath(); o.move(to: at(r, 0.5, 0)); o.addCurve(to: at(r, 0, 0.68), control1: at(r, 0.35, 0.16), control2: at(r, 0, 0.36)); o.addCurve(to: at(r, 0.5, 0.8), control1: at(r, 0, 1.08), control2: at(r, 0.4, 1.12))
        o.addCurve(to: at(r, 1, 0.68), control1: at(r, 0.6, 1.12), control2: at(r, 1, 1.08)); o.addCurve(to: at(r, 0.5, 0), control1: at(r, 1, 0.36), control2: at(r, 0.65, 0.16)); o.closeSubpath(); return o
    }
    static func pin(_ r: CGRect) -> CGPath { let o = CGMutablePath(), c = CGPoint(x: r.midX, y: r.maxY - r.width / 2), k = r.width / 2; o.move(to: CGPoint(x: r.midX, y: r.minY)); o.addLine(to: CGPoint(x: c.x + k * 0.86, y: c.y - k * 0.5)); o.addArc(center: c, radius: k, startAngle: -.pi / 6, endAngle: .pi * 7 / 6, clockwise: false); o.closeSubpath(); o.addEllipse(in: CGRect(x: c.x - k * 0.4, y: c.y - k * 0.4, width: k * 0.8, height: k * 0.8)); let q = CGMutablePath(); q.addPath(o.normalized(using: .evenOdd)); return q }
    static func bell(_ r: CGRect) -> CGPath {
        let o = CGMutablePath(); o.move(to: at(r, 0.02, 0.2)); o.addLine(to: at(r, 0.98, 0.2)); o.addQuadCurve(to: at(r, 0.84, 0.5), control: at(r, 0.84, 0.32)); o.addCurve(to: at(r, 0.5, 0.94), control1: at(r, 0.86, 0.78), control2: at(r, 0.72, 0.94)); o.addCurve(to: at(r, 0.16, 0.5), control1: at(r, 0.28, 0.94), control2: at(r, 0.14, 0.78)); o.addQuadCurve(to: at(r, 0.02, 0.2), control: at(r, 0.16, 0.32)); o.closeSubpath()
        o.addEllipse(in: CGRect(x: r.midX - r.width * 0.13, y: r.minY, width: r.width * 0.26, height: r.height * 0.2)); o.addEllipse(in: CGRect(x: r.midX - r.width * 0.07, y: r.maxY - r.height * 0.13, width: r.width * 0.14, height: r.height * 0.13)); return o
    }
    static func pointer(_ r: CGRect) -> CGPath { path(r, [(0, 1), (0, 0.18), (0.27, 0.38), (0.46, 0), (0.66, 0.08), (0.48, 0.45), (0.86, 0.45)]) }
    static func tick(_ r: CGRect) -> CGPath { path(r, [(0, 0.48), (0.36, 0.02), (1, 1)], close: false) }
    static func glass(_ r: CGRect) -> CGPath { let o = CGMutablePath(); o.addEllipse(in: CGRect(x: r.minX, y: r.minY + r.height * 0.28, width: r.width * 0.72, height: r.height * 0.72)); o.move(to: at(r, 0.62, 0.38)); o.addLine(to: at(r, 1, 0)); return o }
    static func bubble(_ r: CGRect) -> CGPath { let o = CGMutablePath(), b = CGRect(x: r.minX, y: r.minY + r.height * 0.22, width: r.width, height: r.height * 0.78); o.addRoundedRect(in: b, cornerWidth: b.height * 0.28, cornerHeight: b.height * 0.28); let t = CGMutablePath(); t.move(to: at(r, 0.2, 0.3)); t.addLine(to: at(r, 0.14, 0)); t.addLine(to: at(r, 0.46, 0.3)); t.closeSubpath(); return o.union(t) }
    /// A closed curve through points, for soft shapes.
    static func soft(_ r: CGRect, _ p: [(Double, Double)]) -> CGPath {
        let o = CGMutablePath(), n = p.count; func q(_ i: Int) -> CGPoint { at(r, p[(i + n) % n].0, p[(i + n) % n].1) }; func m(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        o.move(to: m(q(-1), q(0))); for i in 0..<n { o.addQuadCurve(to: m(q(i), q(i + 1)), control: q(i)) }; o.closeSubpath(); return o
    }
    /// An open curve through points.
    static func curve(_ r: CGRect, _ p: [(Double, Double)]) -> CGPath {
        let o = CGMutablePath(), q = p.map { at(r, $0.0, $0.1) }; o.move(to: q[0]); guard q.count > 2 else { q.last.map { o.addLine(to: $0) }; return o }
        for i in 1..<(q.count - 1) { let e = i == q.count - 2 ? q[i + 1] : CGPoint(x: (q[i].x + q[i + 1].x) / 2, y: (q[i].y + q[i + 1].y) / 2); o.addQuadCurve(to: e, control: q[i]) }; return o
    }
}

extension Board {
    func shapes() {
        let k = max(0, go(0, 0.42, .back)) * bye(0.25), s = max(0.001, k), z = 0.36, h = c(0)
        func fill(_ key: String, _ w: Double = 0.36, _ q: Double = 0.36, _ p: @escaping (CGRect) -> CGPath) { shape("el-" + key, 0, 0, w, q, h, s: s, rot: (1 - min(1, k)) * -40, p) }
        switch g.design {
        case .square: fill("sq") { CGPath(rect: $0, transform: nil) }
        case .round: fill("round") { CGPath(roundedRect: $0, cornerWidth: $0.width * 0.22, cornerHeight: $0.width * 0.22, transform: nil) }
        case .circle: fill("circle") { CGPath(ellipseIn: $0, transform: nil) }
        case .triangle: fill("tri", 0.36, 0.32, Outline.triangle)
        case .star: fill("star") { Outline.star($0, 5, 0.42) }
        case .heart: fill("heart", 0.36, 0.34, Outline.heart)
        case .hexagon: fill("hex") { Outline.polygon($0, 6) }
        case .diamond: fill("dia", 0.3, 0.38) { Outline.polygon($0, 4) }
        case .burst: fill("burst") { Outline.star($0, 14, 0.76) }
        case .bubble: fill("bubble", 0.38, 0.32, Outline.bubble)
        case .blob: let n = Int(t * 12) % 48, f = Double(n) / 48 * 2 * .pi; shape("blob\(n)", 0, 0, z, z, h, s: s) { Outline.soft($0, Outline.around(8) { 0.86 + 0.14 * sin(Double($0) * 2.4 + f) + 0.08 * cos(Double($0) * 1.7 - f) }) }
        case .hoop: stroke("hoop", 0, 0, z, z, h, line: 0.026, k: go(0, 0.6, .both), a: bye()) { r in let p = CGMutablePath(); p.addArc(center: CGPoint(x: r.midX, y: r.midY), radius: r.width / 2, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true); return p }
        case .frame: stroke("frame", 0, 0, z, z, h, line: 0.02, k: go(0, 0.6, .both), a: bye()) { CGPath(rect: $0, transform: nil) }
        default: break
        }
        if !g.words.isEmpty, !w(0).isEmpty { text(w(0), 0.1, 0, g.design == .bubble ? 0.035 : 0, Board.ink(h), room: 0.27, a: min(1, k), s: s) }
    }

    func pens() {
        let h = c(0), a = bye(), k = go(0, 0.55, .both), tip = go(0.4, 0.25), l = 0.022
        func head(_ x: Double, _ y: Double, _ rot: Double, _ s: Double = 1) { stroke("head", x, y, 0.075, 0.1, h, line: l, k: tip, rot: rot, a: a, s: s) { r in let p = CGMutablePath(); p.move(to: CGPoint(x: r.minX, y: r.maxY)); p.addLine(to: CGPoint(x: r.maxX, y: r.midY)); p.addLine(to: CGPoint(x: r.minX, y: r.minY)); return p } }
        func straight(_ r: CGRect) -> CGPath { let p = CGMutablePath(); p.move(to: CGPoint(x: r.minX, y: r.midY)); p.addLine(to: CGPoint(x: r.maxX, y: r.midY)); return p }
        switch g.design {
        case .arrow: stroke("straight", 0, 0, 0.44, 0.01, h, line: l, k: k, a: a, straight); head(0.1825, 0, 0)
        case .both: stroke("straight", 0, 0, 0.44, 0.01, h, line: l, k: k, a: a, straight); head(0.1825, 0, 0); head(-0.1825, 0, 180)
        case .curved: stroke("curved", 0, 0, 0.34, 0.24, h, line: l, k: k, a: a) { let p = CGMutablePath(); p.move(to: CGPoint(x: $0.minX, y: $0.minY)); p.addCurve(to: CGPoint(x: $0.maxX, y: $0.minY), control1: CGPoint(x: $0.minX + $0.width * 0.08, y: $0.minY + $0.height * 1.36), control2: CGPoint(x: $0.maxX - $0.width * 0.02, y: $0.minY + $0.height * 1.3)); return p }; head(0.1695, -0.082, 88)
        case .handArrow: stroke("hand", 0, 0, 0.36, 0.24, h, line: l * 0.8, k: k, a: a) { Outline.curve($0, [(0, 0.9), (0.3, 1.05), (0.55, 0.65), (0.42, 0.25), (0.22, 0.45), (0.45, 0.8), (0.8, 0.5), (1, 0.05)]) }; head(0.163, -0.083, 66, 0.95)
        case .line: stroke("straight", 0, 0, 0.56, 0.01, h, line: 0.014, k: k, a: a, straight)
        case .dashes: stroke("straight", 0, 0, 0.56, 0.01, h, line: 0.014, k: k, dash: 0.032, a: a, straight)
        case .underline: stroke("under", 0, 0, 0.54, 0.05, h, line: 0.016, k: k, a: a) { Outline.curve($0, [(0, 0.5), (0.3, 1), (0.98, 0.8), (1, 0.75), (0.7, 0.55), (0.24, 0.1)]) }
        case .scribble: stroke("scrib", 0, 0, 0.44, 0.13, h, line: 0.015, k: go(0, 0.8, .both), a: a) { r in Outline.curve(r, (0...13).map { (Double($0) / 13, $0 % 2 == 0 ? 0.0 : 1.0) }) }
        case .circled: stroke("circled", 0, 0, 0.5, 0.26, h, line: 0.016, k: go(0, 0.7, .both), a: a) { r in Outline.curve(r, (0...22).map { let q = Double($0) / 20 * 2 * .pi + 1.9; return (0.5 + cos(q) * (0.49 - Double($0) * 0.0025), 0.5 + sin(q) * (0.43 + Double($0) * 0.0045)) }) }
        case .crossOut: stroke("c1", 0, 0, 0.24, 0.24, h, line: 0.04, k: go(0, 0.25), a: a) { let p = CGMutablePath(); p.move(to: CGPoint(x: $0.minX, y: $0.maxY)); p.addLine(to: CGPoint(x: $0.maxX, y: $0.minY)); return p }; stroke("c2", 0, 0, 0.24, 0.24, h, line: 0.04, k: go(0.2, 0.25), a: a) { let p = CGMutablePath(); p.move(to: CGPoint(x: $0.maxX, y: $0.maxY)); p.addLine(to: CGPoint(x: $0.minX, y: $0.minY)); return p }
        case .tick: stroke("bigtick", 0, 0, 0.28, 0.21, h, line: 0.042, k: go(0, 0.4, .both), a: a, Outline.tick)
        case .bracket: for (i, q) in [(-1.0, 1.0, 0.0), (1, 1, 90), (1, -1, 180), (-1, -1, 270)].enumerated() { stroke("corner", q.0 * (0.25 + (1 - k) * 0.03), q.1 * (0.15 + (1 - k) * 0.03), 0.07, 0.07, h, line: 0.014, k: go(Double(i) * 0.03, 0.4), rot: q.2, a: a) { let p = CGMutablePath(); p.move(to: CGPoint(x: $0.minX, y: $0.minY)); p.addLine(to: CGPoint(x: $0.minX, y: $0.maxY)); p.addLine(to: CGPoint(x: $0.maxX, y: $0.maxY)); return p } }
        default: break
        }
    }

    func stickers() {
        let k = max(0, go(0, 0.45, .back)), a = bye(0.25), s = max(0.001, k * a), h = c(0)
        switch g.design {
        case .emoji: text(w(0), 0.24, 0, 0, "#FFFFFF", font: "Avenir Next Heavy", room: 0.3, s: s * (1 + 0.04 * sin(t * 4)), rot: sin(t * 3) * 6)
        case .stamp: let q = 1 + (1 - go(0, 0.22)) * 1.4, z = 0.1, b = min(0.54, wide(w(0).uppercased(), z, track: 0.04) + 0.08), al = go(0, 0.12) * a * 0.92; stroke("stamp", 0, 0, b, 0.16, h, line: 0.012, k: 1, rot: -8, a: al, s: q) { CGPath(roundedRect: $0, cornerWidth: 0.02 * self.u, cornerHeight: 0.02 * self.u, transform: nil) }; text(w(0).uppercased(), z, 0, 0, h, track: 0.04, room: b - 0.05, a: al, s: q, rot: -8)
        case .ribbon: let b = min(0.62, wide(w(0), 0.07) + 0.1) * min(1, k) * a; for e in [-1.0, 1] { shape("tail", e * (b / 2 + 0.005), -0.022, 0.09, 0.1, h, sx: e < 0 ? 1 : 1, rot: e > 0 ? 180 : 0) { r in let p = CGMutablePath(); p.move(to: CGPoint(x: r.minX, y: r.maxY)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.minX + r.width * 0.35, y: r.midY)); p.closeSubpath(); return p }; rect(e * (b / 2 + 0.005), -0.022, 0.09 * 0.98, 0.1, "#000000", a: 0.0) }
            rect(0, 0.008, b, 0.11, h, r: 0.006); text(w(0), 0.07, 0, 0.008, c(1), room: 0.54, clip: CGRect(x: -b / 2, y: -H, width: max(0.001, b), height: H * 2))
        case .live: let b = min(0.28, wide(w(0), 0.056) + 0.11); rect(0, 0, b * s, 0.092 * s, h, r: 0.018); shape("dot", (-b / 2 + 0.04) * s, 0, 0.03, 0.03, c(1), a: 0.35 + 0.65 * pow(max(0, cos(t * 3.4)), 0.4), s: s) { CGPath(ellipseIn: $0, transform: nil) }; text(w(0), 0.056, 0.02 * s, 0, c(1), room: b - 0.09, s: s)
        case .wow: let r = sin(t * 5) * 3; shape("wow2", 0.012, -0.014, 0.52, 0.44, c(2), s: s, rot: r) { Outline.star($0, 12, 0.68) }; shape("wow1", 0, 0, 0.5, 0.42, h, s: s, rot: r) { Outline.star($0, 12, 0.68) }; let z = fit(w(0), 0.15, 0.32, "Marker Felt Wide"); for (d, q) in [(0.008, c(2)), (0, c(1))] { text(w(0), z, d, -d, q, font: g.font ?? "Marker Felt Wide", s: s, rot: r - 6) }
        case .sale: let sw = exp(-t * 0.8) * sin(t * 6) * 10 + sin(t * 1.4) * 2, b = min(0.46, wide(w(0), 0.085) + 0.13); shape("sale", 0, 0, b, 0.15, h, shadow: true, s: s, rot: sw) { r in let p = CGMutablePath(); p.move(to: CGPoint(x: r.minX, y: r.midY)); p.addLine(to: CGPoint(x: r.minX + r.height * 0.42, y: r.maxY)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.minX + r.height * 0.42, y: r.minY)); p.closeSubpath(); let c = CGMutablePath(); c.addEllipse(in: CGRect(x: r.minX + r.height * 0.36, y: r.midY - r.height * 0.09, width: r.height * 0.18, height: r.height * 0.18)); return p.subtracting(c) }; let q = sw * .pi / 180; text(w(0), 0.085, 0.035 * cos(q), -0.035 * sin(q), c(1), room: b - 0.12, s: s, rot: sw)
        case .tape: let b = 0.76 * go(0, 0.4) * a, box = CGRect(x: -b / 2, y: -0.05, width: max(0.001, b), height: 0.1), one = w(0).uppercased() + "  ///  ", z = 0.052, len = max(0.05, wide(one, z)), n = Int(0.8 / len) + 2; rect(0, 0, b, 0.1, h); rect(0, 0.043, b, 0.006, c(1)); rect(0, -0.043, b, 0.006, c(1)); let off = (t * 0.08).truncatingRemainder(dividingBy: len); for i in 0..<n { text(one, z, -0.4 + (Double(i) + 0.5) * len - off, 0, c(1), clip: box) }
        case .sparkle: for (i, q) in [(0.0, 0.02, 0.2), (0.12, 0.13, 0.1), (-0.13, -0.09, 0.12), (0.11, -0.12, 0.07), (-0.11, 0.13, 0.06)].enumerated() { let z = abs(sin(t * 2.6 + Double(i) * 1.7)); shape("spark", q.0, q.1, q.2, q.2, h, a: a * min(1, k), s: max(0.01, z), rot: z * 20) { r in Outline.star(r, 4, 0.18) } }
        default: break
        }
    }

    func backs() {
        let full = CGRect(x: 0, y: 0, width: W * 2 * u, height: H * 2 * u), far = hypot(W, H)
        func glow(_ x: Double, _ y: Double, _ r: Double, _ hex: String, _ a: Double) { let f = CIFilter.gaussianGradient(); f.center = CGPoint(x: (x + W) * u, y: (y + H) * u); f.radius = Float(r * u); f.color0 = Self.ci(hex, a); f.color1 = Self.ci(hex, 0); if let i = f.outputImage { add(i.cropped(to: full)) } }
        func sheet(_ key: String, _ w: Double, _ h: Double, _ f: @escaping (CGContext, CGRect) -> Void) -> CIImage { sprite("b|\(key)|\(g.colours)", w, h, f) }
        func paint(_ x: CGContext, _ hex: String, _ a: Double = 1) { let q = RGBA(hex); x.setFillColor(CGColor(srgbRed: q.r, green: q.g, blue: q.b, alpha: q.a * a)) }
        rect(0, 0, W * 2, H * 2, c(0))
        switch g.design {
        case .gradient: let q = t * 0.35, f = CIFilter.smoothLinearGradient(); f.point0 = CGPoint(x: (W + sin(q) * W) * u, y: (H + H * cos(q)) * u); f.point1 = CGPoint(x: (W - sin(q) * W) * u, y: (H - H * cos(q)) * u); f.color0 = Self.ci(c(0)); f.color1 = Self.ci(c(1)); if let i = f.outputImage { add(i.cropped(to: full)) }
        case .aurora: for i in 0..<6 { let q = Double(i), p = t * 0.4 + q * 1.4; glow(sin(p) * W * 0.9, H * (0.1 + 0.3 * cos(p * 0.8 + q)), 0.85 + 0.25 * sin(p * 1.3), c(i % 2 == 0 ? 1 : 2), 0.5) }
        case .rays: put(sheet("rays", far * 2, far * 2) { x, r in paint(x, self.c(1)); for i in 0..<14 { let a = Double(i) / 14 * 2 * .pi, b = a + .pi / 14; x.move(to: CGPoint(x: r.midX, y: r.midY)); x.addLine(to: CGPoint(x: r.midX + cos(a) * r.width, y: r.midY + sin(a) * r.width)); x.addLine(to: CGPoint(x: r.midX + cos(b) * r.width, y: r.midY + sin(b) * r.width)); x.fillPath() } }, 0, 0, rot: t * 9)
        case .dots: let d = 0.07, off = (t * 0.03).truncatingRemainder(dividingBy: d); put(sheet("dots", W * 2 + d * 4, H * 2 + d * 4) { x, r in paint(x, self.c(1)); var j = 0; var y = 0.0; while y < r.height { var q = j % 2 == 0 ? 0.0 : d * self.u / 2; while q < r.width { x.fillEllipse(in: CGRect(x: q, y: y, width: 0.014 * self.u, height: 0.014 * self.u)); q += d * self.u }; y += d * self.u / 2; j += 1 } }, off, off)
        case .stripes: let d = 0.12, off = (t * 0.05).truncatingRemainder(dividingBy: d * 2); put(sheet("stripes", far * 2 + d * 4, far * 2 + d * 4) { x, r in paint(x, self.c(1)); var q = 0.0; while q < r.width { x.fill(CGRect(x: q, y: 0, width: d * self.u, height: r.height)); q += d * 2 * self.u } }, off * 0.7071, -off * 0.7071, rot: 45)
        case .waves:
            for i in 0..<4 { let len = 0.9 + Double(i) * 0.25, off = (t * (0.05 + Double(i) * 0.03)).truncatingRemainder(dividingBy: len), top = 0.62 - Double(i) * 0.17
                put(sheet("wave\(i)", W * 2 + len * 2, H * 2 * top + 0.08) { x, r in paint(x, self.c(i % 2 == 0 ? 1 : 2), 0.4 + 0.15 * Double(i)); x.move(to: .zero); var q = 0.0; while q <= r.width { x.addLine(to: CGPoint(x: q, y: r.height - (0.04 + 0.04 * sin(q / self.u / len * 2 * .pi)) * self.u)); q += 6 }; x.addLine(to: CGPoint(x: r.width, y: 0)); x.fillPath() }, i % 2 == 0 ? off : -off, -H + H * top + sin(t + Double(i)) * 0.008) }
        case .paper: put(sheet("paper", W * 2, H * 2) { x, r in var n = UInt64(7); for _ in 0..<Int(r.width * r.height / 900) { n = n &* 6364136223846793005 &+ 1442695040888963407; let a = Double(n >> 40) / Double(1 << 24), b = Double((n >> 16) & 0xFFFFFF) / Double(1 << 24); x.setFillColor(CGColor(gray: a > 0.5 ? 0 : 1, alpha: 0.05)); x.fill(CGRect(x: a * r.width, y: b * r.height, width: 1 + b * 5, height: 1 + a * 2)) }; x.setStrokeColor(CGColor(srgbRed: 0.3, green: 0.45, blue: 0.7, alpha: 0.16)); x.setLineWidth(max(1, 0.002 * self.u)); var y = 0.08 * self.u; while y < r.height { x.move(to: CGPoint(x: 0, y: y)); x.addLine(to: CGPoint(x: r.width, y: y)); x.strokePath(); y += 0.08 * self.u } }, 0, 0)
        case .spotlight: glow(sin(t * 0.5) * W * 0.25, H * 0.15, far * 1.05, c(1), 1); glow(sin(t * 0.5) * W * 0.25, H * 0.3, far * 0.45, "#FFFFFF", 0.1)
        case .bokeh: for i in 0..<16 { let q = Double(i), r = Double((i * 61) % 23) / 23, p = Double((i * 37) % 19) / 19; let y = ((p * 2 + t * (0.02 + r * 0.03)).truncatingRemainder(dividingBy: 1.3)) / 1.3 * (H * 2 + 0.5) - H - 0.25, f = CIFilter.radialGradient(), z = (0.06 + r * 0.12); f.center = CGPoint(x: (sin(q * 2.3) * W + sin(t * 0.3 + q) * 0.04 + W) * u, y: (y + H) * u); f.radius0 = Float(z * 0.8 * u); f.radius1 = Float(z * u); f.color0 = Self.ci(c(1 + i % 2), 0.16 + 0.2 * r); f.color1 = Self.ci(c(1 + i % 2), 0); if let o = f.outputImage { add(o.cropped(to: full)) } }
        case .grid:
            let y0 = -0.06, sun = 0.46; put(sheet("sun", sun, sun) { x, r in x.addEllipse(in: r); x.clip(); let a = RGBA(self.c(1)); if let q = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [CGColor(srgbRed: 1, green: 0.82, blue: 0.3, alpha: 1), CGColor(srgbRed: a.r, green: a.g, blue: a.b, alpha: 1)] as CFArray, locations: [0, 0.75]) { x.drawLinearGradient(q, start: CGPoint(x: 0, y: r.maxY), end: CGPoint(x: 0, y: r.minY), options: [.drawsAfterEndLocation]) }; x.setBlendMode(.clear); for i in 0..<6 { let k = Double(i); x.fill(CGRect(x: 0, y: r.height * (0.5 - k * 0.09), width: r.width, height: r.height * (0.012 + k * 0.007))) } }, 0, y0 + 0.17)
            rect(0, (y0 - H) / 2, W * 2, H + y0, c(0)); put(sheet("floor", W * 2, H + y0) { x, r in let q = RGBA(self.c(2)); x.setStrokeColor(CGColor(srgbRed: q.r, green: q.g, blue: q.b, alpha: 0.75)); x.setLineWidth(max(1, 0.003 * self.u)); for i in -24...24 { x.move(to: CGPoint(x: r.midX + Double(i) * 0.03 * self.u, y: r.maxY)); x.addLine(to: CGPoint(x: r.midX + Double(i) * 0.32 * self.u, y: r.minY)); x.strokePath() } }, 0, (y0 - H) / 2)
            for i in 0..<14 { let q = (Double(i) + (t * 0.8).truncatingRemainder(dividingBy: 1)) / 14, d = pow(q, 2.6); rect(0, y0 - d * (H + y0), W * 2, 0.0015 + 0.004 * d, c(2), a: 0.25 + 0.6 * q) }; rect(0, y0, W * 2, 0.004, c(2))
        case .confettiDots: for i in 0..<46 { let r = Double((i * 61) % 47) / 47, p = Double((i * 29) % 43) / 43, y = H + 0.1 - ((p + t * (0.05 + r * 0.06)).truncatingRemainder(dividingBy: 1)) * (H * 2 + 0.2), q = sin(Double(i) * 5.1) * W + sin(t + Double(i)) * 0.03, z = 0.018 + r * 0.02, h = c(1 + i % max(1, g.colours.count - 1)); if i % 3 == 0 { rect(q, y, z * 2.2, z * 0.8, h, r: z * 0.4, rot: t * 60 + Double(i) * 40) } else { rect(q, y, z, z, h, r: i % 3 == 1 ? z / 2 : 0, rot: i % 3 == 1 ? 0 : t * 40 + Double(i) * 20) } }
        default: break
        }
    }
}

enum Graphics {
    /// A design at a moment, `size` points big with its lower left corner at 0, 0. Parts may reach outside.
    static func draw(_ g: Graphic, at t: Double, length: Double, size: CGSize, unit: Double, photos: [Board.Photo]) -> CIImage {
        let b = Board(g, unit: unit, size: size, at: t, length: length, photos: photos)
        switch g.design.plan.group {
        case .words: b.words(); case .tags: b.tags(); case .photos: b.pictures(); case .numbers: b.numbers(); case .social: b.social(); case .ends: b.ends()
        case .shapes: b.shapes(); case .lines: b.pens(); case .stickers: b.stickers(); case .backdrops: b.backs()
        }
        return b.out
    }
}
