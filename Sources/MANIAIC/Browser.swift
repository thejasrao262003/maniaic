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
    let title: String; var on = false; var help = ""; var tall = 76.0; let go: () -> Void
    @ViewBuilder var art: C
    @ViewState private var over = false
    var body: some View {
        Button(action: go) {
            VStack(spacing: 5) {
                // As an overlay, so wide pictures can't stretch the panel.
                // Dark in both looks, because words made for footage are mostly white.
                Color.clear.frame(height: tall).overlay { art.foregroundStyle(Theme.text.ui) }.background(Theme.base.ui).environment(\.colorScheme, .dark).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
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
            switch model.browser {
            case .script: ScriptPanel(model: model)
            case .captions: CaptionsBrowser(model: model)
            case .media: page("Media") { MediaTab(model: model, thumbs: thumbs) }
            case .text: page("Text", find: "Find a title") { TextTab(model: model, query: query) }
            case .templates: page("Templates", find: "Find a template") { GraphicsTab(model: model, thumbs: thumbs, elements: false, query: query).id("templates") }
            case .elements: page("Elements", find: "Find an element") { GraphicsTab(model: model, thumbs: thumbs, elements: true, query: query).id("elements") }
            case .effects: page("Effects", find: "Find an effect") { EffectsTab(model: model, thumbs: thumbs, clock: model.clock, query: query) }
            case .transitions: page("Transitions", find: "Find a transition") { TransitionsTab(model: model, thumbs: thumbs, clock: model.clock, query: query) }
            case .audio: AudioPanel(model: model)
            }
        }.onChange(of: model.browser) { query = "" }
    }
    @ViewState private var query = ""
    private func page<C: View>(_ t: String, find: String? = nil, @ViewBuilder _ c: () -> C) -> some View {
        VStack(spacing: 0) {
            PanelTitle(t) { EmptyView() }
            if let find { SearchField(text: $query, prompt: find).padding(.horizontal, 14).padding(.bottom, 10) }
            ScrollView { c().frame(maxWidth: .infinity).padding(.horizontal, 14).padding(.top, 2).padding(.bottom, 18) }.scrollIndicators(.never)
        }
    }
}

let pair = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

/// The name at the top of a panel, with anything that belongs beside it.
struct PanelTitle<C: View>: View {
    let t: String, side: C
    init(_ t: String, @ViewBuilder side: () -> C) { self.t = t; self.side = side() }
    var body: some View { HStack(spacing: 8) { Text(t).font(.system(size: 14, weight: .semibold)); Spacer(); side }.padding(.leading, 16).padding(.trailing, 10).frame(height: 46) }
}

struct SearchField: View {
    @Binding var text: String
    let prompt: String; var go: () -> Void = {}
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.faint.ui)
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Theme.faint.ui)).textFieldStyle(.plain).onSubmit(go).accessibilityLabel(prompt)
            if !text.isEmpty { Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.faint.ui) }.buttonStyle(.plain).accessibilityLabel("Clear search") }
        }.font(.system(size: 12)).padding(.horizontal, 9).frame(height: 28).background(Theme.raised.ui, in: RoundedRectangle(cornerRadius: 7))
    }
}

/// Whether a name is what someone is looking for. Other words for the same thing count too.
func finds(_ q: String, _ names: String...) -> Bool { let q = q.trimmingCharacters(in: .whitespaces); return q.isEmpty || names.contains { $0.localizedCaseInsensitiveContains(q) } }
func nothing(_ q: String) -> some View { Text("Nothing called “\(q)”.").font(.system(size: 12)).foregroundStyle(Theme.second.ui) }

private struct MediaTab: View {
    @ObservedObject var model: AppModel
    @ObservedObject var thumbs: ThumbStore
    @ViewState private var query = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SearchField(text: $query, prompt: "Search words and pictures") { model.search(query) }.onChange(of: query) { if query.isEmpty { model.hits = nil } }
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
            if !model.project.clips.contains(where: { $0.extra && !$0.isSolid }) {
                Text("Add logos, screenshots, B-roll or music, then drag them onto the timeline.").font(.system(size: 12)).foregroundStyle(Theme.faint.ui).fixedSize(horizontal: false, vertical: true)
                Button("Add files…") { model.addFootage(extra: true) }.buttonStyle(PillButton())
            }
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
            Color.black.frame(height: 80).overlay {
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
            Text(x.text).font(.custom(x.font, size: min(24, max(9, x.size * 140)))).foregroundStyle(Color(rgba: x.color)).multilineTextAlignment(x.align == .left ? .leading : .center).lineLimit(2).minimumScaleFactor(0.5).padding(.horizontal, x.box == nil && x.bar == nil ? 0 : 5).padding(.vertical, x.box == nil ? 0 : 3).background(x.box.map { Color(rgba: $0) } ?? .clear)
        }.fixedSize(horizontal: false, vertical: true).padding(.horizontal, 6)
    }
}

/// A word in a lettering style, drawn once.
private struct LettersArt: View {
    let f: LetterStyle, font: String?
    @ViewState private var image: CGImage?
    var body: some View {
        ZStack { if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() } }.task(id: font) { let f = f, font = font; image = await Task.detached(priority: .userInitiated) { var t = TitleText("Magic"); if let font { t.font = font }; t.size = 0.36; t.finish = f; t.color = f.colour; return Swatch.title(t, width: 320, height: 172) }.value }
    }
}

private struct TextTab: View {
    @ObservedObject var model: AppModel
    let query: String
    enum Page: String, CaseIterable { case titles = "Titles", letters = "Letters" }
    @ViewState private var page = Page.titles
    private var chosen: TitleText? { model.cut?.items.first { model.selection.contains($0.id) && $0.title != nil }?.title }
    @ViewState private var name = ""
    private func keep() { let n = name.trimmingCharacters(in: .whitespaces); if !n.isEmpty { model.saveTemplate(n); name = "" } }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if query.isEmpty { Tabs(pick: $page) }
            let found = page == .titles || !query.isEmpty ? TitleTemplate.all.filter { finds(query, $0.name) } : [], letters = page == .letters || !query.isEmpty ? LetterStyle.allCases.filter { finds(query, $0.title, $0.words) } : []
            if found.isEmpty, letters.isEmpty { nothing(query) }
            if !letters.isEmpty {
                let on = chosen
                Text(on == nil ? "Adds a title at the playhead. Select a title first to change its letters." : "Changes the letters of the selected title.").font(.system(size: 12)).foregroundStyle(Theme.faint.ui).fixedSize(horizontal: false, vertical: true)
                LazyVGrid(columns: pair, spacing: 12) {
                    ForEach(letters, id: \.self) { f in Tile(title: f.title, on: on?.finish == f, help: on == nil ? "Add at the playhead" : "Use on this title") { model.letters(f) } art: { LettersArt(f: f, font: on?.font) } }
                }
                if on?.finish != nil { Button("Plain letters") { model.letters(nil) }.buttonStyle(PillButton()) }
            }
            if !found.isEmpty {
            if query.isEmpty { Heading("Designed titles") }
            LazyVGrid(columns: pair, spacing: 12) { ForEach(found) { t in Tile(title: t.name, help: "Add at the playhead") { model.add(t) } art: { TitleArt(t: t, brand: model.brand) } } }
            }
            if query.isEmpty, page == .titles {
            Heading("Plain titles").padding(.top, 6)
            LazyVGrid(columns: pair, spacing: 12) {
                Tile(title: "Headline", help: "Add at the playhead") { model.addTitle(.headline) } art: { Text("Title").font(.custom("Avenir Next Heavy", size: 21)) }
                Tile(title: "Lower third", help: "Add at the playhead") { model.addTitle(.lowerThird) } art: {
                    VStack(alignment: .leading, spacing: 0) { Text("Your name"); Text("What you do").opacity(0.7) }.font(.custom("Avenir Next Demi Bold", size: 8)).padding(.horizontal, 6).padding(.vertical, 3).background(Theme.hover.ui, in: RoundedRectangle(cornerRadius: 3)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(7)
                }
                Tile(title: "Boxed", help: "Add at the playhead") { model.addTitle(.boxed) } art: { Text("Boxed").font(.custom("Avenir Next Bold", size: 14)).foregroundStyle(Theme.base.ui).padding(.horizontal, 8).padding(.vertical, 3).background(.white, in: RoundedRectangle(cornerRadius: 3)) }
                Tile(title: "Plain", help: "Add at the playhead") { model.addTitle(.plain) } art: { Text("Plain text").font(.custom("Helvetica Neue", size: 14)) }
            }
            if !model.project.speakers.isEmpty { Button("Add name tags for speakers") { model.showNames() }.buttonStyle(PillButton()) }
            Rectangle().fill(Theme.hairline.ui).frame(height: 1).padding(.vertical, 4)
            Heading("Your finish")
            HStack { Button(model.brand == nil ? "Set up brand kit…" : "Apply brand kit") { model.applyBrand() }.buttonStyle(PillButton()); if model.brand != nil { Button { model.sheet = .brand } label: { Image(systemName: "pencil") }.buttonStyle(IconButton()).help("Edit brand kit").accessibilityLabel("Edit brand kit") } }
            HStack(spacing: 6) { TextField("", text: $name, prompt: Text("Save this look as…").foregroundStyle(Theme.faint.ui)).textFieldStyle(.plain).padding(.horizontal, 9).frame(height: 28).background(Theme.raised.ui, in: RoundedRectangle(cornerRadius: 7)).onSubmit(keep).accessibilityLabel("Template name"); Button("Save", action: keep).buttonStyle(PillButton()).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty) }.font(.system(size: 12))
            ForEach(model.saved) { t in HStack { Text(t.name).lineLimit(1); Spacer(); Button("Use") { model.use(t) }.controlSize(.small) }.font(.system(size: 12)).contextMenu { Button("Delete template") { model.delete(t) } } }
            }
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

struct CaptionLook: View {
    @ObservedObject var model: AppModel
    private var caps: Captions { model.cut?.captions ?? Captions() }
    private func set(_ f: @escaping (inout Captions) -> Void) { model.edit("Captions") { f(&$0.captions) } }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: pair, spacing: 12) {
                ForEach(Captions.Style.allCases, id: \.self) { s in
                    let look: Captions = { var c = Captions(); c.style = s; c.color = caps.color; c.accent = caps.accent; c.font = caps.font; return c }()
                    LiveTile(title: s.title, on: caps.on && caps.style == s, key: "c \(look.hashValue)", rest: 0.62, go: { set { $0.style = s; $0.on = true } }) { Swatch.caption(look, at: $0) }
                }
            }
            if caps.on {
                SliderRow(title: "Size", value: caps.size, range: 0.03...0.13, neutral: 0.055, text: { "\(Int($0 * 1000 / 5.5))%" }, set: { v in model.live("Caption size") { $0.captions.size = v } }, done: model.endLive)
                SliderRow(title: "Height", value: caps.height, range: 0.05...0.95, neutral: 0.16, text: { "\(Int($0 * 100))%" }, set: { v in model.live("Caption height") { $0.captions.height = v } }, done: model.endLive)
                SliderRow(title: "Timing", value: caps.shift ?? 0, range: -1...1, text: { abs($0) < 0.005 ? "With voice" : String(format: "%+.2f s", $0) }, set: { v in model.live("Caption timing") { $0.captions.shift = abs(v) < 0.005 ? nil : (v * 50).rounded() / 50 } }, done: model.endLive)
                HStack { Text("Words at once").foregroundStyle(Theme.second.ui); Spacer(); Menu(caps.words.map(amount) ?? "\(amount(caps.style.words ?? 0)), as the style suggests") { Button("As the style suggests") { set { $0.words = nil } }; Divider(); ForEach([1, 2, 3, 4, 5, 6, 0], id: \.self) { n in Button(amount(n)) { set { $0.words = n } } } }.menuStyle(.button).controlSize(.small).fixedSize() }.font(.system(size: 12))
                HStack { Text("Typeface").foregroundStyle(Theme.second.ui); Spacer(); Menu(caps.font ?? "The style's own") { Button("The style's own") { set { $0.font = nil } }; Divider(); ForEach(TitleText.fonts, id: \.self) { f in Button(f) { set { $0.font = f } } } }.menuStyle(.button).controlSize(.small).fixedSize() }.font(.system(size: 12))
                HStack { Swatches(title: "Words", hex: caps.color) { h in set { $0.color = h } }; Spacer(); if caps.style.accents { Swatches(title: "Spoken word", hex: caps.accent) { h in set { $0.accent = h } } } }
                Toggle("All capitals", isOn: Binding(get: { caps.uppercase }, set: { v in set { $0.uppercase = v } })).toggleStyle(.checkbox).font(.system(size: 12))
            }
            if caps.on, !model.sentences.isEmpty {
                HStack {
                    Text("Language").foregroundStyle(Theme.second.ui)
                    Menu(caps.language.map(Languages.name) ?? "As spoken") { Button("As spoken") { model.translate(to: nil) }; Divider(); ForEach(Languages.captions, id: \.self) { l in Button(Languages.name(l)) { model.translate(to: l) } } }.menuStyle(.button).controlSize(.small).disabled(model.busy)
                }.font(.system(size: 12))
                if caps.language != nil { Toggle("Keep the spoken words above it", isOn: Binding(get: { caps.both == true }, set: { v in set { $0.both = v ? true : nil } })).toggleStyle(.checkbox).font(.system(size: 12)).help("Shows both languages at once") }
                let n = model.untranslated
                if n > 0, let l = caps.language { Button("Translate \(n) new line\(n == 1 ? "" : "s")") { model.translate(to: l) }.buttonStyle(PillButton()).disabled(model.busy) }
            }
        }
    }
    private func amount(_ n: Int) -> String { n == 0 ? "Whole lines" : n == 1 ? "One word" : "\(n) words" }
}

private struct EffectsTab: View {
    @ObservedObject var model: AppModel
    @ObservedObject var thumbs: ThumbStore
    /// Follows the playhead only while paused; repainting eight pictures during playback would waste power.
    @ObservedObject var clock: PlayClock
    let query: String
    private var look: Look? { model.cut.flatMap { c in let t = model.targets; return c.segments.first { t.contains($0.id) }?.look ?? c.items.first { t.contains($0.id) && !$0.isSound }?.look } }
    private var frame: (CGImage, String)? {
        guard let c = model.cut else { return nil }
        let t = model.targets
        if let p = c.placed.first(where: { t.contains($0.segment.id) }) { return thumbs.image(p.segment.source, at: p.segment.span.mid).map { ($0, "\(p.segment.source) \(Int(p.segment.span.mid * 10))") } }
        if let i = c.items.first(where: { t.contains($0.id) }), let s = i.source { return thumbs.image(s, at: i.start).map { ($0, "\(s) \(Int(i.start * 10))") } }
        return nil
    }
    enum Page: String, CaseIterable { case effects = "Effects", filters = "Filters" }
    @ViewState private var page = Page.effects
    @ViewState private var group: String?
    var body: some View {
        // Searching looks through both kinds.
        let asked = !query.isEmpty
        VStack(alignment: .leading, spacing: 14) {
            if !asked {
                Tabs(pick: $page).onChange(of: page) { group = nil }
                Chips(all: page == .effects ? Effect.Group.allCases.map(\.rawValue) : Filter.Group.allCases.map(\.rawValue), pick: $group, inset: 0)
                Text(model.selection.isEmpty ? "Applies to the clip under the playhead." : "Applies to \(model.selection.count == 1 ? "the selected clip" : "\(model.selection.count) selected clips").").font(.system(size: 12)).foregroundStyle(Theme.faint.ui).fixedSize(horizontal: false, vertical: true)
            }
            let filters = asked ? Filter.allCases.filter { $0 != .none && finds(query, $0.name, $0.words, $0.group.rawValue, "filter") } : page == .filters ? Filter.allCases : []
            let effects = asked ? Effect.allCases.filter { finds(query, $0.title, $0.words, $0.group.rawValue) } : page == .effects ? Effect.allCases : []
            if filters.isEmpty, effects.isEmpty { nothing(query) }
            ForEach(Effect.Group.allCases.filter { g in (asked || group == nil || g.rawValue == group) && effects.contains { $0.group == g } }, id: \.self) { g in grid(g, effects.filter { $0.group == g }) }
            ForEach(Filter.Group.allCases.filter { g in (asked || group == nil || g.rawValue == group) && filters.contains { $0.group == g } }, id: \.self) { g in grid(g, filters.filter { $0.group == g }) }
            if !asked, page == .effects, group == nil || group == Effect.Group.move.rawValue {
            Heading("Hide jump cuts").padding(.top, 6)
            HStack { Button("Add zooms") { model.punchIn(1.12) }.buttonStyle(PillButton()); Button("Remove") { model.punchIn(1) }.buttonStyle(PillButton()) }
            Text("Zooms in slightly on every other clip of the same shot.").font(.system(size: 12)).foregroundStyle(Theme.faint.ui).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    @ViewBuilder private func grid(_ g: Filter.Group, _ all: [Filter]) -> some View {
        let l = look, f = frame
        Heading(asked(g.rawValue))
        LazyVGrid(columns: pair, spacing: 12) {
            ForEach(all, id: \.self) { x in
                LiveTile(title: x.name, on: l != nil && l?.filter == x && x != .none, key: "f \(x) \(f?.1 ?? "")", go: { model.look("Filter") { $0.filter = x; $0.filterAmount = nil } }) { _ in f.flatMap { var l = Look(); l.filter = x; return Swatch.image($0.0, l) } }
            }
        }
    }
    private func asked(_ g: String) -> String { query.isEmpty ? g : "Filters: \(g.lowercased())" }
    @ViewBuilder private func grid(_ g: Effect.Group, _ all: [Effect]) -> some View {
        let l = look, f = frame
        Heading(g.rawValue)
        LazyVGrid(columns: pair, spacing: 12) {
            ForEach(all, id: \.self) { e in
                let on = (l?[e] ?? 0) > 0
                LiveTile(title: e.title, on: on, help: on ? "Remove. Set its strength in Adjust." : "Add", key: "e \(e) \(f?.1 ?? "")", go: {
                    if !on { model.showPart = "Effects" }
                    model.look(on ? "Remove \(e.title.lowercased())" : e.title) { $0[e] = on ? 0 : e.usual; if e == .blurredBackdrop, !on, $0[.scale] == 1 { $0[.scale] = 0.8 } }; if !on { model.side = .adjust }
                }) { t in f.flatMap { Swatch.effect($0.0, e, at: t) } }
            }
        }
    }
}

private struct TransitionsTab: View {
    @ObservedObject var model: AppModel
    @ObservedObject var thumbs: ThumbStore
    @ObservedObject var clock: PlayClock
    let query: String
    private var arrive: Transition? { model.cut.flatMap { c in let t = model.targets; return c.segments.first { t.contains($0.id) }?.transition } }
    /// The end of the clip before and the start of this one, which is what the person will see.
    private var sides: (CGImage, CGImage, String)? {
        guard let c = model.cut else { return nil }
        let t = model.targets, all = c.placed, here = all.firstIndex { t.contains($0.segment.id) } ?? 0, i = max(here, min(1, all.count - 1))
        guard all.indices.contains(i) else { return nil }
        let b = all[i].segment, a = i > 0 ? all[i - 1].segment : b, u = i > 0 ? a.span.end - 0.15 : b.span.end, v = b.span.start + 0.15
        guard let x = thumbs.image(a.source, at: u), let y = thumbs.image(b.source, at: v) else { return nil }
        return (x, y, "\(a.source) \(Int(u * 10)) \(b.source) \(Int(v * 10))")
    }
    @ViewState private var group: String?
    var body: some View {
        let s = sides, a = arrive, all = Transition.Kind.allCases.filter { finds(query, $0.title, $0.words, $0.group.rawValue) }, found = all.filter { group == nil || !query.isEmpty || $0.group.rawValue == group }
        VStack(alignment: .leading, spacing: 14) {
            Text("Goes on the join before \(model.selection.isEmpty ? "the clip under the playhead" : "the selected clip"). Point at one to see it.").font(.system(size: 12)).foregroundStyle(Theme.faint.ui).fixedSize(horizontal: false, vertical: true)
            Toggle("Add the sound that suits it", isOn: $model.soundWithTransition).toggleStyle(.checkbox).font(.system(size: 12))
            if query.isEmpty { Chips(all: Transition.Group.allCases.map(\.rawValue), pick: $group, inset: 0) }
            if found.isEmpty { nothing(query) }
            ForEach(Transition.Group.allCases.filter { g in found.contains { $0.group == g } }, id: \.self) { g in
                Heading(g.rawValue)
                LazyVGrid(columns: pair, spacing: 12) {
                    ForEach(found.filter { $0.group == g }, id: \.self) { k in
                        let way = a?.kind == k ? a?.way : nil
                        LiveTile(title: k.title, on: a?.kind == k, key: "t \(k) \(way?.rawValue ?? "") \(s?.2 ?? "")", rest: k.rest, go: { model.transition(k) }) { t in s.flatMap { Swatch.transition(Transition(k, way: way), $0.0, $0.1, t) } }
                    }
                }
            }
        }
    }
}

struct AudioTab: View {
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
