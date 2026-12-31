import ManiaicCore
import SwiftUI

/// Templates, or elements: pictures that play when they're pointed at, and go in at the playhead when pressed.
struct GraphicsTab: View {
    @ObservedObject var model: AppModel
    @ObservedObject var thumbs: ThumbStore
    let elements: Bool, query: String
    @ViewState private var group: String?
    private var groups: [Design.Group] { Design.Group.allCases.filter { $0.isElement == elements } }
    /// The person's own pictures, so a template shows what it will really look like.
    private var photos: [(String, CGImage)] { elements ? [] : model.project.pictures(12).compactMap { id in guard let c = model.project.clip(id), let i = thumbs.image(id, at: c.isImage ? 0 : c.duration * 0.4) else { return nil }; return ("small \(id)", i) } }
    var body: some View {
        let found = groups.flatMap(\.designs).filter { finds(query, $0.title, $0.plan.also, $0.plan.group.rawValue) && (group == nil || !query.isEmpty || $0.plan.group.rawValue == group) }, mine = photos, tag = mine.map(\.0).joined()
        VStack(alignment: .leading, spacing: 14) {
            Text(elements ? "Goes in at the playhead. Drag it on the picture to place it." : "Goes in at the playhead with your photos and footage. Change its words in Adjust.").font(.system(size: 12)).foregroundStyle(Theme.faint.ui).fixedSize(horizontal: false, vertical: true)
            if query.isEmpty { Chips(all: groups.map(\.rawValue), pick: $group, inset: 0) }
            if found.isEmpty { nothing(query) }
            ForEach(groups.filter { g in found.contains { $0.plan.group == g } }, id: \.self) { g in
                Heading(g.rawValue)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: elements && g != .backdrops ? 3 : 2), spacing: 12) {
                    ForEach(found.filter { $0.plan.group == g }, id: \.self) { d in
                        let shown = d.plan.photos > 0 ? mine : [], g: Graphic = { var g = Graphic(d); model.brand?.style(&g); return g }()
                        LiveTile(title: d.title, help: "Add at the playhead", key: "g \(d.rawValue) \(d.plan.photos > 0 ? tag : "") \(g.colours.joined()) \(g.font ?? "")", rest: d.rest, run: d.plan.seconds, go: { model.add(d) }) { t in Swatch.graphic(g, t, photos: shown) }
                    }
                }
            }
        }
    }
}

private extension Design { var rest: Double { switch self { case .countdown: 0.1; case .ticker, .slam: 0.45; case .timeline, .chat, .checklist: 0.85; default: 0.6 } } }

/// What a design says, shows and looks like.
struct GraphicEditor: View {
    @ObservedObject var model: AppModel
    let id: UUID, g: Graphic
    private func set(_ n: String, live: Bool = false, _ f: @escaping (inout Graphic) -> Void) {
        let change: (inout Cut) -> Void = { c in if let i = c.items.firstIndex(where: { $0.id == id }), var t = c.items[i].graphic { f(&t); c.items[i].graphic = t } }
        if live { model.live(n, change) } else { model.edit(n, change) }
    }
    var body: some View {
        let plan = g.design.plan
        Fold(title: plan.title, open: true) {
            ForEach(Array(plan.words.enumerated()), id: \.offset) { n, w in
                let lines = w.1.contains("\n") || w.0.contains("one on a line") || w.1.count > 24, now = g.words.indices.contains(n) ? g.words[n] : ""
                VStack(alignment: .leading, spacing: 5) {
                    Text(w.0).font(.system(size: 12)).foregroundStyle(Theme.second.ui).fixedSize(horizontal: false, vertical: true)
                    let says = Binding(get: { now }, set: { v in if v != now { set("Words", live: true) { if $0.words.indices.contains(n) { $0.words[n] = String(v.prefix(600)) } } } })
                    if lines { TextEditor(text: says).font(.system(size: 14)).scrollContentBackground(.hidden).padding(6).frame(height: 84).background(Theme.raised.ui, in: RoundedRectangle(cornerRadius: 7)).accessibilityLabel(w.0) }
                    else { TextField("", text: says).textFieldStyle(.plain).font(.system(size: 14)).padding(8).background(Theme.raised.ui, in: RoundedRectangle(cornerRadius: 7)).accessibilityLabel(w.0) }
                }
            }.task(id: g.words) { try? await Task.sleep(for: .seconds(1)); if !Task.isCancelled { model.endTyping() } }
            if plan.photos > 0 { photos(plan.photos) }
            HStack(spacing: 8) {
                if !plan.words.isEmpty { Menu(g.font ?? "Its own font") { Button("Its own font") { set("Font") { $0.font = nil } }; Divider(); ForEach(TitleText.fonts, id: \.self) { f in Button(f) { set("Font") { $0.font = f } } } }.menuStyle(.button).controlSize(.small).fixedSize() }
                Menu("Swap for") { ForEach(plan.group.designs.filter { $0 != g.design }, id: \.self) { d in Button(d.title) { let all = model.project.pictures(d.plan.photos); set("Swap design") { $0.become(d); if d.plan.photos > 0, ($0.photos ?? []).isEmpty { $0.photos = all } } } } }.menuStyle(.button).controlSize(.small).fixedSize()
                Spacer(minLength: 0)
            }
            if !g.colours.isEmpty {
                HStack(spacing: 10) {
                    Text("Colours").font(.system(size: 12)).foregroundStyle(Theme.second.ui)
                    ForEach(Array(g.colours.enumerated()), id: \.offset) { n, h in Swatches(title: "", hex: h) { v in set("Colour") { if $0.colours.indices.contains(n) { $0.colours[n] = v } } } }
                    if g.colours != plan.colours { Button("Reset") { set("Colours") { $0.colours = plan.colours } }.controlSize(.small) }
                }
            }
            SliderRow(title: "Pace", value: g.pace ?? 1, range: 0.4...2.5, neutral: 1, text: { "\(Int(($0 * 100).rounded()))%" }, set: { v in set("Pace", live: true) { $0.pace = abs(v - 1) < 0.01 ? nil : v } }, done: model.endLive)
        }
    }
    @ViewBuilder private func photos(_ most: Int) -> some View {
        let all = model.project.pictures(60), now = g.photos ?? []
        VStack(alignment: .leading, spacing: 6) {
            Text(all.isEmpty ? "Add photos or footage to the project and they can go in here." : most == 1 ? "Photo" : "Photos, in the order you press them. Up to \(max(most, 12)).").font(.system(size: 12)).foregroundStyle(Theme.second.ui).fixedSize(horizontal: false, vertical: true)
            if !all.isEmpty {
                ScrollView(.horizontal) { HStack(spacing: 6) { ForEach(all, id: \.self) { i in
                    let c = model.project.clip(i), at = now.firstIndex(of: i)
                    Button { set("Photos") { var p = $0.photos ?? []; if let k = p.firstIndex(of: i) { p.remove(at: k) } else if most == 1 { p = [i] } else if p.count < max(most, 12) { p.append(i) }; $0.photos = p } } label: {
                        ZStack(alignment: .topTrailing) {
                            Theme.base.ui; if let t = model.thumbs.image(i, at: c?.isImage == true ? 0 : (c?.duration ?? 0) * 0.4) { Color.clear.overlay { Image(decorative: t, scale: 1).resizable().scaledToFill() } }
                            if let at { Text("\(at + 1)").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.base.ui).frame(width: 17, height: 17).background(Theme.accent.ui, in: Circle()).padding(3) }
                        }.frame(width: 66, height: 46).clipShape(RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder((at != nil ? Theme.accent : Theme.hairline).ui, lineWidth: at != nil ? 2 : 1))
                    }.buttonStyle(.plain).help(c?.name ?? "").accessibilityLabel(c?.name ?? "Photo").accessibilityAddTraits(at != nil ? .isSelected : [])
                } } }.scrollIndicators(.never)
            }
        }
    }
}
