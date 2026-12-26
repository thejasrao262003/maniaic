import AVFoundation
import SwiftUI
import DirectorCore

/// Three wheels: pull toward a colour, and lift or lower with the slider underneath.
struct WheelsEditor: View {
    let grade: Grade, set: (String, Grade) -> Void
    var done: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            wheel("Shadows", \.shadows); wheel("Middle", \.mids); wheel("Highlights", \.highlights)
        }
    }
    private func wheel(_ t: String, _ k: WritableKeyPath<Grade, Grade.Wheel>) -> some View {
        let w = grade[keyPath: k]
        return VStack(spacing: 7) {
            GeometryReader { g in
                let r = min(g.size.width, g.size.height) / 2, c = CGPoint(x: g.size.width / 2, y: r)
                ZStack {
                    Circle().fill(AngularGradient(colors: (0...12).map { Color(hue: 1 - Double($0) / 12, saturation: 0.75, brightness: 0.8) }, center: .center)).overlay(Circle().fill(RadialGradient(colors: [Theme.card.ui, Theme.card.ui.opacity(0.35)], center: .center, startRadius: 0, endRadius: r))).frame(width: r * 2, height: r * 2).position(c)
                    Circle().fill(Theme.text.ui).overlay(Circle().strokeBorder(Theme.base.ui, lineWidth: 1.5)).frame(width: 11, height: 11).position(x: c.x + w.x * r * 0.88, y: c.y - w.y * r * 0.88)
                }.contentShape(Circle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                        var x = (d.location.x - c.x) / (r * 0.88), y = (c.y - d.location.y) / (r * 0.88); let l = hypot(x, y); if l > 1 { x /= l; y /= l }; if l < 0.05 { x = 0; y = 0 }
                        var n = grade; n[keyPath: k] = .init(x: x, y: y, level: w.level); set("Colour wheels", n)
                    }.onEnded { _ in done() })
                    .simultaneousGesture(TapGesture(count: 2).onEnded { var n = grade; n[keyPath: k] = .init(); set("Colour wheels", n); done() })
            }.aspectRatio(1, contentMode: .fit).help("Double-click to reset").accessibilityLabel("\(t) colour")
            Slider(value: Binding(get: { w.level }, set: { v in var n = grade; n[keyPath: k] = .init(x: w.x, y: w.y, level: abs(v) < 0.02 ? 0 : v); set("Colour wheels", n) }), in: -1...1, onEditingChanged: { if !$0 { done() } }).controlSize(.mini).tint(Theme.second.ui).accessibilityLabel("\(t) brightness")
            Text(t).font(.system(size: 11)).foregroundStyle((w == .init() ? Theme.second : Theme.text).ui)
        }
    }
}

/// Click to add a point, drag to shape, double-click a point to remove it.
struct CurvesEditor: View {
    let grade: Grade, set: (String, Grade) -> Void
    var done: () -> Void
    @ViewState private var which = Grade.Curve.all
    @ViewState private var held: Int?
    private func color(_ c: Grade.Curve) -> Color { switch c { case .all: Theme.text.ui; case .red: Color(red: 1, green: 0.42, blue: 0.4); case .green: Color(red: 0.4, green: 0.85, blue: 0.5); case .blue: Color(red: 0.45, green: 0.65, blue: 1) } }
    private var points: [Grade.Point] { grade.curves[which] ?? [.init(0, 0), .init(1, 1)] }
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                ForEach(Grade.Curve.allCases, id: \.self) { c in Button { which = c } label: { Text(c == .all ? "All" : c.rawValue.capitalized).foregroundStyle(which == c ? color(c) : Theme.faint.ui).fontWeight(which == c ? .semibold : .regular) }.buttonStyle(.plain).accessibilityAddTraits(which == c ? .isSelected : []) }
                Spacer(); if grade.curves[which] != nil { Button("Reset") { var n = grade; n.curves[which] = nil; set("Curves", n); done() }.buttonStyle(.plain).foregroundStyle(Theme.wave.ui) }
            }
            GeometryReader { g in
                let s = g.size
                Canvas { c, s in
                    for i in 1..<4 { let k = Double(i) / 4; c.stroke(Path { $0.move(to: CGPoint(x: s.width * k, y: 0)); $0.addLine(to: CGPoint(x: s.width * k, y: s.height)); $0.move(to: CGPoint(x: 0, y: s.height * k)); $0.addLine(to: CGPoint(x: s.width, y: s.height * k)) }, with: .color(Theme.hairline.ui)) }
                    for k in Grade.Curve.allCases where k == which || grade.curves[k] != nil {
                        c.stroke(Path { p in for i in 0...80 { let x = Double(i) / 80, q = CGPoint(x: x * s.width, y: (1 - min(max(grade.curve(k, x), 0), 1)) * s.height); i == 0 ? p.move(to: q) : p.addLine(to: q) } }, with: .color(color(k).opacity(k == which ? 1 : 0.35)), lineWidth: k == which ? 2 : 1)
                    }
                    for p in points { let r = CGRect(x: min(max(p.x * s.width, 5), s.width - 5) - 4.5, y: min(max((1 - p.y) * s.height, 5), s.height - 5) - 4.5, width: 9, height: 9); c.fill(Path(ellipseIn: r), with: .color(color(which))); c.stroke(Path(ellipseIn: r), with: .color(Theme.base.ui)) }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                    let x = min(max(d.location.x / s.width, 0), 1), y = 1 - min(max(d.location.y / s.height, 0), 1)
                    var p = points
                    if held == nil {
                        if let i = p.indices.min(by: { far(p[$0], d.location, s) < far(p[$1], d.location, s) }), far(p[i], d.location, s) < 14 { held = i }
                        else { let i = p.firstIndex { $0.x > x } ?? p.count; p.insert(.init(x, y), at: i); held = i }
                    }
                    guard let h = held, p.indices.contains(h) else { return }
                    let lo = h > 0 ? p[h - 1].x + 0.02 : 0, hi = h < p.count - 1 ? p[h + 1].x - 0.02 : 1
                    p[h] = .init(h == 0 && p[h].x == 0 ? 0 : h == p.count - 1 && p[h].x == 1 ? 1 : min(max(x, lo), hi), y); write(p)
                }.onEnded { _ in held = nil; done() })
                .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { t in
                    var p = points; guard let i = p.indices.min(by: { far(p[$0], t.location, s) < far(p[$1], t.location, s) }), far(p[i], t.location, s) < 14, i > 0, i < p.count - 1 else { return }
                    p.remove(at: i); write(p); done()
                })
            }.frame(height: 170).background(Theme.base.ui, in: RoundedRectangle(cornerRadius: 6)).accessibilityLabel("Curve")
            Text("Click the line to add a point. Double-click a point to remove it.").font(.system(size: 11)).foregroundStyle(Theme.faint.ui)
        }
    }
    private func far(_ p: Grade.Point, _ l: CGPoint, _ s: CGSize) -> Double { hypot(p.x * s.width - l.x, (1 - p.y) * s.height - l.y) }
    private func write(_ p: [Grade.Point]) { var n = grade; n.curves[which] = p == [.init(0, 0), .init(1, 1)] ? nil : p; set("Curves", n) }
}

/// Measures the frame the player is showing, five times a second.
struct Scopes: View {
    let model: AppModel
    @ViewState private var kind = Scope.waveform
    @ViewState private var image: CGImage?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("", selection: $kind) { ForEach(Scope.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.labelsHidden().controlSize(.small).accessibilityLabel("Scope")
            ZStack { Theme.base.ui; if let image { Image(decorative: image, scale: 1).resizable().interpolation(.medium) } }.aspectRatio(kind == .vector ? 1 : 1.6, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 6)).accessibilityLabel(kind.rawValue)
        }
        .task(id: kind) {
            var out: AVPlayerItemVideoOutput?, on: AVPlayerItem?, k = kind, last = CMTime.invalid, comp: ObjectIdentifier?
            defer { if let out { on?.remove(out) } }
            while !Task.isCancelled {
                if let i = model.player.currentItem {
                    if i !== on { if let out { on?.remove(out) }; let o = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]); i.add(o); out = o; on = i; last = .invalid }
                    let t = i.currentTime(), c = i.videoComposition.map { ObjectIdentifier($0) }
                    if let out, t != last || c != comp, let b = out.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) { last = t; comp = c; k = kind; let s = k; image = await Task.detached(priority: .utility) { Holder(b) }.value.draw(s) }
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }
    private struct Holder: @unchecked Sendable { let b: CVPixelBuffer; init(_ b: CVPixelBuffer) { self.b = b }; func draw(_ s: Scope) async -> CGImage? { await Task.detached(priority: .utility) { s.draw(b) }.value } }
}
