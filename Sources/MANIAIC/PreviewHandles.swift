import AVFoundation
import SwiftUI
import ManiaicCore

/// Sits over the picture: click a title or overlay to select it, drag to move it, drag a corner to resize.
struct PreviewHandles: View {
    @ObservedObject var model: AppModel
    @ObservedObject var clock: PlayClock
    @ViewState private var boxFrom: CGRect?
    /// Holding Option when a drag starts turns a 3D model instead of moving it.
    @ViewState private var turning = false
    @ViewState private var from: (id: UUID, look: Look, size: CGFloat)?

    var body: some View {
        GeometryReader { g in
            if let cut = model.cut, !model.playing, !model.auditioning {
                let size = Compositor.renderSize(cut, model.project), pic = AVMakeRect(aspectRatio: size, insideRect: CGRect(origin: .zero, size: g.size))
                if model.pickingColour { Color.clear.contentShape(Rectangle()).onHover { ($0 ? NSCursor.crosshair : .arrow).set() }.gesture(DragGesture(minimumDistance: 0).onEnded { d in let p = d.location; if pic.contains(p) { model.pickColour(at: CGPoint(x: (p.x - pic.minX) / pic.width, y: (pic.maxY - p.y) / pic.height)) } }) }
                else if model.maskWork != nil, let id = model.maskTarget, let s = Swatch.space(id, cut, model.project, at: clock.time) { MaskCanvas(model: model, id: id, cut: cut, pic: pic, space: s) }
                else if model.trackBox != nil { track(pic) } else {
                let id = cut.items.last { model.selection.contains($0.id) && !$0.isSound }?.id ?? cut.segments.last { model.selection.contains($0.id) }?.id
                Color.clear.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { d in move(d, pic, cut) }.onEnded { _ in from = nil; model.endLive() })
                if let id, let b = Swatch.box(id, cut, model.project, at: clock.time) {
                    // Footage often reaches past the frame. Keep the handles where they can be seen.
                    let whole = place(b.rect, pic), seen = whole.intersection(pic.insetBy(dx: 7, dy: 7)), r = b.rotation == 0 && !seen.isEmpty ? seen : whole
                    ZStack {
                        Rectangle().strokeBorder(Theme.onPicture.ui, lineWidth: 1.5).allowsHitTesting(false)
                        ForEach(0..<4, id: \.self) { i in
                            Circle().fill(Theme.onClip.ui).overlay(Circle().strokeBorder(Theme.onPicture.ui, lineWidth: 1.5)).frame(width: 11, height: 11).padding(7).contentShape(Rectangle())
                                .position(x: i % 2 == 0 ? 0 : r.width, y: i < 2 ? 0 : r.height)
                                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("preview")).onChanged { resize($0, id, r, cut) }.onEnded { _ in from = nil; model.endLive() })
                        }
                    }.frame(width: r.width, height: r.height).rotationEffect(.degrees(b.rotation)).position(x: r.midX, y: r.midY)
                }
                }
            }
        }.coordinateSpace(name: "preview").clipped()
    }

    /// The dashed box people put over what a title should follow.
    @ViewBuilder private func track(_ pic: CGRect) -> some View {
        if let b = model.trackBox {
            let r = place(b, pic)
            ZStack {
                Rectangle().fill(.black.opacity(0.35)).mask { Rectangle().overlay { Rectangle().frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY).blendMode(.destinationOut) }.compositingGroup() }.allowsHitTesting(false)
                Rectangle().fill(.white.opacity(0.001)).overlay(Rectangle().strokeBorder(Theme.onPicture.ui, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))).frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY)
                    .gesture(DragGesture(coordinateSpace: .named("preview")).onChanged { d in
                        let f = boxFrom ?? b; boxFrom = f
                        model.trackBox = CGRect(x: min(max(0, f.minX + d.translation.width / pic.width), 1 - f.width), y: min(max(0, f.minY - d.translation.height / pic.height), 1 - f.height), width: f.width, height: f.height)
                    }.onEnded { _ in boxFrom = nil })
                Circle().fill(Theme.onPicture.ui).frame(width: 13, height: 13).padding(8).contentShape(Rectangle()).position(x: r.maxX, y: r.maxY)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("preview")).onChanged { d in
                        let f = boxFrom ?? b; boxFrom = f
                        let w = min(max(0.03, f.width + d.translation.width / pic.width), 1 - f.minX), h = min(max(0.03, f.height + d.translation.height / pic.height), f.maxY)
                        model.trackBox = CGRect(x: f.minX, y: f.maxY - h, width: w, height: h)
                    }.onEnded { _ in boxFrom = nil })
            }
        }
    }
    private func place(_ b: CGRect, _ pic: CGRect) -> CGRect { CGRect(x: pic.minX + b.minX * pic.width, y: pic.maxY - b.maxY * pic.height, width: b.width * pic.width, height: b.height * pic.height) }
    private func look(_ id: UUID, _ c: Cut) -> Look? { c.items.first { $0.id == id }?.look ?? c.segments.first { $0.id == id }?.look }
    private func begin(_ id: UUID, _ c: Cut) -> Double { c.items.first { $0.id == id }?.at ?? c.placed.first { $0.segment.id == id }?.at ?? 0 }
    private func set(_ id: UUID, _ name: String, _ f: @escaping (inout Look) -> Void) {
        model.live(name) { c in if let i = c.items.firstIndex(where: { $0.id == id }) { f(&c.items[i].look) } else if let i = c.segments.firstIndex(where: { $0.id == id }) { f(&c.segments[i].look) } }
    }
    private func put(_ l: inout Look, _ p: Param, _ v: Double, _ at: Double) { if l.keys[p] == nil { l[p] = v } else { l.setKey(p, at: at, v) } }

    private func move(_ d: DragGesture.Value, _ pic: CGRect, _ cut: Cut) {
        if from == nil {
            // Topmost thing under the pointer. The selected main clip can be dragged too, but isn't picked up by accident.
            let t = clock.time, hit = cut.items.filter { !$0.isSound }.sorted { ($0.lane, $0.at) > ($1.lane, $1.at) }.first { Swatch.box($0.id, cut, model.project, at: t).map { place($0.rect, pic).insetBy(dx: -4, dy: -4).contains(d.startLocation) } ?? false }?.id
                ?? cut.segments.first { model.selection.contains($0.id) && Swatch.box($0.id, cut, model.project, at: t) != nil }?.id
            guard let hit, let l = look(hit, cut) else { if !model.selection.isEmpty { model.selection = [] }; return }
            if !model.selection.contains(hit) { model.selection = [hit] }
            from = (hit, l, 1); turning = l.model != nil && (Driver.live?.held ?? NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags).contains(.option)
        }
        guard let f = from, hypot(d.translation.width, d.translation.height) > 2 else { return }
        let at = clock.time - begin(f.id, cut)
        if turning {
            let a = f.look.value(.turn, at: at) + d.translation.width / pic.width * 360, b = min(max(f.look.value(.tip, at: at) + d.translation.height / pic.height * 180, -180), 180)
            set(f.id, "Turn model") { put(&$0, .turn, a, at); put(&$0, .tip, b, at) }; return
        }
        var x = f.look.value(.x, at: at) + d.translation.width / pic.width, y = f.look.value(.y, at: at) - d.translation.height / pic.height
        if model.snapping { if abs(x) < 0.012 { x = 0 }; if abs(y) < 0.012 { y = 0 } }
        set(f.id, "Move in frame") { put(&$0, .x, x, at); put(&$0, .y, y, at) }
    }
    private func resize(_ d: DragGesture.Value, _ id: UUID, _ r: CGRect, _ cut: Cut) {
        let c = CGPoint(x: r.midX, y: r.midY)
        if from == nil, let l = look(id, cut) { from = (id, l, max(8, hypot(d.startLocation.x - c.x, d.startLocation.y - c.y))) }
        guard let f = from else { return }
        let at = clock.time - begin(id, cut), k = hypot(d.location.x - c.x, d.location.y - c.y) / f.size
        set(id, "Resize") { put(&$0, .scale, f.look.value(.scale, at: at) * k, at) }
    }
}
