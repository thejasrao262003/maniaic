import AVFoundation
import ManiaicCore
import SwiftUI

/// One row of the sound library: an effect MANIAIC makes, or a recording that comes with it.
struct LibraryRow: Identifiable {
    enum What { case made(SoundEffect), recorded(LibraryTrack) }
    let what: What
    var id: String { switch what { case .made(let e): e.id; case .recorded(let t): t.id } }
    var title: String { switch what { case .made(let e): e.title; case .recorded(let t): t.title } }
    var group: String { switch what { case .made(let e): e.group.rawValue; case .recorded(let t): t.group } }
    var words: String { switch what { case .made(let e): e.words; case .recorded(let t): t.words } }
    var by: String? { if case .recorded(let t) = what { t.by } else { nil } }
    var seconds: Double? { if case .recorded(let t) = what { t.seconds } else { nil } }
    var isMusic: Bool { if case .recorded(let t) = what { t.isMusic } else { false } }
    /// Something to listen to, made or found when asked for.
    func listen() throws -> URL { switch what { case .made(let e): return try e.file(); case .recorded(let t): guard let u = t.preview else { throw ManiaicError("MANIAIC's sound library is missing.") }; return u } }
    /// The file a project uses.
    func file() throws -> URL { switch what { case .made(let e): try e.file(); case .recorded(let t): try t.copy() } }
    static let effects: [LibraryRow] = SoundEffect.Group.allCases.flatMap { g in LibraryTrack.recorded.filter { $0.group == g.rawValue }.map { LibraryRow(what: .recorded($0)) } + SoundEffect.all.filter { $0.group == g }.map { LibraryRow(what: .made($0)) } }
        + LibraryTrack.recorded.filter { t in !SoundEffect.Group.allCases.contains { $0.rawValue == t.group } }.map { LibraryRow(what: .recorded($0)) }
    static let music: [LibraryRow] = LibraryTrack.music.map { LibraryRow(what: .recorded($0)) }
}

/// Plays library sounds, one at a time.
@MainActor final class Listener: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var playing: String?
    @Published private(set) var progress = 0.0
    nonisolated static let hush = Notification.Name("maniaic.hush")
    private var player: AVAudioPlayer?, timer: Timer?
    func toggle(_ r: LibraryRow, stopping model: AppModel) {
        if playing == r.id { stop(); return }
        stop(); if model.playing { model.togglePlay() }; playing = r.id
        Task {
            let u = await Task.detached(priority: .userInitiated) { try? r.listen() }.value
            guard playing == r.id else { return }
            guard let u, let p = try? AVAudioPlayer(contentsOf: u) else { playing = nil; return }
            p.delegate = self; p.volume = r.isMusic ? 0.7 : 1; p.play(); player = p
            timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in MainActor.assumeIsolated { guard let self, let p = self.player else { return }; self.progress = p.currentTime / max(0.01, p.duration) } }
        }
    }
    func skip(to f: Double) { guard let p = player else { return }; p.currentTime = f * p.duration; progress = f }
    func stop() { player?.stop(); player = nil; timer?.invalidate(); timer = nil; playing = nil; progress = 0 }
    nonisolated func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully: Bool) { Task { @MainActor in self.stop() } }
}

/// The outline of each sound, worked out the first time its row is seen.
@MainActor final class Outlines: ObservableObject {
    static let shared = Outlines()
    @Published private(set) var known: [String: (levels: [Float], seconds: Double)] = [:]
    private var asked: Set<String> = []
    func want(_ r: LibraryRow) {
        guard asked.insert(r.id).inserted else { return }
        Task { if let x = await Task.detached(priority: .utility, operation: { (try? r.listen()).flatMap { try? Self.read($0) } }).value { known[r.id] = x } }
    }
    nonisolated private static func read(_ u: URL) throws -> ([Float], Double) {
        let f = try AVAudioFile(forReading: u), n = 40, total = Int(f.length), step = max(1, total / n), look = min(step, 4096); var out: [Float] = []
        guard let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(look)) else { return ([], 0) }
        for i in 0..<n where i * step + look <= total { f.framePosition = Int64(i * step); try f.read(into: b, frameCount: AVAudioFrameCount(look)); let c = UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)); out.append(c.reduce(0) { max($0, abs($1)) }) }
        let top = max(0.01, out.max() ?? 1); return (out.map { $0 / top }, Double(total) / f.processingFormat.sampleRate)
    }
}

struct AudioPanel: View {
    enum Page: String, CaseIterable { case effects = "Effects", music = "Music", clean = "Clean up" }
    @ObservedObject var model: AppModel
    @StateObject private var ear = Listener()
    @ViewState private var query = ""
    @ViewState private var group: String?
    var body: some View {
        VStack(spacing: 0) {
            PanelTitle("Audio") { Button { model.addFootage(extra: true) } label: { Image(systemName: "folder.badge.plus").font(.system(size: 13)) }.buttonStyle(IconButton(size: 26)).help("Add your own music or sounds").accessibilityLabel("Add your own music or sounds") }
            Tabs(pick: $model.audioPage).padding(.horizontal, 14).padding(.bottom, 10)
            if model.audioPage == .clean { ScrollView { AudioTab(model: model).padding(.horizontal, 14).padding(.top, 2).padding(.bottom, 18) }.scrollIndicators(.never) } else { list(model.audioPage == .music ? LibraryRow.music : LibraryRow.effects) }
        }
        .onChange(of: model.audioPage) { query = ""; group = nil; ear.stop() }.onDisappear { ear.stop() }.onReceive(NotificationCenter.default.publisher(for: Listener.hush)) { _ in ear.stop() }.onChange(of: model.playing) { if model.playing { ear.stop() } }
    }
    @ViewBuilder private func list(_ all: [LibraryRow]) -> some View {
        let music = model.audioPage == .music, groups = all.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
        let rows = all.filter { (group == nil || $0.group == group) && finds(query, $0.title, $0.words, $0.group, $0.by ?? "") }
        SearchField(text: $query, prompt: music ? "Find music by mood or use" : "Find a sound").padding(.horizontal, 14).padding(.bottom, 8)
        ScrollView(.horizontal) { HStack(spacing: 6) { chip("All", nil); ForEach(groups, id: \.self) { chip($0, $0) } }.padding(.horizontal, 14) }.scrollIndicators(.never).padding(.bottom, 8)
        if music { Toggle("End with the video", isOn: $model.fitMusic).toggleStyle(.checkbox).font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.bottom, 8).help("Shortens or extends the music where it won't be noticed, so its own ending lands on the end of the video") }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                if all.isEmpty { Text("The sound library is missing. Download MANIAIC again to get it back.").font(.system(size: 12)).foregroundStyle(Theme.second.ui) } else if rows.isEmpty { nothing(query) }
                ForEach(groups.filter { g in rows.contains { $0.group == g } }, id: \.self) { g in
                    Text(g).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.second.ui).padding(.leading, 6).padding(.top, 8).padding(.bottom, 2)
                    ForEach(rows.filter { $0.group == g }) { SoundRow(model: model, ear: ear, row: $0) }
                }
            }.padding(.horizontal, 8).padding(.bottom, 18)
        }.scrollIndicators(.never)
    }
    private func chip(_ t: String, _ g: String?) -> some View {
        Button { group = g } label: { Text(t).font(.system(size: 12, weight: .medium)).foregroundStyle((group == g ? Theme.text : Theme.second).ui).padding(.horizontal, 10).frame(height: 26).background((group == g ? Theme.hover : Theme.raised).ui, in: Capsule()).contentShape(Capsule()) }.buttonStyle(.plain).accessibilityAddTraits(group == g ? .isSelected : [])
    }
}

private struct SoundRow: View {
    @ObservedObject var model: AppModel
    @ObservedObject var ear: Listener
    @ObservedObject var outlines = Outlines.shared
    let row: LibraryRow
    @ViewState private var over = false
    private var playing: Bool { ear.playing == row.id }
    private var adding: Bool { model.adding == row.id }
    var body: some View {
        let seen = outlines.known[row.id], long = row.seconds ?? seen?.seconds
        HStack(spacing: 10) {
            Button { ear.toggle(row, stopping: model) } label: { Image(systemName: playing ? "stop.fill" : "play.fill").font(.system(size: 11)).foregroundStyle((playing ? Theme.base : Theme.text).ui).frame(width: 30, height: 30).background((playing ? Theme.accent : Theme.raised).ui, in: Circle()) }.buttonStyle(.plain).help(playing ? "Stop" : "Listen").accessibilityLabel(playing ? "Stop \(row.title)" : "Listen to \(row.title)")
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(.system(size: 13)).lineLimit(1)
                Text([long.map { $0 < 9.95 ? String(format: "%.1f s", $0) : MANIAIC.clock($0) }, row.by].compactMap { $0 }.joined(separator: ", ")).font(.system(size: 11)).foregroundStyle(Theme.faint.ui).lineLimit(1)
            }
            Spacer(minLength: 0)
            if over || adding {
                Button { model.addSound(row) } label: { ZStack { if adding { ProgressView().controlSize(.small) } else { Image(systemName: "plus").font(.system(size: 12, weight: .bold)) } }.frame(width: 28, height: 28).background(Theme.hover.ui, in: Circle()) }.buttonStyle(.plain).disabled(model.cut == nil || model.adding != nil).help("Add at the playhead").accessibilityLabel("Add \(row.title)")
            }
            outline(seen?.levels ?? []).frame(width: 76, height: 24)
        }
        .padding(.horizontal, 6).frame(height: 44).background(Theme.raised.ui.opacity(over || playing ? 0.7 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle())
        .onHover { over = $0 }.onAppear { outlines.want(row) }.onTapGesture(count: 2) { model.addSound(row) }
        .onDrag { (try? row.file()).flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider() }
        .contextMenu {
            Button("Add at the playhead") { model.addSound(row) }.disabled(model.cut == nil)
            if !row.isMusic { Button("Add at every cut") { model.soundOnCuts(row) }.disabled(model.cut == nil) }
            if case .recorded(let t) = row.what, let u = URL(string: t.source) { Divider(); Button("Where it's from") { NSWorkspace.shared.open(u) } }
        }
        .accessibilityElement(children: .contain)
    }
    private func outline(_ v: [Float]) -> some View {
        SwiftUI.Canvas { g, s in
            let w = s.width / Double(max(1, v.count)); for (i, x) in v.enumerated() { let h = max(1.5, Double(x) * s.height), done = playing && Double(i) / Double(v.count) < ear.progress; g.fill(Path(roundedRect: CGRect(x: Double(i) * w, y: (s.height - h) / 2, width: max(1, w - 0.8), height: h), cornerRadius: 0.6), with: .color((done ? Theme.accent : Theme.wave).ui.opacity(done ? 1 : 0.65))) }
        }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { if playing { ear.skip(to: min(max($0.location.x / 76, 0), 1)) } }, isEnabled: playing).accessibilityHidden(true)
    }
}

extension AppModel {
    /// The clip for a library file, brought into the project if it isn't there yet.
    private func bring(_ u: URL) async throws -> SourceClip {
        if let c = project.clips.first(where: { $0.path == u.path }) { return c }
        let c = try await Analysis.analyze(u, extra: true); if let old = project.clips.first(where: { $0.path == u.path }) { return old }
        project.clips.append(c); thumbs.load(c); return c
    }
    func addSound(_ r: LibraryRow, at time: Double? = nil) {
        NotificationCenter.default.post(name: Listener.hush, object: nil)
        guard let cut, adding == nil else { return }; let id = cut.id, t = time ?? clock.time, fit = r.isMusic && fitMusic; adding = r.id
        Task {
            defer { adding = nil }
            do {
                let u = try await Task.detached(priority: .userInitiated) { try r.file() }.value
                var c = try await bring(u); let room = cut.duration - t
                if fit, room >= 5, let v = try await Refit.fit(c, to: room, named: r.title) { let whole = c; c = try await bring(v); if !project.cuts.contains(where: { $0.items.contains { $0.source == whole.id } }) { project.clips.removeAll { $0.id == whole.id } } }
                guard self.cut?.id == id else { return }
                place(c, at: t, ends: fit && room >= 5)
            } catch { problem = error.localizedDescription }
        }
    }
    /// The same sound on every join of the main track, lined up so it hits on the cut.
    func soundOnCuts(_ r: LibraryRow) {
        guard let cut, adding == nil else { return }; let id = cut.id; adding = r.id
        let lead: Double = { if case .made(let e) = r.what { return e.lead } else { return 0 } }()
        Task {
            defer { adding = nil }
            do {
                let u = try await Task.detached(priority: .userInitiated) { try r.file() }.value, c = try await bring(u); var n = 0
                edit("\(r.title) on every cut", in: id) { n = $0.sound(c, atCuts: lead, rate: project.rate) }
                banner = Banner(text: n == 0 ? "There are no cuts to put it on." : "Added \(r.title.lowercased()) on \(n) cut\(n == 1 ? "" : "s").", action: n == 0 ? nil : "Undo") { [weak self] in self?.undo() }
            } catch { problem = error.localizedDescription }
        }
    }
    /// Makes music already in the cut end when the video does.
    func refitMusic(_ item: Item.ID) {
        guard let cut, let it = cut.items.first(where: { $0.id == item }), let clip = it.source.flatMap(project.clip), !busy else { return }
        // Go back to the full piece when this one was made from it.
        let whole = LibraryTrack.music.first { clip.name.hasPrefix($0.title + ", ") && clip.path.contains("/Fitted/") }, room = cut.duration - it.at, id = cut.id
        guard room >= 5 else { problem = "There's too little video after the music starts."; return }
        adding = clip.path
        Task {
            defer { adding = nil }
            do {
                var c = clip; if let whole { let u = try await Task.detached { try whole.copy() }.value; c = try await Analysis.analyze(u, extra: true) }
                guard let v = try await Refit.fit(c, to: room, named: whole?.title) else { return }
                let n = try await bring(v); edit("Music that ends with the video", in: id) { k in if let j = k.items.firstIndex(where: { $0.id == item }) { k.items[j].source = n.id; k.items[j].start = 0; k.items[j].length = project.rate.snap(room); k.items[j].speed = 1; k.items[j].fadeOut = 0 } }
            } catch { problem = error.localizedDescription }
        }
    }
}
