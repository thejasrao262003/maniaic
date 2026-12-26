import SwiftUI
import UniformTypeIdentifiers
import DirectorCore

struct ChatPanel: View {
    @ObservedObject var model: AppModel
    @ObservedObject var chat: Chat
    @ViewState private var hasClaude = Planner.claudePath() != nil
    var body: some View {
        if !hasClaude { missing } else {
            VStack(spacing: 0) {
                if chat.messages.isEmpty { start } else { talk }
                Composer(model: model, chat: chat, clock: model.clock).layoutPriority(1)   // the conversation gives way to it
            }
            .sheet(item: $chat.marking) { MarkSheet(shot: $0, chat: chat) }
        }
    }
    private var missing: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Chat needs Claude Code").font(.system(size: 15, weight: .semibold))
            Text("Install it, run “claude” once in Terminal and sign in with your Claude account. Director then uses that sign-in. Everything else here works without it.").foregroundStyle(Theme.second.ui).fixedSize(horizontal: false, vertical: true)
            HStack { Button("How to install") { NSWorkspace.shared.open(URL(string: "https://claude.com/claude-code")!) }.buttonStyle(PillButton(main: true)); Button("Check again") { hasClaude = Planner.claudePath() != nil }.buttonStyle(PillButton()) }
            Spacer()
        }.font(.system(size: 13)).padding(16).frame(maxWidth: .infinity, alignment: .leading)
    }
    private var start: some View {
        // Scrolls when the box below grows, so the window never has to.
        ScrollView { VStack(alignment: .leading, spacing: 10) {
            Text("Say what to change").font(.system(size: 15, weight: .semibold))
            Text("Type @ to point at a clip, title or moment. Add a snapshot to show what you mean. Claude makes the edits, and you can undo each one.").foregroundStyle(Theme.second.ui).fixedSize(horizontal: false, vertical: true).padding(.bottom, 4)
            ForEach(ideas, id: \.self) { t in
                Button { chat.insert.post(name: Chat.fill, object: t) } label: { Text(t).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 9).background(Theme.raised.ui.opacity(0.7), in: RoundedRectangle(cornerRadius: 9, style: .continuous)).contentShape(Rectangle()) }.buttonStyle(.plain)
            }
        }.font(.system(size: 13)).padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading) }.defaultScrollAnchor(.bottom).frame(minHeight: 0, maxHeight: .infinity)
    }
    private var ideas: [String] {
        var o = [model.sentences.isEmpty ? "Make this move faster without losing the best shots" : "Which parts drag, and what would you cut?"]
        if model.cut?.captions.on == false, !model.sentences.isEmpty { o.append("Turn on captions that suit a short") }
        o.append("Add a title here that says what this is about"); return o
    }
    private var talk: some View {
        ScrollViewReader { r in
            HStack { Spacer(); Button { chat.startOver() } label: { Label("New chat", systemImage: "square.and.pencil").padding(.horizontal, 8).padding(.vertical, 4).contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(Theme.second.ui).font(.system(size: 12)).help("Clear this conversation and start a new one") }.padding(.horizontal, 8).padding(.top, 6)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(chat.messages) { m in if m.mine { Mine(m: m) } else { Theirs(m: m, chat: chat, model: model) } }
                    if chat.working { Coming(chat: chat, model: model) }
                    Color.clear.frame(height: 1).id("end")
                }.padding(14)
            }
            .onAppear { r.scrollTo("end") }
            .onChange(of: chat.messages.count) { withAnimation(.easeOut(duration: 0.2)) { r.scrollTo("end") } }
            .onChange(of: chat.partial) { r.scrollTo("end") }.onChange(of: chat.steps) { r.scrollTo("end") }
        }
    }
}

private struct Mine: View {
    let m: ChatMessage
    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if !m.shots.isEmpty { HStack(spacing: 6) { ForEach(m.shots.prefix(3)) { s in Thumb(s: s, height: 64) } } }
            if !m.text.isEmpty { Text(m.text).textSelection(.enabled).padding(.horizontal, 12).padding(.vertical, 8).background(Theme.raised.ui, in: RoundedRectangle(cornerRadius: 12, style: .continuous)) }
        }.font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 36)
    }
}

private struct Steps: View {
    let steps: [String], busy: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(steps.enumerated()), id: \.0) { n, s in
                HStack(spacing: 6) { Image(systemName: busy && n == steps.count - 1 ? "circle.dotted" : "checkmark").font(.system(size: 9, weight: .bold)).frame(width: 12); Text(s) }
            }
        }.font(.system(size: 12)).foregroundStyle(Theme.faint.ui)
    }
}

private struct Coming: View {
    @ObservedObject var chat: Chat
    let model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !chat.steps.isEmpty { Steps(steps: chat.steps, busy: true) }
            if !chat.partial.isEmpty { Words(t: chat.partial, model: model) }
            HStack(spacing: 7) { ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 14, height: 14); Text(chat.steps.isEmpty ? "Thinking" : "Working on it") }.font(.system(size: 12)).foregroundStyle(Theme.second.ui)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Claude's words. Times in them go to that moment.
private struct Words: View {
    let t: String, model: AppModel
    static func linked(_ t: String) -> AttributedString {
        var o = AttributedString(t)
        for m in t.matches(of: #/\b(?:(\d+):)?(\d{1,2}):(\d{2}(?:\.\d+)?)\b/#) {
            guard let sec = Double(m.3), let min = Double(m.2), sec < 60, let r = Range(m.range, in: o) else { continue }
            o[r].link = URL(string: "director-time:\((m.1.flatMap { Double($0) } ?? 0) * 3600 + min * 60 + sec)"); o[r].foregroundColor = Theme.accent.ui
        }
        return o
    }
    var body: some View {
        Text(Self.linked(t)).font(.system(size: 13)).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.openURL, OpenURLAction { u in guard u.scheme == "director-time", let s = Double(u.absoluteString.dropFirst("director-time:".count)) else { return .discarded }; model.seek(min(s, model.cut?.fullDuration ?? s)); return .handled })
    }
}

private struct Theirs: View {
    let m: ChatMessage
    @ObservedObject var chat: Chat
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !m.steps.isEmpty { Steps(steps: m.steps, busy: false) }
            if m.failed { Label(m.text, systemImage: "exclamationmark.triangle").font(.system(size: 13)).foregroundStyle(Theme.accent.ui).fixedSize(horizontal: false, vertical: true) } else { Words(t: m.text, model: model) }
            if let c = m.changed {
                VStack(alignment: .leading, spacing: 8) {
                    Text(c).foregroundStyle(Theme.second.ui).fixedSize(horizontal: false, vertical: true)
                    if chat.kept[m.id] != nil {
                        Text("You edited the project meanwhile, so this wasn't put in. Using it replaces your edits since you asked; undo brings them back.").foregroundStyle(Theme.accent.ui).fixedSize(horizontal: false, vertical: true)
                        Button("Use Claude's version") { chat.useAnyway(m.id) }.buttonStyle(PillButton())
                    } else if m.fate == .unused { Text("Not put in, because you were editing too. Ask again to have it made on the current version.").foregroundStyle(Theme.faint.ui).fixedSize(horizontal: false, vertical: true) }
                    else if m.fate == .undone { Text("Undone").foregroundStyle(Theme.faint.ui) } else if chat.canUndo(m.id) { Button("Undo this") { chat.undo(m.id) }.buttonStyle(PillButton()) }
                }.font(.system(size: 12)).padding(10).frame(maxWidth: .infinity, alignment: .leading).background(Theme.raised.ui.opacity(0.55), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Thumb: View {
    let s: ChatMessage.Shot, height: Double
    var body: some View {
        if let i = NSImage(data: s.jpeg) { Image(nsImage: i).resizable().aspectRatio(contentMode: .fill).frame(width: min(height * 16 / 9, height * i.size.width / max(1, i.size.height)), height: height).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.hairline.ui)).help(s.about) }
    }
}

// MARK: The box

private struct Composer: View {
    @ObservedObject var model: AppModel
    @ObservedObject var chat: Chat
    @ObservedObject var clock: PlayClock
    @StateObject private var box = Box()
    private var ready: Bool { (!box.empty || !chat.shots.isEmpty) && !chat.working }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let q = box.query { list(q) }
            VStack(alignment: .leading, spacing: 6) {
                if !chat.shots.isEmpty {
                    ScrollView(.horizontal) { HStack(spacing: 8) { ForEach(chat.shots) { s in
                        Button { chat.marking = s } label: { Thumb(s: s, height: 56).overlay(alignment: .bottomLeading) { Image(systemName: "pencil.tip").font(.system(size: 9, weight: .bold)).padding(4).background(.black.opacity(0.65), in: Circle()).padding(3) } }.buttonStyle(.plain).help("Draw on it to show what you mean").accessibilityLabel("Draw on \(s.about)")
                            .overlay(alignment: .topTrailing) { Button { chat.shots.removeAll { $0.id == s.id } } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).frame(width: 16, height: 16).background(.black.opacity(0.7), in: Circle()) }.buttonStyle(.plain).padding(3).accessibilityLabel("Remove picture") }
                    } } }.scrollIndicators(.never)
                }
                ChatBox(box: box, chat: chat, model: model, send: send).frame(height: box.height)
                HStack(spacing: 2) {
                    Menu {
                        Button("Snapshot of the picture") { chat.snapPicture() }; Button("Snapshot of the timeline") { chat.snapTimeline() }; Button("Choose a picture…") { choose() }
                        Divider(); Toggle("Let Claude look at frames itself", isOn: Binding(get: { chat.mayLook }, set: { chat.mayLook = $0 }))
                    } label: { Image(systemName: "plus") }.menuStyle(.button).buttonStyle(IconButton(size: 26)).menuIndicator(.hidden).fixedSize().disabled(chat.working).help("Add a picture").accessibilityLabel("Add a picture")
                    Button { chat.snapPicture() } label: { Image(systemName: "camera") }.buttonStyle(IconButton(size: 26)).help("Attach what the preview shows (⇧⌘K)").accessibilityLabel("Snapshot of the picture")
                    Button { box.startMention() } label: { Image(systemName: "at") }.buttonStyle(IconButton(size: 26)).help("Mention a clip, title or moment").accessibilityLabel("Mention something")
                    Text(sees).font(.system(size: 11)).foregroundStyle(Theme.faint.ui).lineLimit(1).truncationMode(.tail).padding(.leading, 4).help("Claude is told where the playhead is and what's selected")
                    Spacer(minLength: 4)
                    Menu(Chat.models.first { $0.1 == chat.modelName }?.0 ?? "Sonnet") { ForEach(Chat.models, id: \.1) { n, id in Button(n) { chat.modelName = id } } }.menuStyle(.button).buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.second.ui).fixedSize().disabled(chat.working).help("Which Claude model answers").padding(.trailing, 6)
                    Button { chat.working ? chat.stop() : send() } label: {
                        Image(systemName: chat.working ? "stop.fill" : "arrow.up").font(.system(size: chat.working ? 10 : 12, weight: .bold)).foregroundStyle((ready || chat.working ? Theme.base : Theme.faint).ui).frame(width: 26, height: 26).background((ready || chat.working ? Theme.text : Theme.hover).ui, in: Circle())
                    }.buttonStyle(.plain).disabled(!ready && !chat.working).help(chat.working ? "Stop" : "Send (Return)").accessibilityLabel(chat.working ? "Stop" : "Send")
                }.font(.system(size: 13))
            }.padding(8).background(Theme.raised.ui, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        }.padding(10)
        .onDrop(of: [.fileURL, .image], isTargeted: nil) { l in
            for i in l { if i.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) { _ = i.loadObject(ofClass: URL.self) { u, _ in if let u { DispatchQueue.main.async { chat.attach(u) } } } } else { _ = i.loadDataRepresentation(for: .image) { d, _ in if let d, let p = NSImage(data: d)?.cgImage(forProposedRect: nil, context: nil, hints: nil) { DispatchQueue.main.async { chat.attach(p, "a picture the person dropped in") } } } } }; return true
        }
    }
    private var sees: String { "at \(DirectorCore.Project.stampText(clock.time))" + (model.selection.isEmpty ? "" : ", \(model.selection.count) selected") }
    private func send() {
        guard ready else { return }; let (t, m) = box.take(); box.query = nil
        model.ask(t, mentions: m)
    }
    private func choose() { let p = NSOpenPanel(); p.allowedContentTypes = [.image]; p.allowsMultipleSelection = true; if p.runModal() == .OK { p.urls.forEach(chat.attach) } }
    private func list(_ q: String) -> some View {
        let l = box.found(q, model)
        return ScrollViewReader { r in ScrollView { LazyVStack(spacing: 1) {
            if l.isEmpty { Text("Nothing called “\(q)”").foregroundStyle(Theme.faint.ui).frame(maxWidth: .infinity, alignment: .leading).padding(8) }
            ForEach(Array(l.enumerated()), id: \.0) { n, c in
                Button { box.put(c) } label: {
                    HStack(spacing: 8) { Image(systemName: c.icon).font(.system(size: 11)).foregroundStyle(Theme.second.ui).frame(width: 18); Text(c.label).lineLimit(1).layoutPriority(1); Text(c.about).foregroundStyle(Theme.faint.ui).lineLimit(1); Spacer(minLength: 0) }
                        .padding(.horizontal, 8).frame(height: 28).background(n == box.at ? Theme.hover.ui : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
                }.buttonStyle(.plain).id(n).accessibilityLabel("Mention \(c.label), \(c.about)")
            }
        }.padding(4) }.frame(minHeight: 37, maxHeight: min(208, Double(max(1, l.count)) * 29 + 8)).onChange(of: box.at) { r.scrollTo(box.at) } }
            .font(.system(size: 12)).background(Theme.raised.ui, in: RoundedRectangle(cornerRadius: 11, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Theme.hairline.ui))
    }
}

extension DirectorCore.Project { static func stampText(_ t: Double) -> String { clock(t, tenths: true) } }

private let mentionKey = NSAttributedString.Key("director.mention")

/// The text being written, with mentions that hold together.
@MainActor final class Box: ObservableObject {
    @Published var empty = true
    @Published var height = 34.0
    /// What's typed after an @, while choosing.
    @Published var query: String?
    @Published var at = 0
    weak var view: NSTextView?
    static let plain: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: Theme.text]

    func found(_ q: String, _ m: AppModel) -> [Mention.Choice] {
        guard let c = m.cut else { return [] }; let all = m.project.mentions(in: c, playhead: m.clock.time, selection: m.selection, range: m.range), w = q.lowercased()
        guard !w.isEmpty else { return all }
        let first = all.filter { $0.label.lowercased().hasPrefix(w) }, seen = Set(first)
        return first + all.filter { !seen.contains($0) && ($0.label.lowercased().contains(w) || $0.about.lowercased().contains(w)) }
    }
    /// The @ being typed, if the cursor is just after one.
    private func open() -> NSRange? {
        guard let v = view, v.selectedRange().length == 0, let s = v.textStorage else { return nil }
        let e = v.selectedRange().location, t = s.string as NSString; var k = e
        while k > 0, e - k < 28 {
            k -= 1; let c = t.character(at: k); if c == 10 || s.attribute(mentionKey, at: k, effectiveRange: nil) != nil { return nil }
            if c == 64 { let before = k == 0 ? 32 : t.character(at: k - 1); return before == 32 || before == 10 || before == 40 ? NSRange(location: k, length: e - k) : nil }
        }
        return nil
    }
    func changed(_ m: AppModel) {
        guard let v = view, let s = v.textStorage else { return }
        empty = s.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let q = open().map { String((s.string as NSString).substring(with: $0).dropFirst()) }
        // Two words that match nothing are just writing.
        let next = q.flatMap { $0.contains(" ") && found($0, m).isEmpty ? nil : $0 }; if next != query { query = next; at = 0 }
        measure()
    }
    func measure() {
        guard let v = view, let l = v.layoutManager, let c = v.textContainer else { return }; l.ensureLayout(for: c)
        let h = min(132, max(34, l.usedRect(for: c).height + 12)); if abs(h - height) > 0.5 { DispatchQueue.main.async { self.height = h } }
    }
    func startMention() { guard let v = view else { return }; v.window?.makeFirstResponder(v); let r = v.selectedRange().location; let s = v.string as NSString; v.insertText(r > 0 && s.character(at: r - 1) != 32 ? " @" : "@", replacementRange: v.selectedRange()) }
    func put(_ c: Mention.Choice, replacing: Bool = true) {
        guard let v = view, let s = v.textStorage, let d = try? JSONEncoder().encode(c.mention) else { return }
        let r = replacing ? open() ?? v.selectedRange() : v.selectedRange(), space = !replacing && r.location > 0 && (s.string as NSString).character(at: r.location - 1) != 32
        let a = NSMutableAttributedString(string: space ? " " : "", attributes: Self.plain)
        a.append(NSAttributedString(string: "@" + c.label, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: Theme.accent, mentionKey: d])); a.append(NSAttributedString(string: " ", attributes: Self.plain))
        guard v.shouldChangeText(in: r, replacementString: a.string) else { return }
        s.replaceCharacters(in: r, with: a); v.didChangeText(); v.setSelectedRange(NSRange(location: r.location + a.length, length: 0)); v.typingAttributes = Self.plain
        query = nil; v.window?.makeFirstResponder(v)
    }
    func fill(_ t: String) { guard let v = view, let s = v.textStorage else { return }; s.setAttributedString(NSAttributedString(string: t, attributes: Self.plain)); v.didChangeText(); v.setSelectedRange(NSRange(location: s.length, length: 0)); if !t.isEmpty { v.window?.makeFirstResponder(v) } }
    func take() -> (String, [(label: String, what: Mention)]) {
        guard let s = view?.textStorage else { return ("", []) }; var o: [(label: String, what: Mention)] = []
        s.enumerateAttribute(mentionKey, in: NSRange(location: 0, length: s.length)) { v, r, _ in
            if let d = v as? Data, let m = try? JSONDecoder().decode(Mention.self, from: d) { let l = String((s.string as NSString).substring(with: r).dropFirst()); if !o.contains(where: { $0.label == l && $0.what == m }) { o.append((l, m)) } }
        }
        let t = s.string; fill(""); return (t, o)
    }
}

private struct ChatBox: NSViewRepresentable {
    @ObservedObject var box: Box
    let chat: Chat, model: AppModel, send: () -> Void
    final class V: NSTextView {
        var picture: ((CGImage) -> Void)?, file: ((URL) -> Void)?
        // Files and pictures dropped here go to the panel, as attachments.
        override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [.string] }
        override func paste(_ s: Any?) {
            let p = NSPasteboard.general
            if let u = (p.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier]]) as? [URL])?.first { file?(u); return }
            if p.string(forType: .string) == nil, let i = NSImage(pasteboard: p)?.cgImage(forProposedRect: nil, context: nil, hints: nil) { picture?(i); return }
            pasteAsPlainText(s)
        }
        override func setFrameSize(_ n: NSSize) { super.setFrameSize(n); (delegate as? C)?.p.box.measure() }
        override func draw(_ r: NSRect) {
            super.draw(r)
            if string.isEmpty { NSAttributedString(string: "Ask for a change, or ask about the cut", attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: Theme.faint]).draw(at: NSPoint(x: textContainerInset.width + 5, y: textContainerInset.height)) }
        }
    }
    @MainActor final class C: NSObject, NSTextViewDelegate {
        var p: ChatBox, watch: [NSObjectProtocol] = []
        init(_ p: ChatBox) { self.p = p }
        func textDidChange(_ n: Notification) { p.box.view?.needsDisplay = true; p.box.changed(p.model); p.chat.draft = p.box.view.map { NSAttributedString(attributedString: $0.attributedString()) } ?? .init() }
        func textViewDidChangeSelection(_ n: Notification) { p.box.view?.typingAttributes = Box.plain; if p.box.query != nil { p.box.changed(p.model) } }
        func textView(_ v: NSTextView, doCommandBy s: Selector) -> Bool {
            if let q = p.box.query {
                let l = p.box.found(q, p.model)
                switch s {
                case #selector(NSResponder.moveDown(_:)): p.box.at = l.isEmpty ? 0 : (p.box.at + 1) % l.count; return true
                case #selector(NSResponder.moveUp(_:)): p.box.at = l.isEmpty ? 0 : (p.box.at + l.count - 1) % l.count; return true
                case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)): if l.indices.contains(p.box.at) { p.box.put(l[p.box.at]); return true }
                case #selector(NSResponder.cancelOperation(_:)): p.box.query = nil; return true
                default: break
                }
            }
            switch s {
            case #selector(NSResponder.insertNewline(_:)):
                if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { v.insertNewlineIgnoringFieldEditor(nil) } else { p.send() }; return true
            case #selector(NSResponder.cancelOperation(_:)): v.window?.makeFirstResponder(nil); return true
            case #selector(NSResponder.deleteBackward(_:)):   // a mention goes as a whole
                let r = v.selectedRange(); guard r.length == 0, r.location > 0, let t = v.textStorage else { return false }
                var whole = NSRange(); guard t.attribute(mentionKey, at: r.location - 1, longestEffectiveRange: &whole, in: NSRange(location: 0, length: t.length)) != nil else { return false }
                v.insertText("", replacementRange: whole); return true
            default: return false
            }
        }
        /// Typing inside a mention would change what it says without changing what it means, so it becomes plain words.
        func textView(_ v: NSTextView, shouldChangeTextIn r: NSRange, replacementString s: String?) -> Bool {
            guard let t = v.textStorage, r.location > 0, r.location < t.length else { return true }
            var whole = NSRange(); if t.attribute(mentionKey, at: r.location, longestEffectiveRange: &whole, in: NSRange(location: 0, length: t.length)) != nil, r.location > whole.location, r.upperBound <= whole.upperBound { t.setAttributes(Box.plain, range: whole) }
            return true
        }
    }
    func makeCoordinator() -> C { C(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let v = V(frame: .zero), s = NSScrollView(); v.delegate = context.coordinator; v.isRichText = true; v.allowsUndo = true; v.drawsBackground = false; v.insertionPointColor = Theme.text; v.typingAttributes = Box.plain
        v.textContainerInset = NSSize(width: 1, height: 6); v.isVerticallyResizable = true; v.isHorizontallyResizable = false; v.autoresizingMask = [.width]; v.textContainer?.widthTracksTextView = true
        v.isAutomaticQuoteSubstitutionEnabled = false; v.isAutomaticDashSubstitutionEnabled = false; v.setAccessibilityLabel("Message to Claude"); v.usesFontPanel = false; v.importsGraphics = false
        v.picture = { [chat] in chat.attach($0, "a picture the person pasted") }; v.file = { [chat] in chat.attach($0) }
        s.documentView = v; s.drawsBackground = false; s.hasVerticalScroller = true; s.autohidesScrollers = true; s.scrollerStyle = .overlay
        box.view = v; v.textStorage?.setAttributedString(chat.draft)
        let c = context.coordinator
        c.watch = [chat.insert.addObserver(forName: Chat.mention, object: nil, queue: nil) { n in MainActor.assumeIsolated { if let m = n.object as? MentionBox { c.p.box.put(m.c, replacing: false) } } },
                   chat.insert.addObserver(forName: Chat.fill, object: nil, queue: nil) { n in MainActor.assumeIsolated { c.p.box.fill(n.object as? String ?? "") } }]
        DispatchQueue.main.async { c.p.box.changed(c.p.model) }
        return s
    }
    func updateNSView(_ s: NSScrollView, context: Context) { context.coordinator.p = self }
    static func dismantleNSView(_ s: NSScrollView, coordinator c: C) { c.watch.forEach(c.p.chat.insert.removeObserver) }
}

/// Draw on a snapshot to show what you mean.
private struct MarkSheet: View {
    let shot: ChatMessage.Shot, chat: Chat
    @Environment(\.dismiss) private var dismiss
    @ViewState private var lines: [[CGPoint]] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Draw what you mean").font(.system(size: 17, weight: .semibold))
            if let i = NSImage(data: shot.jpeg), i.size.height > 0 {
                let a = i.size.width / i.size.height, w = min(800, 460 * a)
                Pad(picture: i, lines: $lines).frame(width: w, height: w / a).clipShape(RoundedRectangle(cornerRadius: 8))
            }
            HStack { Button("Take back a line") { _ = lines.popLast() }.disabled(lines.isEmpty); Spacer(); Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction); Button("Done") { chat.finishMarks(shot, lines); dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding(22)
    }
}

/// The picture, taking red lines from the mouse or trackpad.
struct Pad: NSViewRepresentable {
    let picture: NSImage
    @Binding var lines: [[CGPoint]]
    final class V: NSView {
        var picture: NSImage?, drew: (([[CGPoint]]) -> Void)?
        var lines: [[CGPoint]] = [] { didSet { needsDisplay = true } }
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
        private func at(_ e: NSEvent) -> CGPoint { let p = convert(e.locationInWindow, from: nil); return CGPoint(x: min(max(p.x / bounds.width, 0), 1), y: min(max(p.y / bounds.height, 0), 1)) }
        override func mouseDown(with e: NSEvent) { lines.append([at(e)]) }
        override func mouseDragged(with e: NSEvent) { if !lines.isEmpty { lines[lines.count - 1].append(at(e)) } }
        override func mouseUp(with e: NSEvent) { drew?(lines) }
        override func draw(_ r: NSRect) {
            picture?.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSColor(srgbRed: 1, green: 0.15, blue: 0.1, alpha: 1).setStroke()
            for l in lines {
                guard let a = l.first else { continue }; let b = NSBezierPath(); b.lineWidth = max(bounds.width, bounds.height) / 200; b.lineCapStyle = .round; b.lineJoinStyle = .round
                b.move(to: CGPoint(x: a.x * bounds.width, y: a.y * bounds.height)); for p in l.count == 1 ? [a] : Array(l.dropFirst()) { b.line(to: CGPoint(x: p.x * bounds.width + (l.count == 1 ? 0.1 : 0), y: p.y * bounds.height)) }; b.stroke()
            }
        }
    }
    func makeNSView(context: Context) -> V { let v = V(); v.picture = picture; v.setAccessibilityElement(true); v.setAccessibilityRole(.image); v.setAccessibilityLabel("Picture to draw on"); updateNSView(v, context: context); return v }
    func updateNSView(_ v: V, context: Context) { v.drew = { lines = $0 }; if v.lines != lines { v.lines = lines } }
}
