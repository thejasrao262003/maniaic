import SwiftUI
import ManiaicCore

/// Drawing a mask on the picture, or moving its points.
enum MaskWork: Equatable {
    /// Going round something for the first time: these points so far, in shares of the frame, and whether they're clicked corners.
    case drawing([CGPoint], corners: Bool)
    case points
}

struct MaskCanvas: View {
    @ObservedObject var model: AppModel
    let id: UUID, cut: Cut, pic: CGRect, space: MaskSpace
    @ViewState private var freehand = false
    @ViewState private var held: Int?

    private var mask: Mask? { (cut.items.first { $0.id == id }?.look ?? cut.segments.first { $0.id == id }?.look)?.mask }
    private func view(_ p: CGPoint) -> CGPoint { CGPoint(x: pic.minX + p.x * pic.width, y: pic.maxY - p.y * pic.height) }
    private func share(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - pic.minX) / pic.width, y: (pic.maxY - p.y) / pic.height) }

    var body: some View {
        ZStack {
            Color.clear.contentShape(Rectangle()).onHover { ($0 ? NSCursor.crosshair : .arrow).set() }
            switch model.maskWork {
            case .drawing(let p, let corners):
                line(p.map(view), closed: false)
                if corners { ForEach(p.indices, id: \.self) { i in dot(i == 0 && p.count > 2 ? 14 : 9, full: i == 0).position(view(p[i])) } }
            case .points:
                if let m = mask {
                    let flip = CGAffineTransform(a: pic.width, b: 0, c: 0, d: -pic.height, tx: pic.minX, ty: pic.maxY), o = Path(space.outline(m)).applying(flip)
                    o.stroke(.black.opacity(0.5), lineWidth: 3.5); o.stroke(Theme.onPicture.ui, lineWidth: 1.5)
                    ForEach((m.points ?? []).indices, id: \.self) { i in dot(held == i ? 13 : 9, full: held == i).position(view(space.frame(m.points![i], of: m))) }
                }
            case nil: EmptyView()
            }
        }.contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("preview")).onChanged { d in
            switch model.maskWork {
            case .drawing(let p, let corners):
                guard !corners || freehand || p.isEmpty else { return }
                if !freehand, p.isEmpty, hypot(d.translation.width, d.translation.height) > 5 { freehand = true; model.maskWork = .drawing([share(d.startLocation), share(d.location)], corners: false) }
                else if freehand, let l = p.last.map(view), hypot(l.x - d.location.x, l.y - d.location.y) > 2 { model.maskWork = .drawing(p + [share(d.location)], corners: false) }
            case .points:
                guard let m = mask, let ps = m.points else { return }
                if held == nil { let near = ps.indices.map { ($0, view(space.frame(ps[$0], of: m))) }.map { ($0.0, hypot($0.1.x - d.startLocation.x, $0.1.y - d.startLocation.y)) }.min { $0.1 < $1.1 }; guard let near, near.1 < 16 else { return }; held = near.0 }
                if let h = held { let s = space.spot(share(d.location), of: m); model.maskLook(id) { $0.mask?.points?[h] = s } }
            case nil: break
            }
        }.onEnded { d in
            switch model.maskWork {
            case .drawing(let p, _):
                if freehand { freehand = false; model.closeMask() }
                else if p.count > 2, let f = p.first.map(view), hypot(f.x - d.location.x, f.y - d.location.y) < 12 { model.closeMask() }
                else { model.maskWork = .drawing(p + [share(d.location)], corners: true) }
            case .points: held = nil; model.endLive()
            case nil: break
            }
        })
    }
    private func dot(_ s: Double, full: Bool) -> some View { Circle().fill(full ? Theme.onPicture.ui : Theme.onClip.ui).overlay(Circle().strokeBorder(full ? Theme.onClip.ui : Theme.onPicture.ui, lineWidth: 1.5)).frame(width: s, height: s).allowsHitTesting(false) }
    private func line(_ p: [CGPoint], closed: Bool) -> some View {
        let o = Path { g in g.addLines(p); if closed { g.closeSubpath() } }
        return ZStack { o.stroke(.black.opacity(0.5), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round)); o.stroke(Theme.onPicture.ui, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round, dash: [5, 4])) }.allowsHitTesting(false)
    }
}

extension AppModel {
    /// The clip or layer whose mask is being drawn.
    var maskTarget: UUID? {
        guard let cut else { return nil }
        return cut.items.last { selection.contains($0.id) && !$0.isSound }?.id ?? cut.segments.last { selection.contains($0.id) }?.id ?? (selection.isEmpty ? targets.first : nil)
    }
    func maskLook(_ id: UUID, _ f: @escaping (inout Look) -> Void) {
        live("Mask") { c in if let i = c.items.firstIndex(where: { $0.id == id }) { f(&c.items[i].look) } else if let i = c.segments.firstIndex(where: { $0.id == id }) { f(&c.segments[i].look) } }
    }
    func drawMask() {
        guard let cut, let id = maskTarget, Swatch.space(id, cut, project, at: clock.time) != nil else { say("Move the playhead onto the clip first."); return }
        if playing { togglePlay() }
        // The whole picture shows while drawing, and the old mask comes back if nothing is drawn.
        oldMask = (cut.items.first { $0.id == id }?.look ?? cut.segments.first { $0.id == id }?.look)?.mask
        if oldMask != nil { maskLook(id) { $0.mask = nil } }
        banner = nil; maskWork = .drawing([], corners: false)
    }
    func closeMask() {
        guard case .drawing(let p, let corners) = maskWork, let cut, let id = maskTarget, let s = Swatch.space(id, cut, project, at: clock.time) else { maskWork = nil; return }
        guard var m = s.mask(p, corners: corners) else { stopMask(); say("Go all the way round something, or click at least three corners."); return }
        if let o = oldMask { m.inverted = o.inverted; m.feather = o.feather }
        maskLook(id) { $0.mask = m }; endLive(); oldMask = nil; maskWork = .points
    }
    /// Esc: puts back what was there.
    func stopMask() {
        if case .drawing = maskWork, let o = oldMask, let id = maskTarget { maskLook(id) { $0.mask = o }; endLive() }
        oldMask = nil; maskWork = nil
    }
}

/// The shape of a speed curve, small enough for a button.
struct SpeedTile: View {
    let c: SpeedCurve, go: () -> Void
    @ViewState private var over = false
    var body: some View {
        Button(action: go) {
            VStack(spacing: 3) {
                Path { g in
                    let p = c.points.map { CGPoint(x: 6 + $0.at * 52, y: 28 - (log2($0.speed) + 2.4) / 5.6 * 24) }; g.move(to: p[0])
                    for (a, b) in zip(p, p.dropFirst()) { let m = (a.x + b.x) / 2; g.addCurve(to: b, control1: CGPoint(x: m, y: a.y), control2: CGPoint(x: m, y: b.y)) }
                }.stroke((over ? Theme.onPicture : Theme.second).ui, style: StrokeStyle(lineWidth: 2, lineCap: .round)).frame(width: 64, height: 30)
                Text(c.title).font(.system(size: 11)).foregroundStyle((over ? Theme.text : Theme.second).ui)
            }.frame(maxWidth: .infinity).padding(.vertical, 5).background((over ? Theme.hover : Theme.raised).ui, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }.help(c.hint).accessibilityLabel("\(c.title) speed curve")
    }
}
