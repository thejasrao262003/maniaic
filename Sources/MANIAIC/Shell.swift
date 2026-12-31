import SwiftUI
import ManiaicCore

/// The strip of icons down the left side. Each opens its panel; the lit one folds it away.
struct Rail: View {
    @ObservedObject var model: AppModel
    static let width = 76.0
    var body: some View {
        VStack(spacing: 2) {
            ForEach(AppModel.Browser.allCases, id: \.self) { b in
                let on = model.browser == b && model.showBrowser
                Button { if on { model.showBrowser = false } else { model.browser = b } } label: { RailLabel(icon: b.icon, title: b.rawValue, on: on) }
                    .buttonStyle(.plain).help(on ? "Hide \(b.rawValue)" : b.about).accessibilityLabel(b.rawValue).accessibilityAddTraits(on ? .isSelected : [])
            }
            Spacer(minLength: 0)
            SettingsLink { RailLabel(icon: "gearshape", title: "Settings", on: false) }.buttonStyle(.plain).help("Settings (⌘,)").accessibilityLabel("Settings")
        }.frame(width: Self.width)
    }
}

private struct RailLabel: View {
    let icon: String, title: String, on: Bool
    @ViewState private var over = false
    var body: some View {
        VStack(spacing: 4) { Image(systemName: icon).font(.system(size: 17)).frame(height: 20); Text(title).font(.system(size: 10.5, weight: .medium)).lineLimit(1).fixedSize() }
            .foregroundStyle((on ? Theme.accent : over ? Theme.text : Theme.second).ui).frame(width: 64, height: 48)
            .background((on ? Theme.raised.ui : over ? Theme.card.ui : .clear), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle()).onHover { over = $0 }
    }
}

extension AppModel.Browser {
    var about: String {
        switch self {
        case .script: "Edit by editing the words"
        case .media: "Your recordings, pictures, 3D models and sounds"
        case .captions: "Caption lines and how they look"
        case .text: "Titles"
        case .templates: "Moving designs with your words and photos"
        case .elements: "Shapes, arrows, stickers and backdrops"
        case .effects: "Filters and effects"
        case .transitions: "Ways from one clip to the next"
        case .audio: "Voice, music, sounds and loudness"
        }
    }
}

/// The frame's shape, always in sight at the top.
struct ShapePicker: View {
    @ObservedObject var model: AppModel
    var body: some View {
        if let c = model.cut {
            Menu {
                ForEach(Frame.Shape.allCases, id: \.self) { s in Button { let p = model.project; model.edit("Frame shape") { $0.reshape(s, p) } } label: { if s == c.canvas.shape { Label(s.long, systemImage: "checkmark") } else { Text(s.long) } } }
                if c.canvas.shape != .source { Divider(); Toggle("Follow the speaker's face", isOn: Binding(get: { c.canvas.followFace }, set: { v in model.edit("Follow face") { $0.canvas.followFace = v } })) }
            } label: {
                let r = c.canvas.shape.ratio ?? 16.0 / 9
                HStack(spacing: 7) {
                    RoundedRectangle(cornerRadius: 2).strokeBorder(Theme.text.ui, lineWidth: 1.4).frame(width: r >= 1 ? 15 : 14 * r, height: r >= 1 ? 15 / r : 14).frame(width: 15)
                    Text(c.canvas.shape == .source ? "Original" : c.canvas.shape.rawValue)
                }
            }.menuStyle(.button).buttonStyle(PillButton()).menuIndicator(.hidden).fixedSize().help("Frame shape").accessibilityLabel("Frame shape")
        }
    }
}

extension Frame.Shape {
    var long: String { switch self { case .source: "Original, as filmed"; case .wide: "16:9, YouTube"; case .tall: "9:16, Shorts, Reels, TikTok"; case .square: "1:1, square"; case .portrait: "4:5, feed post" } }
}

/// The picture and what's drawn on it, larger than the space it's in when someone looks closer. Two fingers move it around.
struct Closer<C: View>: View {
    @ObservedObject var model: AppModel
    @ViewBuilder var content: C
    @ViewState private var over = false
    @ViewState private var watch: Any?
    @ViewState private var room = CGSize.zero
    var body: some View {
        ZStack { content }.scaleEffect(model.viewZoom).offset(model.viewShift).clipped()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { room = $0; model.viewShift = held(model.viewShift) }
            .onHover { over = $0 }
            .onAppear { watch = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { e in take(e) ? nil : e } }
            .onDisappear { if let watch { NSEvent.removeMonitor(watch) }; watch = nil }
            .onChange(of: model.viewZoom) { model.viewShift = held(model.viewShift) }
    }
    private func held(_ s: CGSize) -> CGSize {
        let x = room.width * max(0, model.viewZoom - 1) / 2, y = room.height * max(0, model.viewZoom - 1) / 2
        return CGSize(width: min(max(s.width, -x), x), height: min(max(s.height, -y), y))
    }
    private func take(_ e: NSEvent) -> Bool {
        guard over, model.cut != nil else { return false }
        if e.type == .magnify { model.viewZoom = min(8, max(1, model.viewZoom * (1 + e.magnification))); return true }
        if e.modifierFlags.contains(.command) { model.viewZoom = min(8, max(1, model.viewZoom * (1 + e.scrollingDeltaY * 0.01))); return true }
        guard model.viewZoom > 1 else { return false }
        let k = e.hasPreciseScrollingDeltas ? 1.0 : 10.0
        model.viewShift = held(CGSize(width: model.viewShift.width + e.scrollingDeltaX * k, height: model.viewShift.height + e.scrollingDeltaY * k)); return true
    }
}

struct ZoomPill: View {
    @ObservedObject var model: AppModel
    private var z: Double { model.viewZoom }
    var body: some View {
        HStack(spacing: 0) {
            Button { model.viewZoom = z / 1.5 < 1.05 ? 1 : z / 1.5 } label: { Image(systemName: "minus").frame(width: 30, height: 28).contentShape(Rectangle()) }.disabled(z <= 1).help("Zoom out").accessibilityLabel("Zoom the preview out")
            Menu(z <= 1 ? "Fit" : String(format: z == z.rounded() ? "%.0f×" : "%.1f×", z)) { Button("Fit") { model.viewZoom = 1 }; ForEach([1.5, 2, 4, 8], id: \.self) { v in Button(String(format: v == 1.5 ? "%.1f×" : "%.0f×", v)) { model.viewZoom = v } } }
                .menuStyle(.button).menuIndicator(.hidden).fixedSize().frame(minWidth: 30).help("How close the preview is. Pinch, or hold ⌘ and scroll.").accessibilityLabel("Preview zoom")
            Button { model.viewZoom = min(8, z * 1.5) } label: { Image(systemName: "plus").frame(width: 30, height: 28).contentShape(Rectangle()) }.disabled(z >= 8).help("Zoom in").accessibilityLabel("Zoom the preview in")
        }.buttonStyle(.plain).font(.system(size: 12, weight: .medium)).background(Theme.card.ui.opacity(0.88), in: Capsule()).overlay(Capsule().strokeBorder(Theme.hairline.ui))
    }
}
