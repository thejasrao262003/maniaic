import CoreGraphics
import CoreImage
import Foundation

public extension Mask {
    /// A corner of a drawn mask, as a share of the mask's own box.
    struct Spot: Codable, Hashable, Sendable { public var x, y: Double; public init(_ x: Double, _ y: Double) { self.x = x; self.y = y } }

    /// A mask with an outline of your own. Points are shares of the picture from its bottom left. Nil when they don't enclose anything.
    static func drawn(_ points: [CGPoint], corners: Bool) -> Mask? {
        var p = points.filter { $0.x.isFinite && $0.y.isFinite }; if p.count > 3, let a = p.first, let b = p.last, hypot(a.x - b.x, a.y - b.y) < 0.004 { p.removeLast() }
        if !corners { p = thin(p) }
        guard p.count >= 3, let l = p.map(\.x).min(), let r = p.map(\.x).max(), let d = p.map(\.y).min(), let u = p.map(\.y).max(), r - l > 0.01, u - d > 0.01 else { return nil }
        var twice = 0.0; for i in p.indices { let a = p[i], b = p[(i + 1) % p.count]; twice += Double(a.x * b.y) - Double(b.x * a.y) }
        let area = abs(twice) / 2; guard area > 0.0002 else { return nil }
        var m = Mask(.drawn); m.x = (l + r) / 2 - 0.5; m.y = (d + u) / 2 - 0.5; m.w = r - l; m.h = u - d; m.feather = 0.02
        m.points = p.map { Spot(($0.x - l) / (r - l), ($0.y - d) / (u - d)) }; m.corners = corners ? true : nil; return m
    }
    /// Leaves only the points that give a freehand line its shape, 60 at most.
    private static func thin(_ p: [CGPoint]) -> [CGPoint] {
        guard p.count > 4 else { return p }
        func keep(_ a: Int, _ b: Int, _ e: Double) -> [Int] {
            guard b - a > 1 else { return [] }
            let s = p[a], v = CGPoint(x: p[b].x - s.x, y: p[b].y - s.y), l = hypot(v.x, v.y); var far = 0.0, n = a
            for i in (a + 1)..<b { let q = CGPoint(x: p[i].x - s.x, y: p[i].y - s.y), d = l < 1e-9 ? hypot(q.x, q.y) : abs(q.x * v.y - q.y * v.x) / l; if d > far { far = d; n = i } }
            return far > e ? keep(a, n, e) + [n] + keep(n, b, e) : []
        }
        var e = 0.003; while true { let k = [0] + keep(0, p.count - 1, e) + [p.count - 1]; if k.count <= 60 || e > 0.1 { return k.map { p[$0] } }; e *= 1.4 }
    }

    /// The outline of any shape but a split, in a box.
    internal func path(_ r: CGRect) -> CGPath {
        switch shape {
        case .oval: return CGPath(ellipseIn: r, transform: nil)
        case .box, .split: return CGPath(rect: r, transform: nil)
        case .triangle: return Outline.triangle(r)
        case .diamond: return Outline.polygon(r, 4)
        case .hexagon: return Outline.polygon(r, 6)
        case .star: return Outline.star(r, 5, 0.42)
        case .heart: return Outline.heart(r)
        case .drawn:
            let o = CGMutablePath(), q = (points ?? []).map { CGPoint(x: r.minX + $0.x * r.width, y: r.minY + $0.y * r.height) }, n = q.count; guard n > 2 else { return o }
            o.move(to: q[0])
            for i in 0..<n {
                let a = q[(i + n - 1) % n], b = q[i], c = q[(i + 1) % n], d = q[(i + 2) % n]
                if corners == true { o.addLine(to: c) } else { o.addCurve(to: c, control1: CGPoint(x: b.x + (c.x - a.x) / 6, y: b.y + (c.y - a.y) / 6), control2: CGPoint(x: c.x - (d.x - b.x) / 6, y: c.y - (d.y - b.y) / 6)) }
            }
            o.closeSubpath(); return o
        }
    }
}

/// Goes between places in the frame and places in one picture's mask, whatever the picture's size, position and turn.
/// Frame places are shares of the frame from its bottom left.
public struct MaskSpace: Sendable {
    let canvas: CGSize, middle: CGPoint, size: CGSize, rotation: Double, k: Double
    private func turned(_ v: CGPoint, _ degrees: Double) -> CGPoint { let a = degrees * .pi / 180; return CGPoint(x: v.x * cos(a) - v.y * sin(a), y: v.x * sin(a) + v.y * cos(a)) }

    /// Frame to a share of the whole picture, before cropping.
    public func picture(_ f: CGPoint) -> CGPoint { let v = turned(CGPoint(x: f.x * canvas.width - middle.x, y: f.y * canvas.height - middle.y), rotation); return CGPoint(x: v.x / size.width + 0.5, y: v.y / size.height + 0.5) }
    public func frame(_ p: CGPoint) -> CGPoint { let v = turned(CGPoint(x: (p.x - 0.5) * size.width, y: (p.y - 0.5) * size.height), -rotation); return CGPoint(x: (v.x + middle.x) / canvas.width, y: (v.y + middle.y) / canvas.height) }

    /// Points drawn on the frame, as a mask for this picture.
    public func mask(_ points: [CGPoint], corners: Bool) -> Mask? { Mask.drawn(points.map(picture), corners: corners).map { var m = $0; m.w /= k; m.h /= k; return m } }
    /// Where a mask's own point is in the frame.
    public func frame(_ s: Mask.Spot, of m: Mask) -> CGPoint {
        let v = turned(CGPoint(x: (s.x - 0.5) * m.w * k * size.width, y: (s.y - 0.5) * m.h * k * size.height), -m.rotation)
        return frame(CGPoint(x: 0.5 + m.x + v.x / size.width, y: 0.5 + m.y + v.y / size.height))
    }
    public func spot(_ f: CGPoint, of m: Mask) -> Mask.Spot {
        let p = picture(f), v = turned(CGPoint(x: (p.x - 0.5 - m.x) * size.width, y: (p.y - 0.5 - m.y) * size.height), m.rotation)
        return Mask.Spot(v.x / max(1e-6, m.w * k * size.width) + 0.5, v.y / max(1e-6, m.h * k * size.height) + 0.5)
    }
    /// The whole outline, for drawing over the preview: a path from 0, 0 to 1, 1 across the frame.
    public func outline(_ m: Mask) -> CGPath {
        let o = CGMutablePath(), p = m.path(CGRect(x: 0, y: 0, width: 1, height: 1)); func z(_ q: CGPoint) -> CGPoint { frame(Mask.Spot(q.x, q.y), of: m) }
        p.applyWithBlock { e in let q = e.pointee.points
            switch e.pointee.type { case .moveToPoint: o.move(to: z(q[0])); case .addLineToPoint: o.addLine(to: z(q[0])); case .addQuadCurveToPoint: o.addQuadCurve(to: z(q[1]), control: z(q[0])); case .addCurveToPoint: o.addCurve(to: z(q[2]), control1: z(q[0]), control2: z(q[1])); case .closeSubpath: o.closeSubpath(); @unknown default: break } }
        return o
    }
}

public extension Swatch {
    /// Nil when nothing of this is showing at that moment, or it can't have a mask.
    static func space(_ id: UUID, _ cut: Cut, _ project: Project, at t: Double) -> MaskSpace? {
        let canvas = Compositor.renderSize(cut, project, short: 1080)
        if let i = cut.items.first(where: { $0.id == id }), i.kind == .adjust {
            guard t >= i.at, t < i.end else { return nil }; let l = t - i.at
            return MaskSpace(canvas: canvas, middle: CGPoint(x: canvas.width * (0.5 + i.look.value(.x, at: l)), y: canvas.height * (0.5 + i.look.value(.y, at: l))), size: canvas, rotation: 0, k: max(0.01, i.look.value(.scale, at: l)))
        }
        // The box without its crop: masks are cut before cropping.
        var c = cut
        if let i = c.segments.firstIndex(where: { $0.id == id }) { for p in [Param.cropLeft, .cropRight, .cropTop, .cropBottom] { c.segments[i].look[p] = 0 } }
        else if let i = c.items.firstIndex(where: { $0.id == id }) { for p in [Param.cropLeft, .cropRight, .cropTop, .cropBottom] { c.items[i].look[p] = 0 } }
        guard let b = box(id, c, project, at: t, whole: true) else { return nil }
        var m = CGPoint(x: b.rect.midX * canvas.width, y: b.rect.midY * canvas.height); let s = CGSize(width: b.rect.width * canvas.width, height: b.rect.height * canvas.height)
        // A clip that follows a face is moved over inside the frame.
        if let p = cut.placed.first(where: { $0.segment.id == id }), cut.canvas.followFace, s.width >= canvas.width - 1, s.height >= canvas.height - 1, let f = Framing.face(project.faces[p.segment.source] ?? [], at: p.segment.source(at: t - p.at)) {
            let k = max(0.01, p.segment.look.value(.scale, at: t - p.at)), w = s.width / k, h = s.height / k, fx = p.segment.look.mirrored ? 1 - f.midX : f.midX
            m.x += min(max((0.5 - fx) * w, -(w - canvas.width) / 2), (w - canvas.width) / 2); m.y += min(max((0.5 - f.midY) * h + canvas.height * 0.08, -(h - canvas.height) / 2), (h - canvas.height) / 2)
        }
        return MaskSpace(canvas: canvas, middle: m, size: s, rotation: b.rotation, k: 1)
    }
}
