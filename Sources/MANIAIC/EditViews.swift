import AVFoundation
import SwiftUI
import ManiaicCore

// MARK: Source view

/// Watch footage, mark the part to use, and put it in the cut.
/// A 3D model before it's on the timeline. Drag to look around it.
private struct ModelPicture: View {
    let clip: SourceClip
    @ViewState private var made: Model?
    @ViewState private var picture: CGImage?
    private struct Side: Equatable { var ready: Bool, yaw: Double, pitch: Double }
    @ViewState private var yaw = -28.0
    @ViewState private var pitch = 14.0
    @ViewState private var from: (Double, Double)?
    var body: some View {
        Color.black.overlay { if let i = picture { Image(decorative: i, scale: 1).resizable().scaledToFit() } else { ProgressView().controlSize(.small) } }
            .contentShape(Rectangle())
            .gesture(DragGesture().onChanged { d in let f = from ?? (yaw, pitch); from = f; yaw = f.0 + d.translation.width * 0.5; pitch = min(max(f.1 + d.translation.height * 0.5, -90), 90) }.onEnded { _ in from = nil })
            .accessibilityLabel("3D model \(clip.name)").help("Drag to look around it")
            .task(id: clip.path) { picture = nil; made = try? await Model.load(clip.url) }
            // Never drawn while the window is being laid out: that would ask for another layout, for ever.
            .task(id: Side(ready: made != nil, yaw: yaw, pitch: pitch)) { if let m = made { let (a, b) = (yaw, pitch); picture = await Task.detached { m.poster(900, yaw: a, pitch: b) }.value ?? picture } }
    }
}

struct SourcePanel: View {
    @ObservedObject var model: AppModel
    @ObservedObject var clock: PlayClock
    @ObservedObject var thumbs: ThumbStore
    var body: some View {
        if let c = model.sourceClip {
            VStack(spacing: 0) {
                ZStack {
                    if c.isModel { ModelPicture(clip: c) }
                    else if c.isImage { Color.black.overlay { if let i = NSImage(contentsOfFile: c.path) { Image(nsImage: i).resizable().scaledToFit() } } }
                    else if c.hasVideo { PlayerSurface(player: model.sourcePlayer) }
                    else { Color.black.overlay { Wave(levels: c.levels).padding(30) } }
                }.overlay(alignment: .topLeading) { ViewerSwitch(model: model).padding(10) }
                VStack(spacing: 8) {
                    if !c.isImage { Scrub(model: model, clock: clock, clip: c).frame(height: 30) }
                    HStack(spacing: 6) {
                        if !c.isImage {
                            Button { model.toggleSource() } label: { Image(systemName: model.sourceRate != 0 ? "pause.fill" : "play.fill") }.help("Play or pause (Space)").accessibilityLabel(model.sourceRate != 0 ? "Pause footage" : "Play footage")
                            Button { model.mark(start: true) } label: { Image(systemName: "arrow.right.to.line") }.help("Use it from here (\(Shortcut.name(Shortcut.markIn.key)))").accessibilityLabel("Mark start")
                            Button { model.mark(start: false) } label: { Image(systemName: "arrow.left.to.line") }.help("Use it up to here (\(Shortcut.name(Shortcut.markOut.key)))").accessibilityLabel("Mark end")
                            Text(MANIAIC.clock(clock.time, tenths: true)).foregroundStyle(Theme.second.ui).monospacedDigit().font(.system(size: 12)).fixedSize()
                            if let s = model.sourceSpan, model.source?.from != nil || model.source?.to != nil { Text(String(format: "%.1f s marked", s.length)).font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.accent.ui).lineLimit(1) }
                        }
                        Spacer(minLength: 4)
                        add("Insert", "Push the rest along", .insert) { model.use(.insert) }
                        add("Overwrite", "Cover what's there; nothing moves", .overwrite) { model.use(.overwrite) }
                        add("On top", "Lay it over the cut", .onTop) { model.useOnTop() }
                        Menu { Button("Add to the end") { model.use(.append) }; Button("Replace the selected clip") { model.use(.replace) }; Button("Fit to the marked range") { model.use(.fit) } } label: { Image(systemName: "ellipsis") }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(IconButton(size: 28)).fixedSize().help("More ways to add it").accessibilityLabel("More ways to add it")
                    }.buttonStyle(IconButton())
                }.padding(.horizontal, 14).padding(.vertical, 10)
            }
        }
    }
    private func add(_ t: String, _ why: String, _ k: Shortcut, _ go: @escaping () -> Void) -> some View { Button(t, action: go).buttonStyle(PillButton()).disabled(model.cut == nil || model.sourceSpan == nil).help("\(why) (\(Shortcut.name(k.key)))") }

    /// The whole clip as a strip: its frames, the marked part, and where playback is.
    private struct Scrub: View {
        @ObservedObject var model: AppModel
        @ObservedObject var clock: PlayClock
        let clip: SourceClip
        @ViewState private var grab: Grab?
        enum Grab { case head, from, to }
        var body: some View {
            GeometryReader { g in
                let w = g.size.width, k = w / max(clip.duration, 0.01), a = (model.source?.from ?? 0) * k, b = (model.source?.to ?? clip.duration) * k, marked = model.source?.from != nil || model.source?.to != nil
                ZStack(alignment: .leading) {
                    Theme.base.ui
                    Wave(levels: clip.levels).opacity(0.55)
                    if marked {
                        Rectangle().fill(.black.opacity(0.55)).frame(width: max(0, a)); Rectangle().fill(.black.opacity(0.55)).frame(width: max(0, w - b)).offset(x: b)
                        Rectangle().strokeBorder(Theme.accent.ui, lineWidth: 2).frame(width: max(4, b - a)).offset(x: a)
                    }
                    Rectangle().fill(Theme.text.ui).frame(width: 2).offset(x: min(w - 2, clock.time * k))
                }.clipShape(RoundedRectangle(cornerRadius: 5)).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                        if grab == nil { model.stopSource(); grab = marked && model.source?.from != nil && abs(d.startLocation.x - a) < 6 ? .from : marked && model.source?.to != nil && abs(d.startLocation.x - b) < 6 ? .to : .head }
                        let t = min(max(0, d.location.x / k), clip.duration), r = model.project.rate
                        switch grab { case .from: model.source?.from = r.snap(min(t, (model.source?.to ?? clip.duration) - r.frame)); case .to: model.source?.to = r.snap(max(t, (model.source?.from ?? 0) + r.frame)); default: break }
                        model.seekSource(t)
                    }.onEnded { _ in grab = nil })
            }.accessibilityLabel("Footage position")
        }
    }
}

/// Flips between the cut and the footage being watched.
struct ViewerSwitch: View {
    @ObservedObject var model: AppModel
    var body: some View {
        if let c = model.sourceClip {
            HStack(spacing: 2) {
                side("Cut", !model.watchingSource) { model.showCut() }
                side(c.name.count > 24 ? c.name.prefix(22) + "…" : c.name, model.watchingSource) { model.watch(c) }
                Button { model.closeSource() } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.8)).frame(width: 22, height: 22).contentShape(Rectangle()) }.buttonStyle(.plain).help("Close this footage").accessibilityLabel("Close footage")
            }.padding(2).background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
        }
    }
    private func side(_ t: String, _ on: Bool, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Text(t).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(on ? 1 : 0.7)).lineLimit(1).padding(.horizontal, 9).frame(height: 22).background(.white.opacity(on ? 0.2 : 0), in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: Guides

/// Thirds, the middle, and the area that's safe for words on any screen.
struct Guides: View {
    let shape: CGSize
    var body: some View {
        Canvas { g, s in
            let r = AVMakeRect(aspectRatio: shape, insideRect: CGRect(origin: .zero, size: s))
            var thirds = Path(); for f in [1.0 / 3, 2.0 / 3] { thirds.move(to: CGPoint(x: r.minX + r.width * f, y: r.minY)); thirds.addLine(to: CGPoint(x: r.minX + r.width * f, y: r.maxY)); thirds.move(to: CGPoint(x: r.minX, y: r.minY + r.height * f)); thirds.addLine(to: CGPoint(x: r.maxX, y: r.minY + r.height * f)) }
            var safe = Path(); safe.addRect(r.insetBy(dx: r.width * 0.05, dy: r.height * 0.05)); safe.addRect(r.insetBy(dx: r.width * 0.1, dy: r.height * 0.1))
            var mid = Path(); mid.move(to: CGPoint(x: r.midX - 9, y: r.midY)); mid.addLine(to: CGPoint(x: r.midX + 9, y: r.midY)); mid.move(to: CGPoint(x: r.midX, y: r.midY - 9)); mid.addLine(to: CGPoint(x: r.midX, y: r.midY + 9))
            for p in [thirds, safe, mid] { g.stroke(p, with: .color(.black.opacity(0.35)), lineWidth: 2.5) }
            g.stroke(thirds, with: .color(.white.opacity(0.45)), lineWidth: 1); g.stroke(safe, with: .color(Theme.accent.ui.opacity(0.8)), style: StrokeStyle(lineWidth: 1, dash: [5, 4])); g.stroke(mid, with: .color(.white.opacity(0.8)), lineWidth: 1)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

// MARK: Transport pieces

/// The time under the picture. Click it to type one.
struct TimeField: View {
    @ObservedObject var model: AppModel
    @ObservedObject var clock: PlayClock
    @ViewState private var typing = false
    @ViewState private var text = ""
    @FocusState private var focused: Bool
    /// Reads 90, 1:30, 1:30.5, 0:01:30, or +2 and -2 to move from here.
    static func read(_ s: String, from now: Double) -> Double? {
        var t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."); let sign = t.first
        if sign == "+" || sign == "-" { t.removeFirst() }
        let p = t.split(separator: ":", omittingEmptySubsequences: false).map { Double($0) }; guard (1...3).contains(p.count), !p.contains(where: { $0 == nil || $0! < 0 || !$0!.isFinite }) else { return nil }
        let v = p.reduce(0) { $0 * 60 + $1! }; return sign == "+" ? now + v : sign == "-" ? now - v : v
    }
    var body: some View {
        if typing {
            TextField("", text: $text, prompt: Text("1:30")).textFieldStyle(.plain).font(.system(size: 12).monospacedDigit()).padding(.horizontal, 6).frame(width: 74, height: 24).background(Theme.raised.ui, in: RoundedRectangle(cornerRadius: 5)).focused($focused)
                .onAppear { focused = true }.onSubmit { if let t = Self.read(text, from: clock.time) { model.seek(t) }; typing = false }.onExitCommand { typing = false }.onChange(of: focused) { if !focused { typing = false } }.accessibilityLabel("Go to time")
        } else {
            Button { text = ""; typing = true } label: {
                (Text(MANIAIC.clock(clock.time, tenths: true)) + Text("  /  \(MANIAIC.clock(model.cut?.fullDuration ?? 0, tenths: true))").foregroundStyle(Theme.faint.ui)).font(.system(size: 12).monospacedDigit()).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Click to type a time. +2 or -2 moves from here.").accessibilityLabel("Time. Click to type one.")
        }
    }
}

/// Edits that don't need a button of their own. Shown in the menu bar and beside the timeline tools.
struct MoreEdits: View {
    @ObservedObject var model: AppModel
    private func item(_ t: String, _ s: Shortcut?, _ go: @escaping () -> Void) -> some View { Button(s.map { "\(t)  (\(Shortcut.name($0.key)))" } ?? t, action: go) }
    var body: some View {
        let any = model.cut != nil, r = model.range != nil
        Group {
            item("Mark Start", .markIn) { model.mark(start: true) }; item("Mark End", .markOut) { model.mark(start: false) }
            item("Mark the Selection", nil) { model.markSelection() }; item("Clear Marks", .clearMarks) { model.clearMarks() }.disabled(model.markIn == nil && model.markOut == nil)
            item("Delete Marked Range", nil) { model.deleteRange() }.disabled(!r)
        }.disabled(!any)
        Divider()
        Group {
            item("Take Out and Leave a Gap", .lift) { model.lift() }.disabled(model.selection.isEmpty && !r)
            item("Trim Start to Playhead", .trimStart) { model.trimToPlayhead(.head) }; item("Trim End to Playhead", .trimEnd) { model.trimToPlayhead(.tail) }; item("Move Nearest Join Here", .joinHere) { model.joinToPlayhead() }
            item("Turn Clips Off or On", .off) { model.toggleOff() }; item("Even Out Level", nil) { model.evenOut() }
            item("Clean Up with Jev", nil) { model.cleanUp() }.disabled(model.busy || model.sentences.isEmpty)
            Button("Nest Clips") { model.nest() }.disabled(model.selection.isEmpty); Button("Open Nested Clip") { if let c = model.nestedTarget { model.openNest(c) } }.disabled(model.nestedTarget == nil); Button("Take Nested Clip Apart") { model.takeApart() }.disabled(model.nestedTarget == nil)
            Toggle("Cameras", isOn: Binding(get: { model.showCameras }, set: { _ in model.toggleCameras() }))
            Menu("Add Colour") { ForEach([("Black", "#000000"), ("White", "#FFFFFF"), ("Grey", "#808080"), ("Blue", "#1F3A5F"), ("Orange", "#E8833A")], id: \.0) { n, h in Button(n) { model.addSolid(h) } } }
        }.disabled(!any)
        Divider()
        Toggle("Loop  (\(Shortcut.name(Shortcut.loop.key)))", isOn: $model.loop); Toggle("Guides", isOn: $model.guides); Toggle("Large Preview  (\(Shortcut.name(Shortcut.big.key)))", isOn: $model.bigPicture)
    }
}

// MARK: Captions

/// Every caption line, to read, retype, split, join and time.
struct CaptionsPanel: View {
    @ObservedObject var model: AppModel
    /// Not observed: only the line being spoken matters, and that changes far less often than the time.
    let clock: PlayClock
    @ViewState private var here: UUID?
    var body: some View {
        let lines = model.captionLines, on = model.cut?.captions.on == true, own = model.cut?.captions.lines != nil
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Toggle("Show captions", isOn: Binding(get: { on }, set: { v in model.edit("Captions") { $0.captions.on = v } })).toggleStyle(.checkbox)
                Spacer()
                Button("Style") { model.browser = .text }.help("Fonts, colours and size are in the Text tab")
                Menu("File") {
                    Button("Import SRT or VTT…") { model.importCaptions() }
                    Button("Save as SRT…") { model.export(.captions) }.disabled(lines.isEmpty); Button("Save as VTT…") { model.export(.vtt) }.disabled(lines.isEmpty)
                    Divider()
                    Button("Follow the Spoken Words Again") { model.edit("Automatic captions") { $0.captions.lines = nil } }.disabled(!own)
                }.menuStyle(.button).fixedSize()
            }.controlSize(.small).font(.system(size: 12)).padding(.horizontal, 14).padding(.bottom, 10)
            Rectangle().fill(Theme.hairline.ui).frame(height: 1)
            if lines.isEmpty {
                VStack(spacing: 10) { Text("No captions here yet. They come from the words spoken in this cut, or from a file.").multilineTextAlignment(.center).foregroundStyle(Theme.second.ui); Button("Import SRT or VTT…") { model.importCaptions() }.buttonStyle(PillButton()); Button("Add a line at the playhead") { add(lines) }.buttonStyle(PillButton()) }.font(.system(size: 12)).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { p in
                    ScrollView { LazyVStack(spacing: 0) { ForEach(Array(lines.enumerated()), id: \.1.id) { i, l in CaptionRow(model: model, line: l, here: here == l.id, last: i == lines.count - 1, now: { clock.time }).id(l.id) } }.padding(.vertical, 6) }
                        .onAppear { if let l = lines.first(where: { $0.end > clock.time }) { p.scrollTo(l.id, anchor: .center) } }
                        .onChange(of: here) { if let here, !(NSApp.keyWindow?.firstResponder is NSText) { p.scrollTo(here, anchor: .center) } }   // not while someone is typing
                }
                HStack { Text(own ? "Edited by hand. Lines move with the clips under them." : "Made from the words you said.").foregroundStyle(Theme.faint.ui); Spacer(); Button("Add line") { add(lines) }.controlSize(.small) }.font(.system(size: 11)).padding(.horizontal, 14).padding(.vertical, 9)
            }
        }.onReceive(clock.$time) { t in let n = lines.first { t >= $0.start && t < $0.end }?.id; if n != here { here = n } }
    }
    private func add(_ lines: [Subtitle]) {
        let t = clock.time, next = lines.first { $0.start > t }?.start ?? .infinity; guard !lines.contains(where: { t >= $0.start && t < $0.end - 0.05 }), next - t > 0.3 else { model.say("There's already a caption here. Move the playhead to a gap, or split that line."); return }
        model.captions("Add caption") { $0.append(Subtitle(start: t, end: min(t + 2, next), text: "New caption")) }
    }
}

private struct CaptionRow: View {
    @ObservedObject var model: AppModel
    let line: Subtitle, here: Bool, last: Bool, now: () -> Double
    @ViewState private var text = ""
    @FocusState private var focused: Bool
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Button { model.seek(line.start + 0.01) } label: { VStack(alignment: .leading, spacing: 1) { Text(clock(line.start, tenths: true)).foregroundStyle((here ? Theme.accent : Theme.wave).ui); Text(String(format: "%.1f s", line.end - line.start)).foregroundStyle(Theme.faint.ui) }.font(.system(size: 11).monospacedDigit()).frame(width: 46, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain).help("Go to this line")
            TextField("", text: $text, axis: .vertical).textFieldStyle(.plain).font(.system(size: 13)).focused($focused).onSubmit { focused = false }.onChange(of: focused) { if !focused { commit() } else { model.seek(line.start + 0.01) } }.accessibilityLabel("Caption at \(clock(line.start))")
            Menu {
                Button("Split in Two") { commit(); model.captions("Split caption") { $0.split(line.id) } }.disabled(!line.text.contains(" "))
                Button("Join with the Next Line") { commit(); model.captions("Join captions") { $0.merge(line.id) } }.disabled(last)
                Divider()
                Button("Start at the Playhead") { time(now(), line.end) }.disabled(now() >= line.end - 0.1); Button("End at the Playhead") { time(line.start, now()) }.disabled(now() <= line.start + 0.1)
                Divider()
                Button("Delete") { model.captions("Delete caption") { $0.removeAll { $0.id == line.id } } }
            } label: { Image(systemName: "ellipsis").foregroundStyle(Theme.second.ui) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("More for this caption")
        }.padding(.horizontal, 14).padding(.vertical, 7).background((here ? Theme.raised.ui : .clear))
            .onAppear { text = line.text }.onChange(of: line.text) { if !focused { text = line.text } }.onDisappear { commit() }
    }
    private func commit() { if text != line.text, !text.isEmpty || !focused, model.cut?.id != nil { model.setCaption(line.id, text) } }
    private func time(_ a: Double, _ b: Double) { let r = model.project.rate; model.captions("Time caption") { ls in if let i = ls.firstIndex(where: { $0.id == line.id }) { ls[i].start = r.snap(a); ls[i].end = r.snap(b); ls[i].words = nil } } }
}

// MARK: Markers

struct MarkerList: View {
    @ObservedObject var model: AppModel
    static let colours = ["#8CC4E4", "#FF6B5E", "#FFB454", "#7FCB8A", "#C49BF0"]
    var body: some View {
        let ms = (model.cut?.markers ?? []).sorted { $0.time < $1.time }
        VStack(alignment: .leading, spacing: 0) {
            HStack { Text("Markers").font(.system(size: 13, weight: .semibold)); Spacer(); Button("Add here") { model.addMarker() }.controlSize(.small); if !ms.isEmpty { Button("Clear all") { model.clearMarkers() }.controlSize(.small) } }.padding(14)
            Divider()
            if ms.isEmpty { Text("Press \(Shortcut.name(Shortcut.marker.key)) while playing to mark a moment. Clips snap to markers.").foregroundStyle(Theme.second.ui).fixedSize(horizontal: false, vertical: true).padding(14) }
            else { ScrollView { LazyVStack(spacing: 0) { ForEach(ms) { Row(model: model, m: $0) } }.padding(.vertical, 4) }.frame(height: min(360, Double(ms.count) * 58 + 8)) }
        }.font(.system(size: 12)).frame(width: 340)
    }
    private struct Row: View {
        @ObservedObject var model: AppModel
        let m: Marker
        @ViewState private var name = ""
        @ViewState private var note = ""
        @FocusState private var on: Int?
        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Menu { ForEach(MarkerList.colours, id: \.self) { c in Button { model.marker(m.id, "Marker colour") { $0.color = c == MarkerList.colours[0] ? nil : c } } label: { Label(["Blue", "Red", "Orange", "Green", "Purple"][MarkerList.colours.firstIndex(of: c)!], systemImage: (m.color ?? MarkerList.colours[0]) == c ? "checkmark" : "") } } } label: { Circle().fill(Color(rgba: m.color ?? MarkerList.colours[0])).frame(width: 11, height: 11) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("Marker colour")
                Button { model.seek(m.time) } label: { Text(clock(m.time, tenths: true)).monospacedDigit().foregroundStyle(Theme.wave.ui).frame(width: 48, alignment: .leading) }.buttonStyle(.plain).help("Go there")
                VStack(alignment: .leading, spacing: 3) {
                    TextField("", text: $name, prompt: Text("Name").foregroundStyle(Theme.faint.ui)).focused($on, equals: 0).accessibilityLabel("Marker name")
                    TextField("", text: $note, prompt: Text("Note").foregroundStyle(Theme.faint.ui)).foregroundStyle(Theme.second.ui).font(.system(size: 11)).focused($on, equals: 1).accessibilityLabel("Marker note")
                }.textFieldStyle(.plain).onSubmit { on = nil }.onChange(of: on) { commit() }
                Button { model.deleteMarker(m.id) } label: { Image(systemName: "trash").font(.system(size: 11)).foregroundStyle(Theme.second.ui) }.buttonStyle(.plain).help("Delete").accessibilityLabel("Delete marker")
            }.padding(.horizontal, 14).frame(height: 58).onAppear { name = m.text; note = m.note ?? "" }.onDisappear { commit() }
        }
        private func commit() {
            if name != m.text { let n = name; model.marker(m.id, "Name marker") { $0.text = n } }
            if note != m.note ?? "" { let n = note; model.marker(m.id, "Marker note") { $0.note = n.isEmpty ? nil : n } }
        }
    }
}
