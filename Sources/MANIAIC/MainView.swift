import AVFoundation
import SwiftUI
import UniformTypeIdentifiers
import ManiaicCore

struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer
    final class V: NSView {
        let pl = AVPlayerLayer()
        init(_ p: AVPlayer) { super.init(frame: .zero); wantsLayer = true; pl.player = p; pl.videoGravity = .resizeAspect; layer = CALayer(); layer?.backgroundColor = NSColor.black.cgColor; layer?.addSublayer(pl); setAccessibilityLabel("Preview") }
        required init?(coder: NSCoder) { fatalError() }
        override func layout() { super.layout(); CATransaction.begin(); CATransaction.setDisableActions(true); pl.frame = bounds; CATransaction.commit() }
    }
    var hdr = false
    func makeNSView(context: Context) -> V { let v = V(player); updateNSView(v, context: context); return v }
    func updateNSView(_ v: V, context: Context) { v.pl.preferredDynamicRange = hdr ? .high : .standard }
}

struct MainView: View {
    @ObservedObject var model: AppModel
    @ViewState private var dropping = false
    @AppStorage("timelineHeight") private var low = 268.0
    @ViewState private var grab: Double?

    var body: some View {
        VStack(spacing: 0) {
            TopBar(model: model)
            if model.atHome { Home(model: model).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)) }
            else if let t = model.setup, model.cut == nil { Setup(model: model, template: t).card() }
            else { HStack(spacing: 0) {
                if !model.bigPicture { Rail(model: model) }
                VStack(spacing: 0) {
                HStack(spacing: 8) {
                    if !model.bigPicture, model.showBrowser { BrowserPanel(model: model, thumbs: model.thumbs).frame(width: 320).card() }
                    VStack(spacing: 0) {
                        if model.watchingSource { SourcePanel(model: model, clock: model.sourceClock, thumbs: model.thumbs) } else {
                        ZStack(alignment: .bottom) {
                            Closer(model: model) {
                                PlayerSurface(player: model.player, hdr: model.cut?.canvas.hdr == true)
                                PassPicture(model: model)
                                if model.guides, let c = model.cut { Guides(shape: Compositor.renderSize(c, model.project)) }
                                PreviewHandles(model: model, clock: model.clock)
                            }
                            if let w = model.maskWork {
                                HStack(spacing: 10) {
                                    Text(w == .points ? "Drag the points. Return when you're done." : "Draw around what to keep, or click corner by corner. Return closes it, Esc cancels.").font(.system(size: 12, weight: .medium))
                                    if w == .points { Button("Done") { model.stopMask() }.controlSize(.small) }
                                }.padding(.horizontal, 12).padding(.vertical, 6).background(.black.opacity(0.7), in: Capsule()).padding(12).frame(maxHeight: .infinity, alignment: .top)
                            }
                            if model.pickingColour { Text("Click the colour to change. Esc cancels.").font(.system(size: 12, weight: .medium)).padding(.horizontal, 12).padding(.vertical, 6).background(.black.opacity(0.7), in: Capsule()).padding(12).allowsHitTesting(false) }
                            if model.auditioning { Text("Original footage, not the cut").font(.system(size: 12, weight: .medium)).padding(.horizontal, 12).padding(.vertical, 6).background(.black.opacity(0.7), in: Capsule()).padding(12) }
                        }
                        .overlay(alignment: .topLeading) { ViewerSwitch(model: model).padding(10) }
                        .overlay(alignment: .bottomTrailing) { if model.cut != nil { ZoomPill(model: model).padding(12) } }
                        if model.showCameras { CameraStrip(model: model, clock: model.clock) }
                        Transport(model: model, clock: model.clock)
                        }
                    }.card().frame(minWidth: 340)
                    if model.cut != nil, !model.bigPicture { SidePanel(model: model).frame(width: 322).card() }
                }
                if model.cut != nil, !model.bigPicture {
                    // Drag the gap to give the timeline more room.
                    Color.clear.frame(height: 8).contentShape(Rectangle()).onHover { ($0 ? NSCursor.resizeUpDown : .arrow).set() }
                        .gesture(DragGesture(coordinateSpace: .global).onChanged { d in let g = grab ?? low; grab = g; low = min(max(g - d.translation.height, 190), 520) }.onEnded { _ in grab = nil })
                    VStack(spacing: 0) {
                        TimelineTools(model: model)
                        if model.bottom == .timeline { TimelineView(model: model, thumbs: model.thumbs) } else { MixerView(model: model) }
                    }.frame(height: low).card()
                }
                }
            }.padding(.leading, model.bigPicture ? 0 : -8) }
        }
        .padding([.horizontal, .bottom], 8)
        .background(Theme.base.ui).foregroundStyle(Theme.text.ui).tint(Theme.accent.ui)
        .ignoresSafeArea(.container, edges: .top)
        .overlay(alignment: .top) { Toast(model: model).padding(.top, 64) }
        .overlay(alignment: .bottomTrailing) { if model.showMoves, model.cut != nil, !model.bigPicture { MovesCard(model: model).padding(20) } }
        .overlay { if dropping { RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.accent.ui, lineWidth: 2).padding(6).allowsHitTesting(false) } }
        .onDrop(of: [.fileURL], isTargeted: $dropping) { items in
            Task { @MainActor in
                var urls: [URL] = []
                for i in items { if let u = await load(i) { urls.append(u) } }
                model.add(urls, extra: model.cut != nil)
            }
            return true
        }
        .navigationTitle(model.title)
        .onChange(of: model.cut?.id) { if model.cut != nil, Driver.live == nil, !UserDefaults.standard.bool(forKey: "sawMoves") { model.showMoves = true } }
        .sheet(item: $model.sheet) { s in switch s { case .post: PostSheet(model: model); case .brand: BrandSheet(model: model); case .tools: EmptyView(); case .keys: KeysSheet(model: model) } }
        .sheet(isPresented: $model.showRecorder) { RecorderSheet(model: model) }
        .sheet(item: $model.correcting) { c in CorrectSheet(model: model, c: c) }
        .alert("This project was changed somewhere else", isPresented: $model.changedOutside) {
            Button("Load those changes") { model.loadOutside() }
            Button("Keep mine") { model.keepMine() }
        } message: { Text("Claude or another program edited this project while you had unsaved changes. If you load those changes, undo brings yours back.") }
        .sheet(isPresented: $model.showExport) { ExportSheet(model: model) }
        .alert("That didn't work", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) { Button("OK") {} } message: { Text(model.problem ?? "") }
        .alert("Send this project's words to Claude?", isPresented: Binding(get: { model.askingToSend != nil }, set: { if !$0 { model.askingToSend = nil } })) {
            Button("Send") { let go = model.askingToSend; UserDefaults.standard.set(true, forKey: "maySendTranscript"); model.askingToSend = nil; go?() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("What was said, your titles, the names of your files and any pictures you attach go to Anthropic through your own Claude Code sign-in and count toward your usage. Your video and sound stay on this Mac. MANIAIC won't ask again; you can turn this off in Settings.") }
    }
    private func load(_ i: NSItemProvider) async -> URL? {
        await withCheckedContinuation { c in _ = i.loadObject(ofClass: URL.self) { u, _ in c.resume(returning: u) } }
    }
}

struct TopBar: View {
    @ObservedObject var model: AppModel
    @ViewState private var narrow = false
    var body: some View {
        ZStack {
            HStack(spacing: 8) {
                if model.atHome { Text("MANI\(Text("AI").foregroundStyle(Theme.accent.ui))C").font(.system(size: 14, weight: .bold)).fontWidth(.expanded).padding(.leading, 6) }
                else {
                    Button { model.goHome() } label: { HStack(spacing: 5) { Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold)); Text("Projects") }.font(.system(size: 13)).foregroundStyle(Theme.second.ui).padding(.horizontal, 8).frame(height: 28).contentShape(Rectangle()) }.buttonStyle(.plain).help("Back to all projects")
                    Text(model.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle).frame(maxWidth: narrow ? 110 : 200, alignment: .leading).fixedSize(horizontal: true, vertical: false).help(model.fileURL.map { $0.path + "\nSaves by itself" } ?? "")
                    if model.fileURL != nil, model.cut != nil { HStack(spacing: 4) { Image(systemName: model.dirty ? "ellipsis" : "checkmark").font(.system(size: 9, weight: .bold)).frame(width: 11); if !narrow { Text(model.dirty ? "Saving" : "Saved") } }.font(.system(size: 12)).foregroundStyle(Theme.faint.ui).help("Every change saves by itself").accessibilityLabel(model.dirty ? "Saving" : "Saved") }
                }
                Spacer()
                if model.atHome {
                    HStack(spacing: 6) { Image(systemName: "magnifyingglass").foregroundStyle(Theme.faint.ui); TextField("", text: $model.homeSearch, prompt: Text("Search projects").foregroundStyle(Theme.faint.ui)).textFieldStyle(.plain); if !model.homeSearch.isEmpty { Button { model.homeSearch = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.faint.ui) }.buttonStyle(.plain).accessibilityLabel("Clear search") } }
                        .font(.system(size: 13)).padding(.horizontal, 10).frame(width: 220, height: 30).background(Theme.card.ui, in: RoundedRectangle(cornerRadius: 8))
                    Button("Open…") { model.openPanel() }.buttonStyle(PillButton())
                    SettingsLink { Image(systemName: "gearshape").font(.system(size: 14)) }.buttonStyle(IconButton()).help("Settings").accessibilityLabel("Settings")
                }
                if model.cut != nil {
                    if model.project.clips.contains(where: { $0.hasVideo }) { ShapePicker(model: model) }
                    Button { model.writePost() } label: { Image(systemName: "text.badge.star").font(.system(size: 14)) }.buttonStyle(IconButton()).disabled(model.sentences.isEmpty || (model.busy && model.kit == nil)).help("Titles, description and chapters for posting").accessibilityLabel("Titles, description and chapters")
                    Button(narrow ? "Recut" : "Recut with Claude") { model.recut() }.buttonStyle(PillButton()).disabled(model.busy || model.sentences.isEmpty).help("Send the transcript to Claude for a more careful edit of all three cuts")
                    Button("Export") { model.showExport = true }.buttonStyle(PillButton(main: true)).disabled(model.cut?.segments.isEmpty ?? true || model.exportProgress != nil)
                }
            }.padding(.leading, model.fullScreen ? 8 : 82).padding(.trailing, 6)
            if model.cut != nil { CutPicker(model: model, narrow: narrow) }
        }.frame(height: 52).background(WindowButtons(model: model)).contentShape(Rectangle()).gesture(WindowDragGesture()).onGeometryChange(for: Bool.self) { $0.size.width < 1280 } action: { narrow = $0 }
    }
}

/// An empty toolbar gives the window a tall title bar, which centres the close, minimise and zoom buttons in our top bar.
struct WindowButtons: NSViewRepresentable {
    let model: AppModel
    final class V: NSView {
        weak var model: AppModel?
        private var watching: [NSObjectProtocol] = []
        override func viewDidMoveToWindow() {
            guard let w = window, watching.isEmpty else { return }
            w.toolbarStyle = .unified; w.titlebarSeparatorStyle = .none; w.titleVisibility = .hidden
            bars(w, full: w.styleMask.contains(.fullScreen))
            DispatchQueue.main.async { w.makeFirstResponder(nil) }   // or the search field takes the first key
            // Full screen puts the toolbar in a strip of its own, on top of ours. Leave it out there.
            for (n, full) in [(NSWindow.willEnterFullScreenNotification, true), (NSWindow.didEnterFullScreenNotification, true), (NSWindow.willExitFullScreenNotification, false), (NSWindow.didExitFullScreenNotification, false)] {
                watching.append(NotificationCenter.default.addObserver(forName: n, object: w, queue: .main) { [weak self, weak w] _ in MainActor.assumeIsolated { if let w { self?.bars(w, full: full) } } })
            }
        }
        private func bars(_ w: NSWindow, full: Bool) { if full { if w.toolbar != nil { w.toolbar = nil } } else if w.toolbar == nil { w.toolbar = NSToolbar() }; if model?.fullScreen != full { model?.fullScreen = full } }
    }
    func makeNSView(context: Context) -> V { let v = V(); v.model = model; return v }
    func updateNSView(_ v: V, context: Context) {}
}

struct CutPicker: View {
    @ObservedObject var model: AppModel
    var narrow = false
    @ViewState private var renaming: Cut.ID?
    @ViewState private var typed = ""
    private var shorts: [Cut] { model.project.cuts.filter { $0.kind == .short } }
    private var own: [Cut] { model.project.cuts.filter { $0.kind == .own } }
    /// Two of someone's own timelines get a tab. The rest are in the + menu, and the open one always shows.
    private var shown: [Cut] {
        let l = Array(own.prefix(narrow ? 1 : 2)); guard let now = own.first(where: { $0.id == model.cutID }), !l.contains(where: { $0.id == now.id }) else { return l }
        return l.dropLast() + [now]
    }
    var body: some View {
        HStack(spacing: 2) {
            if let now = model.cut, now.kind == .nest, let b = model.trail.last, let to = model.project.cuts.first(where: { $0.id == b }) {
                Button { model.closeNest() } label: { HStack(spacing: 5) { Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold)); Text("Back to \(to.title)") }.font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.wave.ui).padding(.horizontal, 12).frame(height: 26).contentShape(Rectangle()) }.buttonStyle(.plain)
                label(now, true)
            } else {
            ForEach(model.project.cuts.filter { CutKind.main.contains($0.kind) } + shown) { c in
                let on = c.id == model.cutID
                Button { model.choose(c.id) } label: { label(c, on) }.buttonStyle(.plain).help(c.name == nil || c.kind == .own ? c.kind.blurb : "").accessibilityAddTraits(on ? .isSelected : [])
                    .contextMenu {
                        Button("Make a copy") { model.choose(c.id); model.addTimeline(copy: true) }
                        if c.kind == .own { Button("Rename…") { typed = c.title; renaming = c.id }; Divider(); Button("Delete") { model.deleteCut(c.id) } }
                    }
            }
            if !model.sentences.isEmpty {
                let now = shorts.first { $0.id == model.cutID }
                Menu {
                    ForEach(shorts) { c in Button("\(c.title)  \(clock(c.duration))") { model.choose(c.id) } }
                    if !shorts.isEmpty { Divider() }
                    Button("Find shorts in Story") { model.findShorts() }
                    if let now { Button("Delete “\(now.title)”") { model.deleteCut(now.id) } }
                } label: { if let now { label(now, true) } else { Text(shorts.isEmpty ? "Shorts" : "Shorts \(shorts.count)").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.second.ui).padding(.horizontal, 12).frame(height: 26).contentShape(Rectangle()) } }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).help("Vertical clips from this video")
            }
            if let c = model.cut {
                Menu {
                    Button("Copy of \(c.title)") { model.addTimeline(copy: true) }
                    Button("Empty timeline") { model.addTimeline(copy: false) }
                    if own.count > shown.count { Divider(); ForEach(own.filter { o in !shown.contains { $0.id == o.id } }) { o in Button("\(o.title)  \(clock(o.duration))") { model.choose(o.id) } } }
                } label: { Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.second.ui).frame(width: 26, height: 26).contentShape(Rectangle()) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).help("Add a timeline").accessibilityLabel("Add a timeline")
            }
            }
        }.alert("Rename timeline", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $typed); Button("Rename") { if let r = renaming { model.renameCut(r, typed) }; renaming = nil }; Button("Cancel", role: .cancel) { renaming = nil }
        }
        .padding(2).background(Theme.card.ui, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
    private func label(_ c: Cut, _ on: Bool) -> some View {
        HStack(spacing: 7) { Text(c.title.count > 18 ? c.title.prefix(16) + "…" : c.title).fontWeight(.medium).foregroundStyle((on ? Theme.text : Theme.second).ui); if on || (!narrow && own.isEmpty) { Text(clock(c.duration)).monospacedDigit().foregroundStyle((on ? Theme.second : Theme.faint).ui) } }
            .font(.system(size: 13)).lineLimit(1).fixedSize().padding(.horizontal, 12).frame(height: 26)
            .background(on ? Theme.hover.ui : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous)).contentShape(Rectangle())
    }
}

struct SidePanel: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(spacing: 0) {
            Tabs(pick: $model.side).padding(10)
            switch model.side { case .chat: ChatPanel(model: model, chat: model.chat); case .ideas: IdeasPanel(model: model); case .adjust: Inspector(model: model, clock: model.clock) }
        }
    }
}

struct CorrectSheet: View {
    @ObservedObject var model: AppModel
    @ViewState var c: AppModel.Correction
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Correct spelling").font(.system(size: 17, weight: .semibold))
            TextField("Words", text: $c.text).textFieldStyle(.roundedBorder).font(.system(size: 14)).onSubmit(save)
            Text("Changes captions and the script. The sound stays the same.").font(.system(size: 12)).foregroundStyle(.secondary)
            HStack { Spacer(); Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction); Button("Correct", action: save).keyboardShortcut(.defaultAction).disabled(c.text.trimmingCharacters(in: .whitespaces).isEmpty) }
        }.padding(22).frame(width: 400)
    }
    private func save() { guard !c.text.trimmingCharacters(in: .whitespaces).isEmpty else { return }; model.correct(c); dismiss() }
}

struct Transport: View {
    @ObservedObject var model: AppModel
    @ObservedObject var clock: PlayClock
    @ViewState private var narrow = false
    var body: some View {
        ZStack {
            HStack { TimeField(model: model, clock: clock, short: narrow); if let x = model.range { Text("\(String(format: "%.1f", x.length)) s marked").font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.accent.ui).lineLimit(1) }; if model.playing, model.pace != 0, model.pace != 1 { Text("\(model.pace < 0 ? "◀ " : "")\(Int(abs(model.pace)))×").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent.ui) }; Spacer() }
            HStack(spacing: 6) {
                Button { model.seek(0) } label: { Image(systemName: "backward.end.fill") }.help("Go to the start").accessibilityLabel("Go to the start")
                Button { model.step(-1) } label: { Image(systemName: "backward.frame.fill") }.help("Back one frame (←)").accessibilityLabel("Back one frame")
                Button { model.togglePlay() } label: { Image(systemName: model.playing ? "pause.fill" : "play.fill").font(.system(size: 18)) }.buttonStyle(IconButton(size: 36)).help("Play or pause (Space)").accessibilityLabel(model.playing ? "Pause" : "Play")
                Button { model.step(1) } label: { Image(systemName: "forward.frame.fill") }.help("Forward one frame (→)").accessibilityLabel("Forward one frame")
            }.buttonStyle(IconButton()).font(.system(size: 13))
            HStack(spacing: 4) {
                Spacer()
                if model.cut != nil, !narrow {
                    lit("repeat", "Loop (\(Shortcut.name(Shortcut.loop.key)))", model.loop) { model.loop.toggle() }
                    lit("grid", "Guides: thirds and safe areas", model.guides) { model.guides.toggle() }
                    lit(model.bigPicture ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", "Large preview (\(Shortcut.name(Shortcut.big.key)))", model.bigPicture) { model.bigPicture.toggle() }.padding(.trailing, 6)
                }
                if narrow, model.cut != nil {
                    Menu {
                        Toggle("Loop", isOn: $model.loop); Toggle("Guides", isOn: $model.guides); Toggle("Large preview", isOn: $model.bigPicture)
                    } label: { Image(systemName: "ellipsis") }.menuStyle(.button).buttonStyle(IconButton(size: 26)).menuIndicator(.hidden).fixedSize().help("Loop, guides and large preview").accessibilityLabel("Preview options")
                }
            }
        }.padding(.horizontal, 16).frame(height: 50).onGeometryChange(for: Bool.self) { $0.size.width < 470 } action: { narrow = $0 }
    }
    private func lit(_ i: String, _ t: String, _ on: Bool, _ go: @escaping () -> Void) -> some View { Button(action: go) { Image(systemName: i).font(.system(size: 12)).foregroundStyle((on ? Theme.accent : Theme.second).ui) }.buttonStyle(IconButton(size: 26)).help(t).accessibilityLabel(t).accessibilityAddTraits(on ? .isSelected : []) }
}

struct TimelineTools: View {
    @ObservedObject var model: AppModel
    @ViewState private var narrow = false
    var body: some View {
        HStack(spacing: 4) {
            Tabs(pick: $model.bottom).frame(width: narrow ? 140 : 168).padding(.trailing, 8)
            tool("arrow.uturn.backward", "Undo", "⌘Z", off: model.undoStack.isEmpty) { model.undo() }
            tool("arrow.uturn.forward", "Redo", "⇧⌘Z", off: model.redoStack.isEmpty) { model.redo() }
            tool("clock.arrow.circlepath", "History and versions", "") { model.showHistory.toggle() }.popover(isPresented: $model.showHistory, arrowEdge: .top) { HistoryPopover(model: model) }
            if model.bottom == .timeline {
                line
                tool("scissors", "Split at the playhead", "⌘B") { model.splitAtPlayhead() }
                tool("trash", "Delete and close the gap", "⌫", off: model.selection.isEmpty && model.captionPick == nil) { model.deleteSelection() }
                tool("plus.square.on.square", "Duplicate", "⌘D", off: model.cut == nil) { model.duplicate() }
                tool("snowflake", "Hold a still frame here", "⇧F") { model.freezeFrame() }
                tool("bookmark", "Marker at the playhead", "M") { model.addMarker() }
                tool("list.bullet", "Marker list", "") { model.showMarkers.toggle() }.popover(isPresented: $model.showMarkers, arrowEdge: .top) { MarkerList(model: model) }
                line
                tool("textformat", "Add a title", "T") { model.addTitle(.headline) }
                tool("circle.lefthalf.filled", "Add an adjustment layer", Shortcut.name(Shortcut.adjustment.key)) { model.addAdjustment() }
                tool("captions.bubble", model.cut?.captions.on == true ? "Turn captions off" : "Turn captions on", "", lit: model.cut?.captions.on == true) { model.edit("Captions") { $0.captions.on.toggle() } }
                tool("rectangle.lefthalf.inset.filled.arrow.left", "Snap to edges", "N", lit: model.snapping) { model.snapping.toggle() }
                Menu { MoreEdits(model: model) } label: { Image(systemName: "ellipsis") }.menuStyle(.button).menuIndicator(.hidden).fixedSize().help("More edits").accessibilityLabel("More edits")
                if !model.selection.isEmpty { VolumeControl(model: model, short: narrow).padding(.leading, narrow ? 4 : 10) }
            }
            Spacer()
            if model.bottom == .timeline {
                Image(systemName: "minus.magnifyingglass").foregroundStyle(Theme.faint.ui)
                Slider(value: Binding(get: { model.zoom <= 0 ? 0 : log(model.zoom / 5) / log(80) }, set: { model.zoom = $0 < 0.02 ? 0 : 5 * pow(80, $0) })).frame(width: narrow ? 70 : 110).controlSize(.mini).tint(Theme.second.ui).accessibilityLabel("Timeline zoom")
                Image(systemName: "plus.magnifyingglass").foregroundStyle(Theme.faint.ui)
            }
        }.buttonStyle(IconButton()).font(.system(size: 13)).padding(.leading, 10).padding(.trailing, 16).frame(height: 44).onGeometryChange(for: Bool.self) { $0.size.width < 1080 } action: { narrow = $0 }
    }
    private var line: some View { Rectangle().fill(Theme.hairline.ui).frame(width: 1, height: 16).padding(.horizontal, 6) }
    private func tool(_ icon: String, _ t: String, _ key: String, off: Bool = false, lit: Bool = false, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Image(systemName: icon).foregroundStyle((lit ? Theme.accent : Theme.text).ui) }.disabled(off).help(key.isEmpty ? t : "\(t) (\(key))").accessibilityLabel(t)
    }
}

struct VolumeControl: View {
    @ObservedObject var model: AppModel
    var short = false
    private var db: Double? { guard let c = model.cut else { return nil }; return c.segments.first { model.selection.contains($0.id) }?.volumeDB ?? c.items.first { model.selection.contains($0.id) && $0.source.flatMap(model.project.clip)?.hasAudio == true }?.volumeDB }
    var body: some View {
        if let db {
            HStack(spacing: 8) {
                Image(systemName: "speaker.wave.2").foregroundStyle(Theme.second.ui)
                Slider(value: Binding(get: { max(-36, min(12, db)) }, set: { v in let ids = model.selection; model.live("Volume") { c in ids.forEach { c.setVolume($0, db: v <= -35.5 ? -60 : v.rounded()) } } }), in: -36...12, onEditingChanged: { if !$0 { model.endLive() } }).frame(width: short ? 64 : 100).controlSize(.mini).tint(Theme.second.ui).accessibilityLabel("Volume of selected clips")
                Text(db <= -59.5 ? "Off" : String(format: "%+.0f dB", db)).font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.second.ui).fixedSize()
            }.help("Volume of the selected clips")
        }
    }
}

struct ScriptPanel: View {
    @ObservedObject var model: AppModel
    @ViewState private var request = ""
    @ViewState private var showReview = false
    @ViewState private var finding = false
    private var canSend: Bool { !request.trimmingCharacters(in: .whitespaces).isEmpty && !model.chat.working }
    var body: some View {
        if let cut = model.cut {
            VStack(spacing: 0) {
                PanelTitle("Script") { reviewButton(cut); Button { finding.toggle() } label: { Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle((finding ? Theme.accent : Theme.second).ui) }.buttonStyle(IconButton(size: 26)).help("Find and replace words").accessibilityLabel("Find and replace words") }
                if model.openQuestions.count > 0 || showReview { details(cut) }
                if finding { FindBar(model: model) }
                Rectangle().fill(Theme.hairline.ui).frame(height: 1)
                if model.sentences.isEmpty {
                    VStack(spacing: 8) { Image(systemName: "text.quote").font(.system(size: 26)).foregroundStyle(Theme.faint.ui); Text("No speech in this footage").font(.system(size: 14, weight: .semibold)); Text("Cut it on the timeline, or ask Claude for what you'd like. When someone talks, their words show up here and you can edit the video by deleting them.").font(.system(size: 12)).foregroundStyle(Theme.second.ui).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true); Button("Look at the footage") { model.browser = .media }.buttonStyle(PillButton()).padding(.top, 6) }.padding(24).frame(maxHeight: .infinity)
                } else { ScriptView(model: model) }
                if model.side != .chat { HStack(spacing: 8) {
                    TextField("", text: $request, prompt: Text("Ask for a change to this cut").foregroundStyle(Theme.faint.ui)).textFieldStyle(.plain).onSubmit(send).accessibilityLabel("Ask Claude for a change to this cut")
                    Button(action: send) { Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold)).foregroundStyle((canSend ? Theme.base : Theme.faint).ui).frame(width: 26, height: 26).background((canSend ? Theme.text : Theme.hover).ui, in: Circle()) }.buttonStyle(.plain).disabled(!canSend).help("Send to Claude").accessibilityLabel("Send to Claude")
                }.font(.system(size: 13)).padding(.leading, 14).padding(.trailing, 6).frame(height: 38).background(Theme.raised.ui, in: RoundedRectangle(cornerRadius: 19)).padding(10) }
            }
        }
    }
    private func send() { guard canSend else { return }; model.ask(request); request = "" }

    @ViewBuilder private func reviewButton(_ cut: Cut) -> some View {
        if cut.reviewIsCurrent {
            Button { showReview.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: cut.notes.isEmpty ? "checkmark.circle" : "exclamationmark.circle").foregroundStyle((cut.notes.isEmpty ? Theme.second : Theme.accent).ui)
                    Text(cut.notes.isEmpty ? "Joins sound clean" : "\(cut.notes.count) to check")
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).rotationEffect(.degrees(showReview ? 180 : 0))
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.second.ui).padding(.trailing, 6)
        } else if !model.busy { Button("Check the joins") { model.reviewAgain() }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.wave.ui).padding(.trailing, 6).help("Listen to this cut again after your changes") }
    }

    private func details(_ cut: Cut) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            let asks = model.openQuestions.count
            if asks > 0 { Label("\(asks) edit\(asks == 1 ? "" : "s") may change your meaning. Look for “Check this”.", systemImage: "exclamationmark.triangle").foregroundStyle(Theme.accent.ui) }
            if showReview, cut.reviewIsCurrent {
                ForEach(cut.reviewLog, id: \.self) { Text($0).foregroundStyle(Theme.second.ui) }
                ForEach(cut.notes.prefix(8)) { n in Button { model.seek(max(0, n.time - 1)) } label: { HStack(alignment: .firstTextBaseline, spacing: 8) { Text(clock(n.time, tenths: true)).monospacedDigit().foregroundStyle(Theme.wave.ui); Text(n.text).multilineTextAlignment(.leading) } }.buttonStyle(.plain) }
                if cut.notes.count > 8 { Text("and \(cut.notes.count - 8) more, marked on the timeline") }
            }
        }.font(.system(size: 12)).padding(.horizontal, 16).padding(.bottom, 12).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Progress and short confirmations, floating at the top only when there's something to say.
struct Toast: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Group {
            if let p = model.exportProgress { bubble { ProgressView(value: p).frame(width: 140); Text("Exporting \(Int(p * 100))%").monospacedDigit() } }
            else if let w = model.working { bubble { ProgressView().controlSize(.small); Text(w); if w.hasPrefix("Claude") { Button("Stop") { model.stopWork() }.buttonStyle(.plain).foregroundStyle(Theme.wave.ui) } } }
            else if model.preparing { bubble { ProgressView().controlSize(.small); Text("Preparing the preview") } }
            else if let b = model.banner {
                bubble {
                    if let i = b.icon { Image(systemName: i).foregroundStyle(Theme.accent.ui) }
                    Text(b.text).lineLimit(5).fixedSize(horizontal: false, vertical: true)
                    if let a = b.action { Button(a) { b.run?(); if model.banner?.id == b.id { model.banner = nil } }.buttonStyle(.plain).foregroundStyle(Theme.wave.ui) }
                    if let a = b.more { Button(a) { b.runMore?() }.buttonStyle(.plain).foregroundStyle(Theme.wave.ui) }
                    if let u = b.share { ShareLink(item: u) { Text("Share…") }.buttonStyle(.plain).foregroundStyle(Theme.wave.ui) }
                    Button { model.banner = nil } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }.buttonStyle(.plain).foregroundStyle(Theme.second.ui).accessibilityLabel("Dismiss")
                }
            }
        }
    }
    private func bubble<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        HStack(spacing: 12, content: c).font(.system(size: 13)).padding(.horizontal, 16).padding(.vertical, 11).frame(minHeight: 40).frame(maxWidth: 560).fixedSize(horizontal: false, vertical: true)
            .background(Theme.raised.ui, in: RoundedRectangle(cornerRadius: 20)).overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Theme.hairline.ui)).shadow(color: .black.opacity(0.45), radius: 16, y: 6)
    }
}

struct ExportSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @ViewState private var format = Exporter.Preset(rawValue: UserDefaults.standard.string(forKey: "exportFormat") ?? "").map(AppModel.Format.movie) ?? .movie(.hd)
    @ViewState private var also: Set<UUID> = []
    @ViewState private var part = false
    @ViewState private var fps = 0.0
    @ViewState private var limited = false
    @ViewState private var bare = false
    @ViewState private var mb = 25.0
    private var isMovie: Bool { if case .movie(let p) = format { p != .sound } else { false } }
    private var options: Exporter.Options { var o = Exporter.Options(); if part, !many { o.range = model.range }; if isMovie, fps > 0 { o.fps = fps }; if limited, canLimit { o.megabytes = max(0.1, mb) }; o.bare = bare && isMovie; return o }
    private var canLimit: Bool { if case .movie(let p) = format { p.canLimit } else { false } }
    private var movie: Exporter.Preset? { if case .movie(let p) = format { p } else { nil } }
    private var many: Bool { !also.isEmpty }
    private var isFile: Bool { if case .movie = format { false } else { format != .captions && format != .vtt } }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Export \(model.cut?.title ?? "")").font(.system(size: 17, weight: .semibold))
            Picker("Format", selection: $format) {
                Section("Finished file") { ForEach(Exporter.Preset.allCases, id: \.self) { Text($0.title).tag(AppModel.Format.movie($0)) } }
                Section("For other editors") { ForEach([AppModel.Format.finalCut, .premiere, .otio, .captions, .vtt], id: \.self) { Text($0.title).tag($0) } }
            }
            if let c = model.cut {
                if case .movie(let p) = format, p != .sound { let s = size(c, p); Text("\(Int(s.width)) × \(Int(s.height)), \(clock(options.range?.length ?? c.fullDuration))").font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary) }
                if c.canvas.hdr == true, isMovie, movie?.isClear != true, movie != .gif, movie != .webm { Text(format == .movie(.prores) ? "HDR, 10-bit ProRes." : "HDR, 10-bit HEVC. Players without HDR show it with ordinary brightness.").font(.system(size: 12)).foregroundStyle(.secondary) }
                if let x = model.range { Toggle("Only the marked part, \(clock(x.start, tenths: true)) to \(clock(x.end, tenths: true))", isOn: $part).toggleStyle(.checkbox).disabled(many) }
                if isMovie, !many || movie?.isClear == true { Toggle("Only titles, captions and overlays, without the main footage", isOn: $bare).toggleStyle(.checkbox) }
                if let m = movie, let t = note(m, c) { Text(t).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                if isMovie { Picker("Frames per second", selection: $fps) { Text(movie == .gif ? "15, for a small file" : "Same as footage").tag(0.0); ForEach([23.976, 24, 25, 29.97, 30, 50, 60], id: \.self) { Text($0.formatted()).tag($0) } } }
                if canLimit {
                    HStack { Toggle("Keep the file under", isOn: $limited).toggleStyle(.checkbox); TextField("", value: $mb, format: .number).frame(width: 60).disabled(!limited).multilineTextAlignment(.trailing).accessibilityLabel("Megabytes"); Text("MB"); Spacer() }
                    if limited { Text("The picture gets smaller if that's needed to keep it clean.").font(.system(size: 12)).foregroundStyle(.secondary) }
                }
                let left = Exporter.leftOut(c, open: format == .otio)
                if isFile, !left.isEmpty { Text("These stay behind, because other editors can't read them: \(left.joined(separator: ", ")).").foregroundStyle(Theme.accent.ui).fixedSize(horizontal: false, vertical: true) }
                let others = model.project.cuts.filter { $0.id != c.id && !$0.segments.isEmpty && $0.kind != .nest }
                if !others.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Export these too")
                        ScrollView { VStack(alignment: .leading, spacing: 5) { ForEach(others) { o in Toggle("\(o.title), \(clock(o.duration))", isOn: Binding(get: { also.contains(o.id) }, set: { if $0 { also.insert(o.id) } else { also.remove(o.id) } })).toggleStyle(.checkbox) } }.frame(maxWidth: .infinity, alignment: .leading) }.frame(height: min(120, Double(others.count) * 23))
                    }
                }
            }
            let n = model.openQuestions.count
            if n > 0 { Text("\(n) edit\(n == 1 ? "" : "s") may change what you meant. \(n == 1 ? "It's" : "They're") marked “Check this” in the script.").foregroundStyle(Theme.accent.ui).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer(); Button(n > 0 ? "Go back and check" : "Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button((n > 0 ? "Export anyway" : many ? "Export \(also.count + 1) cuts" : "Export") + "…") { if let movie { UserDefaults.standard.set(movie.rawValue, forKey: "exportFormat") }; dismiss(); let f = format, ids = also, o = options; DispatchQueue.main.async { if ids.isEmpty { model.export(f, options: o) } else { model.exportAll(ids.union(model.cutID.map { [$0] } ?? []), f, options: o) } } }.keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 460).onAppear { part = model.range != nil }
    }
    private func size(_ c: Cut, _ p: Exporter.Preset) -> CGSize { Compositor.renderSize(c, model.project, short: p.short(for: Compositor.renderSize(c, model.project))) }
    private func note(_ p: Exporter.Preset, _ c: Cut) -> String? {
        switch p {
        case .alpha: "Empty parts stay see-through, for laying over video in another editor. The file is large."
        case .webm: "Small, and plays in every browser. For YouTube, Instagram and phones, choose a video above instead. It takes longer to write."
        case .webmClear: "Empty parts stay see-through in Chrome, Edge, Firefox and OBS. Safari fills them in. It takes longer to write."
        case .frames: "One picture for every frame, in a folder. Empty parts stay see-through. There's no sound."
        case .gif: (options.range?.length ?? c.fullDuration) > Exporter.longestGIF + 0.01 ? "A GIF can be up to \(Int(Exporter.longestGIF)) seconds. Mark a shorter part with I and O first." : "Plays by itself, over and over, without sound. Short parts make the best GIFs."
        default: nil
        }
    }
}

struct SettingsView: View {
    enum Page: String, CaseIterable { case general = "General", ai = "AI", keys = "Keys" }
    @ObservedObject var model: AppModel
    @AppStorage("maySendTranscript") private var maySend = false
    @AppStorage("settingsPage") private var page = Page.general
    @ViewState private var keys = 0
    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $page) { ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().frame(width: 280).padding(.top, 14)
            Form { switch page { case .general: general; case .ai: ai; case .keys: single } }.formStyle(.grouped)
        }.frame(width: 540, height: 620)
    }
    @AppStorage("look") private var look = Theme.Look.dark
    @ViewBuilder private var general: some View {
            Section { Picker("Appearance", selection: $look) { ForEach(Theme.Look.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.onChange(of: look) { Theme.wear(look) } }
            Section("Learned from your corrections") {
                if model.prefs.rules.isEmpty { Text("Nothing yet. If you put the same kind of thing back \(Preferences.needed) times, MANIAIC stops removing it.").foregroundStyle(.secondary) }
                ForEach(Array(model.prefs.rules).sorted { $0.rawValue < $1.rawValue }, id: \.self) { r in HStack { Text(r.text); Spacer(); Button("Forget") { model.forget(r) } } }
            }
            Section("Pace") {
                if let s = model.prefs.style { HStack { VStack(alignment: .leading) { Text("Paced like \(s.name)"); Text(s.summary).font(.system(size: 11)).foregroundStyle(.secondary) }; Spacer(); Button("Forget") { model.prefs.style = nil; model.savePrefs() } } }
                HStack { Text("Learn the pace of a finished video, and cut new footage the same way.").foregroundStyle(.secondary); Spacer(); Button("Choose…") { model.learnStyle() }.disabled(model.busy) }
            }
            if TinySpeech.available {
                Section("Speech to text") {
                    Picker("Engine", selection: Binding(get: { model.prefs.speech ?? .best }, set: { model.prefs.speech = $0 == .best ? nil : $0; model.savePrefs() })) { ForEach(SpeechChoice.allCases, id: \.self) { Text($0.title).tag($0) } }
                    Text("Both run on this Mac. Apple's is a little better in English and hears “um”, so fillers can be cut. TinyASR is open source, far better in Indian languages, and knows many that Apple's doesn't. It downloads 30 to 40 MB the first time it hears a language.").foregroundStyle(.secondary)
                }
            }
            Section("Playback") { Toggle("Use small copies of 4K footage while editing", isOn: $model.proxies); Text("Exports always use your original files.").foregroundStyle(.secondary) }
    }
    @ViewBuilder private var ai: some View {
            ConnectSettings()
            Section("Claude") {
                Toggle("Send transcripts to Claude without asking", isOn: $maySend)
                Text(Planner.claudePath() == nil ? "Claude Code isn't installed on this Mac." : "Uses the Claude Code sign-in on this Mac. Words, titles, file names and pictures you attach are sent, never video or sound. Claude only takes its own stills from a cut if you turn that on under + in the chat.").foregroundStyle(.secondary)
            }
            JevSettings()
    }
    @ViewBuilder private var single: some View {
            Section { ForEach(Shortcut.allCases) { KeyRow(s: $0, change: $keys) }; if keys != 0 || !Shortcut.custom.isEmpty { Button("Put them all back") { Shortcut.custom = [:]; keys += 1 } } }
    }
}

/// Click, then press the new key.
struct KeyRow: View {
    let s: Shortcut
    @Binding var change: Int
    @ViewState private var watch: Any?
    var body: some View {
        HStack {
            Text(s.title); Spacer()
            Button(watch != nil ? "Press a key" : { _ = change; return Shortcut.name(s.key) }()) { watch == nil ? listen() : stop() }.monospaced()
        }.onDisappear { stop() }
    }
    private func stop() { if let w = watch { NSEvent.removeMonitor(w) }; watch = nil }
    private func listen() {
        watch = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            MainActor.assumeIsolated {
                if e.keyCode != 53, e.modifierFlags.intersection([.command, .control, .option]).isEmpty, let c = e.characters, c.count == 1, c.unicodeScalars.first.map({ $0.value >= 32 && $0.value != 127 && $0.value < 0xF700 }) == true {
                    // One key does one thing: whoever had it loses it.
                    var m = Shortcut.custom; if let had = Shortcut.on(c), had != s { m[had.rawValue] = "" }; m[s.rawValue] = c; Shortcut.custom = m; change += 1
                }
                stop()
            }
            return nil
        }
    }
}

struct FindBar: View {
    @ObservedObject var model: AppModel
    @ViewState private var what = ""
    @ViewState private var new = ""
    @ViewState private var n = 0
    private var found: [Project.Match] { what.trimmingCharacters(in: .whitespaces).isEmpty ? [] : model.project.find(what) }
    var body: some View {
        let f = found
        VStack(spacing: 6) {
            HStack(spacing: 6) { field("Find", $what).onSubmit { go(f) }; Text(what.isEmpty ? "" : f.isEmpty ? "None" : "\(f.count) found").font(.system(size: 11)).foregroundStyle(Theme.second.ui).frame(width: 56); Button("Next") { go(f) }.controlSize(.small).disabled(f.isEmpty) }
            HStack(spacing: 6) { field("Replace with", $new); Button("Replace all") { let k = model.replaceWords(what, with: new); model.banner = .init(text: "Replaced \(k). The sound stays the same.", action: "Undo") { model.undo() } }.controlSize(.small).disabled(f.isEmpty || new.trimmingCharacters(in: .whitespaces).isEmpty) }
        }.font(.system(size: 12)).padding(.horizontal, 14).padding(.bottom, 10)
    }
    private func field(_ p: String, _ b: Binding<String>) -> some View { TextField("", text: b, prompt: Text(p).foregroundStyle(Theme.faint.ui)).textFieldStyle(.plain).padding(.horizontal, 8).frame(height: 26).background(Theme.raised.ui, in: RoundedRectangle(cornerRadius: 6)).accessibilityLabel(p) }
    private func go(_ f: [Project.Match]) {
        guard !f.isEmpty else { return }; let m = f[n % f.count]; n += 1
        model.reveal = m
        if let c = model.project.clip(m.clip), let t = model.cut?.timelineTime(source: m.clip, at: c.words[m.words.lowerBound].span.mid) { model.seek(t) }
    }
}
