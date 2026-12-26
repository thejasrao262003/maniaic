import SwiftUI
import Combine
import DirectorCore

/// The transcript. Kept lines carry their time in the cut; lines left out are dimmed, with the reason underneath.
struct ScriptView: NSViewRepresentable {
    @ObservedObject var model: AppModel
    func makeNSView(context: Context) -> NSScrollView {
        let s = NSScrollView(); s.hasVerticalScroller = true; s.drawsBackground = true; s.scrollerStyle = .overlay; s.automaticallyAdjustsContentInsets = false
        let v = ScriptTextView.make(model)
        s.documentView = v
        return s
    }
    func updateNSView(_ s: NSScrollView, context: Context) { (s.documentView as? ScriptTextView)?.refresh(); (s.documentView as? ScriptTextView)?.reveal(); s.backgroundColor = Theme.card }
}

final class ScriptTextView: NSTextView, NSTextViewDelegate {
    struct Ref: Hashable { let clip: UUID; let word: Int }
    private weak var model: AppModel!
    private var ticks: AnyCancellable?
    private var ranges: [Ref: NSRange] = [:]
    private var kept: [Ref: Bool] = [:]
    private var shown: (Cut, [Sentence])?
    private var lit: NSRange?
    private var names = 0
    private static let refKey = NSAttributedString.Key("director.word")
    private static let margin = 62.0

    static func make(_ m: AppModel) -> ScriptTextView {
        // TextKit 1, because the margin line needs per-line geometry.
        let st = NSTextStorage(), lm = NSLayoutManager(), tc = NSTextContainer(size: NSSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
        st.addLayoutManager(lm); lm.addTextContainer(tc); tc.widthTracksTextView = false; tc.lineFragmentPadding = 0
        let v = ScriptTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 100), textContainer: tc)
        v.model = m; v.delegate = v
        v.isEditable = false; v.isSelectable = true; v.isVerticallyResizable = true; v.autoresizingMask = [.width]
        v.minSize = .zero; v.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        v.textContainerInset = NSSize(width: Self.margin, height: 18)
        v.linkTextAttributes = [.cursor: NSCursor.pointingHand]
        v.selectedTextAttributes = [.backgroundColor: NSColor(hex: 0x3D6E8C), .foregroundColor: Theme.text]
        v.setAccessibilityLabel("Script")
        v.ticks = m.clock.$time.sink { [weak v] t in MainActor.assumeIsolated { v?.light(t) } }
        return v
    }
    override func setFrameSize(_ s: NSSize) {
        super.setFrameSize(s)
        // Wide gutter for times on the left, a normal margin on the right.
        let w = CGFloat(max(80, Double(s.width) - Self.margin - 22))
        if textContainer?.size.width != w { textContainer?.size = NSSize(width: w, height: .greatestFiniteMagnitude) }
    }
    override var textContainerOrigin: NSPoint { NSPoint(x: Self.margin, y: 18) }

    func refresh() {
        guard let cut = model.openCut else { string = ""; ranges = [:]; kept = [:]; shown = nil; return }
        if let s = shown, s.0.plays(like: cut), s.0.removals == cut.removals, s.0.id == cut.id, s.1 == model.sentences, names == model.project.speakerKey { return }
        let sameCut = shown?.0.id == cut.id
        shown = (cut, model.sentences); names = model.project.speakerKey
        backgroundColor = Theme.card
        let place = enclosingScrollView?.contentView.bounds.origin
        build(cut)
        if sameCut, let place { layoutManager?.ensureLayout(for: textContainer!); enclosingScrollView?.contentView.scroll(to: place) } else { scroll(.zero) }
        lit = nil; light(model.clock.time); needsDisplay = true
    }

    private var revealed: Project.Match?
    func reveal() {
        guard let m = model.reveal, m != revealed, let a = ranges[Ref(clip: m.clip, word: m.words.lowerBound)], let b = ranges[Ref(clip: m.clip, word: m.words.upperBound - 1)] else { return }
        revealed = m; let r = NSUnionRange(a, b); setSelectedRange(r); scrollRangeToVisible(r)
    }

    private func build(_ cut: Cut) {
        let out = NSMutableAttributedString(); ranges = [:]; kept = [:]
        let line = NSMutableParagraphStyle(); line.lineSpacing = 5; line.paragraphSpacing = 12; line.lineBreakMode = .byWordWrapping
        let close = line.mutableCopy() as! NSMutableParagraphStyle; close.paragraphSpacing = 3
        let noteStyle = NSMutableParagraphStyle(); noteStyle.paragraphSpacing = 16; noteStyle.lineSpacing = 5
        let font = NSFont.systemFont(ofSize: 15)
        var notesLeft = cut.removals.filter { $0.kind != .pause && cut.isOut($0) }
        let clips = model.project.clips.filter { !$0.extra }
        for clip in clips {
            if clips.count > 1 {
                let h = NSMutableParagraphStyle(); h.paragraphSpacing = 8; h.paragraphSpacingBefore = 12
                out.append(NSAttributedString(string: clip.name + "\n", attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: Theme.second, .paragraphStyle: h]))
                if clip.words.isEmpty { out.append(NSAttributedString(string: "No speech in this clip.\n", attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: Theme.faint, .paragraphStyle: h])) }
            }
            let own = cut.segments.filter { $0.source == clip.id }.map(\.span)
            var speaker: String?
            for s in model.sentences where s.source == clip.id {
                if let who = clip.words[s.words.lowerBound].speaker, who != speaker { speaker = who; out.append(NSAttributedString(string: who + "\n", attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: Theme.wave, .paragraphStyle: close])) }
                let from = out.length
                for w in s.words {
                    let word = clip.words[w], ref = Ref(clip: clip.id, word: w), isIn = own.contains { $0.contains(word.span.mid) }
                    var a: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: line, .foregroundColor: isIn ? Theme.text : Theme.faint, Self.refKey: ref]
                    if !isIn { a[.strikethroughStyle] = NSUnderlineStyle.single.rawValue; a[.strikethroughColor] = Theme.faint.withAlphaComponent(0.8) }
                    ranges[ref] = NSRange(location: out.length, length: (word.text as NSString).length); kept[ref] = isIn
                    let joined = w + 1 < s.words.upperBound
                    out.append(NSAttributedString(string: word.text, attributes: a))
                    if joined {
                        if isIn || !own.contains(where: { $0.contains(clip.words[w + 1].span.mid) }) { out.append(NSAttributedString(string: " ", attributes: a)) }
                        else { a[.strikethroughStyle] = nil; out.append(NSAttributedString(string: " ", attributes: a)) }
                    }
                }
                let here = notesLeft.filter { r in r.source == s.source && s.words.contains { r.span.contains(clip.words[$0].span.mid) } }
                notesLeft.removeAll { here.contains($0) }
                out.append(NSAttributedString(string: "\n", attributes: [.font: font, .paragraphStyle: line]))
                if !here.isEmpty { out.addAttribute(.paragraphStyle, value: close, range: NSRange(location: from, length: out.length - from)) }
                // Several ums in one line share a note.
                let ums = here.filter { $0.kind == .filler }
                if let f = ums.first { out.append(note(f, count: ums.count, noteStyle)) }
                for r in here where r.kind != .filler { out.append(note(r, count: 1, noteStyle)) }
            }
        }
        textStorage?.setAttributedString(out)
    }

    private func note(_ r: Removal, count: Int, _ st: NSParagraphStyle) -> NSAttributedString {
        let f = NSFont.systemFont(ofSize: 12), out = NSMutableAttributedString()
        func add(_ s: String, _ c: NSColor, _ fo: NSFont? = nil, link: String? = nil) {
            var a: [NSAttributedString.Key: Any] = [.font: fo ?? f, .foregroundColor: c, .paragraphStyle: st]
            if let link { a[.link] = URL(string: "director:\(link)/\(r.id.uuidString)") }
            out.append(NSAttributedString(string: s, attributes: a))
        }
        let asks = r.risk != nil && !r.approved
        if asks { add("Check this. ", Theme.accent, .systemFont(ofSize: 12, weight: .semibold)); add(r.risk! + " ", Theme.second) }
        add(count > 1 ? "\(count) small words out" : r.reason, Theme.second)
        add("   ", Theme.second)
        if asks { add("Keep\u{a0}it\u{a0}out", Theme.wave, link: "approve"); add("   ", Theme.second) }
        add("Put\u{a0}back", Theme.wave, link: count > 1 ? "backAll" : "back")
        if r.kind != .filler { add("   ", Theme.second); add("Play", Theme.wave, link: "hear") }
        if r.usedInstead != nil { add("   ", Theme.second); add("Use\u{a0}this\u{a0}take", Theme.wave, link: "take") }
        add("\n", Theme.second)
        return out
    }

    func textView(_ v: NSTextView, clickedOnLink link: Any, at i: Int) -> Bool {
        guard let u = link as? URL, let cut = model.openCut else { return false }
        let p = u.absoluteString.dropFirst("director:".count).split(separator: "/")
        guard p.count == 2, let r = cut.removals.first(where: { $0.id.uuidString == p[1] }) else { return false }
        switch p[0] {
        case "approve": model.approve(r)
        case "hear": model.audition(r.source, r.span)
        case "take": model.useThisTake(r)
        case "backAll":
            guard let s = model.sentences.first(where: { $0.source == r.source && $0.span.start - 0.5 <= r.span.mid && r.span.mid <= $0.span.end + 0.5 }) else { model.putBack(r); break }
            let rate = model.project.rate, all = cut.removals.filter { $0.kind == .filler && $0.source == r.source && $0.span.overlap(s.span) > 0 }
            model.edit("Put back") { c in for x in all { c.restore(source: x.source, span: x.span, rate: rate) }; c.removals.removeAll { x in all.contains { $0.id == x.id } } }
        default: model.putBack(r)
        }
        return true
    }

    // MARK: Selection and playhead

    func selectedWords() -> (clip: UUID, words: Range<Int>, anyKept: Bool)? {
        let r = selectedRange(); guard r.length > 0, let st = textStorage else { return nil }
        var refs: [Ref] = []
        st.enumerateAttribute(Self.refKey, in: r) { v, _, _ in if let v = v as? Ref { refs.append(v) } }
        guard let f = refs.first else { return nil }
        let same = refs.filter { $0.clip == f.clip }.map(\.word)
        return (f.clip, same.min()!..<(same.max()! + 1), refs.contains { kept[$0] == true })
    }
    func cutSelection() { if let s = selectedWords() { setSelectedRange(NSRange(location: selectedRange().location, length: 0)); s.anyKept ? model.cutWords(s.clip, s.words) : model.putBackWords(s.clip, s.words) } }

    override func keyDown(with e: NSEvent) { if [51, 117].contains(e.keyCode) { cutSelection() } else { super.keyDown(with: e) } }

    override func mouseDown(with e: NSEvent) {
        super.mouseDown(with: e)   // returns after the drag ends
        guard selectedRange().length == 0, let lm = layoutManager, let tc = textContainer, let st = textStorage, st.length > 0 else { return }
        var p = convert(e.locationInWindow, from: nil); p.x -= textContainerOrigin.x; p.y -= textContainerOrigin.y
        let i = lm.characterIndex(for: p, in: tc, fractionOfDistanceBetweenInsertionPoints: nil)
        guard i < st.length, let ref = st.attribute(Self.refKey, at: i, effectiveRange: nil) as? Ref, let w = model.project.clip(ref.clip)?.words[ref.word],
              let t = model.openCut?.timelineTime(source: ref.clip, at: w.span.mid) else { return }
        model.seek(max(0, t - (w.end - w.start) / 2))
    }

    override func menu(for e: NSEvent) -> NSMenu? {
        let m = NSMenu()
        guard let s = selectedWords() else { return nil }
        let i = NSMenuItem(title: s.anyKept ? "Cut these words" : "Put these words back", action: #selector(menuCut), keyEquivalent: ""); i.target = self; m.addItem(i)
        let f = NSMenuItem(title: "Correct spelling…", action: #selector(menuCorrect), keyEquivalent: ""); f.target = self; m.addItem(f)
        let h = NSMenuItem(title: "Make a short from these lines", action: #selector(menuShort), keyEquivalent: ""); h.target = self; m.addItem(h)
        let who = NSMenu()
        for n in model.project.speakers { who.addItem(Pick(n) { [weak model] in model?.setSpeaker(n, s.clip, s.words) }) }
        if !model.project.speakers.isEmpty { who.addItem(.separator()) }
        who.addItem(Pick("New name…") { [weak self] in self?.askName(s.clip, s.words) })
        if model.project.clip(s.clip)?.words[s.words].contains(where: { $0.speaker != nil }) == true { who.addItem(Pick("No name") { [weak model] in model?.setSpeaker(nil, s.clip, s.words) }) }
        let w = NSMenuItem(title: "Who's speaking", action: nil, keyEquivalent: ""); w.submenu = who; m.addItem(w)
        let others = model.project.cuts.filter { $0.id != model.cutID && $0.kind != .short && $0.kind != .nest }
        if !others.isEmpty { let u = NSMenu(); for c in others { u.addItem(Pick(c.title) { [weak model] in model?.adopt(s.clip, s.words, from: c) }) }; let x = NSMenuItem(title: "Use these lines as cut in", action: nil, keyEquivalent: ""); x.submenu = u; m.addItem(x) }
        m.addItem(.separator())
        m.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: ""))
        return m
    }
    private final class Pick: NSMenuItem {
        let f: () -> Void
        init(_ t: String, _ f: @escaping () -> Void) { self.f = f; super.init(title: t, action: #selector(go), keyEquivalent: ""); target = self }
        required init(coder: NSCoder) { fatalError() }
        @objc func go() { f() }
    }
    private func askName(_ clip: UUID, _ words: Range<Int>) {
        let a = NSAlert(), f = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24)); a.messageText = "Who's speaking?"; a.informativeText = "The name shows in the script, and can go on screen as a name tag from the Text tab."; a.accessoryView = f; a.addButton(withTitle: "Name"); a.addButton(withTitle: "Cancel"); a.window.initialFirstResponder = f
        if a.runModal() == .alertFirstButtonReturn, !f.stringValue.trimmingCharacters(in: .whitespaces).isEmpty { model.setSpeaker(f.stringValue, clip, words) }
    }
    @objc private func menuCut() { cutSelection() }
    @objc private func menuCorrect() { guard let s = selectedWords(), let c = model.project.clip(s.clip) else { return }; model.correcting = .init(clip: s.clip, words: s.words, text: c.words[s.words].map(\.text).joined(separator: " ")) }
    @objc private func menuShort() { if let s = selectedWords() { model.makeShort(s.clip, s.words) } }

    private func light(_ t: Double) {
        guard let cut = model.openCut, let lm = layoutManager else { return }
        var now: NSRange?
        if let (i, st) = cut.locate(t), let c = model.project.clip(cut.segments[i].source), let w = c.words.lastIndex(where: { $0.start <= st + 0.02 }) { now = ranges[Ref(clip: c.id, word: w)] }
        guard now != lit else { return }
        if let l = lit, NSMaxRange(l) <= (textStorage?.length ?? 0) { lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: l) }
        lit = now
        guard let now else { return }
        lm.addTemporaryAttribute(.backgroundColor, value: Theme.accent.withAlphaComponent(0.28), forCharacterRange: now)
        if model.playing, let tc = textContainer {
            var r = lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: now, actualCharacterRange: nil), in: tc); r.origin.y += 18
            if !visibleRect.insetBy(dx: 0, dy: 40).intersects(r) { scrollToVisible(r.insetBy(dx: 0, dy: -120)) }
        }
    }

    // MARK: Times in the margin

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let cut = model.openCut, let lm = layoutManager, let tc = textContainer, let st = textStorage, st.length > 0 else { return }
        for s in model.sentences {
            guard let r = ranges[Ref(clip: s.source, word: s.words.lowerBound)], NSMaxRange(r) <= st.length else { continue }
            let g = lm.glyphIndexForCharacter(at: r.location), box = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil), y = box.minY + 18
            if y > rect.maxY { break }
            guard y > rect.minY - 40, tc.size.width > 0, let w = s.words.first(where: { kept[Ref(clip: s.source, word: $0)] == true }), let c = model.project.clip(s.source),
                  let t = cut.timelineTime(source: s.source, at: c.words[w].span.mid) else { continue }
            NSAttributedString(string: clock(t), attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular), .foregroundColor: Theme.faint]).draw(at: NSPoint(x: 20, y: y + 3))
        }
    }
}

extension Project { /// Changes when anyone's name does.
    var speakerKey: Int { var h = Hasher(); for c in clips { for (i, w) in c.words.enumerated() where w.speaker != nil { h.combine(i); h.combine(w.speaker) } }; return h.finalize() } }
