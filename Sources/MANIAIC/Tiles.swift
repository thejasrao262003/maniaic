import SwiftUI
import ManiaicCore

/// A tile showing an effect or transition on the person's own footage. It moves while the pointer is on it.
struct LiveTile: View {
    let title: String; var on = false; var help = ""
    /// Says when the still picture has to be drawn again.
    let key: String
    /// The moment shown when nothing moves, 0 to 1.
    var rest = 0.35
    let go: () -> Void
    let picture: (Double) -> CGImage?
    @ViewState private var over = false
    @ViewState private var since = Date()
    private static let stills: NSCache<NSString, CGImage> = { let c = NSCache<NSString, CGImage>(); c.countLimit = 300; return c }()
    private var still: CGImage? {
        let k = "\(key) \(rest)" as NSString; if let i = Self.stills.object(forKey: k) { return i }
        guard let i = picture(rest) else { return nil }; Self.stills.setObject(i, forKey: k); return i
    }
    var body: some View {
        Tile(title: title, on: on, help: help, go: go) {
            if over { SwiftUI.TimelineView(.animation(minimumInterval: 1 / 24)) { c in shown(picture(Self.phase(c.date.timeIntervalSince(since)))) } } else { shown(still) }
        }.onHover { over = $0; since = Date() }
    }
    /// Runs through in a second and a bit, with a rest at each end.
    static func phase(_ t: Double) -> Double { min(1, max(0, (t.truncatingRemainder(dividingBy: 1.9) - 0.2) / 1.2)) }
    @ViewBuilder private func shown(_ i: CGImage?) -> some View { if let i { Image(decorative: i, scale: 1).resizable().scaledToFill() } else { Image(systemName: "photo").foregroundStyle(Theme.faint.ui) } }
}

/// Narrows a long list to one group.
struct Chips: View {
    let all: [String]; @Binding var pick: String?; var inset = 14.0
    var body: some View { ScrollView(.horizontal) { HStack(spacing: 6) { chip("All", nil); ForEach(all, id: \.self) { chip($0, $0) } }.padding(.horizontal, inset) }.scrollIndicators(.never) }
    private func chip(_ t: String, _ g: String?) -> some View {
        Button { pick = g } label: { Text(t).font(.system(size: 12, weight: .medium)).foregroundStyle((pick == g ? Theme.text : Theme.second).ui).padding(.horizontal, 10).frame(height: 26).background((pick == g ? Theme.hover : Theme.raised).ui, in: Capsule()).contentShape(Capsule()) }.buttonStyle(.plain).accessibilityAddTraits(pick == g ? .isSelected : [])
    }
}

/// Caption lines, and how they look.
struct CaptionsBrowser: View {
    @ObservedObject var model: AppModel
    enum Page: String, CaseIterable { case lines = "Lines", look = "Style" }
    @ViewState private var page = Page.lines
    var body: some View {
        PanelTitle("Captions") { Toggle("", isOn: Binding(get: { model.cut?.captions.on == true }, set: { v in model.edit("Captions") { $0.captions.on = v } })).toggleStyle(.switch).controlSize(.mini).labelsHidden().disabled(model.cut == nil).accessibilityLabel("Show captions") }
        Tabs(pick: $page).padding(.horizontal, 14).padding(.bottom, 10)
        if page == .lines { CaptionsPanel(model: model, clock: model.clock) } else {
            ScrollView { CaptionLook(model: model).frame(maxWidth: .infinity).padding(.horizontal, 14).padding(.top, 2).padding(.bottom, 18) }.scrollIndicators(.never)
        }
    }
}
