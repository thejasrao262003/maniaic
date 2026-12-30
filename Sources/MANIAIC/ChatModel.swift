import AVFoundation
import CryptoKit
import SwiftUI
import ManiaicCore

/// The conversation about the open project.
@MainActor final class Chat: ObservableObject {
    @Published private(set) var messages: [ChatMessage] = []
    @Published private(set) var working = false
    /// What Claude has written and done so far in the answer that's coming.
    @Published private(set) var partial = ""
    @Published private(set) var steps: [String] = []
    /// Pictures waiting to be sent.
    @Published var shots: [ChatMessage.Shot] = []
    @Published var marking: ChatMessage.Shot?
    /// Versions that weren't used because the person kept editing meanwhile.
    @Published private(set) var kept: [UUID: Project] = [:]
    /// The message whose change is the newest one, and how many changes there were then.
    @Published private(set) var newest: (id: UUID, depth: Int)?
    /// Goes into the box at the cursor.
    let insert = NotificationCenter()
    static let mention = Notification.Name("mention"), fill = Notification.Name("fill")
    var draft = NSAttributedString()

    static let models = [("Sonnet", "sonnet"), ("Opus", "opus"), ("Haiku", "haiku")]
    var modelName: String { get { UserDefaults.standard.string(forKey: "chatModel") ?? "sonnet" } set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: "chatModel"); hangUp() } }
    var mayLook: Bool { get { UserDefaults.standard.bool(forKey: "chatMayLook") } set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: "chatMayLook"); hangUp() } }

    weak var model: AppModel?
    private var line: ChatLine?, home: URL?, started = 0, turn = UUID(), sent: Project?

    // MARK: Which project

    private static func place(_ u: URL) -> URL { Library.support.appendingPathComponent("Chats").appendingPathComponent(SHA256.hash(data: Data(u.standardizedFileURL.path.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined() + ".json") }
    func open(_ u: URL?) {
        cancel(); hangUp(); home = u; shots = []; kept = [:]; newest = nil; draft = NSAttributedString(); insert.post(name: Self.fill, object: "")
        messages = u.flatMap { try? Data(contentsOf: Self.place($0)) }.flatMap { try? JSONDecoder().decode([ChatMessage].self, from: $0) } ?? []
    }
    static func moved(_ a: URL, _ b: URL) { try? FileManager.default.moveItem(at: place(a), to: place(b)) }
    private func save() {
        guard let u = home ?? model?.fileURL else { return }; home = u; let to = Self.place(u)
        if messages.isEmpty { try? FileManager.default.removeItem(at: to); return }
        let keep = Array(messages.suffix(80))
        Task.detached(priority: .utility) { try? FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true); try? JSONEncoder().encode(keep).write(to: to, options: .atomic) }
    }
    func startOver() { cancel(); hangUp(); messages = []; kept = [:]; newest = nil; save() }
    /// The next message starts a fresh line, with the conversation so far told again.
    private func hangUp() { guard !working else { return }; line?.close(); line = nil }

    // MARK: Talking

    func send(_ text: String, mentions: [(label: String, what: Mention)] = []) {
        guard let model, let cut = model.cut, !working else { return }
        if let n = newest, model.undoStack.count < n.depth { fate(n.id, .undone); newest = nil }   // undone with ⌘Z
        let since = messages.last { !$0.mine }?.fate
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines); guard !text.isEmpty || !shots.isEmpty else { return }
        guard let server = AppModel.toolServer else { fail("The part of MANIAIC that Claude uses is missing. Reinstall the app."); return }
        model.endLive()
        var m = ChatMessage(mine: true, text); m.shots = shots; let earlier = messages
        messages.append(m); shots = []; working = true; partial = ""; steps = []; save()
        started = model.rev; sent = model.project
        do {
            if line?.open != true { line = nil }
            let fresh = line == nil
            if fresh {
                // Something a closed line still had to say must not land in the next conversation.
                let id = UUID(); turn = id
                line = try ChatLine(server: server, model: modelName, look: mayLook) { [weak self] e in DispatchQueue.main.async { MainActor.assumeIsolated { guard let self, self.turn == id else { return }; self.heard(e) } } }
            }
            let words = ChatLine.wrap(text.isEmpty ? "Look at the picture." : text, mentions: mentions, project: model.project, cut: cut, playhead: model.clock.time, selection: model.selection, range: model.range, earlier: fresh ? earlier : [], since: since)
            try line!.send(words, shots: m.shots, project: model.project, cut: cut.id)
        } catch { fail(error.localizedDescription) }
    }
    func stop() { if working { line?.stop() } }
    private func cancel() { guard working else { return }; working = false; line?.close(); line = nil; partial = ""; steps = [] }

    private func heard(_ e: ChatLine.Event) {
        guard working else { return }
        switch e {
        case .text(let t): partial += t
        case .paragraph: if !partial.isEmpty { partial += "\n\n" }
        case .step(let s): if steps.last != s { steps.append(s) }
        case .done(let t): finish(t.isEmpty ? partial : t)
        case .stopped: finish((partial.isEmpty ? "" : partial + "\n\n") + (steps.isEmpty ? "Stopped." : "Stopped. Nothing was changed."), use: false)
        case .failed(let t): line = nil; fail(t)
        }
    }
    private func fail(_ t: String) { var m = ChatMessage(mine: false, t); m.failed = true; m.steps = steps; messages.append(m); end() }
    private func end() { working = false; partial = ""; steps = []; sent = nil; save() }
    private func finish(_ text: String, use: Bool = true) {
        var m = ChatMessage(mine: false, text); m.steps = steps; if !use { m.fate = .stopped }
        if use, let model, let sent, let u = line?.file, let new = try? Project.load(u), let what = sent.changes(in: new) {
            m.changed = what
            if model.rev == started { put(new, m.id, what) } else { kept[m.id] = new; m.fate = .unused }
        }
        messages.append(m); end()
    }
    private func put(_ p: Project, _ id: UUID, _ what: String?) {
        guard let model else { return }
        let s = model.summary(what)
        model.push(AppModel.byClaude + s); model.take(p); newest = (id, model.undoStack.count)
        let b = AppModel.Banner(text: "Claude made changes: \(s)", action: "Undo", run: { [weak self] in self?.undo(id) }, icon: "sparkles", more: "History") { [weak model] in model?.bottom = .timeline; model?.showHistory = true }
        model.banner = b
        DispatchQueue.main.asyncAfter(deadline: .now() + 9) { [weak model] in if model?.banner?.id == b.id { model?.banner = nil } }
    }
    func useAnyway(_ id: UUID) { guard let p = kept.removeValue(forKey: id) else { return }; fate(id, nil); put(p, id, messages.first { $0.id == id }?.changed); save() }
    private func fate(_ id: UUID, _ f: ChatMessage.Fate?) { if let n = messages.firstIndex(where: { $0.id == id }) { messages[n].fate = f } }
    func canUndo(_ id: UUID) -> Bool { newest?.id == id && model?.undoStack.count == newest?.depth && model?.undoStack.last?.0.hasPrefix(AppModel.byClaude) == true }
    func undo(_ id: UUID) { if canUndo(id) { model?.undo(); newest = nil; fate(id, .undone); save() } }

    // MARK: Pictures

    static func jpeg(_ i: CGImage) -> Data? {
        let k = min(1, 1568 / Double(max(i.width, i.height))), w = Int(Double(i.width) * k), h = Int(Double(i.height) * k)
        guard w > 0, h > 0, let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        g.interpolationQuality = .high; g.setFillColor(CGColor(gray: 0, alpha: 1)); g.fill(CGRect(x: 0, y: 0, width: w, height: h)); g.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        return g.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.82]) }
    }
    func attach(_ i: CGImage, _ about: String) {
        guard shots.count < 6 else { model?.say("Six pictures fit in one message."); return }
        if let d = Self.jpeg(i) { shots.append(.init(d, about)) }
    }
    func attach(_ u: URL) {
        if let i = NSImage(contentsOf: u)?.cgImage(forProposedRect: nil, context: nil, hints: nil) { attach(i, "the file \(u.lastPathComponent)") } else { model?.say("\(u.lastPathComponent) isn't a picture MANIAIC can read.") }
    }
    /// What the preview shows now, at full quality.
    func snapPicture() {
        guard let model, let cut = model.cut else { return }
        if model.playing { model.togglePlay() }; model.side = .chat
        let t = model.clock.time, project = model.project, cache = model.cache
        if model.watchingSource, let c = model.sourceClip {
            let at = model.sourceClock.time, player = model.sourcePlayer
            Task { if let i = await DevTools.frame(player) { attach(i, "the recording \(c.name) at \(Project.stampText(at))") } }; return
        }
        Task {
            do { attach(try await Exporter.still(cut, project: project, cache: cache, at: min(t, max(0, cut.fullDuration - project.rate.frame)), maxSide: 1568), "the cut's picture at \(Project.stampText(t))") } catch { model.say("There's no picture here to take.") }
        }
    }
    func snapTimeline() {
        guard let model, model.cut != nil else { return }; model.bottom = .timeline; model.side = .chat
        DispatchQueue.main.async { [self] in
            guard let v = NSApp.windows.lazy.filter(\.isVisible).compactMap({ $0.contentView.flatMap { DevTools.find(TimelineNSView.self, $0) } }).first else { return }
            let r = v.visibleRect; guard let b = v.bitmapImageRepForCachingDisplay(in: r) else { return }
            v.cacheDisplay(in: r, to: b); if let i = b.cgImage { attach(i, "the timeline in the editor") }
        }
    }
    func finishMarks(_ s: ChatMessage.Shot, _ lines: [[CGPoint]]) {
        guard let n = shots.firstIndex(where: { $0.id == s.id }), !lines.isEmpty, let i = NSBitmapImageRep(data: s.jpeg)?.cgImage,
              let g = CGContext(data: nil, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        let w = Double(i.width), h = Double(i.height); g.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        g.setStrokeColor(CGColor(srgbRed: 1, green: 0.15, blue: 0.1, alpha: 1)); g.setLineWidth(max(w, h) / 200); g.setLineCap(.round); g.setLineJoin(.round)
        for l in lines { guard let a = l.first else { continue }; g.move(to: CGPoint(x: a.x * w, y: (1 - a.y) * h)); for p in l.dropFirst() { g.addLine(to: CGPoint(x: p.x * w, y: (1 - p.y) * h)) }; if l.count == 1 { g.addLine(to: CGPoint(x: a.x * w + 0.1, y: (1 - a.y) * h)) }; g.strokePath() }
        if let o = g.makeImage().flatMap({ NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.85]) }) { shots[n].jpeg = o; shots[n].marked = true }
    }
}

extension AppModel {
    /// Sends a request to the chat, once the person has agreed to send anything at all.
    func ask(_ text: String, mentions: [(label: String, what: Mention)] = []) {
        guard cut != nil, !chat.working else { return }
        guard Planner.claudePath() != nil else { side = .chat; return }
        side = .chat
        let go: () -> Void = { [weak self] in self?.chat.send(text, mentions: mentions) }
        if UserDefaults.standard.bool(forKey: "maySendTranscript") { go() } else { askingToSend = go }
    }
    /// Puts what's selected into the chat box.
    func mentionSelection() {
        guard let cut else { return }; side = .chat
        let all = project.mentions(in: cut, playhead: clock.time, selection: selection, range: range)
        let picks = all.filter { c in switch c.mention { case .clip(let i), .item(let i): selection.contains(i); default: false } }
        // The panel may only now be appearing.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [chat] in for p in picks.isEmpty ? [all[0]] : Array(picks.prefix(8)) { chat.insert.post(name: Chat.mention, object: MentionBox(p)) } }
    }
}
final class MentionBox: NSObject { let c: Mention.Choice; init(_ c: Mention.Choice) { self.c = c } }
