import AVFoundation
import SwiftUI
import UniformTypeIdentifiers
import ManiaicCore

/// Playback time lives apart from the rest so the window doesn't redraw 30 times a second.
@MainActor final class PlayClock: ObservableObject { @Published var time = 0.0 }

@MainActor final class AppModel: ObservableObject {
    struct Import: Identifiable { let id = UUID(); let url: URL; var extra = false; var drop: Double?; var corner: Double?; var stage = "Waiting"; var fraction = 0.0; var error: String? }
    struct Banner: Identifiable { let id = UUID(); var text: String; var action: String?; var run: (() -> Void)?; var share: URL?; var icon: String?; var more: String?; var runMore: (() -> Void)? }
    /// How changes made by Claude and by other programs start in the history.
    nonisolated static let byClaude = "Claude: ", byOthers = "From outside: "
    /// The section of Adjust to bring into view.
    @Published var showPart: String?
    /// The first-run card with a few keys to know.
    @Published var showMoves = false
    /// Which change was made: one line, without the name of the cut it was made in.
    func summary(_ changes: String?) -> String {
        let l = (changes ?? "").components(separatedBy: "\n").filter { !$0.isEmpty }, own = cut.map { "\($0.title): " } ?? ""
        guard let f = l.first(where: { !own.isEmpty && $0.hasPrefix(own) }) ?? l.first else { return "small changes" }
        return (f.hasPrefix(own) ? String(f.dropFirst(own.count)) : f) + (l.count > 1 ? ", and more in \(l.count - 1) other cut\(l.count > 2 ? "s" : "")" : "")
    }

    @Published var project = Project()
    @Published var cutID: UUID?
    @Published var selection: Set<UUID> = [] { didSet { if !selection.isEmpty, captionPick != nil { captionPick = nil } } }
    @Published var imports: [Import] = []
    /// What MANIAIC is busy with, in words. Nil when idle.
    @Published var working: String?
    @Published var problem: String?
    @Published var banner: Banner?
    @Published var playing = false { didSet { if oldValue, !playing { endPass() } } }
    @Published var auditioning = false
    @Published var askingToSend: (() -> Void)?
    @Published var exportProgress: Double?
    @Published var showExport = false
    @Published var fileURL: URL?
    /// The start screen, or a project.
    @Published var atHome = true
    @Published var setup: Template?
    @Published var library: [Library.Entry] = []
    @Published var showRecorder = false
    @Published var correcting: Correction?
    @Published var changedOutside = false
    @Published var browser = Browser.media { didSet { showBrowser = true } }
    /// Off when the panel beside the icons is folded away.
    @Published var showBrowser = true
    @Published var side = Side.adjust
    /// Finishing touches suggested for each cut, and the question to Claude about them while it runs.
    @Published var touches: [Cut.ID: IdeaList] = [:]
    @Published var thinking: Task<Void, Never>?
    /// How much closer than the whole frame the preview is, and which way it's moved, in points.
    @Published var viewZoom = 1.0 { didSet { if viewZoom <= 1 { viewShift = .zero } } }
    @Published var viewShift = CGSize.zero
    @Published var bottom = Bottom.timeline
    @Published var snapping = true
    @Published var showHistory = false
    @Published var audioPage = AudioPanel.Page.effects
    /// The library sound being added right now.
    @Published var adding: String?
    /// Whether library music is made to end when the video does.
    @Published var fitMusic = UserDefaults.standard.object(forKey: "fitMusic") as? Bool ?? true { didSet { UserDefaults.standard.set(fitMusic, forKey: "fitMusic") } }
    /// The caption picked on the timeline.
    @Published var captionPick: UUID?
    @Published var dirty = false
    @Published var prefs = Preferences.load(AppModel.prefsURL)
    @Published var zoom = 0.0   // points per second; 0 means fit
    @Published var fullScreen = false
    /// Words the script should scroll to and select.
    @Published var reveal: Project.Match?
    @Published var homeSearch = ""
    @Published var sheet: Sheet?
    @Published var shelf = Shelf.load()
    @Published var brand = Brand.load()
    @Published var saved = SavedTemplate.all()
    @Published var luts = LUTs.all()
    @Published var kit: PostKit? { didSet { kitCut = cutID } }
    /// The cut it was written for.
    var kitCut: UUID?
    @Published var hits: [Finder.Hit]?
    @Published var ideas: [Finder.Idea]?
    /// The box over the thing to follow, in shares of the frame from the bottom left. Nil when not choosing.
    @Published var trackBox: CGRect?
    /// Laying out the preview is taking long enough to mention.
    @Published var preparing = false
    /// Marks on the cut, in seconds.
    @Published var markIn: Double?
    @Published var markOut: Double?
    @Published var loop = false
    /// Thirds and safe-area lines over the picture.
    @Published var guides = false
    /// Only the picture and its controls.
    @Published var bigPicture = false
    @Published var source: SourceView?
    /// How fast the source view plays; 0 is paused.
    @Published var sourceRate = 0.0
    /// The next click in the picture picks a colour.
    @Published var pickingColour = false
    @Published var maskWork: MaskWork?
    var oldMask: Mask?
    @Published var showMarkers = false
    /// How fast the cut plays with J and L. 0 is the ordinary speed.
    @Published var pace = 0.0
    var backTimer: Timer?, sourceBack: Timer?
    var copiedSettings: Cut.Settings?
    /// What to do once new footage is in.
    var goal: Goal?
    /// A saved finish to put on the first cuts.
    var finish: SavedTemplate?
    /// Language spoken in recordings added next, such as "fr_FR".
    @Published var language = UserDefaults.standard.string(forKey: "spokenLanguage") ?? "en_US" { didSet { UserDefaults.standard.set(language, forKey: "spokenLanguage") } }
    @Published var proxies = UserDefaults.standard.object(forKey: "proxies") as? Bool ?? true { didSet { UserDefaults.standard.set(proxies, forKey: "proxies"); if proxies { makeProxies() } else { rebuild() } } }
    var proxyTask: Task<Void, Never>?
    @Published private(set) var undoStack: [(String, Snap)] = []
    @Published private(set) var redoStack: [(String, Snap)] = []

    /// What undo brings back. Cuts, and clips for spelling fixes and voice cleanup.
    struct Snap { var cuts: [Cut]; var clips: [SourceClip] }
    struct Correction: Identifiable { let id = UUID(); let clip: UUID; let words: Range<Int>; var text: String }
    /// The strip down the left side.
    @Published var soundWithTransition = UserDefaults.standard.object(forKey: "soundWithTransition") as? Bool ?? true { didSet { UserDefaults.standard.set(soundWithTransition, forKey: "soundWithTransition") } }
    enum Browser: String, CaseIterable { case script = "Script", media = "Media", captions = "Captions", text = "Text", templates = "Templates", elements = "Elements", effects = "Effects", transitions = "Transitions", audio = "Audio"
        var icon: String { switch self { case .script: "text.quote"; case .media: "photo.on.rectangle"; case .captions: "captions.bubble"; case .text: "textformat"; case .templates: "square.stack.3d.up"; case .elements: "star.square.on.square"; case .effects: "sparkles"; case .transitions: "rectangle.righthalf.inset.filled.arrow.right"; case .audio: "music.note" } }
    }
    enum Side: String, CaseIterable { case adjust = "Adjust", ideas = "Ideas", chat = "Chat" }
    enum Bottom: String, CaseIterable { case timeline = "Timeline", mixer = "Mixer" }
    enum Template: String, CaseIterable, Identifiable {
        case talking, vertical, square, tutorial, interview, podcast, montage, blank
        var id: String { rawValue }
        var title: String { switch self { case .talking: "Talking video"; case .vertical: "Vertical short"; case .square: "Square post"; case .podcast: "Podcast"; case .tutorial: "Screen tutorial"; case .interview: "Interview"; case .montage: "Music montage"; case .blank: "Empty timeline" } }
        var about: String { switch self { case .talking: "Finds your best takes and cuts the rest"; case .vertical: "9:16, follows your face, with captions"; case .square: "1:1 with captions, for feeds"; case .podcast: "Clean voice, natural pauses"; case .tutorial: "Your screen, you in the corner, captions"; case .interview: "Keeps the back and forth, cleans the voices"; case .montage: "Clips and photos cut to the beat"; case .blank: "No automatic cuts. You do the editing" } }
        var shape: Frame.Shape { switch self { case .vertical: .tall; case .square: .square; default: .source } }
    }

    enum Goal { case captions, sound, shorts, ask(String) }
    enum Sheet: String, Identifiable { case post, brand, tools, keys; var id: String { rawValue } }

    let clock = PlayClock()
    let player = AVPlayer()
    let sourceClock = PlayClock(), sourcePlayer = AVPlayer()
    let cache = MediaCache()
    let thumbs = ThumbStore()
    private(set) var sentences: [Sentence] = []
    private var importTask: Task<Void, Never>?
    private var aiTask: Task<Void, Never>?
    private var buildTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private var endObserver: NSObjectProtocol?
    /// False once anyone, person or Claude, has changed the automatic cuts.
    private var untouched = true
    private var plans: [CutKind: EditPlan] = [:]
    private var built: Playable?
    private var live: (String, Snap)?
    private var clipboard: (segments: [Segment], items: [Item]) = ([], [])
    /// Counts changes, to tell whether something moved on while work ran in the background.
    private(set) var rev = 0
    private var diskStamp: Date?
    private var watch: Timer?
    private var saving = false
    private var seeking = false, wantSeek = false
    let meters = Meters()
    /// The strip of cameras under the picture.
    @Published var showCameras = false { didSet { if !showCameras { endPass(); wall.stop() } } }
    /// The cut as it's being switched live. It becomes one change when playback stops.
    @Published var pass: Cut?
    let wall = CameraWall()
    /// The conversation with Claude about this project.
    private(set) lazy var chat: Chat = { let c = Chat(); c.model = self; return c }()
    /// Cuts to go back to after opening nested clips.
    @Published var trail: [UUID] = []
    var plugWindow: PlugInWindow?

    nonisolated static let support = Library.support
    static let prefsURL = support.appendingPathComponent("preferences.json")
    nonisolated static let autosaveURL = support.appendingPathComponent("Last session.maniaic")
    static let oldType = UTType(filenameExtension: "director", conformingTo: .json) ?? .json
    static let projectType = UTType(filenameExtension: "maniaic", conformingTo: .json) ?? .json

    var persists = true

    init() {
        player.actionAtItemEnd = .pause
        player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, !self.auditioning, t.seconds.isFinite, self.player.rate != 0 else { return }
                // Looping a marked range goes back when it reaches the end, but not when started past it.
                if self.loop, let r = self.range, t.seconds >= r.end - 0.02, self.clock.time < r.end { self.seek(r.start); return }
                self.clock.time = t.seconds
            }
        }
        sourcePlayer.actionAtItemEnd = .pause
        sourcePlayer.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, t.seconds.isFinite, self.sourceRate > 0 else { return }
                self.sourceClock.time = t.seconds
                // Stops at the out mark, so what's marked is what was heard.
                if let e = self.source?.to, t.seconds >= e, t.seconds < e + 0.3 { self.stopSource(); self.seekSource(e) }
                else if let c = self.sourceClip, t.seconds >= c.duration - 0.05 { self.stopSource() }
            }
        }
        watch = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.checkDisk(); self?.checkModels() } }
    }

    var cut: Cut? { project.cuts.first { $0.id == cutID } }
    var busy: Bool { working != nil || !imports.filter { $0.error == nil }.isEmpty }
    var title: String { fileURL?.deletingPathExtension().lastPathComponent ?? setup?.title ?? project.clips.first.map { ($0.name as NSString).deletingPathExtension } ?? "Untitled" }
    var openQuestions: [Removal] { cut.map { c in c.removals.filter { $0.risk != nil && !$0.approved && c.isOut($0) } } ?? [] }

    // MARK: Footage

    static let mediaTypes: [UTType] = [.movie, .audio, .image] + Model.types.compactMap { UTType(filenameExtension: $0) }
    /// Recordings are cut automatically. Extras wait in the browser to be placed by hand.
    func addFootage(extra: Bool = false) {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true; p.allowedContentTypes = extra ? Self.mediaTypes : [.movie, .audio]; p.prompt = "Add"
        p.message = extra ? "Choose B-roll, pictures, 3D models, music or sound effects" : "Choose the recordings to cut"
        if let u = Driver.live?.answer() { add(u, extra: extra) } else if p.runModal() == .OK { add(p.urls, extra: extra) }
    }

    func add(_ urls: [URL], extra wanted: Bool = false, at drop: Double? = nil) {
        let extra = wanted || (setup == .montage && cut == nil)   // a montage needs pictures and music, not a transcript
        if let doc = urls.first(where: { Library.isProject($0) }) { open(doc); return }
        if atHome { atHome = false; if setup == nil { reset(Project(), url: nil); setup = .talking } }
        let known = Set(project.clips.map(\.path) + imports.map(\.url.path))
        if let drop { for c in project.clips where urls.contains(where: { $0.path == c.path }) { place(c, at: drop) } }
        let fresh = urls.filter { !known.contains($0.path) }
        guard !fresh.isEmpty else { return }
        imports += fresh.map { u in Import(url: u, extra: extra || UTType(filenameExtension: u.pathExtension)?.conforms(to: .image) == true || Model.reads(u), drop: drop) }
        guard importTask == nil else { return }
        importTask = Task {
            // More may be added while the last cuts are being built.
            while !Task.isCancelled, imports.contains(where: { $0.error == nil }) { await runImports() }
            if !Task.isCancelled { importTask = nil }
        }
    }

    private func runImports() async {
        var added: [SourceClip] = []
        while let next = imports.first(where: { $0.error == nil }) {
            do {
                let id = next.id
                let clip = try await Analysis.analyze(next.url, locale: Locale(identifier: language), extra: next.extra) { stage, f in
                    Task { @MainActor [weak self] in
                        guard let self, let i = self.imports.firstIndex(where: { $0.id == id }) else { return }
                        self.imports[i].stage = stage; self.imports[i].fraction = max(self.imports[i].fraction, f)
                    }
                }
                if Task.isCancelled { return }
                imports.removeAll { $0.id == id }
                project.clips.append(clip); thumbs.load(clip)
                if clip.extra { changed(); if let d = next.drop { place(clip, at: d) }; if let c = next.corner { corner = (clip.id, c) } } else { added.append(clip) }
            } catch {
                if Task.isCancelled { return }
                if let i = imports.firstIndex(where: { $0.id == next.id }) { imports[i].error = error.localizedDescription }
            }
        }
        makeProxies()
        guard !added.isEmpty else { return }
        await firstCuts(added)
        if !Task.isCancelled { reachGoal() }
    }

    func dismissImport(_ id: UUID) { imports.removeAll { $0.id == id } }

    /// Builds cuts for new footage. Hand edits already made are kept: new footage goes on the end.
    private func firstCuts(_ added: [SourceClip]) async {
        if fileURL == nil, persists { fileURL = Library.place((added[0].name as NSString).deletingPathExtension) }
        let template = setup ?? .talking
        sentences = Script.sentences(project.clips)
        // Overlays are timed to the pieces under them, such as a camera over a screen recording, so those cuts aren't rebuilt either.
        let onlyNew = !project.cuts.isEmpty && (!untouched || project.cuts.contains { !$0.items.isEmpty })
        if template == .blank || project.cuts.contains(where: { $0.name == Self.byHand }) {
            let rate = project.rate, new = added.map { Segment(source: $0.id, start: 0, end: rate.snapDown($0.duration)) }
            if let i = project.cuts.firstIndex(where: { $0.name == Self.byHand }) { project.cuts[i].segments += new }
            else { var c = Cut(kind: .story, segments: new); c.name = Self.byHand; project.cuts = [c]; cutID = c.id }
            untouched = false; setup = nil; changed(); await scanFaces(); return
        }
        working = "Marking up the script"
        let scope = onlyNew ? sentences.filter { s in added.contains { $0.id == s.source } } : sentences
        let brief = project.brief, reading = await judged { try await $0.read(scope, brief: brief) }
        let asides = reading == nil ? await Planner.onDeviceAsides(scope) : [:]
        if Task.isCancelled { working = nil; return }
        let made = Planner.rules(scope, prefs: prefs, extraAsides: asides, brief: project.brief, reading: reading)
        if onlyNew {
            var part = project; part.clips = added
            for p in made {
                let c = CutBuilder.build(p, project: part, sentences: scope, rate: project.rate)
                if let i = project.cuts.firstIndex(where: { $0.kind == p.kind }) { project.cuts[i].segments += c.segments; project.cuts[i].removals += c.removals }
            }
        } else {
            plans = Dictionary(uniqueKeysWithValues: made.map { ($0.kind, $0) })
            let before = project.cuts
            project.cuts = made.map { p in CutBuilder.build(p, project: project, sentences: sentences, keepID: project.cuts.first { $0.kind == p.kind }?.id) } + project.cuts.filter { !CutKind.main.contains($0.kind) }
            for i in project.cuts.indices where CutKind.main.contains(project.cuts[i].kind) {
                // The template was applied to the first recording's cuts. Later ones keep that.
                if let was = before.first(where: { $0.id == project.cuts[i].id }) { project.cuts[i].canvas = was.canvas; project.cuts[i].captions = was.captions; project.cuts[i].gainDB = was.gainDB; project.cuts[i].mixer = was.mixer; continue }
                project.cuts[i].canvas.shape = template.shape
                if template == .vertical || template == .square { project.cuts[i].captions.on = true; project.cuts[i].captions.size = 0.075; project.cuts[i].captions.height = 0.24 }
            }
            if template == .tutorial { for i in project.cuts.indices { project.cuts[i].captions.on = true } }
            if template == .podcast || template == .interview { for i in project.clips.indices where !project.clips[i].extra && project.clips[i].hasAudio { project.clips[i].voice = .light } }
        }
        if cut == nil { cutID = project.cuts.first { $0.kind == (template == .podcast || template == .interview ? .natural : .story) }?.id }
        if let t = finish { finish = nil; for i in project.cuts.indices where CutKind.main.contains(project.cuts[i].kind) { t.apply(to: &project.cuts[i]) } }
        setup = nil
        clock.time = 0; changed()
        if let (id, off) = corner { corner = nil; follow(camera: id, screen: added[0].id, offset: off) }
        await scanFaces()
        await reviewAll()
        if !Task.isCancelled { working = nil }
    }

    /// New recordings start a project, or join the open one. With a screen recording, the camera sits in the corner.
    func recorded(_ files: [URL], offset: Double) {
        guard let first = files.first else { return }
        add([first])
        if files.count > 1 { imports.append(Import(url: files[1], extra: true, corner: offset)) }
    }

    static let byHand = "My edit"

    /// Finds faces, for vertical framing, zooms and the picture check.
    private func scanFaces() async {
        for c in project.clips where c.hasVideo && !c.isImage && !c.extra && project.faces[c.id] == nil && !isMissing(c) {
            if Task.isCancelled { return }
            working = "Finding faces in \(c.name)"
            let f = await FaceScan.scan(c)
            if Task.isCancelled { return }
            if project.clip(c.id) != nil { project.faces[c.id] = f }
        }
        working = nil; changed()
    }

    private var corner: (UUID, Double)?
    /// Lays the camera over a screen recording, cut the same way so lips stay in time.
    private func follow(camera: UUID, screen: UUID, offset: Double) {
        guard let cam = project.clip(camera) else { return }
        for i in project.cuts.indices {
            for p in project.cuts[i].placed where p.segment.source == screen {
                let from = p.segment.start - offset, late = max(0, -from), len = min(p.segment.length - late, cam.duration - max(0, from))
                guard len > 0.1 else { continue }
                var it = Item(kind: .video, source: camera, start: max(0, from), at: p.at + late, length: project.rate.snap(len)); it.volumeDB = -60; it.apply(.bottomRight); it.look[.rounded] = 0.15
                project.cuts[i].place(it)
            }
        }
        changed()
    }

    private func reviewAll() async {
        // Start with the cut on screen, and follow along if the person switches.
        var tried: Set<UUID> = []
        while !Task.isCancelled, let c = project.cuts.filter({ !$0.reviewIsCurrent && $0.kind != .nest && !tried.contains($0.id) }).min(by: { a, _ in a.id == cutID }) {
            tried.insert(c.id); await review(c.id, announce: "Checking the joins in \(c.title)")
        }
    }

    /// Reviews one cut. If the person edits it meanwhile, their version wins and the result is dropped.
    private func review(_ id: UUID, announce: String) async {
        guard let before = project.cuts.first(where: { $0.id == id }) else { return }
        working = announce
        do {
            let done = try await Reviewer.reviewAndFix(before, project: project, cache: cache)
            guard let i = project.cuts.firstIndex(where: { $0.id == id }), project.cuts[i].segments == before.segments else { return }
            var c = project.cuts[i]
            c.segments = done.segments; c.notes = done.notes; c.reviewLog = done.reviewLog; c.reviewedSegments = done.reviewedSegments
            c.finish(from: project.cuts[i])   // repairs change lengths
            project.cuts[i] = c
            changed()
        } catch is CancellationError {} catch { if !Task.isCancelled { problem = "The review stopped: \(error.localizedDescription)" } }
    }

    func reviewAgain() {
        guard let cut, aiTask == nil else { return }
        push("Review")
        aiTask = Task { await review(cut.id, announce: "Checking the joins in \(cut.title)"); working = nil; aiTask = nil }
    }

    func removeClip(_ id: UUID) {
        endLive(); if source?.clip == id { closeSource() }
        if let n = project.clip(id)?.nest { project.cuts.removeAll { $0.id == n }; if cut == nil { cutID = trail.last ?? project.cuts.first?.id } }
        project.clips.removeAll { $0.id == id }
        for i in project.cuts.indices {
            let old = project.cuts[i]; var c = old
            c.segments.removeAll { $0.source == id }; c.removals.removeAll { $0.source == id }; c.items.removeAll { $0.source == id }
            c.follow(from: old); project.cuts[i] = c
        }
        if let hollow = project.clips.first(where: { c in c.nest.map { n in project.cuts.first { $0.id == n }.map { $0.segments.isEmpty && $0.items.isEmpty } ?? true } ?? false }) { removeClip(hollow.id); return }   // nothing left inside
        if project.clips.isEmpty { project.cuts = []; cutID = nil; untouched = true }
        // Undo snapshots may point at the removed footage.
        undoStack = []; redoStack = []; plans = [:]
        sentences = Script.sentences(project.clips); trimSelection(); changed()
    }

    func locate(_ id: UUID) {
        guard let i = project.clips.firstIndex(where: { $0.id == id }) else { return }
        let p = NSOpenPanel(); p.allowedContentTypes = Self.mediaTypes; p.message = "Choose the new location of \(project.clips[i].name)"
        guard p.runModal() == .OK, let u = p.url else { return }
        Task {
            do {
                let n = try await Analysis.probe(u)
                guard let i = project.clips.firstIndex(where: { $0.id == id }) else { return }
                guard n.isModel == project.clips[i].isModel else { problem = "\(n.name) isn't the same kind of file."; return }
                guard n.isModel || abs(n.duration - project.clips[i].duration) < 0.5 else { problem = "\(n.name) is a different length, so it isn't the same recording."; return }
                await cache.forget(project.clips[i].path)
                project.clips[i].path = u.path; project.clips[i].name = n.name
                if n.isModel { project.clips[i].duration = n.duration; project.clips[i].motions = n.motions; rebuild() }
                thumbs.load(project.clips[i]); changed()
            } catch { problem = error.localizedDescription }
        }
    }

    func isMissing(_ c: SourceClip) -> Bool { c.nest == nil && !FileManager.default.fileExists(atPath: c.path) }

    // MARK: Claude

    func recut() {
        guard Planner.claudePath() != nil else { problem = "This needs Claude Code on your Mac. Install it from claude.com/claude-code and sign in. Everything else works without it."; return }
        guard !busy else { return }
        let go: () -> Void = { [weak self] in self?.startRecut() }
        if UserDefaults.standard.bool(forKey: "maySendTranscript") { go() } else { askingToSend = go }
    }

    static var toolServer: URL? { Bundle.main.executableURL.map { $0.deletingLastPathComponent().appendingPathComponent("maniaic-mcp") }.flatMap { FileManager.default.isExecutableFile(atPath: $0.path) ? $0 : nil } }

    private func startRecut() {
        guard let cut, aiTask == nil else { return }
        aiTask = Task {
            defer { working = nil; aiTask = nil }
            working = "Claude is reading the transcript"
            do {
                let started = rev
                let made = try await Planner.claude(sentences, prefs: prefs, kinds: CutKind.main, request: nil, current: nil, brief: project.brief)
                guard rev == started else { problem = "You edited the cut while Claude was working, so its version was not used."; return }
                push("Recut with Claude")
                for p in made {
                    plans[p.kind] = p
                    guard let i = project.cuts.firstIndex(where: { $0.kind == p.kind && $0.name == nil }) else { continue }
                    let was = project.cuts[i]
                    var c = CutBuilder.build(p, project: project, sentences: sentences, keepID: was.id)
                    // A new cut keeps the titles, music, captions and mix around it.
                    c.items = was.items; c.markers = was.markers; c.canvas = was.canvas; c.captions = was.captions; c.gainDB = was.gainDB; c.mixer = was.mixer; c.follow(from: was)
                    project.cuts[i] = c
                }
                selection = []; clock.time = 0; changed()
                await reviewAll()
            } catch is CancellationError {} catch { problem = error.localizedDescription }
        }
    }

    /// Swaps in a version of this project edited elsewhere.
    func take(_ p: Project) {
        project = p; sentences = Script.sentences(p.clips); untouched = false
        if cut == nil { cutID = p.cuts.first { $0.kind == .story }?.id ?? p.cuts.first?.id }
        for c in p.clips where thumbs.strips[c.id] == nil && !isMissing(c) { thumbs.load(c) }
        trimSelection(); changed()
    }

    func stopWork() { aiTask?.cancel() }

    // MARK: Editing

    var snap: Snap { Snap(cuts: project.cuts, clips: project.clips) }
    func push(_ name: String, _ s: Snap? = nil) {
        undoStack.append((name, s ?? snap)); if undoStack.count > 200 { undoStack.removeFirst() }
        redoStack = []; untouched = false
    }
    func trimSelection() { selection.formIntersection((cut?.segments.map(\.id) ?? []) + (cut?.items.map(\.id) ?? [])) }

    /// Work that takes a while names the cut it was started on, since another may be open by the time it ends.
    /// Returns false when nothing changed.
    @discardableResult func edit(_ name: String, in id: UUID? = nil, _ f: (inout Cut) -> Void) -> Bool {
        endLive()
        guard let i = project.cuts.firstIndex(where: { $0.id == id ?? cutID }) else { return false }
        var c = project.cuts[i]; f(&c)
        guard c != project.cuts[i] else { return false }
        if c.finish(from: project.cuts[i]) { sayLocked() }
        guard c != project.cuts[i], mayHold(c) else { return false }
        push(name); project.cuts[i] = c
        trimSelection(); changed(); return true
    }
    private func sayLocked() { banner = Banner(text: "Locked tracks weren't changed. Click the lock at the left of the timeline to unlock one.") }
    /// For sliders and drags: shows every step, but undoes as one.
    func live(_ name: String, _ f: (inout Cut) -> Void) {
        guard let i = project.cuts.firstIndex(where: { $0.id == cutID }) else { return }
        if live == nil { live = (name, snap) }
        f(&project.cuts[i])
        if let old = live?.1.cuts.first(where: { $0.id == cutID }), !old.tracks.isEmpty, project.cuts[i].keepLocked(from: old), banner?.text.hasPrefix("Locked") != true { sayLocked() }
        refresh()
    }
    func endPlugIn() { if live?.0 == "Plug-in settings" { endLive() } }
    func endLive() {
        endPass()
        guard let l = live else { return }
        live = nil
        guard l.1.cuts != project.cuts else { return }
        // A speed ramp changes how long a clip is, so what comes after it moves too.
        for i in project.cuts.indices { if let old = l.1.cuts.first(where: { $0.id == project.cuts[i].id }), old.segments.map(\.length) != project.cuts[i].segments.map(\.length) { project.cuts[i].finish(from: old) } }
        push(l.0, l.1); changed()
    }
    /// Typing has no mouse-up to end it, so a pause does. Until then nothing is saved.
    func endTyping() { if live?.0 == "Title text" { endLive() } }
    /// Changes to the footage itself, such as spelling or voice cleanup.
    func editClips(_ name: String, _ f: (inout [SourceClip]) -> Void) {
        endLive(); let was = snap; f(&project.clips)
        guard was.clips != project.clips else { return }
        push(name, was); sentences = Script.sentences(project.clips); changed()
    }

    func undo() { endLive(); guard let (n, c) = undoStack.popLast() else { return }; redoStack.append((n, snap)); apply(c) }
    func redo() { guard let (n, c) = redoStack.popLast() else { return }; undoStack.append((n, snap)); apply(c) }
    /// Goes straight to a point in the history: how many changes should be in place.
    func jump(to n: Int) {
        endLive(); var last: Snap?
        var now = snap
        while undoStack.count > max(0, n), let (name, s) = undoStack.popLast() { redoStack.append((name, now)); now = s; last = s }
        while undoStack.count < n, let (name, s) = redoStack.popLast() { undoStack.append((name, now)); now = s; last = s }
        if let last { apply(last) }
    }
    private func apply(_ s: Snap) {
        // Media added since stays in the browser.
        let known = Set(s.clips.map(\.id)), now = project.clips
        project.cuts = s.cuts
        // Where a file lives isn't an edit: footage located since stays found.
        project.clips = s.clips.map { c in var c = c; if let n = now.first(where: { $0.id == c.id }) { c.path = n.path; c.name = n.name }; return c } + now.filter { !known.contains($0.id) && $0.nest == nil }   // a nested clip goes with the cut inside it
        if cut == nil { cutID = project.cuts.first?.id }
        sentences = Script.sentences(project.clips); trimSelection(); changed()
        if let cut { PlugIns.follow(cut) }; plugWindow?.forget()
    }

    /// Pieces that panels act on: the selection, or the main clip under the playhead.
    var targets: Set<UUID> { selection.isEmpty ? Set(cut.flatMap { c in c.locate(min(clock.time, max(0, c.duration - 0.001))).map { c.segments[$0.index].id } }.map { [$0] } ?? []) : selection }
    func look(_ name: String, live isLive: Bool = false, _ f: @escaping (inout Look) -> Void) {
        let ids = targets
        let change: (inout Cut) -> Void = { c in
            for i in c.segments.indices where ids.contains(c.segments[i].id) { f(&c.segments[i].look) }
            for i in c.items.indices where ids.contains(c.items[i].id) && !c.items[i].isSound { f(&c.items[i].look) }
        }
        if isLive { live(name, change) } else { edit(name, change) }
    }
    func items(_ name: String, live isLive: Bool = false, _ f: @escaping (inout Item) -> Void) {
        let ids = targets, change: (inout Cut) -> Void = { c in for i in c.items.indices where ids.contains(c.items[i].id) { f(&c.items[i]) } }
        if isLive { live(name, change) } else { edit(name, change) }
    }
    func segments(_ name: String, _ f: @escaping (inout Segment) -> Void) { let ids = targets; edit(name) { c in for i in c.segments.indices where ids.contains(c.segments[i].id) { f(&c.segments[i]) } } }

    func place(_ c: SourceClip, at t: Double? = nil, layout: Placement = .full, lane: Int = 1, ends: Bool = false) {
        guard let cut else { return }
        let rate = project.rate, at = rate.snap(max(0, t ?? clock.time)), music = !c.hasVideo && c.duration > 20
        var it = Item(kind: c.isImage ? .image : c.hasVideo ? .video : .audio, source: c.id, at: at, length: rate.snap(c.isImage ? c.held : music ? min(c.duration, max(2, cut.duration - at)) : c.duration), lane: lane)
        if music { it.volumeDB = -12; it.duck = true; it.pinned = true; it.fadeOut = ends ? 0 : 1.5 }
        if it.kind == .video { it.volumeDB = -60 }
        it.dress(c); if !it.isSound { it.apply(layout) }
        edit("Add \(c.name)") { $0.place(it) }
        selection = [it.id]
    }
    func addTitle(_ style: TitleText.Style, text: String? = nil, y: Double? = nil) {
        guard cut != nil else { return }
        var it = Item(kind: .title, at: project.rate.snap(clock.time), length: project.rate.snap(style == .lowerThird ? 4 : 3), lane: 1)
        it.title = TitleText(text ?? (style == .lowerThird ? "Your name\nWhat you do" : "Your title"), style: style); it.fadeIn = 0.25; it.fadeOut = 0.25
        if style == .lowerThird { it.look[.x] = -0.27; it.look[.y] = TitleText.lowerThirdHeight(cut?.captions ?? Captions()) }
        if let y { it.look[.y] = y }
        edit("Add title") { $0.place(it) }
        selection = [it.id]; side = .adjust
    }
    func transition(_ t: Transition?, everywhere: Bool = false) {
        let ids = targets
        edit(t == nil ? "Remove transition" : "Transition") { c in for i in c.segments.indices where everywhere ? i > 0 : ids.contains(c.segments[i].id) { c.segments[i].transition = t } }
    }
    /// Puts one on, keeping a length the person chose.
    func transition(_ k: Transition.Kind) {
        let ids = targets, had = cut?.segments.first { ids.contains($0.id) }?.transition
        transition(Transition(k, had.flatMap { $0.duration == $0.kind.length ? nil : $0.duration } ?? k.length, way: k.turns ? had?.way : nil, sound: soundWithTransition ? k.sound : nil))
    }
    func setSpeed(_ v: Double) { let ids = targets, r = project.rate; edit("Speed") { c in ids.forEach { c.setSpeed($0, v, rate: r) } } }
    func freezeFrame() { let t = clock.time, r = project.rate; edit("Still frame") { $0.freeze(at: t, for: 2, rate: r) } }
    func duplicate() { var new: Set<UUID> = []; let ids = targets; edit("Duplicate") { new = $0.duplicate(ids) }; selection = new }
    func detachSound() {
        let ids = targets
        if cut?.segments.contains(where: { ids.contains($0.id) && $0.rampTo != nil }) == true { banner = Banner(text: "A clip that changes speed can't have its sound detached. Give it one speed first.") }
        edit("Detach sound") { c in for i in ids { c.detachSound(i) } }
    }
    func addMarker() { let t = clock.time; edit("Marker") { c in if let i = c.markers.firstIndex(where: { abs($0.time - t) < 0.05 }) { c.markers.remove(at: i) } else { c.markers.append(Marker(time: t)) } } }
    func copySelection() { guard let cut, !selection.isEmpty else { return }; copiedSettings = (cut.segments.first { selection.contains($0.id) }?.id ?? cut.items.first { selection.contains($0.id) }?.id).flatMap(cut.settings); clipboard = (cut.segments.filter { selection.contains($0.id) }, cut.items.filter { selection.contains($0.id) }) }
    var canPaste: Bool { !clipboard.segments.isEmpty || !clipboard.items.isEmpty }
    func paste() {
        guard let cut, canPaste else { return }
        // Copied pieces may use footage from another project, or footage removed since.
        let all = self.clipboard, clipboard = (segments: all.segments.filter { project.clip($0.source) != nil }, items: all.items.filter { $0.source.map { project.clip($0) != nil } ?? true })
        if clipboard.segments.count + clipboard.items.count < all.segments.count + all.items.count { banner = Banner(text: "Some of what you copied uses footage that isn't in this project. Add that footage here first.") }
        guard !clipboard.segments.isEmpty || !clipboard.items.isEmpty else { return }
        let segs = clipboard.segments.map { s -> Segment in var c = s; c.id = UUID(); return c }, first = clipboard.items.map(\.at).min() ?? 0, t = clock.time
        let its = clipboard.items.map { i -> Item in var c = i; c.id = UUID(); c.at = t + i.at - first; return c }
        let slot = cut.locate(t).map { $0.index + (t - cut.placed[$0.index].at > cut.segments[$0.index].length / 2 ? 1 : 0) } ?? cut.segments.count
        edit("Paste") { c in c.segments.insert(contentsOf: segs, at: slot); its.forEach { c.place($0) } }
        selection = Set(segs.map(\.id) + its.map(\.id))
    }
    func punchIn(_ amount: Double) { let p = project; edit(amount > 1 ? "Punch-in zooms" : "Remove zooms") { $0.punchIn(amount, project: p) } }
    func setVoice(_ v: VoiceCleanup) {
        guard !busy else { return }
        Task {
            working = v == .off ? nil : "Cleaning the voice"; defer { working = nil }
            do {
                let these = project.clips.filter { !$0.extra && $0.hasAudio }, ids = Set(these.map(\.id))
                for var c in these where v != .off { c.voice = v; _ = try await VoiceCleaner.clean(c) }
                editClips("Voice cleanup") { cs in for i in cs.indices where ids.contains(cs[i].id) { cs[i].voice = v } }
            } catch { problem = error.localizedDescription }
        }
    }
    func matchLoudness(_ t: Loudness.Target) {
        guard let cut, !busy else { return }
        Task {
            working = "Measuring loudness"; defer { working = nil }
            do {
                let r = try await Loudness.match(cut, project: project, cache: cache, target: t)
                guard project.cuts.contains(where: { $0.id == cut.id }) else { return }
                edit("Match loudness", in: cut.id) { $0.gainDB = r.gainDB }
                banner = Banner(text: String(format: "Now about %.1f LUFS.", r.lufs) + (r.limited ? " Louder would distort. Add some compression to Voice in the mixer, then match again." : ""))
            } catch { problem = error.localizedDescription }
        }
    }
    func findShorts() {
        guard let base = project.cuts.first(where: { $0.kind == .story }), !busy else { return }
        guard Jev.current() != nil else { makeShorts(Shorts.find(sentences, in: base), from: base); return }
        working = "Jev is picking shorts"
        Task {
            let lines = sentences, picks = await judged { try await $0.shorts(lines, in: base) }; working = nil
            guard project.cuts.first(where: { $0.id == base.id }) == base else { problem = "You edited Story while Jev was reading, so no shorts were made. Try again."; return }
            makeShorts(picks ?? Shorts.find(sentences, in: base), from: base, by: picks == nil ? "rules" : "Jev")
        }
    }
    private func makeShorts(_ picks: [Shorts.Pick], from base: Cut, by who: String = "rules") {
        let p = project
        let made = picks.compactMap { try? Shorts.build($0, from: base, sentences: sentences, project: p) }.filter { m in !project.cuts.contains { $0.name == m.name } }
        guard let first = made.first else { banner = Banner(text: "No new 15 to 50 second stretch stands on its own here. Select lines in the script and choose Make a short."); return }
        push("Find shorts"); project.cuts += made; changed(); choose(first.id)
        banner = Banner(text: "Made \(made.count) short\(made.count == 1 ? "" : "s"). Watch each one through: \(who) picked them, not a person.")
    }
    func makeShort(_ clip: UUID, _ words: Range<Int>) {
        guard let base = cut, let a = sentences.first(where: { $0.source == clip && $0.words.contains(words.lowerBound) }), let b = sentences.first(where: { $0.source == clip && $0.words.contains(words.upperBound - 1) }) else { return }
        do {
            let c = try Shorts.build(.init(lines: a.id...b.id, title: String(a.text.prefix(36)), why: ""), from: base, sentences: sentences, project: project)
            push("Make a short"); project.cuts.append(c); changed(); choose(c.id)
        } catch { problem = error.localizedDescription }
    }
    /// Shorts and timelines someone added can go. The three main cuts stay.
    func deleteCut(_ id: UUID) {
        guard let c = project.cuts.first(where: { $0.id == id }), c.kind == .short || c.kind == .own else { return }
        endLive(); push("Delete \(c.title)"); project.cuts.removeAll { $0.id == id }; if cut == nil { cutID = (project.cuts.first { $0.kind == .story } ?? project.cuts.first)?.id; clock.time = 0 }; trimSelection(); changed()
        banner = Banner(text: "Deleted “\(c.title)”.", action: "Undo") { [weak self] in self?.undo() }
    }
    /// A new timeline: a copy of the open one, or an empty one with the same shape.
    func addTimeline(copy: Bool) {
        guard let cut else { return }; endLive(); let n = project.newTimeline(copy ? cut : nil, like: cut, name: nil)
        push(copy ? "Copy of \(cut.title)" : "New timeline"); project.cuts.append(n); if copy { choose(n.id) } else { trail = []; cutID = n.id; selection = []; markIn = nil; markOut = nil; clock.time = 0 }; changed()
    }
    func renameCut(_ id: UUID, _ name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines); guard !n.isEmpty, let i = project.cuts.firstIndex(where: { $0.id == id }), project.cuts[i].title != n else { return }
        endLive(); push("Rename timeline"); project.cuts[i].name = project.freeName(String(n.prefix(60)), except: id); changed()
    }
    func correct(_ c: Correction) { editClips("Fix words") { cs in if let i = cs.firstIndex(where: { $0.id == c.clip }) { cs[i].correct(c.words, to: c.text) } } }

    /// Splits the overlays and sounds that are selected, or the main track when none are.
    func splitAtPlayhead() {
        let r = project.rate, t = clock.time, on = cut?.items.filter { selection.contains($0.id) && $0.at < t && $0.end > t }.map(\.id) ?? []
        edit("Split") { c in if on.isEmpty { c.split(at: t, rate: r) } else { for i in on { c.split(item: i, at: t, rate: r) } } }
    }
    func deleteSelection() {
        if selection.isEmpty, let k = captionPick { captionPick = nil; captions("Delete caption") { $0.removeAll { $0.id == k } }; return }
        if selection.isEmpty, range != nil { deleteRange(); return }
        guard !selection.isEmpty, let cut else { return }
        let ids = selection
        // Keep the playhead where the first deleted piece was.
        if !cut.isLocked("main"), let p = cut.placed.first(where: { ids.contains($0.segment.id) }) { clock.time = p.at }
        edit("Delete") { $0.delete(ids) }
    }
    func append(_ clip: SourceClip) {
        let r = project.rate
        edit("Add clip") { $0.segments.append(clip.isImage ? Cut.piece(clip, TimeSpan(0, max(clip.held, clip.duration)), rate: r) : Segment(source: clip.id, start: 0, end: r.snapDown(clip.duration))) }
    }
    func setVolume(_ db: Double) { let ids = selection; edit("Volume") { c in ids.forEach { c.setVolume($0, db: db) } } }

    func putBack(_ r: Removal) {
        let rate = project.rate
        let span = backSpan(r)
        edit("Put back") { c in c.restore(source: r.source, span: span, rate: rate); c.removals.removeAll { $0.id == r.id } }
        guard r.kind != .manual else { return }
        if let rule = prefs.notePutBack(r.kind) {
            banner = Banner(text: "You've put back three of these. From now on: \(rule.text.lowercased()).", action: "Don't do that") { [weak self] in self?.forget(rule) }
        }
        savePrefs()
    }
    /// Whole lines come back without the silence around them. Small words come back exactly as they were.
    private func backSpan(_ r: Removal) -> TimeSpan {
        guard r.kind == .retake || r.kind == .tangent, let clip = project.clip(r.source) else { return r.span }
        let w = clip.words.indices.filter { r.span.contains(clip.words[$0].span.mid) }
        guard let a = w.first, let b = w.last else { return r.span }
        return CutBuilder.snug(words: a..<(b + 1), clip: clip, rate: project.rate)
    }
    func forget(_ r: Preferences.Rule) { prefs.forget(r); savePrefs(); banner = nil }
    func savePrefs() { if persists { try? prefs.save(Self.prefsURL) } }

    func approve(_ r: Removal) { edit("Keep it out") { c in if let i = c.removals.firstIndex(where: { $0.id == r.id }) { c.removals[i].approved = true } } }

    func useThisTake(_ r: Removal) {
        guard let other = r.usedInstead, let clip = project.clips.first(where: { c in c.id == r.source }) else { return }
        // The kept take can be in another clip; match it by its sentence.
        let s = sentences.first { $0.span == other && ($0.source == r.source || cut?.covers($0.source, $0.span.mid) == true) }
        guard let s, let kc = project.clip(s.source) else { return }
        let rate = project.rate, span = CutBuilder.gap(words: s.words, clip: kc, rate: rate)
        let back = backSpan(r)
        let mine = sentences.first { $0.source == clip.id && r.span.contains($0.span.mid) }?.span
        edit("Use this take") { c in
            c.remove(source: s.source, span: span, rate: rate)
            c.restore(source: r.source, span: back, rate: rate)
            c.removals.removeAll { $0.id == r.id }
            c.removals.append(Removal(source: s.source, span: span, kind: .retake, text: s.text, reason: "You chose the other take", usedInstead: mine))
        }
    }

    func cutWords(_ clip: UUID, _ words: Range<Int>) { let p = project; if !edit("Cut words", { $0.cutWords(clip, words, project: p) }) { sayInside(clip, words) } }
    func putBackWords(_ clip: UUID, _ words: Range<Int>) { let p = project; edit("Put back words") { $0.putBackWords(clip, words, project: p) } }

    func choose(_ kind: CutKind) { if let c = project.cuts.first(where: { $0.kind == kind && $0.name == nil }) { choose(c.id) } }
    func choose(_ id: UUID) {
        endLive()
        guard let next = project.cuts.first(where: { $0.id == id }), next.id != cutID else { return }
        // Stay on the same moment of the footage when comparing cuts.
        var t = 0.0
        if let cut, let (i, st) = cut.locate(clock.time), clock.time > 0.05 { t = next.timelineTime(source: cut.segments[i].source, at: st) ?? min(clock.time, next.duration) }
        endPass(); trail = next.kind == .nest ? trail : []; cutID = next.id; selection = []; markIn = nil; markOut = nil; clock.time = t; rebuild()
    }

    // MARK: Playback

    func changed() {
        rev += 1; dirty = true; project.syncNests()
        refresh(); scheduleSave()
    }

    /// Footage over 1080 lines previews at 1080, which keeps 4K smooth. Exports use full size.
    private func previewSize(_ c: Cut) -> Double? { let s = Compositor.renderSize(c, project); return min(s.width, s.height) > 1080 ? 1080 : nil }

    /// Shows the current cut. Looks, titles and volume update in place; anything that moves footage is laid out again.
    func refresh() {
        guard let cut, !cut.segments.isEmpty || !cut.items.isEmpty, !auditioning, let b = built, let item = player.currentItem, b.layoutKey == Compositor.layoutKey(cut, project) else { rebuild(); return }
        let n = Compositor.restyle(b, cut, project: project, short: previewSize(cut), meters: meters)
        item.videoComposition = n.videoComposition
        PlugIns.follow(cut); let sound = SoundKey(cut)
        if sound != heard { heard = sound; item.audioMix = n.audioMix }
        built = n
        if !playing { reseek() }
    }
    /// Everything that shapes the sound without moving it. Swapping the mix for nothing would click.
    private struct SoundKey: Equatable {
        var gain: Double, mixer: [String: Channel], main: [Double], keys: [[Key]], items: [[Double]]
        init(_ c: Cut) {
            gain = c.gainDB; mixer = c.mixer.mapValues { var m = $0; m.plugins = m.plugins?.map { var p = $0; p.state = nil; return p }; return m }; main = c.segments.map(\.volumeDB); keys = c.segments.map { $0.look.keys[.volume] ?? [] } + c.items.map { $0.look.keys[.volume] ?? [] }
            items = c.items.map { [$0.volumeDB, $0.fadeIn, $0.fadeOut, $0.duck ? 1 : 0] }
        }
    }
    private var heard: SoundKey?

    /// One seek at a time, always ending on the latest position.
    func reseek() {
        if seeking { wantSeek = true; return }
        seeking = true
        player.seek(to: CMTime(seconds: clock.time, preferredTimescale: 60000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { guard let self else { return }; self.seeking = false; if self.wantSeek { self.wantSeek = false; self.reseek() } } }
        }
    }

    var total: Double { built.map { $0.length } ?? cut?.duration ?? 0 }

    func rebuild() {
        buildTask?.cancel(); endAudition(rebuild: false); built = nil
        guard let cut, !cut.segments.isEmpty || !cut.items.isEmpty else { player.replaceCurrentItem(with: nil); clock.time = 0; playing = false; return }
        let p = project, small = proxies
        clock.time = min(clock.time, max(0, cut.fullDuration - p.rate.frame))
        buildTask = Task {
            let slow = Task { try? await Task.sleep(for: .milliseconds(700)); if !Task.isCancelled { preparing = true } }
            defer { slow.cancel(); if !Task.isCancelled { preparing = false } }
            do {
                let play = try await Compositor.build(cut, project: p, cache: cache, short: previewSize(cut), meters: meters, proxies: small)
                if Task.isCancelled { return }
                built = play; heard = SoundKey(cut); await fileNests(cut)
                player.replaceCurrentItem(with: play.item()); watchEnd()
                let there = await player.seek(to: CMTime(seconds: clock.time, preferredTimescale: 60000), toleranceBefore: .zero, toleranceAfter: .zero)
                if Task.isCancelled { return }
                if !there, !playing { reseek() }   // something else moved the player first, which would leave the cut's first frame showing
                if self.cut != cut { refresh() }
                if playing, pace >= 0 { player.rate = Float(pace == 0 ? 1 : pace) } else { player.pause() }   // it may have been paused or started meanwhile
            } catch { if !Task.isCancelled { player.replaceCurrentItem(with: nil); playing = false; problem = error.localizedDescription } }
        }
    }

    private func watchEnd() {
        if let e = endObserver { NotificationCenter.default.removeObserver(e) }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: player.currentItem, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { guard let self else { return }
                if self.loop, self.playing, !self.auditioning, self.pace >= 0 { self.seek(self.range?.start ?? 0); self.player.rate = Float(self.pace == 0 ? 1 : self.pace); return }
                self.playing = false; self.pace = 0; if self.auditioning { self.endAudition(rebuild: true) } }
        }
    }

    func togglePlay() {
        if auditioning { endAudition(rebuild: true); return }
        guard player.currentItem != nil, let cut else { return }
        if playing { backTimer?.invalidate(); backTimer = nil; pace = 0; player.pause(); playing = false; return }
        if source?.showing == true { showCut() }
        if loop, let r = range, clock.time < r.start || clock.time >= r.end - 0.02 { seek(r.start) }
        if clock.time >= max(total, cut.duration) - 0.1 { seek(0) }
        player.play(); playing = true
    }

    func seek(_ t: Double) {
        endPass(); guard let cut else { return }
        if auditioning { endAudition(rebuild: true) }
        clock.time = min(max(0, project.rate.snap(t)), max(0, max(total, cut.fullDuration) - project.rate.frame))
        reseek()
    }
    func step(_ frames: Int) { if playing { togglePlay() }; seek(clock.time + Double(frames) * project.rate.frame) }

    /// Plays a passage straight from the footage, whether or not it's in the cut.
    func audition(_ source: UUID, _ span: TimeSpan) {
        let p = project
        buildTask?.cancel()
        buildTask = Task {
            guard let play = try? await Compositor.build([Segment(source: source, start: p.rate.snap(span.start), end: p.rate.snap(span.end))], project: p, cache: cache), !Task.isCancelled else { return }
            auditioning = true; built = nil
            player.replaceCurrentItem(with: play.item()); watchEnd(); player.play(); playing = true
        }
    }
    private func endAudition(rebuild r: Bool) {
        guard auditioning else { return }
        auditioning = false; player.pause(); playing = false
        if r { rebuild() }
    }

    // MARK: Files

    func newProject() { goHome() }
    func goHome() {
        guard mayLeave() else { return }
        if playing { togglePlay() }
        reset(Project(), url: nil); setup = nil; goal = nil; atHome = true; library = Library.list()
    }
    func start(_ t: Template, goal g: Goal? = nil) { goal = g; finish = nil; reset(Project(), url: nil); setup = t; atHome = false }
    func openPanel() {
        let p = NSOpenPanel(); p.allowedContentTypes = [Self.projectType, Self.oldType]
        if p.runModal() == .OK, let u = p.url { open(u) }
    }
    func open(_ u: URL, at t: Double? = nil) {
        guard mayLeave() else { return }
        do { reset(try Project.load(u), url: u); setup = nil; atHome = false; if let t { clock.time = min(max(0, t), cut?.fullDuration ?? 0) }; if persists { Library.noteOpened(u) } }
        catch let e as ManiaicError { problem = e.message } catch { problem = "\(u.lastPathComponent) isn't a MANIAIC project, or it's damaged." }
    }
    private func reset(_ p: Project, url: URL?) {
        importTask?.cancel(); aiTask?.cancel(); saveTask?.cancel(); importTask = nil; aiTask = nil; working = nil; imports = []
        pass = nil; showCameras = false; trail = []; plugWindow?.close(); closeSource(); markIn = nil; markOut = nil; bigPicture = false; pickingColour = false; maskWork = nil; oldMask = nil; backTimer?.invalidate(); backTimer = nil; pace = 0
        project = p; fileURL = url; diskStamp = url.flatMap(stamp); untouched = p.clips.isEmpty; undoStack = []; redoStack = []; selection = []; plans = [:]; touches = [:]; thinking?.cancel(); thinking = nil; banner = nil; live = nil; changedOutside = false
        cutID = p.cuts.first { $0.kind == .story }?.id ?? p.cuts.first?.id
        sentences = Script.sentences(p.clips); clock.time = 0; zoom = 0; viewZoom = 1; rev += 1
        browser = sentences.isEmpty ? .media : .script
        p.clips.filter { !isMissing($0) }.forEach(thumbs.load)
        dirty = false; chat.open(url); hits = nil; ideas = nil; kit = nil; trackBox = nil; preparing = false; proxyTask?.cancel(); proxyTask = nil; rebuild(); makeProxies()
    }

    private func stamp(_ u: URL) -> Date? { try? FileManager.default.attributesOfItem(atPath: u.path)[.modificationDate] as? Date }
    /// Everything saves by itself, a moment after each change.
    private func scheduleSave() {
        guard persists, fileURL != nil else { return }
        saveTask?.cancel()
        saveTask = Task { try? await Task.sleep(for: .milliseconds(800)); if !Task.isCancelled { await save() } }
    }
    private func save() async {
        // One at a time: a second save starting before the first is noted would mistake it for someone else's.
        guard let u = fileURL, dirty, !changedOutside, !saving else { return }
        let p = project, at = rev; var failed = false
        // After a failure, wait for the next change instead of asking again every second.
        saving = true; defer { saving = false; if dirty, !changedOutside, fileURL == u, !failed || rev != at { scheduleSave() } }
        if let d = stamp(u), d != diskStamp { changedOutside = true; return }
        do {
            try await Task.detached(priority: .utility) { try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try p.save(to: u) }.value
            guard fileURL == u else { return }
            diskStamp = stamp(u); if rev == at { dirty = false }
        } catch { failed = true; problem = "Couldn't save: \(error.localizedDescription)" }
    }
    /// For leaving a project or quitting, when there's no time to wait. False if there were changes and they couldn't be written.
    @discardableResult func saveNow() -> Bool {
        saveTask?.cancel()
        guard persists, dirty, let u = fileURL, !project.clips.isEmpty else { return true }
        // Never overwrite edits made elsewhere; keep this version beside them.
        let to = stamp(u).map { $0 != diskStamp } == true ? Library.place(title + " (my version)", in: u.deletingLastPathComponent()) : u
        do { try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true); try project.save(to: to); diskStamp = stamp(to); dirty = false; return true } catch { problem = "Couldn't save: \(error.localizedDescription)"; return false }
    }
    /// Saves before closing the project. If that fails, asks before throwing the changes away.
    func mayLeave() -> Bool {
        endLive(); if saveNow() { return true }
        let a = NSAlert(); a.messageText = "Your last changes couldn't be saved"
        a.informativeText = "\(problem ?? "")\nTo keep them, stay here and choose Save a Copy from the File menu."
        a.addButton(withTitle: "Stay"); a.addButton(withTitle: "Leave Without Saving"); problem = nil
        return a.runModal() == .alertSecondButtonReturn
    }
    /// Picks up edits Claude or another program made to the open file.
    private func checkDisk() {
        guard let u = fileURL, !atHome, !changedOutside, !saving, live == nil, let d = stamp(u), let mine = diskStamp, d != mine else { return }
        if dirty { changedOutside = true } else { loadOutside() }
    }
    /// When each model's file was last changed: as used here, and as last seen.
    private var modelStamps: [String: (used: Date, seen: Date)] = [:]
    /// Saving a model again in Blender updates it here.
    private func checkModels() {
        guard !atHome else { return }
        for c in project.clips where c.isModel {
            guard let d = stamp(c.url) else { continue }
            guard let s = modelStamps[c.path] else { modelStamps[c.path] = (d, d); continue }
            if s.used == d { continue }
            if s.seen != d { modelStamps[c.path]!.seen = d; continue }   // it may still be being written
            modelStamps[c.path] = (d, d); reload(c)
        }
    }
    private func reload(_ c: SourceClip) {
        Task {
            do {
                let n = try await Analysis.probe(c.url); await cache.forget(c.path)
                for i in project.clips.indices where project.clips[i].path == c.path { project.clips[i].duration = n.duration; project.clips[i].motions = n.motions; thumbs.load(project.clips[i]) }
                changed(); rebuild(); banner = Banner(text: "Updated \(c.name), which changed on disk.")
            } catch { banner = Banner(text: "\(c.name) changed on disk, but the new one can't be used, so you still see the old one. \(error.localizedDescription)") }
        }
    }
    func loadOutside() {
        changedOutside = false
        guard let u = fileURL, let p = try? Project.load(u) else { return }
        let what = summary(project.changes(in: p))
        diskStamp = stamp(u); push(Self.byOthers + what); take(p); dirty = false; saveTask?.cancel()
        banner = Banner(text: "Claude Code or another app changed this: \(what)", action: "Undo", run: { [weak self] in self?.undo() }, icon: "sparkles")
    }
    func keepMine() { changedOutside = false; diskStamp = fileURL.flatMap(stamp); dirty = true; scheduleSave() }

    func saveCopy() {
        let p = NSSavePanel(); p.allowedContentTypes = [Self.projectType]; p.nameFieldStringValue = title + " copy.maniaic"
        guard p.runModal() == .OK, let u = p.url else { return }
        do { try project.save(to: u); Library.noteOpened(u); banner = Banner(text: "Saved a copy as \(u.lastPathComponent)") } catch { problem = "Couldn't save: \(error.localizedDescription)" }
    }
    func rename(_ e: Library.Entry, to name: String) {
        let u = Library.place(name, in: e.url.deletingLastPathComponent())
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty, name != e.name else { return }
        do { try FileManager.default.moveItem(at: e.url, to: u); Chat.moved(e.url, u); Library.noteOpened(u); shelf.moved(e.id, to: u.path); shelf.save(); library = Library.list() } catch { problem = "Couldn't rename: \(error.localizedDescription)" }
    }
    func duplicate(_ e: Library.Entry) { do { let u = Library.place(e.name + " copy", in: e.url.deletingLastPathComponent()); try FileManager.default.copyItem(at: e.url, to: u); Library.noteOpened(u); library = Library.list() } catch { problem = "Couldn't duplicate: \(error.localizedDescription)" } }
    func trash(_ e: Library.Entry) { do { try FileManager.default.trashItem(at: e.url, resultingItemURL: nil); library = Library.list() } catch { problem = "Couldn't move it to the Trash: \(error.localizedDescription)" } }
    func saveOnQuit() { endLive(); saveNow() }

    enum Format: Hashable {
        case movie(Exporter.Preset), finalCut, premiere, otio, captions, vtt
        static let all: [Format] = Exporter.Preset.allCases.map(Format.movie) + [.finalCut, .premiere, .otio, .captions, .vtt]
        var title: String { switch self { case .movie(let p): p.title; case .finalCut: "Final Cut Pro or Resolve (FCPXML)"; case .premiere: "Premiere Pro (XML)"; case .otio: "Other editors (OpenTimelineIO)"; case .captions: "Captions file (SRT)"; case .vtt: "Captions for websites (VTT)" } }
        var ext: String { switch self { case .movie(let p): p.ext; case .finalCut: "fcpxml"; case .premiere: "xml"; case .otio: "otio"; case .captions: "srt"; case .vtt: "vtt" } }
    }

    func export(_ f: Format, options: Exporter.Options = .init()) {
        guard let cut else { return }
        let hasVideo = cut.items.contains { !$0.isSound } || project.clips.contains { c in c.hasVideo && cut.segments.contains { $0.source == c.id } }
        var ext = f.ext, name = "\(title) - \(cut.title)"; if case .movie = f, !hasVideo { ext = "m4a" }
        name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let p = NSSavePanel(); p.nameFieldStringValue = ext.isEmpty ? name : "\(name).\(ext)"; p.allowedContentTypes = [ext.isEmpty ? .folder : UTType(filenameExtension: ext) ?? .data]
        guard let url = Driver.live?.answer()?.first ?? (p.runModal() == .OK ? p.url : nil) else { return }
        guard !project.clips.contains(where: { $0.path == url.path }) else { problem = "That would replace your original footage. Choose another name."; return }
        let proj = project
        Task {
            do {
                exportProgress = 0
                try await write(cut, proj, f, name, options: options, to: url) { x in x }
                exportProgress = nil
                banner = Banner(text: "Exported \(url.lastPathComponent)", action: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }; banner?.share = url
            } catch { exportProgress = nil; problem = "The export failed: \(error.localizedDescription)" }
        }
    }
}

extension AppModel {
    func write(_ whole: Cut, _ project: Project, _ f: Format, _ name: String, options: Exporter.Options = .init(), to url: URL, overall: @escaping @Sendable (Double) -> Double) async throws {
        // Films are cut to the range while exporting; files for other apps get just that part of the cut.
        var cut = { if case .movie = f { return whole }; return options.range.map { whole.slice($0.start, $0.end, rate: project.rate) } ?? whole }(), p = project
        if [.finalCut, .premiere, .otio].contains(f) { (cut, p) = try await Exporter.forOthers(cut, project: project, cache: cache, beside: url) }
        switch f {
        case .movie(let preset): try await Exporter.movie(cut, project: p, cache: cache, to: url, preset: preset, options: options) { x in Task { @MainActor [weak self] in if self?.exportProgress != nil { self?.exportProgress = overall(x) } } }
        case .finalCut: try Exporter.fcpxml(cut, project: p, title: name).write(to: url, atomically: true, encoding: .utf8)
        case .premiere: try Exporter.premiereXML(cut, project: p, title: name).write(to: url, atomically: true, encoding: .utf8)
        case .otio: try Exporter.otio(cut, project: p, title: name).write(to: url, atomically: true, encoding: .utf8)
        case .captions: try Exporter.srt(cut, project: p).write(to: url, atomically: true, encoding: .utf8)
        case .vtt: try Exporter.vtt(cut, project: p).write(to: url, atomically: true, encoding: .utf8)
        }
    }
    /// Several cuts at once, into one folder.
    func exportAll(_ ids: Set<UUID>, _ f: Format, options: Exporter.Options = .init()) {
        let cuts = project.cuts.filter { ids.contains($0.id) && !($0.segments.isEmpty && $0.items.isEmpty) }; guard !cuts.isEmpty else { return }
        let o = NSOpenPanel(); o.canChooseDirectories = true; o.canChooseFiles = false; o.canCreateDirectories = true; o.prompt = "Export here"; o.message = "Choose a folder for \(cuts.count) files"
        guard o.runModal() == .OK, let dir = o.url else { return }
        exportAll(cuts, f, options: options, to: dir)
    }
    @discardableResult func exportAll(_ cuts: [Cut], _ f: Format, options: Exporter.Options = .init(), to dir: URL) -> Task<[URL], Never> {
        let p = project, base = title
        return Task {
            var done: [URL] = []; exportProgress = 0; defer { exportProgress = nil }
            for (n, c) in cuts.enumerated() {
                let name = "\(base) - \(c.title)".replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
                let picture = c.items.contains { !$0.isSound } || c.segments.contains { p.clip($0.source)?.hasVideo == true }
                var ext = f.ext; if case .movie = f, !picture { ext = "m4a" }
                let dot = ext.isEmpty ? "" : ".\(ext)"; var u = dir.appendingPathComponent(name + dot), k = 2
                while FileManager.default.fileExists(atPath: u.path) { u = dir.appendingPathComponent("\(name) \(k)\(dot)"); k += 1 }   // never replaces anything
                do { try await write(c, p, f, name, options: options, to: u) { (Double(n) + $0) / Double(cuts.count) }; done.append(u) } catch { problem = "“\(c.title)” didn't export: \(error.localizedDescription)"; break }
            }
            if !done.isEmpty { let d = done; banner = Banner(text: "Exported \(d.count) of \(cuts.count) cuts", action: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(d) } }
            return done
        }
    }
}

/// Small frames for the timeline and footage list.
@MainActor final class ThumbStore: ObservableObject {
    struct Strip { var every: Double; var images: [Int: CGImage] }
    @Published private(set) var strips: [UUID: Strip] = [:]
    func load(_ c: SourceClip) {
        guard c.hasVideo, !c.path.isEmpty else { return }
        if c.isModel { Task { if let i = (try? await Model.load(c.url))?.poster(320) { strips[c.id] = Strip(every: 1e9, images: [0: i]) } }; return }
        if c.isImage {
            guard let s = CGImageSourceCreateWithURL(c.url as CFURL, nil), let i = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 320] as CFDictionary) else { return }
            strips[c.id] = Strip(every: 1e9, images: [0: i]); return
        }
        let every = max(1, c.duration / 120), count = max(1, Int(c.duration / every))
        strips[c.id] = Strip(every: every, images: strips[c.id].flatMap { $0.every == every ? $0.images : nil } ?? [:])   // the old ones stay until the new ones are here
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: c.url))
        g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 320, height: 120)
        g.requestedTimeToleranceBefore = CMTime(seconds: every / 2, preferredTimescale: 600); g.requestedTimeToleranceAfter = g.requestedTimeToleranceBefore
        let times = (0..<count).map { CMTime(seconds: (Double($0) + 0.3) * every, preferredTimescale: 600) }
        Task {
            var batch: [Int: CGImage] = [:]
            for await r in g.images(for: times) {
                if case .success(let t, let img, _) = r { batch[Int(t.seconds / every)] = img }
                if batch.count >= 12 { strips[c.id]?.images.merge(batch) { $1 }; batch = [:] }
            }
            strips[c.id]?.images.merge(batch) { $1 }
        }
    }
    func image(_ id: UUID, at t: Double) -> CGImage? {
        guard let s = strips[id] else { return nil }
        let i = min(max(0, Int(t / s.every)), max(0, (s.images.keys.max() ?? 0)))
        return s.images[i] ?? s.images[i - 1] ?? s.images[i + 1]
    }
}
