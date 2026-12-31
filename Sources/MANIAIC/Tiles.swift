import SwiftUI
import ManiaicCore

/// A tile showing an effect or transition on the person's own footage. It moves while the pointer is on it.
struct LiveTile: View {
    let title: String; var on = false; var help = ""
    /// Says when the still picture has to be drawn again.
    let key: String
    /// The moment shown when nothing moves, 0 to 1.
    var rest = 0.35
    /// How long one run through takes while it's pointed at.
    var run = 1.2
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
            if over { SwiftUI.TimelineView(.animation(minimumInterval: 1 / 24)) { c in shown(picture(Self.phase(c.date.timeIntervalSince(since), run))) } } else { shown(still) }
        }.onHover { over = $0; since = Date() }
    }
    /// Runs through in a second and a bit, with a rest at each end.
    static func phase(_ t: Double, _ run: Double = 1.2) -> Double { min(1, max(0, (t.truncatingRemainder(dividingBy: run + 0.7) - 0.2) / run)) }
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
    enum Page: String, CaseIterable { case lines = "Lines", look = "Style", check = "Check" }
    @ViewState private var page = Page.lines
    var body: some View {
        PanelTitle("Captions") { Toggle("", isOn: Binding(get: { model.cut?.captions.on == true }, set: { v in model.edit("Captions") { $0.captions.on = v } })).toggleStyle(.switch).controlSize(.mini).labelsHidden().disabled(model.cut == nil).accessibilityLabel("Show captions") }
        Tabs(pick: $page).padding(.horizontal, 14).padding(.bottom, 10)
        if page == .lines { CaptionsPanel(model: model, clock: model.clock) } else if page == .check { WordCheck(model: model) } else {
            ScrollView { CaptionLook(model: model).frame(maxWidth: .infinity).padding(.horizontal, 14).padding(.top, 2).padding(.bottom, 18) }.scrollIndicators(.never)
        }
    }
}

/// Words the transcript may have wrong, put right in one place.
struct WordCheck: View {
    @ObservedObject var model: AppModel
    @ViewState private var found: [Doubt]?
    private var key: Int { var h = Hasher(); h.combine(model.cut?.segments); h.combine(model.project.knownWords); for c in model.project.clips { h.combine(c.words) }; return h.finalize() }
    var body: some View {
        let l = found ?? []
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if model.sentences.isEmpty { note("The words spoken in this cut are checked here.") }
                else if found == nil { ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 40) }
                else if l.isEmpty { VStack(spacing: 8) { Image(systemName: "checkmark.circle").font(.system(size: 26, weight: .light)).foregroundStyle(Theme.second.ui); Text("No words look wrong").font(.system(size: 13, weight: .semibold)); note("Anything not in the dictionary, or hard to hear, would be listed here.").multilineTextAlignment(.center) }.frame(maxWidth: .infinity).padding(.top, 40) }
                else {
                    note("\(l.count) word\(l.count == 1 ? "" : "s") to look at. Changing one changes it everywhere it's said. The sound stays the same.")
                    LazyVStack(spacing: 10) { ForEach(l) { DoubtRow(model: model, d: $0) } }
                }
            }.padding(.horizontal, 14).padding(.top, 2).padding(.bottom, 18)
        }.scrollIndicators(.never).task(id: key) { guard let c = model.cut else { return }; let d = await CaptionMaker.doubts(c, model.project); if !Task.isCancelled { found = d } }
    }
    private func note(_ t: String) -> some View { Text(t).font(.system(size: 12)).foregroundStyle(Theme.faint.ui).fixedSize(horizontal: false, vertical: true) }
}

private struct DoubtRow: View {
    @ObservedObject var model: AppModel
    let d: Doubt
    @ViewState private var text = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { model.seek(max(0, d.time - 0.4)) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack { Text(clock(d.time, tenths: true)).foregroundStyle(Theme.wave.ui); Spacer(); if d.count > 1 { Text("\(d.count) times").foregroundStyle(Theme.faint.ui) } }.font(.system(size: 11).monospacedDigit())
                    (Text(d.before + " ").foregroundStyle(Theme.second.ui) + Text(d.text).foregroundStyle(Theme.accent.ui).fontWeight(.semibold) + Text(" " + d.after).foregroundStyle(Theme.second.ui)).font(.system(size: 13)).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Go to where it's said")
            if !d.guesses.isEmpty { HStack(spacing: 6) { ForEach(d.guesses, id: \.self) { g in Button(g) { fix(g) }.controlSize(.small).lineLimit(1) } } }
            HStack(spacing: 6) {
                TextField("Type it right", text: $text).textFieldStyle(.roundedBorder).font(.system(size: 12)).onSubmit { fix(text) }
                Button("Change") { fix(text) }.controlSize(.small).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("It's right") { model.knowWord(d.text) }.controlSize(.small).help("Stop listing this word in this project")
            }
        }.padding(10).background(Theme.raised.ui, in: RoundedRectangle(cornerRadius: 10))
    }
    private func fix(_ t: String) {
        let t = t.trimmingCharacters(in: .whitespaces); guard !t.isEmpty else { return }
        let n = model.replaceWords(d.text, with: t); model.banner = .init(text: "Changed “\(d.text)” to “\(t)”\(n > 1 ? " in \(n) places" : "").", action: "Undo") { [weak model] in model?.undo() }
    }
}
