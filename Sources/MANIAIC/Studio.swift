import AVFoundation
import SwiftUI
import UniformTypeIdentifiers
import ManiaicCore

/// What the panels do beyond plain cutting: goals, versions, style, search, music, languages and movement.
extension AppModel {
    // MARK: Goals

    /// Runs what was asked for on the start screen, once the first cuts are ready.
    func reachGoal() {
        guard let g = goal, cut != nil else { return }; goal = nil
        switch g {
        case .captions: edit("Captions") { $0.captions.on = true; $0.captions.style = .highlight }; browser = .text
        case .sound: browser = .audio; Task { await cleanAndLevel() }
        case .shorts: findShorts()
        case .ask(let s): ask(s)
        }
    }
    private func cleanAndLevel() async {
        setVoice(.strong)
        for _ in 0..<6000 { try? await Task.sleep(for: .milliseconds(100)); if working == nil { break } }
        if problem == nil { matchLoudness(.youtube) }
    }
    /// The start screen's box: footage first, then the request.
    func startWith(_ request: String) {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true; p.allowedContentTypes = [.movie, .audio]; p.prompt = "Use these"; p.message = "Choose the recordings to edit"
        guard p.runModal() == .OK else { return }
        start(.talking, goal: .ask(request)); add(p.urls)
    }

    // MARK: Versions

    func saveVersion(_ name: String) { endLive(); project.versions.append(Version(String(name.prefix(60)), cuts: project.cuts)); changed(); banner = Banner(text: "Saved “\(name)”. Find it under History.") }
    func restore(_ v: Version) {
        endLive(); push("Go back to \(v.name)"); let nests = project.cuts.filter { k in k.kind == .nest && !v.cuts.contains { $0.id == k.id } }; project.cuts = v.cuts.map { $0.without(missingFrom: project) } + nests
        if project.cuts != v.cuts + nests { banner = Banner(text: "Some footage in that version has since been removed from the project, so those pieces were left out.") }
        if cut == nil { cutID = project.cuts.first { $0.kind == .story }?.id ?? project.cuts.first?.id }
        trimSelection(); changed()
    }
    func delete(_ v: Version) { project.versions.removeAll { $0.id == v.id }; changed() }

    // MARK: Words

    func replaceWords(_ a: String, with b: String) -> Int {
        var p = project; let n = p.replace(a, with: b); editClips("Replace words") { $0 = p.clips }; return n
    }
    func knowWord(_ w: String) { project.knownWords = (project.knownWords ?? []) + [w]; changed() }
    func setSpeaker(_ name: String?, _ clip: UUID, _ words: Range<Int>) { var p = project; p.setSpeaker(name, clip: clip, words: words); editClips("Name speaker") { $0 = p.clips } }
    func showNames() {
        let p = project; var n = 0
        let style: TitleText = { var t = TitleTemplate.all.first { $0.id == "name" }!.title; brand?.style(&t); return t }()
        edit("Name tags") { n = $0.nameSpeakers(p, style: style) }
        banner = Banner(text: n > 0 ? "Added \(n) name tag\(n == 1 ? "" : "s")." : "Everyone who's named already has a tag. To name someone, select their lines in the script and right-click.")
    }
    func adopt(_ clip: UUID, _ words: Range<Int>, from other: Cut) {
        guard let c = project.clip(clip) else { return }
        let r = project.rate, span = CutBuilder.gap(words: words, clip: c, rate: r); var ok = false
        edit("Use \(other.title)") { ok = $0.adopt(clip, span, from: other, rate: r) }
        if !ok { banner = Banner(text: "\(other.title) leaves those words out.") }
    }

    // MARK: Languages

    var untranslated: Int { guard let c = cut, let l = c.captions.language else { return 0 }; return Translator.missing(c, project, to: l).count }
    func translate(to lang: String?) {
        guard let lang else { edit("Caption language") { $0.captions.language = nil }; return }
        guard let c = cut, !busy else { return }
        let from = project.clips.first { !$0.words.isEmpty }?.language, need = Translator.missing(c, project, to: lang)
        Task {
            if !need.isEmpty {
                working = "Translating the captions"; defer { working = nil }
                do { let r = try await Translator.onDevice(need, from: from, to: lang); guard project.cuts.contains(where: { $0.id == c.id }) else { return }; project.translations[lang, default: [:]].merge(r) { $1 } }
                catch {
                    guard Planner.claudePath() != nil else { problem = error.localizedDescription; return }
                    banner = Banner(text: error.localizedDescription, action: "Translate with Claude instead") { [weak self] in self?.translateWithClaude(need, lang, c.id) }; return
                }
            }
            edit("Caption language", in: c.id) { $0.captions.language = lang; $0.captions.on = true }; changed()
        }
    }
    private func translateWithClaude(_ lines: [String], _ lang: String, _ id: UUID) {
        withPermission { [weak self] in guard let self else { return }
            Task {
                self.working = "Claude is translating the captions"; defer { self.working = nil }
                do { let r = try await Planner.translate(lines, to: lang); guard self.project.cuts.contains(where: { $0.id == id }) else { return }; self.project.translations[lang, default: [:]].merge(r) { $1 }; self.edit("Caption language", in: id) { $0.captions.language = lang; $0.captions.on = true }; self.changed() } catch { self.problem = error.localizedDescription }
            }
        }
    }
    func withPermission(_ go: @escaping () -> Void) {
        guard Planner.claudePath() != nil else { problem = "This needs Claude Code on your Mac. Install it from claude.com/claude-code and sign in. Everything else works without it."; return }
        if UserDefaults.standard.bool(forKey: "maySendTranscript") { go() } else { askingToSend = go }
    }

    // MARK: Posting

    func writePost() {
        sheet = .post
        if kitCut != cutID { kit = nil }   // written for another cut, with that one's chapter times
        guard kit == nil, let c = cut, !busy else { return }
        let p = project
        withPermission { [weak self] in guard let self else { return }
            Task { self.working = "Claude is writing titles and chapters"; defer { self.working = nil }; do { let k = try await Planner.post(c, p); if self.project.cuts.contains(where: { $0.id == c.id }) { self.kit = k; self.kitCut = c.id } } catch { if self.project.cuts.contains(where: { $0.id == c.id }) { self.sheet = nil; self.problem = error.localizedDescription } } }
        }
    }
    func markChapters() { guard let k = kit else { return }; edit("Chapter markers") { c in for x in k.chapters where !c.markers.contains(where: { abs($0.time - x.time) < 0.05 }) { c.markers.append(Marker(time: x.time, text: x.title)) } } }

    // MARK: Style

    func learnStyle() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.movie, .audio]; p.message = "Choose a finished video whose pace you like"; p.prompt = "Learn from it"
        if p.runModal() == .OK, let u = p.url { learnStyle(u) }
    }
    func learnStyle(_ u: URL) {
        guard !busy else { return }; let lang = language
        Task {
            working = "Watching \(u.lastPathComponent)"; defer { working = nil }
            do { let s = try await EditStyle.read(u, language: lang); prefs.style = s; savePrefs(); banner = Banner(text: "Learned: \(s.summary). New projects will be cut this way.", action: "Undo") { [weak self] in self?.prefs.style = nil; self?.savePrefs() } } catch { problem = error.localizedDescription }
        }
    }
    func applyBrand() {
        guard let b = brand else { sheet = .brand; return }
        guard let id = cut?.id else { return }
        Task {
            var logo: SourceClip?
            if let l = b.logo { if let have = project.clips.first(where: { $0.path == l }) { logo = have } else if let n = try? await Analysis.analyze(URL(fileURLWithPath: l), extra: true), project.cuts.contains(where: { $0.id == id }) { project.clips.append(n); thumbs.load(n); logo = n } }
            let r = project.rate; edit("Brand", in: id) { $0.apply(b, logo: logo, rate: r) }
        }
    }
    func saveTemplate(_ name: String) { guard let c = cut else { return }; do { try SavedTemplate(name, from: c).save(); saved = SavedTemplate.all(); banner = Banner(text: "Saved the finish of this cut as “\(name)”. It's in the Text tab and on the start screen.") } catch { problem = error.localizedDescription } }
    func use(_ t: SavedTemplate) { edit("Template") { t.apply(to: &$0) } }
    func delete(_ t: SavedTemplate) { t.delete(); saved = SavedTemplate.all() }
    func add(_ t: TitleTemplate) {
        guard let c = cut else { return }
        var it = t.item(at: project.rate.snap(clock.time), captions: c.captions); it.length = project.rate.snap(it.length)
        if let brand, var x = it.title { brand.style(&x); it.title = x }
        edit("Add title") { $0.place(it) }; selection = [it.id]; side = .adjust; reveal(it)
    }
    func add(_ d: Design) {
        guard let c = cut else { return }; var g = Graphic(d); brand?.style(&g); if d.plan.photos > 0 { g.photos = project.pictures(d.plan.photos) }
        var it = Item.graphic(g, at: project.rate.snap(clock.time), canvas: Compositor.renderSize(c, project, short: 1080)); it.length = project.rate.snap(it.length)
        // A backdrop goes under everything that's already on top.
        if d.plan.group == .backdrops { edit("Add \(d.title.lowercased())") { c in for i in c.items.indices where !c.items[i].isSound { c.items[i].lane += 1 }; c.place(it) } } else { edit("Add \(d.title.lowercased())") { $0.place(it) } }
        selection = [it.id]; side = .adjust; reveal(it)
    }
    /// Moves past a new title's entrance, so it can be seen straight away.
    private func reveal(_ it: Item) { if !playing { seek(it.at + min(1, it.length / 2)) } }
    /// Changes what the selected titles' letters are made of, or adds a title made of it.
    func letters(_ f: LetterStyle?) {
        let ids = selection.filter { id in cut?.items.contains { $0.id == id && $0.title != nil } == true }
        if ids.isEmpty {
            guard let f, let c = cut else { return }
            var it = TitleTemplate.letters(f).item(at: project.rate.snap(clock.time), captions: c.captions); it.length = project.rate.snap(it.length)
            edit("Add title") { $0.place(it) }; selection = [it.id]; side = .adjust; reveal(it); return
        }
        edit("Letters") { c in for i in c.items.indices where ids.contains(c.items[i].id) { c.items[i].title?.finish = f; if let f, f.tinted, c.items[i].title?.color == "#FFFFFF" { c.items[i].title?.color = f.colour } } }
    }
    func addAdjustment() {
        guard let c = cut else { return }
        let r = project.rate, at = r.snap(min(clock.time, max(0, c.duration - 1))), it = Item(kind: .adjust, at: at, length: r.snap(min(4, max(1, c.duration - at))))
        edit("Add adjustment layer") { $0.place(it) }; selection = [it.id]; side = .adjust
    }
    func importLUT() {
        let p = NSOpenPanel(); p.allowedContentTypes = [UTType(filenameExtension: "cube") ?? .data]; p.message = "Choose a colour look (.cube)"
        guard p.runModal() == .OK, let u = p.url else { return }
        do { let l = try LUTs.add(u); luts = LUTs.all(); look("Colour look") { $0.lut = l } } catch { problem = error.localizedDescription }
    }

    // MARK: Finding footage

    private func lookThrough() async {
        for c in project.clips where c.hasVideo && project.sights[c.id] == nil && !isMissing(c) { working = "Looking through \(c.name)"; let s = await Sights.look(c); if project.clip(c.id) != nil { project.sights[c.id] = s; dirty = true } }
        working = nil
    }
    func search(_ q: String) {
        guard !q.trimmingCharacters(in: .whitespaces).isEmpty else { hits = nil; return }
        guard !busy else { return }
        Task { await lookThrough(); let p = project; working = Jev.current() == nil ? nil : "Searching"
            let found = await judged { try await $0.search(q, in: p) }; working = nil
            if let found { hits = found } else { hits = await Task.detached { Finder.search(q, in: p) }.value }; if dirty { changed() } }
    }
    func suggestBroll() {
        guard let c = cut, !busy else { return }
        Task { await lookThrough(); let p = project; working = Jev.current() == nil ? nil : "Matching B-roll to the words"
            let found = await judged { try await $0.broll(c, p) }; working = nil
            if let found { ideas = found } else { ideas = await Task.detached { Finder.broll(c, p) }.value }; if ideas?.isEmpty == true { banner = Banner(text: "Nothing in your B-roll clearly matches what's said. Add more pictures or video of the things you mention.") } }
    }
    func use(_ i: Finder.Idea) {
        guard let c = project.clip(i.clip) else { return }
        let r = project.rate; var it = Item(kind: c.isImage ? .image : .video, source: c.id, start: i.from, at: r.snap(i.at), length: r.snap(i.length)); it.volumeDB = -60; it.look.fit = .fill; it.dress(c)
        edit("Add \(c.name)") { $0.place(it) }; ideas?.removeAll { $0.id == i.id }; seek(i.at)
    }
    /// Puts a found moment over the cut at the playhead.
    func use(_ h: Finder.Hit) {
        guard let c = project.clip(h.clip), c.hasVideo || c.hasAudio else { return }
        let r = project.rate, len = c.isImage ? c.held : min(max(h.span.length, 2), 12, c.duration - h.span.start)
        var it = Item(kind: c.isImage ? .image : c.hasVideo ? .video : .audio, source: c.id, start: h.span.start, at: r.snap(clock.time), length: r.snap(len)); if it.kind == .video { it.volumeDB = -60; it.look.fit = .fill }; it.dress(c)
        edit("Add \(c.name)") { $0.place(it) }; selection = [it.id]
    }

    // MARK: Music and cameras

    var music: (Item, SourceClip)? { cut?.items.filter { $0.kind == .audio }.max { $0.length < $1.length }.flatMap { i in i.source.flatMap(project.clip).map { (i, $0) } } }
    func beats(every n: Int, marksOnly: Bool) {
        guard let id = cut?.id, let (m, clip) = music else { banner = Banner(text: "Add music to the timeline first."); return }
        guard !busy else { return }
        Task {
            working = "Finding the beat"; defer { working = nil }
            do {
                let b = try await Beat.find(clip).enumerated().filter { $0.offset % n == 0 }.map { m.at + ($0.element - m.start) / m.speed }.filter { $0 > m.at && $0 < m.end }
                guard !b.isEmpty else { banner = Banner(text: "\(clip.name) has no steady beat."); return }
                guard project.cuts.contains(where: { $0.id == id }) else { return }
                let r = project.rate, p = project; var moved = 0
                if marksOnly { edit("Mark beats", in: id) { $0.markers += b.map { Marker(time: r.snap($0)) } }; banner = Banner(text: "Marked \(b.count) beats. Clips snap to them.") }
                else { edit("Cut to the beat", in: id) { moved = $0.cutToBeat(b, project: p) }; banner = Banner(text: moved == 0 ? "No joins could reach a beat without clipping a word." : "Moved \(moved) join\(moved == 1 ? "" : "s") onto the beat. Words are never clipped, so some joins stay put.") }
            } catch { problem = error.localizedDescription }
        }
    }
    func clearMarkers() { edit("Clear markers") { $0.markers = [] } }
    /// A new cut from everything with a picture, timed to a piece of music.
    func makeMontage(_ m: SourceClip, every: Int = 4) {
        guard !busy else { return }
        Task {
            working = "Finding the beat"; defer { working = nil }
            do {
                let b = try await Beat.find(m)
                guard project.clip(m.id) != nil else { return }   // another project may be open by now
                guard var c = Cut.montage(project.clips.filter { $0.id != m.id }, music: m, beats: b, every: every, project: project) else { problem = "A montage needs some video or pictures, and music longer than a few seconds."; return }
                if fileURL == nil, persists { fileURL = Library.place((m.name as NSString).deletingPathExtension + " montage") }
                c.name = "Montage"; var n = 2; while project.cuts.contains(where: { $0.name == c.name }) { c.name = "Montage \(n)"; n += 1 }
                push("Make a montage"); project.cuts.append(c); setup = nil; cutID = c.id; selection = []; clock.time = 0; changed()
                banner = Banner(text: "\(c.segments.count) shots \(b.isEmpty ? "evenly timed, because the music has no steady beat" : "on the beat").")
            } catch { problem = error.localizedDescription }
        }
    }
    func secondCamera(_ c: SourceClip) {
        guard let cut, !busy else { return }
        let who = targets, from = Set(cut.segments.filter { who.contains($0.id) }.map(\.source)), p = project
        guard !from.isEmpty, !from.contains(c.id) else { banner = Banner(text: "Select clips from the other camera on the main track first."); return }
        Task {
            working = "Lining up the cameras by sound"; defer { working = nil }
            let off = await Task.detached { Dictionary(uniqueKeysWithValues: from.compactMap { s in p.clip(s).flatMap { Sync.offset($0, c) }.map { (s, $0) } }) }.value
            guard !off.isEmpty else { problem = "\(c.name) doesn't sound like the same moment, so it can't be lined up."; return }
            guard project.cuts.contains(where: { $0.id == cut.id }) else { return }
            var n = 0; edit("Switch camera", in: cut.id) { n = $0.switchCamera(who, to: c, offsets: off, rate: p.rate) }
            banner = Banner(text: n > 0 ? "Showing \(c.name) over \(n) clip\(n == 1 ? "" : "s"), in time with the sound." : "\(c.name) wasn't recording during those clips.")
        }
    }

    // MARK: Movement

    /// Puts the selected 3D model on whoever is in the footage under it. Nil takes it off.
    func wear(_ spot: Worn.Spot?) {
        guard let cut, !busy, let it = cut.items.first(where: { targets.contains($0.id) && $0.look.model != nil }) else { return }
        guard let spot else { edit("Take it off", in: cut.id) { c in if let i = c.items.firstIndex(where: { $0.id == it.id }) { c.items[i].look.takeOff() } }; return }
        Task {
            working = HeadModel.ready ? "Following their head" : "Getting Google's face model"; defer { working = nil }
            func show(_ t: String) -> @Sendable (Double) -> Void { { f in Task { @MainActor [weak self] in if self?.working?.hasPrefix(t) == true { self?.working = "\(t), \(Int(f * 100))%" } } } }
            do {
                try await HeadModel.fetch(progress: show("Getting Google's face model")); working = "Following their head"
                let seen = try await Heads.find(for: it, in: cut, project, progress: show("Following their head"))
                edit("Wear it", in: cut.id) { c in
                    guard let i = c.items.firstIndex(where: { $0.id == it.id }) else { return }
                    if c.items[i].look.model?.worn == nil { c.items[i].look.wear(spot) } else { c.items[i].look.model?.worn?.spot = spot }
                }
                if seen < 0.97 { banner = Banner(text: "Their face can be seen \(Int((seen * 100).rounded()))% of the time. It's hidden for the rest.") }
            } catch { problem = error.localizedDescription }
        }
    }
    func setSteady(_ v: Double?) {
        guard let cut, !busy else { return }
        guard let v else { look("Stabilise") { $0.steady = nil }; return }
        let ids = targets
        var work: [(SourceClip, TimeSpan)] = cut.segments.filter { ids.contains($0.id) && $0.freeze == 0 }.compactMap { s in project.clip(s.source).map { ($0, s.span) } }
        work += cut.items.filter { ids.contains($0.id) && $0.kind == .video }.compactMap { i in i.source.flatMap(project.clip).map { ($0, TimeSpan(i.start, min($0.duration, i.start + i.length * i.speed))) } }
        Task {
            working = "Measuring the shake"; defer { working = nil }
            do {
                for (c, s) in work where c.hasVideo { try await Steadier.prepare(c, s) { f in Task { @MainActor [weak self] in if self?.working?.hasPrefix("Measuring") == true { self?.working = "Measuring the shake, \(Int(f * 100))%" } } } }
                edit("Stabilise", in: cut.id) { c in
                    for i in c.segments.indices where ids.contains(c.segments[i].id) { c.segments[i].look.steady = v }
                    for i in c.items.indices where ids.contains(c.items[i].id) { c.items[i].look.steady = v }
                }
            } catch { problem = error.localizedDescription }
        }
    }
    func follow() {
        guard let box = trackBox, let cut, let it = cut.items.first(where: { selection.contains($0.id) && !$0.isSound }), !busy else { return }
        let from = max(clock.time, it.at), to = min(it.end, cut.duration), p = project; var rest = cut; rest.items.removeAll { $0.id == it.id }
        guard to - from > 0.3 else { banner = Banner(text: "Move the playhead to where the following should start, inside this item."); return }
        trackBox = nil; let under = rest
        Task {
            working = "Following it"; defer { working = nil }
            do {
                let path = try await Tracker.follow(box, in: under, project: p, cache: cache, from: from, to: to) { f in Task { @MainActor [weak self] in if self?.working?.hasPrefix("Following") == true { self?.working = "Following it, \(Int(f * 100))%" } } }
                edit("Follow", in: cut.id) { c in if let i = c.items.firstIndex(where: { $0.id == it.id }) { c.items[i].ride(path) } }
                if let l = path.last, l.time < to - 0.3 { banner = Banner(text: "Followed it until \(MANIAIC.clock(l.time, tenths: true)), then lost it. Move there and follow again if needed.") }
            } catch { problem = error.localizedDescription }
        }
    }

    // MARK: Small preview copies

    /// Makes 720p copies of big footage in the background, one at a time. Exports use the originals.
    func makeProxies() {
        guard proxies, proxyTask == nil else { return }
        let need = project.clips.filter { Proxy.helps($0) && !Proxy.ready($0) && !isMissing($0) }; guard !need.isEmpty else { return }
        proxyTask = Task {
            var made = false
            for c in need { if Task.isCancelled { return }; if (try? await Proxy.make(c)) != nil { made = true } }
            if Task.isCancelled { return }
            proxyTask = nil; if made, !playing { rebuild() }
        }
    }
}

/// Single keys, which people can change in Settings.
enum Shortcut: String, CaseIterable, Identifiable {
    case play, split, delete, marker, snap, title, still, adjustment, previous, next, start, end, mute, joinEarlier, joinLater
    case back, pause, forward, markIn, markOut, clearMarks, trimStart, trimEnd, joinHere, lift, off, insert, overwrite, onTop, append, loop, big, previousKey, nextKey
    var id: String { rawValue }
    var title: String {
        switch self {
        case .play: "Play or pause"; case .split: "Split at the playhead"; case .delete: "Delete selected clips"; case .marker: "Add a marker"; case .snap: "Snapping on or off"; case .title: "Add a title"; case .still: "Hold a still frame"
        case .adjustment: "Add an adjustment layer"; case .previous: "Previous join"; case .next: "Next join"; case .start: "Go to the start"; case .end: "Go to the end"; case .mute: "Mute selected clips"; case .joinEarlier: "Move the join one frame earlier"; case .joinLater: "Move the join one frame later"
        case .back: "Play backwards, faster each press"; case .pause: "Pause"; case .forward: "Play forwards, faster each press"; case .markIn: "Mark the start of a range"; case .markOut: "Mark the end of a range"; case .clearMarks: "Clear the marks"
        case .trimStart: "Trim the clip's start to the playhead"; case .trimEnd: "Trim the clip's end to the playhead"; case .joinHere: "Move the nearest join to the playhead"; case .lift: "Take out and leave a gap"; case .off: "Turn clips off or on"
        case .insert: "Insert the marked footage"; case .overwrite: "Overwrite with the marked footage"; case .onTop: "Place the marked footage on top"; case .append: "Add the marked footage to the end"; case .loop: "Loop"; case .big: "Large preview"; case .previousKey: "Previous keyframe"; case .nextKey: "Next keyframe"
        }
    }
    var usual: String { switch self { case .play: " "; case .split: "s"; case .delete: "x"; case .marker: "m"; case .snap: "n"; case .title: "t"; case .still: "F"; case .adjustment: "a"; case .previous: "["; case .next: "]"; case .start: "q"; case .end: "w"; case .mute: "u"; case .joinEarlier: ","; case .joinLater: "."
        case .back: "j"; case .pause: "k"; case .forward: "l"; case .markIn: "i"; case .markOut: "o"; case .clearMarks: "X"; case .trimStart: "Q"; case .trimEnd: "W"; case .joinHere: "E"; case .lift: "z"; case .off: "h"; case .insert: "c"; case .overwrite: "v"; case .onTop: "b"; case .append: "e"; case .loop: "L"; case .big: "f"; case .previousKey: "{"; case .nextKey: "}" } }
    static var custom: [String: String] { get { UserDefaults.standard.dictionary(forKey: "shortcuts") as? [String: String] ?? [:] } set { UserDefaults.standard.set(newValue, forKey: "shortcuts") } }
    var key: String { Self.custom[rawValue] ?? usual }
    static func name(_ k: String) -> String { k == " " ? "Space" : k.isEmpty ? "None" : k != k.lowercased() ? "⇧\(k)" : k.uppercased() }
    static func on(_ k: String) -> Shortcut? { let c = custom; return allCases.first { (c[$0.rawValue] ?? $0.usual) == k } }

    @MainActor func run(_ m: AppModel) {
        if m.watchingSource {
            switch self {
            case .play: m.toggleSource(); return
            case .start: m.seekSource(m.source?.from ?? 0); return
            case .end: m.seekSource(m.source?.to ?? m.sourceClip?.duration ?? 0); return
            default: break
            }
        }
        switch self {
        case .back: m.shuttle(-1); case .pause: m.shuttle(0); case .forward: m.shuttle(1); case .markIn: m.mark(start: true); case .markOut: m.mark(start: false); case .clearMarks: m.clearMarks()
        case .trimStart: m.trimToPlayhead(.head); case .trimEnd: m.trimToPlayhead(.tail); case .joinHere: m.joinToPlayhead(); case .lift: m.lift(); case .off: m.toggleOff()
        case .insert: m.use(.insert); case .overwrite: m.use(.overwrite); case .onTop: m.useOnTop(); case .append: m.use(.append); case .loop: m.loop.toggle(); case .big: m.bigPicture.toggle(); case .previousKey: m.jumpKey(forward: false); case .nextKey: m.jumpKey(forward: true)
        case .play: m.togglePlay(); case .split: m.splitAtPlayhead(); case .delete: m.deleteSelection(); case .marker: m.addMarker(); case .snap: m.snapping.toggle(); case .title: m.addTitle(.headline); case .still: m.freezeFrame()
        case .adjustment: m.addAdjustment(); case .start: m.seek(0); case .end: m.seek(m.cut?.fullDuration ?? 0)
        case .previous, .next:
            let at = (m.cut?.placed.map(\.at) ?? []) + [m.cut?.duration ?? 0]
            if let t = self == .next ? at.first(where: { $0 > m.clock.time + 0.02 }) : at.last(where: { $0 < m.clock.time - 0.02 }) { m.seek(t) }
        case .mute: let ids = m.targets; let on = m.cut?.segments.first { ids.contains($0.id) }?.muted ?? false; m.segments("Mute") { $0.muted = !on }
        case .joinEarlier, .joinLater:
            guard let c = m.cut, let p = c.placed.dropFirst().min(by: { abs($0.at - m.clock.time) < abs($1.at - m.clock.time) }) else { return }
            let proj = m.project, d = proj.rate.frame * (self == .joinLater ? 1 : -1); m.edit("Move join") { $0.roll(p.segment.id, by: d, project: proj) }
        }
    }
}
