import SwiftUI
import ManiaicCore

/// Equal-width tabs used by the side panels.
struct Tabs<T: RawRepresentable & CaseIterable & Hashable>: View where T.RawValue == String, T.AllCases: RandomAccessCollection {
    @Binding var pick: T
    var body: some View {
        HStack(spacing: 2) {
            ForEach(T.allCases, id: \.self) { t in
                Button { pick = t } label: {
                    Text(t.rawValue).font(.system(size: 12, weight: .medium)).foregroundStyle((pick == t ? Theme.text : Theme.second).ui).frame(maxWidth: .infinity).frame(height: 26)
                        .background(pick == t ? Theme.hover.ui : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous)).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(pick == t ? .isSelected : [])
            }
        }.padding(2).background(Theme.base.ui.opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct Heading: View { let t: String; init(_ t: String) { self.t = t }; var body: some View { Text(t).font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading) } }

/// A card people click to apply something.
struct Tile<C: View>: View {
    let title: String; var on = false; var help = ""; let go: () -> Void
    @ViewBuilder var art: C
    @ViewState private var over = false
    var body: some View {
        Button(action: go) {
            VStack(spacing: 5) {
                // As an overlay, so wide pictures can't stretch the panel.
                Color.clear.frame(height: 52).overlay { art }.background(Theme.base.ui).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder((on ? Theme.accent : over ? Theme.second : Theme.hairline).ui, lineWidth: on ? 2 : 1))
                Text(title).font(.system(size: 11)).foregroundStyle((on ? Theme.text : Theme.second).ui).lineLimit(1)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }.help(help).accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct BrowserPanel: View {
    @ObservedObject var model: AppModel
    @ObservedObject var thumbs: ThumbStore
    var body: some View {
        VStack(spacing: 0) {
            Tabs(pick: $model.browser).padding(10)
            ScrollView {
                Group {
                    switch model.browser {
                    case .media: MediaTab(model: model, thumbs: thumbs)
                    case .text: TextTab(model: model)
                    case .effects: EffectsTab(model: model, thumbs: thumbs, clock: model.clock)
                    case .audio: AudioTab(model: model)
                    }
                }.frame(maxWidth: .infinity).padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 16)
            }.scrollIndicators(.never)
        }
    }
}

private let pair = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

private struct MediaTab: View {
    @ObservedObject var model: AppModel
    @ObservedObject var thumbs: ThumbStore
    @ViewState private var query = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.faint.ui)
                TextField("", text: $query, prompt: Text("Search words and pictures").foregroundStyle(Theme.faint.ui)).textFieldStyle(.plain).onSubmit { model.search(query) }.accessibilityLabel("Search words and pictures in your footage")
                if model.hits != nil { Button { model.hits = nil; query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.faint.ui) }.buttonStyle(.plain).accessibilityLabel("Clear search") }
            }.font(.system(size: 12)).padding(.horizontal, 9).frame(height: 28).background(Theme.raised.ui, in: RoundedRectangle(cornerRadius: 7))
            if let h = model.hits { results(h) } else { library }
        }
    }
    @ViewBuilder private func results(_ h: [Finder.Hit]) -> some View {
        if h.isEmpty { Text("Nothing matches. Try one plain word, like “rocket” or “beach”.").font(.system(size: 12)).foregroundStyle(Theme.second.ui).fixedSize(horizontal: false, vertical: true) }
        ForEach(h) { x in
            Moment(thumbs: thumbs, clip: x.clip, time: x.span.start, title: x.why == .said || x.why == .written ? "“\(x.text)”" : x.text.prefix(1).uppercased() + x.text.dropFirst(), about: "\(x.why == .said ? "Said" : x.why == .shown ? "Seen" : x.why == .written ? "Written" : "Name") at \(clock(x.span.start))", action: "Add at the playhead", play: { model.audition(x.clip, TimeSpan(x.span.start, x.span.start + min(max(2, x.span.length), 15))) }) { model.use(x) }
        }
    }
    @ViewBuilder private var library: some View {
            section("Recordings", model.project.clips.filter { !$0.extra }, help: "Add a recording and cut it in") { model.addFootage() }
            section("Pictures, 3D, B-roll and sound", model.project.clips.filter { $0.extra && !$0.isSolid }, help: "Add pictures, 3D models, B-roll, music or sound effects") { model.addFootage(extra: true) }
            if let l = model.ideas, !l.isEmpty {
                HStack { Heading("Suggested B-roll"); Button("Hide") { model.ideas = nil }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.wave.ui) }
                ForEach(l) { i in Moment(thumbs: thumbs, clip: i.clip, time: i.from, title: "“\(i.line)”", about: "\(i.because) at \(clock(i.at))", action: "Lay it over those words", play: { model.seek(i.at) }) { model.use(i) } }
            } else if model.cut != nil, !model.sentences.isEmpty, model.project.clips.contains(where: { $0.extra && $0.hasVideo && !$0.isSolid }) { Button("Suggest where B-roll fits") { model.suggestBroll() }.buttonStyle(PillButton()).disabled(model.busy) }
            if !model.project.clips.contains(where: { $0.extra && !$0.isSolid }) { Text("Add logos, screenshots, B-roll or music, then drag them onto the timeline.").font(.system(size: 12)).foregroundStyle(Theme.faint.ui).fixedSize(horizontal: false, vertical: true) }
            ForEach(model.imports) { i in
                VStack(alignment: .leading, spacing: 6) {
                    Text(i.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    if let e = i.error { Text(e).foregroundStyle(Theme.accent.ui).fixedSize(horizontal: false, vertical: true); Button("Dismiss") { model.dismissImport(i.id) }.buttonStyle(PillButton()) }
                    else { ProgressView(value: i.fraction); Text(i.stage).foregroundStyle(Theme.second.ui) }
                }.font(.system(size: 12))
            }
    }
    @ViewBuilder private func section(_ t: String, _ clips: [SourceClip], help: String, add: @escaping () -> Void) -> some View {
        HStack { Heading(t); Button(action: add) { Image(systemName: "plus") }.buttonStyle(IconButton(size: 24)).help(help).accessibilityLabel(help) }
        LazyVGrid(columns: pair, alignment: .leading, spacing: 12) { ForEach(clips) { MediaCell(model: model, thumbs: thumbs, c: $0) } }
    }
}

/// A found moment: its picture, why it matches, and a button to use it.
private struct Moment: View {
    @ObservedObject var thumbs: ThumbStore
    let clip: UUID, time: Double, title: String, about: String, action: String, play: () -> Void, add: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Button(action: play) { Color.black.frame(width: 72, height: 42).overlay { if let i = thumbs.image(clip, at: time) { Image(decorative: i, scale: 1).resizable().scaledToFill() } else { Image(systemName: "waveform").foregroundStyle(Theme.clipTop.ui) } }.clipShape(RoundedRectangle(cornerRadius: 5)) }.buttonStyle(.plain).help("Play it").accessibilityLabel("Play \(title)")
            VStack(alignment: .leading, spacing: 2) { Text(title).lineLimit(2); Text(about).foregroundStyle(Theme.faint.ui).lineLimit(1) }.font(.system(size: 11)).frame(maxWidth: .infinity, alignment: .leading)
            Button(action: add) { Image(systemName: "plus") }.buttonStyle(IconButton(size: 22)).help(action).accessibilityLabel(action)
        }
    }
}

struct MediaCell: View {
    @ObservedObject var model: AppModel
    @ObservedObject var thumbs: ThumbStore
    let c: SourceClip
    @ViewState private var over = false
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Color.black.frame(height: 70).overlay {
                if let i = thumbs.image(c.id, at: c.duration * 0.3) { Image(decorative: i, scale: 1).resizable().aspectRatio(contentMode: c.width >= c.height && !c.isImage ? .fill : .fit) }
                else if !c.hasVideo { Wave(levels: c.levels).padding(.horizontal, 6) }
            }
            .overlay(alignment: .topTrailing) { if over, !model.isMissing(c), model.cut != nil { Button { c.extra ? model.place(c) : model.append(c) } label: { Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.base.ui).frame(width: 22, height: 22).background(Theme.text.ui, in: Circle()) }.buttonStyle(.plain).padding(5).help(c.extra ? "Add at the playhead" : "Add the whole recording to the end").accessibilityLabel("Add \(c.name)") } }
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(c.name).lineLimit(1).truncationMode(.middle).help(c.nest != nil ? "A nested clip. Double-click to work inside it" : c.path + "\nDouble-click to watch it and mark the part to use")
                if model.isMissing(c) { Button("Moved. Locate…") { model.locate(c.id) }.buttonStyle(.plain).foregroundStyle(Theme.accent.ui) }
                else { Text(c.isModel ? "3D model" : c.isImage ? "Picture" : MANIAIC.clock(c.duration) + (c.extra ? "" : c.words.isEmpty ? (c.hasAudio ? ", no speech" : ", no sound") : "")).monospacedDigit().foregroundStyle(Theme.faint.ui) }
            }
        }.font(.system(size: 11)).onHover { over = $0 }
        .onTapGesture(count: 2) { if model.cut != nil { model.watch(c) } }
        .onDrag { NSItemProvider(object: "maniaic-media:\(c.id.uuidString)" as NSString) }
        .contextMenu {
            if c.nest != nil { Button("Open it") { model.openNest(c) } } else { Button("Watch and mark") { model.watch(c) }.disabled(model.cut == nil) }
            Button("Add at the playhead") { model.place(c) }.disabled(model.cut == nil)
            Menu("Add as") { ForEach(Placement.allCases, id: \.self) { p in Button(p.title) { model.place(c, layout: p) } } }.disabled(model.cut == nil || !c.hasVideo)
            Button("Add to the end of the main track") { model.append(c) }.disabled(model.cut == nil || (!c.hasVideo && !c.hasAudio))
            if c.hasVideo, c.hasAudio { Button("Use as another camera on these clips") { model.secondCamera(c) }.disabled(model.cut == nil || model.busy) }
            if !c.hasVideo, c.hasAudio { Button("Make a montage to this song") { model.makeMontage(c) }.disabled(model.busy) }
            if c.nest == nil { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([c.url]) } }
            Divider()
            Button("Remove from project") { model.removeClip(c.id) }.disabled(model.busy)
        }
    }
}

struct Wave: View {
    let levels: [Float]
    var body: some View {
        Canvas { g, s in
            guard !levels.isEmpty else { return }
            let n = Int(s.width / 3), step = max(1, levels.count / max(1, n))
            for i in 0..<n { let a = i * step; guard a < levels.count else { break }; let v = levels[a..<min(a + step, levels.count)].max() ?? -90, h = max(1.5, Double(max(0, min(1, (v + 54) / 48))) * (s.height - 12)); g.fill(Path(roundedRect: CGRect(x: Double(i) * 3, y: (s.height - h) / 2, width: 2, height: h), cornerRadius: 1), with: .color(Theme.wave.ui)) }
        }
    }
}

/// A small still of a designed title, in the person's own brand if they have one.
private struct TitleArt: View {
    let t: TitleTemplate, brand: Brand?
    var body: some View {
        let x: TitleText = { var x = t.title; brand?.style(&x); return x }()
        HStack(spacing: 0) {
            if let b = x.bar { Rectangle().fill(Color(rgba: b)).frame(width: 2.5) }
            Text(x.text).font(.custom(x.font, size: min(18, max(7.5, x.size * 105)))).foregroundStyle(Color(rgba: x.color)).multilineTextAlignment(x.align == .left ? .leading : .center).lineLimit(2).minimumScaleFactor(0.5).padding(.horizontal, x.box == nil && x.bar == nil ? 0 : 5).padding(.vertical, x.box == nil ? 0 : 3).background(x.box.map { Color(rgba: $0) } ?? .clear)
        }.fixedSize(horizontal: false, vertical: true).padding(.horizontal, 6)
    }
}

private struct TextTab: View {
    @ObservedObject var model: AppModel
    @ViewState private var name = ""
    private func keep() { let n = name.trimmingCharacters(in: .whitespaces); if !n.isEmpty { model.saveTemplate(n); name = "" } }
    private var caps: Captions { model.cut?.captions ?? Captions() }
    private func set(_ f: @escaping (inout Captions) -> Void) { model.edit("Captions") { f(&$0.captions) } }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Heading("Designed titles")
            LazyVGrid(columns: pair, spacing: 12) { ForEach(TitleTemplate.all) { t in Tile(title: t.name, help: "Add at the playhead") { model.add(t) } art: { TitleArt(t: t, brand: model.brand) } } }
            Heading("Plain titles").padding(.top, 6)
            LazyVGrid(columns: pair, spacing: 12) {
                Tile(title: "Headline", help: "Add at the playhead") { model.addTitle(.headline) } art: { Text("Title").font(.custom("Avenir Next Heavy", size: 21)) }
                Tile(title: "Lower third", help: "Add at the playhead") { model.addTitle(.lowerThird) } art: {
                    VStack(alignment: .leading, spacing: 0) { Text("Your name"); Text("What you do").opacity(0.7) }.font(.custom("Avenir Next Demi Bold", size: 8)).padding(.horizontal, 6).padding(.vertical, 3).background(Theme.hover.ui, in: RoundedRectangle(cornerRadius: 3)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(7)
                }
                Tile(title: "Boxed", help: "Add at the playhead") { model.addTitle(.boxed) } art: { Text("Boxed").font(.custom("Avenir Next Bold", size: 14)).foregroundStyle(Theme.base.ui).padding(.horizontal, 8).padding(.vertical, 3).background(.white, in: RoundedRectangle(cornerRadius: 3)) }
                Tile(title: "Plain", help: "Add at the playhead") { model.addTitle(.plain) } art: { Text("Plain text").font(.custom("Helvetica Neue", size: 14)) }
            }
            Rectangle().fill(Theme.hairline.ui).frame(height: 1).padding(.vertical, 4)
            HStack { Heading("Captions"); Toggle("", isOn: Binding(get: { caps.on }, set: { v in set { $0.on = v } })).toggleStyle(.switch).controlSize(.mini).labelsHidden().accessibilityLabel("Show captions") }
            LazyVGrid(columns: pair, spacing: 12) {
                ForEach(Captions.Style.allCases, id: \.self) { s in
                    Tile(title: s.title, on: caps.on && caps.style == s) { set { $0.style = s; $0.on = true } } art: { sample(s) }
                }
            }
            if caps.on {
                SliderRow(title: "Size", value: caps.size, range: 0.03...0.13, neutral: 0.055, text: { "\(Int($0 * 1000 / 5.5))%" }, set: { v in model.live("Caption size") { $0.captions.size = v } }, done: model.endLive)
                SliderRow(title: "Height", value: caps.height, range: 0.05...0.95, neutral: 0.16, text: { "\(Int($0 * 100))%" }, set: { v in model.live("Caption height") { $0.captions.height = v } }, done: model.endLive)
                HStack { Swatches(title: "Words", hex: caps.color) { h in set { $0.color = h } }; Spacer(); if caps.style == .highlight { Swatches(title: "Spoken word", hex: caps.accent) { h in set { $0.accent = h } } } }
                Toggle("All capitals", isOn: Binding(get: { caps.uppercase }, set: { v in set { $0.uppercase = v } })).toggleStyle(.checkbox).font(.system(size: 12))
            }
            if caps.on, !model.sentences.isEmpty {
                HStack {
                    Text("Language").foregroundStyle(Theme.second.ui)
                    Menu(caps.language.map(Languages.name) ?? "As spoken") { Button("As spoken") { model.translate(to: nil) }; Divider(); ForEach(Languages.captions, id: \.self) { l in Button(Languages.name(l)) { model.translate(to: l) } } }.menuStyle(.button).controlSize(.small).disabled(model.busy)
                }.font(.system(size: 12))
                let n = model.untranslated
                if n > 0, let l = caps.language { Button("Translate \(n) new line\(n == 1 ? "" : "s")") { model.translate(to: l) }.buttonStyle(PillButton()).disabled(model.busy) }
            }
            if !model.project.speakers.isEmpty { Button("Add name tags for speakers") { model.showNames() }.buttonStyle(PillButton()) }
            Rectangle().fill(Theme.hairline.ui).frame(height: 1).padding(.vertical, 4)
            Heading("Your finish")
            HStack { Button(model.brand == nil ? "Set up brand kit…" : "Apply brand kit") { model.applyBrand() }.buttonStyle(PillButton()); if model.brand != nil { Button { model.sheet = .brand } label: { Image(systemName: "pencil") }.buttonStyle(IconButton()).help("Edit brand kit").accessibilityLabel("Edit brand kit") } }
            HStack(spacing: 6) { TextField("", text: $name, prompt: Text("Save this look as…").foregroundStyle(Theme.faint.ui)).textFieldStyle(.plain).padding(.horizontal, 9).frame(height: 28).background(Theme.raised.ui, in: RoundedRectangle(cornerRadius: 7)).onSubmit(keep).accessibilityLabel("Template name"); Button("Save", action: keep).buttonStyle(PillButton()).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty) }.font(.system(size: 12))
            ForEach(model.saved) { t in HStack { Text(t.name).lineLimit(1); Spacer(); Button("Use") { model.use(t) }.controlSize(.small) }.font(.system(size: 12)).contextMenu { Button("Delete template") { model.delete(t) } } }
            Text("Wrong word? Select it in the script, right-click and choose Correct spelling.").font(.system(size: 12)).foregroundStyle(Theme.faint.ui).fixedSize(horizontal: false, vertical: true)
        }
    }
    @ViewBuilder private func sample(_ s: Captions.Style) -> some View {
        switch s {
        case .clean: Text("say it well").font(.custom("Avenir Next Demi Bold", size: 13))
        case .bold: Text("SAY IT WELL").font(.custom("Avenir Next Heavy", size: 13))
        case .highlight: (Text("say ") + Text("it").foregroundStyle(Color(nsColor: NSColor(hex: 0xFFD23F))) + Text(" well")).font(.custom("Avenir Next Heavy", size: 14))
        case .box: Text("say it well").font(.custom("Avenir Next Demi Bold", size: 12)).padding(.horizontal, 7).padding(.vertical, 3).background(Theme.hover.ui, in: RoundedRectangle(cornerRadius: 4))
        }
    }
}

struct Swatches: View {
    let title: String, hex: String, set: (String) -> Void
    var body: some View {
        HStack(spacing: 7) {
            ColorPicker("", selection: Binding(get: { let c = RGBA(hex); return Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: c.a) }, set: { c in
                if let n = NSColor(c).usingColorSpace(.sRGB) { let h = RGBA.hex(n.redComponent, n.greenComponent, n.blueComponent, n.alphaComponent); if h != hex { set(h) } }
            })).labelsHidden().accessibilityLabel(title)
            Text(title).font(.system(size: 12)).foregroundStyle(Theme.second.ui)
        }
    }
}

private struct EffectsTab: View {
    @ObservedObject var model: AppModel
    @ObservedObject var thumbs: ThumbStore
    /// Follows the playhead only while paused; repainting eight pictures during playback would waste power.
    @ObservedObject var clock: PlayClock
    private var look: Look? { model.cut.flatMap { c in let t = model.targets; return c.segments.first { t.contains($0.id) }?.look ?? c.items.first { t.contains($0.id) && !$0.isSound }?.look } }
    private var arrive: Transition? { model.cut.flatMap { c in let t = model.targets; return c.segments.first { t.contains($0.id) }?.transition } }
    private var frame: CGImage? {
        guard let c = model.cut else { return nil }
        let t = model.targets
        if let p = c.placed.first(where: { t.contains($0.segment.id) }) { return thumbs.image(p.segment.source, at: p.segment.span.mid) }
        if let i = c.items.first(where: { t.contains($0.id) }), let s = i.source { return thumbs.image(s, at: i.start) }
        return nil
    }
    var body: some View {
        let l = look, f = frame, a = arrive
        VStack(alignment: .leading, spacing: 14) {
            Text(model.selection.isEmpty ? "Applies to the clip under the playhead." : "Applies to \(model.selection.count == 1 ? "the selected clip" : "\(model.selection.count) selected clips").").font(.system(size: 12)).foregroundStyle(Theme.faint.ui).fixedSize(horizontal: false, vertical: true)
            Heading("Filters")
            LazyVGrid(columns: pair, spacing: 12) {
                ForEach(Filter.allCases, id: \.self) { x in
                    Tile(title: x == .none ? "None" : x.rawValue.capitalized, on: l != nil && l?.filter == x && x != .none) { model.look("Filter") { $0.filter = x } } art: { picture(f) { $0.filter = x } }
                }
            }
            Heading("Effects").padding(.top, 6)
            LazyVGrid(columns: pair, spacing: 12) {
                ForEach(Effect.allCases, id: \.self) { e in
                    let on = (l?[e] ?? 0) > 0
                    Tile(title: e.title, on: on, help: on ? "Remove. Set its strength in Adjust." : "Add") { model.look(on ? "Remove \(e.title.lowercased())" : e.title) { $0[e] = on ? 0 : e == .rounded ? 0.15 : 0.6; if e == .blurredBackdrop, !on, $0[.scale] == 1 { $0[.scale] = 0.8 } }; if !on { model.side = .adjust } } art: { art(e, f) }
                }
            }
            Heading("Transitions into this clip").padding(.top, 6)
            LazyVGrid(columns: pair, spacing: 12) {
                Tile(title: "None", on: false) { model.transition(nil) } art: { Image(systemName: "nosign").foregroundStyle(Theme.faint.ui) }
                ForEach(Transition.Kind.allCases, id: \.self) { k in Tile(title: k.title, on: a?.kind == k) { model.transition(k, seconds: a?.duration ?? 0.5) } art: { TransitionArt(k: k) } }
            }
            if let a { SliderRow(title: "Length", value: a.duration, range: 0.1...2, neutral: 0.5, text: { String(format: "%.1f s", $0) }, set: { v in let ids = model.targets; model.live("Transition length") { c in for i in c.segments.indices where ids.contains(c.segments[i].id) { c.segments[i].transition?.duration = v } } }, done: model.endLive); Button("Use on every join") { model.transition(a.kind, seconds: a.duration, everywhere: true) }.buttonStyle(PillButton()) }
            Heading("Hide jump cuts").padding(.top, 6)
            HStack { Button("Add zooms") { model.punchIn(1.12) }.buttonStyle(PillButton()); Button("Remove") { model.punchIn(1) }.buttonStyle(PillButton()) }
            Text("Zooms in slightly on every other clip of the same shot.").font(.system(size: 12)).foregroundStyle(Theme.faint.ui).fixedSize(horizontal: false, vertical: true)
        }
    }
    @ViewBuilder private func picture(_ f: CGImage?, _ s: (inout Look) -> Void) -> some View {
        if let f, let i = { var l = Look(); s(&l); return Swatch.image(f, l) }() { Image(decorative: i, scale: 1).resizable().scaledToFill() } else { Image(systemName: "photo").foregroundStyle(Theme.faint.ui) }
    }
    @ViewBuilder private func art(_ e: Effect, _ f: CGImage?) -> some View {
        switch e {
        case .greenScreen: ZStack { Color(nsColor: NSColor(hex: 0x2FA84F)); Image(systemName: "person.fill").font(.system(size: 26)).foregroundStyle(.white) }
        case .rounded: RoundedRectangle(cornerRadius: 9).fill(Theme.clipTop.ui).padding(9)
        case .blurredBackdrop: ZStack { picture(f) { $0[.blur] = 1 }; if let f { Image(decorative: f, scale: 1).resizable().scaledToFit().padding(9) } }
        default: picture(f) { $0[e] = 0.6 }
        }
    }
}

private struct TransitionArt: View {
    let k: Transition.Kind
    var body: some View {
        Canvas { g, s in
            let r = CGRect(origin: .zero, size: s), a = GraphicsContext.Shading.color(Theme.clip.ui), b = GraphicsContext.Shading.color(Theme.wave.ui)
            g.fill(Path(r), with: a)
            switch k {
            case .dissolve: g.fill(Path(r), with: .linearGradient(Gradient(colors: [Theme.clip.ui, Theme.wave.ui]), startPoint: .zero, endPoint: CGPoint(x: s.width, y: 0)))
            case .black: g.fill(Path(r), with: .linearGradient(Gradient(colors: [Theme.clip.ui, .black, Theme.wave.ui]), startPoint: .zero, endPoint: CGPoint(x: s.width, y: 0)))
            case .slide: g.fill(Path(CGRect(x: s.width * 0.55, y: 0, width: s.width, height: s.height)), with: b); arrow(g, s, 0.72)
            case .push: g.fill(Path(CGRect(x: s.width * 0.5, y: 0, width: s.width, height: s.height)), with: b); arrow(g, s, 0.7); arrow(g, s, 0.2)
            case .wipe: g.fill(Path(CGRect(x: 0, y: 0, width: s.width * 0.45, height: s.height)), with: b)
            case .flip:
                func leaf(_ x: Double, _ w: Double, _ d: Double) -> Path { Path { p in p.move(to: CGPoint(x: x, y: s.height * 0.12)); p.addLine(to: CGPoint(x: x + w, y: s.height * (0.12 + d))); p.addLine(to: CGPoint(x: x + w, y: s.height * (0.88 - d))); p.addLine(to: CGPoint(x: x, y: s.height * 0.88)); p.closeSubpath() } }
                g.fill(Path(r), with: .color(.black)); g.fill(leaf(s.width * 0.34, s.width * 0.32, 0.14), with: b)
            case .cube:
                func side(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> Path { Path { p in p.move(to: a); p.addLine(to: b); p.addLine(to: c); p.addLine(to: d); p.closeSubpath() } }
                let w = s.width, h = s.height; g.fill(Path(r), with: .color(.black))
                g.fill(side(CGPoint(x: w * 0.12, y: h * 0.24), CGPoint(x: w * 0.5, y: h * 0.08), CGPoint(x: w * 0.5, y: h * 0.92), CGPoint(x: w * 0.12, y: h * 0.76)), with: a); g.fill(side(CGPoint(x: w * 0.5, y: h * 0.08), CGPoint(x: w * 0.88, y: h * 0.24), CGPoint(x: w * 0.88, y: h * 0.76), CGPoint(x: w * 0.5, y: h * 0.92)), with: b)
            case .zoom: g.fill(Path(roundedRect: r.insetBy(dx: s.width * 0.24, dy: s.height * 0.24), cornerRadius: 3), with: b)
            }
        }
    }
    private func arrow(_ g: GraphicsContext, _ s: CGSize, _ x: Double) { g.stroke(Path { p in let c = CGPoint(x: s.width * x, y: s.height / 2); p.move(to: CGPoint(x: c.x + 5, y: c.y - 5)); p.addLine(to: c); p.addLine(to: CGPoint(x: c.x + 5, y: c.y + 5)) }, with: .color(Theme.base.ui), lineWidth: 2) }
}

private struct AudioTab: View {
    @ObservedObject var model: AppModel
    private var voice: VoiceCleanup { model.project.clips.first { !$0.extra && $0.hasAudio }?.voice ?? .off }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Heading("Clean up the voice")
            Tabs(pick: Binding(get: { Level(voice) }, set: { model.setVoice($0.value) })).disabled(model.busy)
            Text("Removes hiss, hum and room noise from every recording, on this Mac.").font(.system(size: 12)).foregroundStyle(Theme.faint.ui).fixedSize(horizontal: false, vertical: true)
            HStack { Heading("Music and sounds"); Button { model.addFootage(extra: true) } label: { Image(systemName: "plus") }.buttonStyle(IconButton(size: 24)).help("Add music or sound effects").accessibilityLabel("Add music or sound effects") }.padding(.top, 8)
            let s = model.project.clips.filter { $0.extra && !$0.hasVideo }
            if s.isEmpty { Text("Music you add gets quieter whenever someone speaks.").font(.system(size: 12)).foregroundStyle(Theme.faint.ui).fixedSize(horizontal: false, vertical: true) }
            LazyVGrid(columns: pair, spacing: 12) { ForEach(s) { MediaCell(model: model, thumbs: model.thumbs, c: $0) } }
            if model.music != nil {
                Heading("Cut to the music").padding(.top, 8)
                HStack(spacing: 8) { Menu("Move joins to the beat") { ForEach([1, 2, 4], id: \.self) { n in Button(n == 1 ? "Every beat" : "Every \(n) beats") { model.beats(every: n, marksOnly: false) } } }.menuStyle(.button).controlSize(.small).fixedSize() }.disabled(model.busy)
                HStack(spacing: 8) { Button("Mark the beats") { model.beats(every: 1, marksOnly: true) }.controlSize(.small).disabled(model.busy); if model.cut?.markers.isEmpty == false { Button("Clear markers") { model.clearMarkers() }.controlSize(.small) } }
            }
            Heading("Match loudness").padding(.top, 8)
            VStack(alignment: .leading, spacing: 8) { ForEach(Loudness.Target.allCases, id: \.self) { t in Button(t.title) { model.matchLoudness(t) }.buttonStyle(PillButton()) } }.disabled(model.busy || model.cut == nil)
            Button("Open the mixer") { model.bottom = .mixer }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.wave.ui)
        }
    }
    enum Level: String, CaseIterable { case off = "Off", light = "Light", strong = "Strong"; init(_ v: VoiceCleanup) { self = v == .off ? .off : v == .light ? .light : .strong }; var value: VoiceCleanup { self == .off ? .off : self == .light ? .light : .strong } }
}
