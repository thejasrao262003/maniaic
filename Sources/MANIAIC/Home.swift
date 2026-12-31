import AVFoundation
import SwiftUI
import UniformTypeIdentifiers
import ManiaicCore

/// Titles on the start screen are set wide, like a slate.
extension Text { func slate(_ size: Double) -> Text { font(.system(size: size, weight: .semibold)).fontWidth(.expanded).tracking(-size * 0.012) } }

extension Library.Entry {
    /// The footage on screen at a share of the way through the cut.
    func spot(_ f: Double) -> (path: String, time: Double)? {
        let total = pieces.reduce(0) { $0 + $1.length }; guard total > 0 else { return footage.map { ($0, 1) } }
        var t = min(max(f, 0), 0.9999) * total
        for p in pieces { if t < p.length { return (p.path, p.start + t * p.speed) }; t -= p.length }
        return pieces.last.map { ($0.path, $0.start) }
    }
}

/// Pictures from along a cut, for scrubbing without opening the project.
@MainActor final class Reel: ObservableObject {
    @Published private(set) var frames: [Int: CGImage] = [:]
    private(set) var count = 0
    private var key = "", task: Task<Void, Never>?
    func load(_ e: Library.Entry, count n: Int, width: Double) {
        let k = "\(e.id)\(e.changed)\(n)"; guard k != key else { return }
        key = k; count = n; frames = [:]; task?.cancel()
        task = Task {
            var by: [String: [(Int, Double)]] = [:]
            for i in 0..<n { if let s = e.spot((Double(i) + 0.5) / Double(n)) { by[s.path, default: []].append((i, s.time)) } }
            for (path, want) in by {
                let u = URL(fileURLWithPath: path)
                if UTType(filenameExtension: u.pathExtension)?.conforms(to: .image) == true {
                    if let s = CGImageSourceCreateWithURL(u as CFURL, nil), let i = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: width] as CFDictionary) { for w in want { frames[w.0] = i } }
                    continue
                }
                let g = AVAssetImageGenerator(asset: AVURLAsset(url: u)); g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: width, height: width)
                g.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 2); g.requestedTimeToleranceAfter = g.requestedTimeToleranceBefore
                var left = want.map { (i: $0.0, t: CMTime(seconds: $0.1, preferredTimescale: 600)) }
                for await r in g.images(for: left.map(\.t)) {
                    if Task.isCancelled { return }
                    if let j = left.firstIndex(where: { $0.t == r.requestedTime }) { let i = left.remove(at: j).i; if let img = try? r.image { frames[i] = img } }
                }
            }
        }
    }
    /// A picture reduced to its light: blurred while tiny, so it costs almost nothing, then stretched.
    static func light(_ i: CGImage) -> CGImage {
        if let have = lights.object(forKey: i) { return have }
        let w = 160.0, h = 100.0, c = CIImage(cgImage: i), k = c.transformed(by: CGAffineTransform(scaleX: w / c.extent.width, y: h / c.extent.height))
        let r = CGRect(x: 0, y: 0, width: w, height: h)
        guard let o = soft.createCGImage(k.clampedToExtent().applyingGaussianBlur(sigma: 15).cropped(to: r), from: r) else { return i }
        lights.setObject(o, forKey: i); return o
    }
    private static let soft = CIContext(options: [.cacheIntermediates: false])
    private static let lights: NSCache<CGImage, CGImage> = { let c = NSCache<CGImage, CGImage>(); c.countLimit = 120; return c }()
    func image(_ f: Double) -> CGImage? {
        guard count > 0 else { return nil }
        let i = min(max(Int(f * Double(count)), 0), count - 1); if let x = frames[i] { return x }
        return frames.min { abs($0.key - i) < abs($1.key - i) }?.value
    }
}

/// The first thing people see: carry on where they were, or start something new. The room is lit by the footage on the stage.
struct Home: View {
    @ObservedObject var model: AppModel
    @StateObject private var reel = Reel()
    @ViewState private var at = 0.12
    @ViewState private var held = false
    @ViewState private var pick = Shelfing.all
    @ViewState private var renaming: Library.Entry?
    @ViewState private var filing: Library.Entry?
    @ViewState private var newName = ""
    @AppStorage("projectSort") private var sort = "Recent"
    @AppStorage("projectList") private var list = false
    @Environment(\.accessibilityReduceMotion) private var still
    enum Shelfing: Hashable { case all, starred, folder(String) }

    private var hero: Library.Entry? { model.library.first }
    private var shown: [Library.Entry] {
        var l = model.library
        switch pick { case .all: break; case .starred: l = l.filter { model.shelf.starred.contains($0.id) }; case .folder(let f): l = l.filter { model.shelf.folder[$0.id] == f } }
        if !model.homeSearch.isEmpty { l = l.filter { $0.name.localizedCaseInsensitiveContains(model.homeSearch) } }
        switch sort { case "Name": return l.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }; case "Length": return l.sorted { $0.seconds > $1.seconds }; default: return l }
    }

    var body: some View {
        ZStack(alignment: .top) {
            glow
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if model.homeSearch.isEmpty {
                        HStack(alignment: .top, spacing: 32) {
                            if let hero { Stage(e: hero, reel: reel, at: $at, held: $held) { model.open(hero.url, at: $0) } } else { FirstStage(model: model) }
                            Starter(model: model).frame(width: 372)
                        }.padding(.top, 12)
                        Text("Start from a template").slate(17).padding(.top, 38)
                        ScrollView(.horizontal) {
                            HStack(alignment: .top, spacing: 12) {
                                ForEach(AppModel.Template.allCases) { t in TemplateCard(title: t.title, about: t.about, art: TemplateArt(t: t)) { model.start(t) } }
                                ForEach(model.saved) { t in
                                    TemplateCard(title: t.name, about: "Your own finish", art: SavedArt(t: t)) { model.start(.talking); model.finish = t }
                                        .contextMenu { Button("Delete template") { model.delete(t) } }
                                }
                            }
                        }.scrollIndicators(.never).scrollClipDisabled().padding(.top, 14)
                    }
                    VStack(alignment: .leading, spacing: 0) { projects }.padding(.top, model.homeSearch.isEmpty ? 38 : 16)
                    if model.homeSearch.isEmpty { own.padding(.top, 42) }
                }.padding(.horizontal, 36).padding(.bottom, 44).frame(maxWidth: 1500).frame(maxWidth: .infinity)
            }
        }
        .background(Theme.base.ui)
        .alert("Rename project", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") { if let r = renaming { model.rename(r, to: newName) } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("New folder", isPresented: Binding(get: { filing != nil }, set: { if !$0 { filing = nil } })) {
            TextField("Folder name", text: $newName)
            Button("Make folder") { let n = newName.trimmingCharacters(in: .whitespaces); if let f = filing, !n.isEmpty { move(f, to: n); pick = .folder(n) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Folders sort projects on this screen. The files stay where they are.") }
        .onAppear { model.library = Library.list(); if let hero { reel.load(hero, count: 48, width: 960) } }
        .onChange(of: hero) { if let hero { reel.load(hero, count: 48, width: 960) } }
        .task(id: held) {
            // Left alone, the stage wanders through the cut.
            guard !still, !held else { return }
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(3.4)); if Task.isCancelled { return }; withAnimation(.easeInOut(duration: 1.1)) { at = at > 0.9 ? 0.04 : at + 0.09 } }
        }
    }

    private var glow: some View {
        GeometryReader { g in
            if hero != nil, let i = reel.image(at) {
                Image(decorative: Reel.light(i), scale: 1).resizable().interpolation(.high).frame(width: g.size.width, height: 640).saturation(1.6).opacity(0.5).id(ObjectIdentifier(i)).transition(.opacity)
                    .mask(LinearGradient(colors: [.black, .black.opacity(0.75), .clear], startPoint: .top, endPoint: .bottom))
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }

    // MARK: Projects

    @ViewBuilder private var projects: some View {
        HStack(spacing: 14) {
            Text("Your projects").slate(17)
            if !model.shelf.starred.isEmpty || !model.shelf.folders.isEmpty {
                HStack(spacing: 4) {
                    chip("All", .all); chip("Starred", .starred)
                    ForEach(model.shelf.folders, id: \.self) { chip($0, .folder($0)) }
                }.padding(.leading, 6)
            }
            Spacer()
            if model.library.count > 1 {
                Menu(sort) { ForEach(["Recent", "Name", "Length"], id: \.self) { s in Button(s) { sort = s } } }.menuStyle(.button).buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.second.ui).fixedSize().help("Sort projects")
                Button { list.toggle() } label: { Image(systemName: list ? "square.grid.2x2" : "list.bullet") }.buttonStyle(IconButton(size: 26)).help(list ? "Show pictures" : "Show a list").accessibilityLabel(list ? "Show pictures" : "Show a list")
            }
        }
        if shown.isEmpty {
            Text(model.library.isEmpty ? "Projects you make are saved here by themselves." : !model.homeSearch.isEmpty ? "No project is called “\(model.homeSearch)”." : pick == .starred ? "Star a project to keep it here." : "This folder is empty.").foregroundStyle(Theme.second.ui).font(.system(size: 13)).padding(.top, 14)
        } else if list {
            VStack(spacing: 0) { ForEach(shown) { e in ProjectRow(e: e, star: star(e)) { model.open(e.url) }.contextMenu { menu(e) } } }.padding(.top, 10)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 18, alignment: .top)], alignment: .leading, spacing: 24) {
                ForEach(shown) { e in ProjectCard(e: e, star: star(e)) { model.open(e.url, at: $0) }.contextMenu { menu(e) } }
            }.padding(.top, 16)
        }
    }
    private func chip(_ t: String, _ s: Shelfing) -> some View {
        Button { pick = s } label: { Text(t).font(.system(size: 12, weight: .medium)).foregroundStyle((pick == s ? Theme.text : Theme.second).ui).padding(.horizontal, 10).frame(height: 24).background(pick == s ? Theme.hover.ui : .clear, in: Capsule()).contentShape(Capsule()) }.buttonStyle(.plain).accessibilityAddTraits(pick == s ? .isSelected : [])
    }
    private func star(_ e: Library.Entry) -> Binding<Bool> { Binding(get: { model.shelf.starred.contains(e.id) }, set: { on in if on { model.shelf.starred.insert(e.id) } else { model.shelf.starred.remove(e.id) }; model.shelf.save() }) }
    private func move(_ e: Library.Entry, to f: String?) { model.shelf.folder[e.id] = f; model.shelf.save(); if case .folder(let n) = pick, !model.shelf.folders.contains(n) { pick = .all } }
    @ViewBuilder private func menu(_ e: Library.Entry) -> some View {
        Button("Open") { model.open(e.url) }
        Button(star(e).wrappedValue ? "Remove star" : "Star") { star(e).wrappedValue.toggle() }
        Menu("Move to folder") {
            ForEach(model.shelf.folders, id: \.self) { f in Button(f) { move(e, to: f) } }
            if model.shelf.folder[e.id] != nil { Button("No folder") { move(e, to: nil) } }
            Divider(); Button("New folder…") { newName = ""; filing = e }
        }
        Divider()
        Button("Rename…") { newName = e.name; renaming = e }
        Button("Duplicate") { model.duplicate(e) }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([e.url]) }
        Divider()
        Button("Move to Trash") { model.trash(e) }
    }

    // MARK: Brand and pace

    private var own: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Make it yours").slate(17)
            HStack(spacing: 14) {
                Wide(title: model.brand.map { $0.name.isEmpty ? "Your brand" : $0.name } ?? "Brand kit", about: model.brand == nil ? "Your colours, fonts and logo, on titles and designs" : "Used for new titles and designs. Apply it to a cut from the Text tab", go: { model.sheet = .brand }) {
                    let b = model.brand ?? Brand()
                    HStack(spacing: -7) { ForEach([b.main, b.text, b.back], id: \.self) { h in Circle().fill(Color(rgba: h)).overlay(Circle().strokeBorder(Theme.hover.ui, lineWidth: 1.5)).frame(width: 30, height: 30) } }
                }
                Wide(title: model.prefs.style.map { "Paced like \($0.name)" } ?? "Match a video you like", about: model.prefs.style?.summary ?? "MANIAIC measures its pauses and cuts, then edits yours that way", go: { model.learnStyle() }) {
                    Canvas { g, s in for (i, w) in [0.9, 0.35, 0.6, 0.25, 0.8, 0.45].enumerated() { g.fill(Path(roundedRect: CGRect(x: 0, y: Double(i) * 6, width: s.width * w, height: 3.5), cornerRadius: 1.75), with: .color((i % 2 == 0 ? Theme.wave : Theme.clipTop).ui)) } }.frame(width: 44, height: 34)
                }.contextMenu { if model.prefs.style != nil { Button("Forget this pace") { model.prefs.style = nil; model.savePrefs() } } }
            }
        }
    }
}

extension Color { init(rgba h: String) { let c = RGBA(h); self.init(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: c.a) } }

private struct Wide<A: View>: View {
    let title: String, about: String, go: () -> Void
    @ViewBuilder var art: A
    @ViewState private var over = false
    var body: some View {
        Button(action: go) {
            HStack(spacing: 16) {
                art
                VStack(alignment: .leading, spacing: 3) { Text(title).font(.system(size: 13, weight: .semibold)); Text(about).font(.system(size: 12)).foregroundStyle(Theme.second.ui).lineLimit(2).multilineTextAlignment(.leading) }
                Spacer(minLength: 0)
            }.padding(18).frame(maxWidth: .infinity, minHeight: 78, alignment: .leading).background((over ? Theme.raised : Theme.card).ui, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }
    }
}

/// The latest project as a screen and its real cut underneath. Move along the strip to look through it; click to open right there.
private struct Stage: View {
    let e: Library.Entry
    @ObservedObject var reel: Reel
    @Binding var at: Double
    @Binding var held: Bool
    let open: (Double) -> Void
    private var ratio: Double { e.shape.ratio ?? reel.image(at).map { Double($0.width) / Double($0.height) } ?? 16.0 / 9 }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { open(at * e.seconds) } label: {
                ZStack {
                    Color.black
                    if let i = reel.image(at) {
                        // Shapes other than wide sit on a soft copy of themselves instead of black bars.
                        if ratio < 1.6 { Image(decorative: Reel.light(i), scale: 1).resizable().interpolation(.high).opacity(0.7); Color.clear.aspectRatio(ratio, contentMode: .fit).overlay { Image(decorative: i, scale: 1).resizable().scaledToFill() }.clipped() }
                        else { Color.clear.overlay { Image(decorative: i, scale: 1).resizable().scaledToFill() }.clipped().id(ObjectIdentifier(i)).transition(.opacity) }
                    } else { Image(systemName: "waveform").font(.system(size: 40)).foregroundStyle(Theme.clipTop.ui) }
                    LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .center, endPoint: .bottom)
                }
                .frame(maxWidth: .infinity).frame(height: 420)
                .overlay(alignment: .bottomLeading) {
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(e.name).slate(26).foregroundStyle(Theme.onClip.ui).lineLimit(2).multilineTextAlignment(.leading)
                            Text("\(e.minutes) long, \(e.pieces.count) clip\(e.pieces.count == 1 ? "" : "s"), edited \(e.changed.formatted(.relative(presentation: .named)))").font(.system(size: 13)).foregroundStyle(.white.opacity(0.78))
                        }
                        Spacer(minLength: 20)
                        Label("Continue editing", systemImage: "play.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(NSColor(hex: 0x111113).ui).padding(.horizontal, 16).frame(height: 36).background(Theme.onClip.ui, in: RoundedRectangle(cornerRadius: 9, style: .continuous)).fixedSize()
                    }.padding(22)
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.1))).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Continue editing \(e.name)")
            strip
        }
    }
    private var strip: some View {
        GeometryReader { g in
            let w = g.size.width, total = max(0.01, e.pieces.reduce(0) { $0 + $1.length })
            ZStack(alignment: .topLeading) {
                Canvas { c, s in
                    var x = 0.0, cell = s.height * 1.6; cell = s.width / max(1, (s.width / cell).rounded())
                    var cuts = Path()
                    for p in e.pieces { let k = p.length / total * s.width, r = CGRect(x: x + 0.75, y: 0, width: max(1, k - 1.5), height: s.height); cuts.addPath(Path(roundedRect: r, cornerRadius: min(4, r.width / 2))); x += k }
                    if e.pieces.isEmpty { cuts = Path(roundedRect: CGRect(origin: .zero, size: s), cornerRadius: 4) }
                    c.fill(cuts, with: .color(Theme.clip.ui)); c.clip(to: cuts)
                    for i in 0..<Int((s.width / cell).rounded()) {
                        guard let img = reel.image((Double(i) + 0.5) * cell / s.width) else { continue }
                        let r = CGRect(x: Double(i) * cell, y: 0, width: cell, height: s.height), k = max(cell / Double(img.width), s.height / Double(img.height)), iw = Double(img.width) * k, ih = Double(img.height) * k
                        var one = c; one.clip(to: Path(r)); one.draw(Image(decorative: img, scale: 1), in: CGRect(x: r.midX - iw / 2, y: r.midY - ih / 2, width: iw, height: ih))
                    }
                }
                Rectangle().fill(Theme.accent.ui).frame(width: 2, height: g.size.height + 12).offset(x: at * w - 1, y: -6).shadow(color: Theme.accent.ui.opacity(0.7), radius: 6)
                if held { Text(clock(at * e.seconds, tenths: true)).font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(Theme.base.ui).padding(.horizontal, 6).frame(height: 18).background(Theme.accent.ui, in: RoundedRectangle(cornerRadius: 4)).fixedSize().offset(x: min(max(0, at * w - 22), w - 46), y: -25) }
            }.contentShape(Rectangle())
                .onContinuousHover { h in switch h { case .active(let p): held = true; at = min(max(p.x / w, 0), 1); case .ended: held = false } }
                .onTapGesture { open(at * e.seconds) }
        }.frame(height: 54).accessibilityHidden(true)
    }
}

/// Before there are any projects: a stage waiting for footage.
private struct FirstStage: View {
    @ObservedObject var model: AppModel
    @ViewState private var over = false
    var body: some View {
        Button { model.start(.talking); model.addFootage() } label: {
            VStack(spacing: 0) {
                Canvas { g, s in   // a recording above, the cut it becomes below
                    let parts: [(Double, Bool)] = [(0.13, true), (0.05, false), (0.2, true), (0.11, false), (0.16, true), (0.04, false), (0.18, true), (0.13, false)], use = 0.67
                    var x = 0.0, y = (s.width - s.width * use) / 2
                    for (p, keep) in parts {
                        let w = p * s.width, r = CGRect(x: x + 1, y: 0, width: w - 2, height: 34)
                        if keep {
                            let t = CGRect(x: y + 1, y: 92, width: w - 2, height: 46)
                            g.fill(Path { q in q.move(to: CGPoint(x: r.minX, y: r.maxY)); q.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); q.addLine(to: CGPoint(x: t.maxX, y: t.minY)); q.addLine(to: CGPoint(x: t.minX, y: t.minY)) }, with: .linearGradient(Gradient(colors: [Theme.wave.ui.opacity(0.22), Theme.wave.ui.opacity(0.04)]), startPoint: CGPoint(x: 0, y: 34), endPoint: CGPoint(x: 0, y: 92)))
                            g.fill(Path(roundedRect: r, cornerRadius: 4), with: .color(Theme.clipTop.ui)); g.fill(Path(roundedRect: t, cornerRadius: 5), with: .color(Theme.wave.ui)); y += w
                        } else { g.stroke(Path(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 4), with: .color(Theme.hover.ui), lineWidth: 1) }
                        x += w
                    }
                }.frame(width: 440, height: 142)
                Text("Drop a recording to begin").slate(26).padding(.top, 34)
                Text("MANIAIC finds the best takes and leaves out the rest. You check its work.").font(.system(size: 14)).foregroundStyle(Theme.second.ui).padding(.top, 8)
                Text("Choose recordings…").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.base.ui).padding(.horizontal, 16).frame(height: 36).background(Theme.text.ui, in: RoundedRectangle(cornerRadius: 9, style: .continuous)).padding(.top, 24)
            }.frame(maxWidth: .infinity, minHeight: 470).background(Theme.card.ui.opacity(over ? 1 : 0.7), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hover.ui, style: StrokeStyle(lineWidth: 1.5, dash: [7, 6]))).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }
    }
}

/// Say what you want, or pick one job.
private struct Starter: View {
    @ObservedObject var model: AppModel
    @ViewState private var ask = ""
    private static let ideas = ["One minute, vertical, with captions", "Keep only the demo and the pricing", "Cut it tight and add chapter titles"]
    private var clean: String { ask.trimmingCharacters(in: .whitespacesAndNewlines) }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("What are you making?").slate(20)
            VStack(alignment: .leading, spacing: 0) {
                TextField("", text: $ask, prompt: Text("Describe the video, and Claude edits your footage into it").foregroundStyle(Theme.faint.ui), axis: .vertical).textFieldStyle(.plain).lineLimit(3, reservesSpace: true).font(.system(size: 14)).onSubmit(go).accessibilityLabel("Describe the video you want")
                HStack {
                    Text(Planner.claudePath() == nil ? "Needs Claude Code on this Mac" : "Sends the words, never the video").font(.system(size: 11)).foregroundStyle(Theme.faint.ui)
                    Spacer()
                    Button("Choose footage…", action: go).buttonStyle(PillButton(main: true)).disabled(clean.isEmpty)
                }.padding(.top, 8)
            }.padding(14).background(Theme.raised.ui.opacity(0.92), in: RoundedRectangle(cornerRadius: 14, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.09))).padding(.top, 14)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Self.ideas, id: \.self) { i in Button { ask = i } label: { Text("“\(i)”").font(.system(size: 12)).foregroundStyle(Theme.second.ui).padding(.vertical, 3).contentShape(Rectangle()) }.buttonStyle(.plain).help("Use this as a starting point") }
            }.padding(.horizontal, 4).padding(.top, 9)
            Text("Or do one thing").font(.system(size: 13, weight: .semibold)).padding(.top, 22)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                job("record.circle", "Record yourself", "Camera, screen or both") { model.showRecorder = true }
                job("captions.bubble", "Add captions", "To a finished video") { model.start(.blank, goal: .captions); model.addFootage() }
                job("waveform", "Clean up sound", "Less noise, even volume") { model.start(.blank, goal: .sound); model.addFootage() }
                job("rectangle.portrait.on.rectangle.portrait", "Find shorts", "In a long recording") { model.start(.talking, goal: .shorts); model.addFootage() }
            }.padding(.top, 10)
        }
    }
    private func go() { if !clean.isEmpty { model.startWith(clean) } }
    private func job(_ icon: String, _ t: String, _ about: String, _ go: @escaping () -> Void) -> some View { Job(icon: icon, title: t, about: about, go: go) }
}

private struct Job: View {
    let icon: String, title: String, about: String, go: () -> Void
    @ViewState private var over = false
    var body: some View {
        Button(action: go) {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: icon).font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.wave.ui).frame(height: 20)
                Text(title).font(.system(size: 13, weight: .medium)).padding(.top, 9)
                Text(about).font(.system(size: 11.5)).foregroundStyle(Theme.second.ui).padding(.top, 2)
            }.lineLimit(1).padding(13).frame(maxWidth: .infinity, alignment: .leading).background((over ? Theme.hover : Theme.raised).ui.opacity(0.85), in: RoundedRectangle(cornerRadius: 11, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }
    }
}

private struct TemplateCard<A: View>: View {
    let title: String, about: String, art: A, go: () -> Void
    @ViewState private var over = false
    var body: some View {
        Button(action: go) {
            VStack(alignment: .leading, spacing: 0) {
                art.frame(height: 100).frame(maxWidth: .infinity).offset(y: over ? -2 : 0)
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1).padding(.top, 12)
                Text(about).font(.system(size: 12)).foregroundStyle(Theme.second.ui).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading).padding(.top, 3)
            }.padding(14).frame(width: 178, alignment: .leading)
                .background((over ? Theme.raised : Theme.card).ui, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { h in withAnimation(.easeOut(duration: 0.15)) { over = h } }.accessibilityLabel("\(title). \(about)")
    }
}

/// The frame each template makes, drawn in its real proportions with its cuts underneath.
private struct TemplateArt: View {
    let t: AppModel.Template
    var body: some View {
        Canvas { g, s in
            let ratio = t == .vertical ? 9.0 / 16 : t == .square ? 1 : 16.0 / 9
            let h = 76.0, w = h * ratio, f = CGRect(x: s.width / 2 - w / 2, y: 0, width: w, height: h)
            let frame = Path(roundedRect: f, cornerRadius: 6)
            g.fill(frame, with: .color(Theme.clip.ui))
            var clip = g; clip.clip(to: frame)
            func person(_ x: Double, _ y: Double, _ k: Double) { clip.fill(Path(ellipseIn: CGRect(x: x - 10 * k, y: y, width: 20 * k, height: 23 * k)), with: .color(Theme.waveOnClip.ui)); clip.fill(Path(ellipseIn: CGRect(x: x - 22 * k, y: y + 27 * k, width: 44 * k, height: 50 * k)), with: .color(Theme.waveOnClip.ui)) }
            func words(_ x: Double, _ y: Double, _ w: Double) { clip.fill(Path(roundedRect: CGRect(x: x - w / 2, y: y, width: w, height: 7), cornerRadius: 3.5), with: .color(Theme.onPicture.ui)) }
            switch t {
            case .podcast: for i in 0..<21 { let k = abs(sin(Double(i) * 1.9) * cos(Double(i) * 0.7)) * 40 + 6; clip.fill(Path(roundedRect: CGRect(x: f.minX + 11 + Double(i) * 5.4, y: f.midY - k / 2, width: 2.6, height: k), cornerRadius: 1.3), with: .color(Theme.waveOnClip.ui)) }
            case .blank: clip.stroke(Path { p in p.move(to: CGPoint(x: f.midX - 9, y: f.midY)); p.addLine(to: CGPoint(x: f.midX + 9, y: f.midY)); p.move(to: CGPoint(x: f.midX, y: f.midY - 9)); p.addLine(to: CGPoint(x: f.midX, y: f.midY + 9)) }, with: .color(Theme.waveOnClip.ui), lineWidth: 2)
            case .tutorial:
                for (i, k) in [0.5, 0.36, 0.44, 0.28].enumerated() { clip.fill(Path(roundedRect: CGRect(x: f.minX + 12, y: 13 + Double(i) * 11, width: w * k, height: 4), cornerRadius: 2), with: .color(Theme.clipTop.ui)) }
                clip.fill(Path(ellipseIn: CGRect(x: f.maxX - 44, y: 34, width: 34, height: 34)), with: .color(Theme.base.ui.opacity(0.5))); var dot = clip; dot.clip(to: Path(ellipseIn: CGRect(x: f.maxX - 44, y: 34, width: 34, height: 34))); clip = dot; person(f.maxX - 27, 40, 0.55)
            case .interview:
                clip.fill(Path(CGRect(x: f.midX, y: 0, width: w, height: h)), with: .color(Theme.clipTop.ui)); person(f.minX + w * 0.25, 22, 0.85); person(f.minX + w * 0.75, 22, 0.85); clip.fill(Path(roundedRect: CGRect(x: f.minX + 8, y: 62, width: 34, height: 7), cornerRadius: 2), with: .color(Theme.onPicture.ui))
            case .montage:
                let a = [Theme.clipTop, Theme.waveOnClip, Theme.overlay, Theme.title]
                for i in 0..<4 { clip.fill(Path(CGRect(x: f.minX + Double(i) * w / 4 + (i > 0 ? 1 : 0), y: 0, width: w / 4 - 1, height: h)), with: .color(a[i].ui)) }
            default: person(f.midX, 20, 1); if t != .talking { words(f.midX, 57, 30) }
            }
            // The timeline: solid pieces kept, hollow pieces cut.
            let y = h + 12
            let parts: [(Double, Bool)] = switch t { case .blank: [(1, true)]; case .podcast, .interview: [(0.42, true), (0.06, false), (0.52, true)]; case .talking, .tutorial: [(0.24, true), (0.1, false), (0.3, true), (0.14, false), (0.22, true)]; case .montage: Array(repeating: (0.125, true), count: 8); default: [(0.3, false), (0.4, true), (0.3, false)] }
            var px = s.width / 2 - 68
            for (p, keep) in parts {
                let r = Path(roundedRect: CGRect(x: px + 1, y: y, width: 136 * p - 2, height: 9), cornerRadius: 2.5)
                keep ? g.fill(r, with: .color(Theme.clipTop.ui)) : g.stroke(r, with: .color(Theme.hover.ui), lineWidth: 1)
                px += 136 * p
            }
        }.accessibilityHidden(true)
    }
}

/// A saved finish: its frame shape, caption place and colours.
private struct SavedArt: View {
    let t: SavedTemplate
    var body: some View {
        Canvas { g, s in
            let h = 88.0, r = t.canvas.shape.ratio ?? 16.0 / 9, w = min(h * r, 150), f = CGRect(x: s.width / 2 - w / 2, y: 0, width: w, height: h), p = Path(roundedRect: f, cornerRadius: 6)
            g.fill(p, with: .color(Theme.title.ui)); g.clip(to: p)
            if let i = t.opening.first?.title { g.draw(Text(i.text.components(separatedBy: "\n")[0]).font(.custom(i.font, size: 12)).foregroundStyle(Color(rgba: i.color)), at: CGPoint(x: f.midX, y: f.midY)) }
            if t.captions.on { g.fill(Path(roundedRect: CGRect(x: f.midX - w * 0.25, y: h * (1 - t.captions.height) - 4, width: w * 0.5, height: 7), cornerRadius: 3.5), with: .color(Color(rgba: t.captions.accent))) }
        }.accessibilityHidden(true)
    }
}

/// Move across the picture to look through the cut.
private struct ProjectCard: View {
    let e: Library.Entry
    @Binding var star: Bool
    let open: (Double?) -> Void
    @StateObject private var one = Reel()
    @StateObject private var reel = Reel()
    @ViewState private var at: Double?
    var body: some View {
        Button { open(at.map { $0 * e.seconds }) } label: {
            VStack(alignment: .leading, spacing: 9) {
                Color.black.aspectRatio(16.0 / 9, contentMode: .fit).overlay {
                    if let i = at.flatMap({ reel.image($0) }) ?? one.image(0) {
                        let r = e.shape.ratio ?? 16.0 / 9
                        if r < 1.6 { Image(decorative: Reel.light(i), scale: 1).resizable().interpolation(.high).opacity(0.7) }
                        Color.clear.aspectRatio(r, contentMode: .fit).overlay { Image(decorative: i, scale: 1).resizable().scaledToFill() }.clipped()
                    } else { Image(systemName: e.footage == nil ? "waveform" : "film").font(.system(size: 26)).foregroundStyle(Theme.clipTop.ui) }
                }
                .overlay { GeometryReader { g in
                    Color.clear.contentShape(Rectangle()).onContinuousHover { h in switch h { case .active(let p): reel.load(e, count: 20, width: 480); at = min(max(p.x / g.size.width, 0), 1); case .ended: at = nil } }
                    if let at { Rectangle().fill(Theme.accent.ui).frame(width: 2).offset(x: at * g.size.width - 1).allowsHitTesting(false) }
                } }
                .overlay(alignment: .bottomTrailing) { Text(at.map { clock($0 * e.seconds) } ?? e.minutes).font(.system(size: 11, weight: .medium).monospacedDigit()).padding(.horizontal, 6).padding(.vertical, 2).background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 4)).padding(7) }
                .overlay(alignment: .topTrailing) { if star || at != nil { Button { star.toggle() } label: { Image(systemName: star ? "star.fill" : "star").font(.system(size: 12)).foregroundStyle((star ? Theme.accent : Theme.text).ui).frame(width: 26, height: 26).background(.black.opacity(0.55), in: Circle()) }.buttonStyle(.plain).padding(6).accessibilityLabel(star ? "Remove star" : "Star") } }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    Text(e.changed.formatted(.relative(presentation: .named)) + (e.cuts > 1 ? ", \(e.cuts) cuts" : "")).font(.system(size: 12)).foregroundStyle(Theme.faint.ui)
                }.padding(.horizontal, 2)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).onAppear { one.load(e, count: 1, width: 640) }.accessibilityLabel("Open \(e.name), \(e.minutes) long")
    }
}

private struct ProjectRow: View {
    let e: Library.Entry
    @Binding var star: Bool
    let open: () -> Void
    @StateObject private var one = Reel()
    @ViewState private var over = false
    var body: some View {
        Button(action: open) {
            HStack(spacing: 14) {
                Color.black.frame(width: 64, height: 36).overlay { if let i = one.image(0) { Image(decorative: i, scale: 1).resizable().scaledToFill() } }.clipShape(RoundedRectangle(cornerRadius: 5))
                Text(e.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer()
                Text(e.shape == .source ? "" : e.shape.rawValue).frame(width: 50, alignment: .trailing)
                Text(e.minutes).monospacedDigit().frame(width: 60, alignment: .trailing)
                Text(e.changed.formatted(.relative(presentation: .named))).frame(width: 130, alignment: .trailing)
                Button { star.toggle() } label: { Image(systemName: star ? "star.fill" : "star").foregroundStyle((star ? Theme.accent : Theme.faint).ui).frame(width: 26, height: 26).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(star ? "Remove star" : "Star")
            }.font(.system(size: 12)).foregroundStyle(Theme.second.ui).padding(.horizontal, 10).frame(height: 50).background(over ? Theme.raised.ui : .clear, in: RoundedRectangle(cornerRadius: 9)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }.onAppear { one.load(e, count: 1, width: 200) }.accessibilityLabel("Open \(e.name), \(e.minutes) long")
    }
}

/// Between choosing a template and the first cut: footage, and what the edit should achieve.
struct Setup: View {
    @ObservedObject var model: AppModel
    let template: AppModel.Template
    @ViewState private var minutes = ""
    @ViewState private var spoken: [(id: String, name: String)] = []
    @ViewState private var engineNote: String?
    var body: some View {
        if let i = model.imports.first(where: { $0.error == nil }) { progress(i.stage, i.url.lastPathComponent, i.fraction) }
        else if let w = model.working { progress(w, "", nil) }
        else {
            if template == .montage, !model.project.clips.isEmpty { MontageSetup(model: model) } else {
            HStack(alignment: .top, spacing: 40) {
                VStack(spacing: 0) {
                    Image(systemName: "arrow.down.to.line").font(.system(size: 30, weight: .light)).foregroundStyle(Theme.wave.ui)
                    Text(template == .montage ? "Drop clips, photos and one song" : "Drop your recordings here").font(.system(size: 22, weight: .semibold)).tracking(-0.3).padding(.top, 18)
                    Text(template == .montage ? "Each shot changes on the beat." : template == .blank ? "They go on the timeline whole, in order." : "Several takes are fine. MANIAIC picks the best of each line.").foregroundStyle(Theme.second.ui).padding(.top, 7)
                    HStack(spacing: 10) {
                        Button(template == .montage ? "Choose files…" : "Choose recordings…") { model.addFootage(extra: template == .montage) }.buttonStyle(PillButton(main: true))
                        if template != .montage { Button("Record…") { model.showRecorder = true }.buttonStyle(PillButton()) }
                    }.padding(.top, 22)
                    ForEach(model.imports) { i in HStack(spacing: 10) { Text("\(i.url.lastPathComponent): \(i.error ?? "")").foregroundStyle(Theme.accent.ui); Button("Dismiss") { model.dismissImport(i.id) }.buttonStyle(PillButton()) }.padding(.top, 18) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.hover.ui, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
                if template != .montage {
                    VStack(alignment: .leading, spacing: 18) {
                        Text("About this video").font(.system(size: 15, weight: .semibold))
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Language spoken").fontWeight(.medium)
                            Picker("", selection: $model.language) { if !spoken.contains(where: { $0.id == model.language }) { Text(Languages.name(model.language)).tag(model.language) }; ForEach(spoken, id: \.id) { Text($0.name).tag($0.id) } }.labelsHidden().accessibilityLabel("Language spoken")
                            if let engineNote { Text(engineNote).font(.system(size: 12)).foregroundStyle(Theme.faint.ui).fixedSize(horizontal: false, vertical: true) }
                        }
                        if template != .blank {
                        field("Must stay in", "Names, topics or a phrase", $model.project.brief.keep, "Lines with these words are never cut.")
                        field("Who it's for", "New customers, my students…", $model.project.brief.audience, nil)
                        field("Minutes long", "Any length", $minutes, "Claude uses audience and length when you choose Recut with Claude.")
                        }
                        Spacer()
                    }.frame(width: 260).padding(.top, 6)
                }
            }.padding(36).font(.system(size: 13)).onChange(of: minutes) { model.project.brief.minutes = Double(minutes.replacingOccurrences(of: ",", with: ".")).flatMap { $0 > 0 && $0 < 1000 ? $0 : nil } }
                .task { spoken = await Languages.spoken() }.task(id: model.language) { engineNote = await TinySpeech.note(model.language) }
            }
        }
    }
    private func progress(_ a: String, _ b: String, _ f: Double?) -> some View {
        VStack(spacing: 0) {
            Text(a).font(.system(size: 20, weight: .semibold)); Text(b).foregroundStyle(Theme.second.ui).padding(.top, 6)
            Group { if let f { ProgressView(value: f) } else { ProgressView().progressViewStyle(.linear) } }.frame(width: 280).padding(.top, 22)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func field(_ t: String, _ p: String, _ b: Binding<String>, _ note: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(t).fontWeight(.medium)
            TextField("", text: b, prompt: Text(p).foregroundStyle(Theme.faint.ui)).textFieldStyle(.plain).padding(.horizontal, 10).frame(height: 32).background(Theme.raised.ui, in: RoundedRectangle(cornerRadius: 8)).accessibilityLabel(t)
            if let note { Text(note).font(.system(size: 12)).foregroundStyle(Theme.faint.ui).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

/// What went in, which song to cut to, and how fast.
private struct MontageSetup: View {
    @ObservedObject var model: AppModel
    @ViewState private var song: UUID?
    @ViewState private var every = 4
    private var songs: [SourceClip] { model.project.clips.filter { $0.hasAudio && !$0.hasVideo } }
    private var shots: [SourceClip] { model.project.clips.filter(\.hasVideo) }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(shots.count) shot\(shots.count == 1 ? "" : "s")").slate(20)
            ScrollView { LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 14) { ForEach(shots) { MediaCell(model: model, thumbs: model.thumbs, c: $0) } }.padding(.top, 14) }
            HStack(alignment: .bottom, spacing: 24) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Song").fontWeight(.medium)
                    if songs.isEmpty { Text("Add a song to cut to.").foregroundStyle(Theme.accent.ui) } else { Picker("", selection: Binding(get: { song ?? songs[0].id }, set: { song = $0 })) { ForEach(songs) { Text($0.name).tag($0.id) } }.labelsHidden().fixedSize() }
                }
                VStack(alignment: .leading, spacing: 7) { Text("Change shot every").fontWeight(.medium); Picker("", selection: $every) { ForEach([1, 2, 4, 8], id: \.self) { Text("\($0) beat\($0 == 1 ? "" : "s")").tag($0) } }.labelsHidden().fixedSize() }
                Spacer()
                Button("Add more…") { model.addFootage(extra: true) }.buttonStyle(PillButton())
                Button("Make the montage") { if let s = songs.first(where: { $0.id == song }) ?? songs.first { model.makeMontage(s, every: every) } }.buttonStyle(PillButton(main: true)).disabled(songs.isEmpty || shots.isEmpty)
            }.padding(.top, 20)
        }.font(.system(size: 13)).padding(36)
    }
}
