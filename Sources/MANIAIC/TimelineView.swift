import SwiftUI
import Combine
import ManiaicCore

struct TimelineView: NSViewRepresentable {
    @ObservedObject var model: AppModel
    @ObservedObject var thumbs: ThumbStore
    func makeNSView(context: Context) -> TimelineNSView { TimelineNSView(model: model) }
    func updateNSView(_ v: TimelineNSView, context: Context) { v.refresh() }
}

/// Overlays above, the main track in the middle, sound below. Drawn by hand so long recordings stay smooth: only what is on screen is painted.
final class TimelineNSView: NSView {
    private let model: AppModel
    private var offset = 0.0, lift = 0.0
    private var cut: Cut?
    private var drag: Drag?
    private var ticks: AnyCancellable?
    private let head = CALayer(), knob = CALayer(), hover = CALayer(), tip = CATextLayer()
    private var lastCut: UUID?
    private var guide: Double?
    private var dropAt: (time: Double, lane: Int, sound: Bool)?

    private enum Drag {
        case scrub
        case fine(UUID, Fine, from: Cut, grab: Double)
        case trim(UUID, Cut.Edge, from: Cut, grab: Double)
        case press(UUID, NSPoint)
        case move(UUID, slot: Int, x: Double)
        case item(UUID, from: Cut, grab: NSPoint)
        case box(NSPoint, NSPoint, Set<UUID>)
        case mark(start: Bool)
        case key(UUID, from: Cut, was: Double)
        case marker(UUID, from: Cut, grab: Double)
        /// A caption being moved, or one of its ends.
        case caption(UUID, Cut.Edge?, was: Subtitle, room: ClosedRange<Double>, grab: Double)
    }

    /// Edits that leave the cut the same length.
    private enum Fine: String { case roll = "Move the join", slip = "Slip", slide = "Slide" }
    /// Track names, eyes and locks, down the left side.
    static let side = 88.0
    private let ruler = 24.0, pad = TimelineNSView.side + 10, gap = 2.0, up = 30.0, down = 36.0
    /// Captions sit above everything, as they do in the picture.
    private var subs: Double { cut?.captions.on == true ? 28 : 0 }
    private var lines: [Subtitle] = []
    private var linesOf: (Cut, Int)?
    /// Says where music goes, until there is some.
    private var invites: Bool { under == 0 && cut?.segments.isEmpty == false }
    private var over: Int { max(cut?.items.filter { !$0.isSound }.map(\.lane).max() ?? 0, dropAt.map { $0.sound ? 0 : $0.lane } ?? 0) }
    private var under: Int { max(cut?.items.filter(\.isSound).map(\.lane).max() ?? 0, dropAt.map { $0.sound ? $0.lane : 0 } ?? 0) }
    private var rowHeight: Double { max(74, bounds.height - ruler - 22 - subs - (invites ? 24 : 0) - Double(over) * up - Double(under) * down) }
    private var content: Double { ruler + 22 + subs + (invites ? 24 : 0) + Double(over) * up + rowHeight + Double(under) * down }
    private var row: CGRect { CGRect(x: 0, y: ruler + 8 + subs + Double(over) * up - lift, width: bounds.width, height: rowHeight) }
    private var subRow: CGRect { CGRect(x: 0, y: ruler + 8 - lift, width: bounds.width, height: 24) }
    private var inviteRow: CGRect { CGRect(x: 0, y: row.maxY + 4, width: bounds.width, height: 22) }
    private func rect(_ s: Subtitle) -> CGRect { CGRect(x: x(s.start), y: subRow.minY, width: max(3, (s.end - s.start) * scale), height: subRow.height) }
    /// How much of the main track shows sound.
    private var waveHeight: Double { min(44, row.height * 0.3) }
    private func lane(_ i: Item) -> CGRect { laneRect(i.lane, i.isSound) }
    private func laneRect(_ n: Int, _ sound: Bool) -> CGRect {
        sound ? CGRect(x: 0, y: row.maxY + 4 + Double(n - 1) * down, width: bounds.width, height: down - 4) : CGRect(x: 0, y: row.minY - Double(n) * up, width: bounds.width, height: up - 4)
    }

    init(model: AppModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true; layer?.masksToBounds = true
        head.zPosition = 10
        knob.cornerRadius = 3; head.addSublayer(knob)
        head.actions = ["position": NSNull(), "bounds": NSNull(), "hidden": NSNull()]; knob.actions = head.actions
        layer?.addSublayer(head)
        hover.zPosition = 9; hover.isHidden = true
        tip.cornerRadius = 4; tip.fontSize = 10; tip.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium); tip.alignmentMode = .center; tip.zPosition = 11; tip.isHidden = true
        for l in [hover, tip] { l.actions = ["position": NSNull(), "bounds": NSNull(), "hidden": NSNull(), "contents": NSNull()]; layer?.addSublayer(l) }
        ticks = model.clock.$time.sink { [weak self] t in MainActor.assumeIsolated { self?.placeHead(t, follow: true) } }
        registerForDraggedTypes([.string, .fileURL])
        paint()
        setAccessibilityRole(.group); setAccessibilityLabel("Timeline")
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var span: Double { max(cut?.fullDuration ?? 1, cut?.items.map(\.end).max() ?? 0, 1) }
    private var fit: Double { max(0.5, (bounds.width - pad - 16) / span) }
    /// Held while dragging, or the timeline would rescale and slide the edge away from the mouse.
    private var held: Double?
    var scale: Double { held ?? (model.zoom <= 0 ? fit : max(fit, model.zoom)) }
    func x(_ t: Double) -> Double { pad + t * scale - offset }
    private func t(_ x: Double) -> Double { (x - pad + offset) / scale }
    /// Middle of a lane, for tests.
    func y(item: Item?) -> Double { item.map { lane($0).midY } ?? row.midY }

    /// Where a time is on a track: 0 is the main one, above it 1, 2…, sound -1, -2…; nil is the ruler.
    func spot(_ t: Double, _ track: Int?) -> NSPoint { NSPoint(x: x(t), y: track.map { $0 == 0 ? row.midY : laneRect(abs($0), $0 < 0).midY } ?? ruler / 2) }

    private var midDrag: Bool { switch drag { case .trim, .item, .fine, .key, .marker, .caption: true; default: false } }
    func refresh() {
        if !midDrag {
            cut = model.cut
            // Finding the lines reads every word, so only when something that shapes them has changed.
            if let cut, cut.captions.on { if linesOf.map({ $0.0.captions == cut.captions && $0.0.plays(like: cut) && $0.0.id == cut.id && $0.1 == model.project.speakerKey }) != true { lines = model.captionLines; linesOf = (cut, model.project.speakerKey) } } else { lines = []; linesOf = nil }
        }
        if lastCut != model.cutID { lastCut = model.cutID; offset = 0; lift = 0 }
        clampOffset(); needsDisplay = true
        placeHead(model.clock.time, follow: false)
        window?.invalidateCursorRects(for: self)
        var kids: [NSAccessibilityElement] = []
        func kid(_ label: String, _ r: CGRect) { let e = NSAccessibilityElement(); e.setAccessibilityRole(.button); e.setAccessibilityParent(self); e.setAccessibilityLabel(label); e.setAccessibilityFrameInParentSpace(NSRect(x: r.minX, y: bounds.height - r.maxY, width: r.width, height: r.height)); kids.append(e) }
        for p in cut?.placed ?? [] { kid("Clip \(p.index + 1), \(clock(p.segment.length, tenths: true)) long. \(words(p.segment).prefix(80))", rect(p)) }
        for i in cut?.items ?? [] { kid("\(name(i)), at \(clock(i.at, tenths: true)), \(clock(i.length, tenths: true)) long", rect(i)) }
        for l in lines { kid("Caption, \(clock(l.start, tenths: true)). \(l.text)", rect(l)) }
        setAccessibilityChildren(kids)
    }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); refresh() }

    private func rect(_ p: Cut.Placed) -> CGRect { CGRect(x: x(p.at), y: row.minY, width: p.segment.length * scale, height: row.height) }
    /// The part of a main clip that shows its picture.
    private func picture(_ p: Cut.Placed) -> CGRect { var r = rect(p); if mainSound, mainPicture { r.size.height -= waveHeight + 3 }; return r }
    private func rect(_ i: Item) -> CGRect { let l = lane(i); return CGRect(x: x(i.at), y: l.minY, width: max(3, i.length * scale), height: l.height) }

    private func clampOffset() { offset = min(max(0, offset), max(0, span * scale + pad + 16 - bounds.width)); lift = min(max(0, lift), max(0, content - bounds.height)) }
    private func placeHead(_ time: Double, follow: Bool) {
        if follow, model.playing, scale > fit {
            let px = x(time)
            if px > bounds.width - 40 || px < Self.side { offset += px - pad - 40; clampOffset(); needsDisplay = true }
        }
        head.isHidden = cut == nil || (cut!.segments.isEmpty && cut!.items.isEmpty) || x(time) < Self.side
        head.frame = CGRect(x: x(time) - 0.75, y: 6, width: 1.5, height: bounds.height - 12)
        knob.frame = CGRect(x: -4.25, y: 0, width: 10, height: 12)
    }

    private func words(_ s: Segment) -> String {
        guard let c = model.project.clip(s.source) else { return "" }
        if s.freeze > 0 { return "Still frame" }
        let w = c.words.filter { s.span.contains($0.span.mid) }
        return w.isEmpty ? c.name : w.prefix(40).map(\.text).joined(separator: " ")
    }
    private func name(_ i: Item) -> String { i.kind == .adjust ? "Adjustment" : i.graphic?.name ?? i.title.map { $0.text.replacingOccurrences(of: "\n", with: ", ") } ?? i.source.flatMap(model.project.clip)?.name ?? "Missing" }

    // MARK: Drawing

    /// Layers don't follow the light and dark look by themselves.
    private func paint() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            head.backgroundColor = Theme.accent.cgColor; knob.backgroundColor = Theme.accent.cgColor; hover.backgroundColor = Theme.text.withAlphaComponent(0.28).cgColor
            tip.backgroundColor = Theme.hover.cgColor; tip.foregroundColor = Theme.text.cgColor
        }
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); paint(); needsDisplay = true }
    override func draw(_ dirty: NSRect) {
        guard let g = NSGraphicsContext.current?.cgContext else { return }
        g.setFillColor(Theme.card.cgColor); g.fill(bounds)
        guard let cut, !cut.segments.isEmpty || !cut.items.isEmpty else {
            let s = NSAttributedString(string: cut == nil ? "Clips appear here once you add footage." : cut?.kind == .own ? "This timeline is empty. Drag footage here from Media, or put lines in from the script." : "This cut is empty. Put lines back from the script, or press ⌘Z.", attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: Theme.faint])
            s.draw(at: NSPoint(x: pad, y: bounds.midY - 8)); return
        }
        for n in stride(from: 1, through: over, by: 1) { stripe(laneRect(n, false), g) }
        for n in stride(from: 1, through: under, by: 1) { stripe(laneRect(n, true), g) }
        for p in cut.placed {
            let r = rect(p)
            guard r.maxX > -2, r.minX < bounds.width + 2 else { continue }
            var ghost = false; if case .move(let id, _, _) = drag, id == p.segment.id { ghost = true }
            drawClip(p.segment, in: r.insetBy(dx: min(gap / 2, r.width / 4), dy: 0), ghost: ghost, g)
        }
        for p in cut.placed where cut.lead(p.index) != 0 { early(cut.lead(p.index), x(p.at), g) }
        for p in cut.placed { if let tr = p.segment.transition, p.index > 0 || tr.kind != .black { transition(tr, x(p.at), g) } }
        for l in lines { let r = rect(l); if r.maxX > -2, r.minX < bounds.width + 2 { drawCaption(l, in: r.insetBy(dx: min(1, r.width / 4), dy: 0), g) } }
        if invites { NSAttributedString(string: "Drop music or a sound here, or choose one in Audio", attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: Theme.faint]).draw(at: NSPoint(x: pad + 2, y: inviteRow.minY + 4)) }
        for i in cut.items { let r = rect(i); if r.maxX > -2, r.minX < bounds.width + 2 { drawItem(i, in: r.insetBy(dx: min(1, r.width / 4), dy: 0), g) } }
        if let a = cut.tracks["main"], a.hidden || a.locked { shade(CGRect(x: 0, y: row.minY, width: bounds.width, height: row.height), a, g) }
        for (n, sound) in lanes { if let a = cut.tracks[name(n, sound)] { shade(laneRect(n, sound), a, g) } }
        for n in cut.notes where cut.reviewIsCurrent { marker(x(n.time), Theme.accent, g) }
        g.setFillColor(Theme.card.cgColor); g.fill(CGRect(x: 0, y: 0, width: bounds.width, height: ruler + 2))
        drawRuler(cut)
        range(g)
        for m in cut.markers { flag(x(m.time), m.text, m.color.map { let c = RGBA($0); return NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1) } ?? Theme.wave, g) }
        if case .move(_, let slot, _) = drag {
            let sx = slot < cut.segments.count ? x(cut.placed[slot].at) : x(cut.duration)
            g.setFillColor(Theme.accent.cgColor); g.fill(CGRect(x: sx - 2, y: row.minY - 4, width: 4, height: row.height + 8))
        }
        if let guide { g.setFillColor(Theme.text.withAlphaComponent(0.7).cgColor); g.fill(CGRect(x: x(guide) - 0.5, y: ruler, width: 1, height: bounds.height)) }
        if let d = dropAt { g.setFillColor(Theme.accent.withAlphaComponent(0.35).cgColor); let l = laneRect(d.lane, d.sound); g.fill(CGRect(x: x(d.time), y: l.minY, width: 90, height: l.height)) }
        headers(cut, g)
        if case .box(let a, let b, _) = drag { let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)); g.setFillColor(Theme.text.withAlphaComponent(0.1).cgColor); g.fill(r); g.setStrokeColor(Theme.text.withAlphaComponent(0.5).cgColor); g.stroke(r, width: 1) }
    }

    // MARK: Tracks and marks

    /// Every overlay and sound lane in use.
    private var lanes: [(Int, Bool)] { stride(from: 1, through: over, by: 1).map { ($0, false) } + stride(from: 1, through: under, by: 1).map { ($0, true) } }
    private func name(_ n: Int, _ sound: Bool) -> String { n == 0 ? "main" : "\(sound ? "sound" : "overlay") \(n)" }
    /// The eye or speaker, and the lock, of one track.
    private func buttons(_ n: Int, _ sound: Bool) -> (show: CGRect, lock: CGRect) {
        let r = n == 0 ? row : laneRect(n, sound), y = n == 0 ? r.minY + 14 : r.midY
        return (CGRect(x: 40, y: y - 9, width: 20, height: 18), CGRect(x: 62, y: y - 9, width: 20, height: 18))
    }
    /// The speaker beside the main track's own sound.
    private var voiceButton: CGRect { CGRect(x: 40, y: row.maxY - waveHeight / 2 - 9, width: 20, height: 18) }
    private var mainSound: Bool { cut?.segments.contains { model.project.clip($0.source)?.hasAudio == true } == true }
    private var mainPicture: Bool { cut?.segments.contains { model.project.clip($0.source)?.hasVideo == true } == true }
    /// For tests.
    func button(_ track: Int, lock: Bool) -> NSPoint { let b = buttons(abs(track), track < 0), r = lock ? b.lock : b.show; return NSPoint(x: r.midX, y: r.midY) }
    /// Where a keyframe's diamond is, for tests.
    func key(_ id: UUID, _ t: Double) -> NSPoint? { let r = cut?.placed.first { $0.segment.id == id }.map(picture) ?? cut?.items.first { $0.id == id }.map(rect); return r.map { NSPoint(x: $0.minX + t * scale, y: $0.maxY - 6) } }
    private func shade(_ r: CGRect, _ a: Track, _ g: CGContext) {
        if a.hidden { g.setFillColor(Theme.card.withAlphaComponent(0.65).cgColor); g.fill(r) }
        guard a.locked else { return }
        g.saveGState(); g.clip(to: r); g.setStrokeColor(NSColor(white: 1, alpha: 0.09).cgColor); g.setLineWidth(2)
        for k in stride(from: r.minX - r.height, to: r.maxX, by: 9) { g.move(to: CGPoint(x: k, y: r.maxY)); g.addLine(to: CGPoint(x: k + r.height, y: r.minY)) }
        g.strokePath(); g.restoreGState()
    }
    private func headers(_ cut: Cut, _ g: CGContext) {
        g.setFillColor(Theme.card.cgColor); g.fill(CGRect(x: 0, y: 0, width: Self.side, height: bounds.height))
        g.setFillColor(Theme.hairline.cgColor); g.fill(CGRect(x: Self.side - 1, y: 0, width: 1, height: bounds.height))
        for (n, sound) in [(0, false)] + lanes {
            let b = buttons(n, sound), a = cut.tracks[name(n, sound)] ?? Track(); guard b.show.minY > ruler - 2 else { continue }
            let r = n == 0 ? CGRect(x: 0, y: row.minY, width: 0, height: row.height - (mainSound && mainPicture ? waveHeight + 3 : 0)) : laneRect(n, sound)
            bar(r, n == 0 ? Theme.wave : sound ? Theme.soundWave : Theme.accent, g)
            if n == 0 { icon(mainPicture ? "film" : "waveform", CGRect(x: 12, y: b.show.minY, width: 20, height: 18), Theme.second) }
            else { NSAttributedString(string: sound ? "S\(n)" : "V\(n)", attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: Theme.second]).draw(at: NSPoint(x: 14, y: b.show.midY - 7)) }
            icon(sound ? (a.hidden ? "speaker.slash.fill" : "speaker.wave.2") : (a.hidden ? "eye.slash.fill" : "eye"), b.show, a.hidden ? Theme.accent : Theme.faint)
            icon(a.locked ? "lock.fill" : "lock.open", b.lock, a.locked ? Theme.accent : Theme.faint)
        }
        if mainSound, mainPicture {
            let v = voiceButton, off = cut.mixer["voice"]?.mute == true
            bar(CGRect(x: 0, y: row.maxY - waveHeight, width: 0, height: waveHeight), Theme.soundWave, g)
            icon("waveform", CGRect(x: 12, y: v.minY, width: 20, height: 18), Theme.second); icon(off ? "speaker.slash.fill" : "speaker.wave.2", v, off ? Theme.accent : Theme.faint)
        }
        if subs > 0, subRow.minY > ruler - 4 { bar(subRow, NSColor(hex: 0x9D86DE), g); icon("captions.bubble", CGRect(x: 12, y: subRow.midY - 9, width: 20, height: 18), Theme.second); icon("eye", CGRect(x: 40, y: subRow.midY - 9, width: 20, height: 18), Theme.faint) }
        if invites { icon("music.note", CGRect(x: 12, y: inviteRow.midY - 9, width: 20, height: 18), Theme.faint) }
        g.setFillColor(Theme.card.cgColor); g.fill(CGRect(x: 0, y: 0, width: Self.side - 1, height: ruler + 2))
    }
    /// The colour of a track, down its left edge.
    private func bar(_ r: CGRect, _ c: NSColor, _ g: CGContext) { g.setFillColor(c.cgColor); g.addPath(CGPath(roundedRect: CGRect(x: 4, y: r.minY + 1, width: 3, height: max(4, r.height - 2)), cornerWidth: 1.5, cornerHeight: 1.5, transform: nil)); g.fillPath() }
    private func drawCaption(_ l: Subtitle, in r: CGRect, _ g: CGContext) {
        g.saveGState(); g.addPath(CGPath(roundedRect: r, cornerWidth: min(5, r.width / 2), cornerHeight: min(5, r.height / 2), transform: nil)); g.clip()
        g.setFillColor(Theme.caption.cgColor); g.fill(r); if r.width > 20 { text(l.text, in: r, y: r.minY + 5) }; g.restoreGState()
        if model.captionPick == l.id { outline(r, 4, g) }
    }
    private func icon(_ n: String, _ r: CGRect, _ c: NSColor) {
        guard let i = NSImage(systemSymbolName: n, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 10, weight: .medium).applying(.init(paletteColors: [c]))) else { return }
        i.draw(in: CGRect(x: r.midX - i.size.width / 2, y: r.midY - i.size.height / 2, width: i.size.width, height: i.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
    private func range(_ g: CGContext) {
        guard model.markIn != nil || model.markOut != nil, let r = model.range else { return }
        let a = x(r.start), b = x(r.end)
        g.setFillColor(Theme.accent.withAlphaComponent(0.10).cgColor); g.fill(CGRect(x: a, y: ruler, width: b - a, height: bounds.height - ruler))
        g.setFillColor(Theme.accent.withAlphaComponent(0.45).cgColor); g.fill(CGRect(x: a, y: 0, width: b - a, height: 5))
        g.setFillColor(Theme.accent.cgColor); for px in [a, b - 3] { g.fill(CGRect(x: px, y: 0, width: 3, height: ruler - 4)) }
    }
    /// The keyframe under a point, as the piece it's in and its time there.
    private func key(at p: NSPoint) -> (UUID, Double)? {
        guard let cut else { return nil }
        func near(_ l: Look, _ r: CGRect) -> Double? { abs(p.y - (r.maxY - 6)) > 7 || !r.insetBy(dx: -5, dy: 0).contains(p) ? nil : l.keyTimes.filter { abs(r.minX + $0 * scale - p.x) < 6 }.min { abs(r.minX + $0 * scale - p.x) < abs(r.minX + $1 * scale - p.x) } }
        for i in cut.items.reversed() { if let t = near(i.look, rect(i)), !cut.isLocked(i.track) { return (i.id, t) } }
        if !cut.isLocked("main") { for c in cut.placed { if let t = near(c.segment.look, picture(c)) { return (c.segment.id, t) } } }
        return nil
    }

    private func stripe(_ r: CGRect, _ g: CGContext) { g.setFillColor(Theme.text.withAlphaComponent(0.025).cgColor); g.fill(r) }
    private func marker(_ x: Double, _ c: NSColor, _ g: CGContext) {
        g.setFillColor(c.cgColor)
        g.move(to: CGPoint(x: x - 5, y: row.minY - 7)); g.addLine(to: CGPoint(x: x + 5, y: row.minY - 7)); g.addLine(to: CGPoint(x: x, y: row.minY)); g.fillPath()
    }
    private func flag(_ px: Double, _ text: String, _ c: NSColor, _ g: CGContext) {
        g.setFillColor(c.cgColor); g.fill(CGRect(x: px - 0.5, y: 8, width: 1, height: bounds.height - 8)); g.fill(CGRect(x: px, y: 8, width: 9, height: 8))
        if !text.isEmpty { NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .medium), .foregroundColor: c]).draw(at: NSPoint(x: px + 12, y: 5)) }
    }
    private func transition(_ tr: Transition, _ px: Double, _ g: CGContext) {
        let w = max(12, tr.duration * scale), r = CGRect(x: px - w / 2, y: row.minY + 22, width: w, height: 16)
        g.setFillColor(Theme.text.withAlphaComponent(0.85).cgColor); g.addPath(CGPath(roundedRect: r, cornerWidth: 4, cornerHeight: 4, transform: nil)); g.fillPath()
        g.setFillColor(Theme.base.cgColor); g.move(to: CGPoint(x: r.midX - 4, y: r.minY + 4)); g.addLine(to: CGPoint(x: r.midX + 4, y: r.maxY - 4)); g.addLine(to: CGPoint(x: r.midX + 4, y: r.minY + 4)); g.addLine(to: CGPoint(x: r.midX - 4, y: r.maxY - 4)); g.fillPath()
    }

    /// Where the sound crosses the join, when it starts earlier or later than the picture.
    private func early(_ lead: Double, _ px: Double, _ g: CGContext) {
        let w = max(3, abs(lead) * scale), r = CGRect(x: lead > 0 ? px - w : px, y: row.maxY - 9, width: w, height: 5)
        g.setFillColor(Theme.accent.cgColor); g.fill(r)
        g.move(to: CGPoint(x: px, y: row.maxY - 14)); g.addLine(to: CGPoint(x: px, y: row.maxY)); g.setStrokeColor(Theme.accent.cgColor); g.setLineWidth(1.5); g.strokePath()
    }

    private func drawRuler(_ cut: Cut) {
        let steps = [0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1800]
        let step = steps.first { $0 * scale >= 64 } ?? 3600
        var i = Int(max(0, t(0)) / step)
        let a: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular), .foregroundColor: Theme.faint]
        while Double(i) * step <= span + step, x(Double(i) * step) < bounds.width {
            let px = x(Double(i) * step)
            Theme.hairline.setFill(); NSRect(x: px, y: ruler - 7, width: 1, height: 7).fill()
            NSAttributedString(string: clock(Double(i) * step, tenths: step < 1), attributes: a).draw(at: NSPoint(x: px + (i == 0 ? 9 : 5), y: 5))
            i += 1
        }
    }

    /// Loudness of the footage under each point. `time` turns points from the left edge into seconds of footage.
    private func wave(_ clip: SourceClip, _ area: CGRect, gain: Double, _ g: CGContext, _ time: (Double) -> Double) {
        guard !clip.levels.isEmpty else { return }
        g.setFillColor(Theme.soundWave.cgColor)
        var px = max(area.minX, 0)
        while px < min(area.maxX, bounds.width) {
            let u = time(px - area.minX) * 100, w = time(px + 1 - area.minX) * 100, a = Int(min(u, w)), b = max(a + 1, Int(max(u, w)))
            if a >= 0, a < clip.levels.count {
                let v = clip.levels[a..<min(b, clip.levels.count)].max() ?? -90
                let h = max(0.5, Double(max(0, min(1, (v + Float(gain) + 54) / 48))) * (area.height - 4))
                g.fill(CGRect(x: px, y: area.maxY - 2 - h, width: 1, height: h))
            }
            px += 1
        }
    }

    private func drawClip(_ s: Segment, in r: CGRect, ghost: Bool, _ g: CGContext) {
        g.saveGState(); defer { g.restoreGState() }
        if ghost || s.off { g.setAlpha(0.35) }
        let clip = model.project.clip(s.source), seen = clip?.hasVideo == true, heard = clip?.hasAudio == true && !s.muted && s.freeze == 0
        func shape(_ r: CGRect) -> CGPath { CGPath(roundedRect: r, cornerWidth: min(6, r.width / 2), cornerHeight: min(6, r.height / 2), transform: nil) }
        // Picture above, its sound below, each in its own block.
        let waveH = heard && seen ? waveHeight : 0, top = CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height - (seen && mainSound ? waveHeight + 3 : 0)), low = CGRect(x: r.minX, y: r.maxY - waveHeight, width: r.width, height: waveHeight)
        g.saveGState()
        if waveH > 0, let clip {
            g.saveGState(); g.addPath(shape(low)); g.clip(); g.setFillColor(Theme.sound.cgColor); g.fill(low)
            g.setAlpha(cut?.mixer["voice"]?.mute == true ? 0.3 : 1); wave(clip, low, gain: s.volumeDB, g) { s.source(at: $0 / scale) }; g.restoreGState()
        } else if seen, mainSound { g.saveGState(); g.addPath(shape(low)); g.clip(); stripe(low, g); g.restoreGState() }
        g.addPath(shape(top)); g.clip()
        g.setFillColor((seen || !heard ? Theme.clip : Theme.sound).cgColor); g.fill(top)
        g.setFillColor((seen || !heard ? Theme.clipTop : NSColor(hex: 0x2C6357)).cgColor); g.fill(CGRect(x: r.minX, y: r.minY, width: r.width, height: 20))
        let label = 20.0
        let film = CGRect(x: r.minX, y: r.minY + label, width: r.width, height: max(0, top.height - label))
        if let clip, clip.hasVideo, film.height > 12, r.width > 3 {
            let w = film.height * Double(max(1, clip.width)) / Double(max(1, clip.height))
            var fx = film.minX + (max(0, ((-film.minX) / w).rounded(.down)) * w)
            while fx < min(film.maxX, bounds.width) {
                if let img = model.thumbs.image(s.source, at: s.source(at: (fx - film.minX + w / 2) / scale)) {
                    g.saveGState(); g.translateBy(x: fx, y: film.maxY); g.scaleBy(x: 1, y: -1); g.draw(img, in: CGRect(x: 0, y: 0, width: w + 0.5, height: film.height)); g.restoreGState()
                }
                fx += w
            }
        }
        if let clip, heard, !seen { wave(clip, film, gain: s.volumeDB, g) { s.source(at: $0 / scale) } }
        // First words, so a clip is recognisable without playing it
        if r.width > 26 {
            var tags: [String] = s.off ? ["Off"] : []
            if let to = s.rampTo { tags.append(String(format: "%.2g→%.2g×", s.speed, to)) } else if s.speed != 1 { tags.append(String(format: "%.3g×", s.speed)) }; if s.reversed { tags.append("◀") }; if s.muted { tags.append("Muted") }; if s.volumeDB != 0 { tags.append(String(format: "%+.0f dB", s.volumeDB)) }
            if !s.look.isPlain { tags.append("fx") }
            text((tags.isEmpty ? "" : tags.joined(separator: " ") + "  ") + words(s), in: r, y: r.minY + 3)
        }
        g.restoreGState()
        if model.selection.contains(s.id) { outline(top, 6, g); if waveH > 0 { outline(low, 6, g) } }
        keys(s.look, top, g)
    }
    private func text(_ s: String, in r: CGRect, y: Double) {
        let st = NSMutableParagraphStyle(); st.lineBreakMode = .byTruncatingTail
        let left = max(r.minX, 0) + 7
        NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: Theme.onClip, .paragraphStyle: st]).draw(in: CGRect(x: left, y: y, width: max(0, r.maxX - left - 5), height: 15))
    }
    private func outline(_ r: CGRect, _ c: Double, _ g: CGContext) {
        let i = r.insetBy(dx: 1.25, dy: 1.25); guard i.width > 0, i.height > 0 else { return }
        let c = min(c, i.width / 2, i.height / 2)
        g.addPath(CGPath(roundedRect: i, cornerWidth: c, cornerHeight: c, transform: nil).copy(strokingWithWidth: 2.5, lineCap: .butt, lineJoin: .round, miterLimit: 4)); g.setFillColor(Theme.text.cgColor); g.fillPath()
    }
    /// Little diamonds where something is animated.
    private func keys(_ l: Look, _ r: CGRect, _ g: CGContext) {
        g.setFillColor(Theme.accent.cgColor)
        for k in Set(l.keys.values.flatMap { $0.map(\.time) }) { let px = r.minX + k * scale; guard px <= r.maxX, px > -4, px < bounds.width + 4 else { continue }; let y = r.maxY - 6; g.move(to: CGPoint(x: px, y: y - 4)); g.addLine(to: CGPoint(x: px + 4, y: y)); g.addLine(to: CGPoint(x: px, y: y + 4)); g.addLine(to: CGPoint(x: px - 4, y: y)); g.fillPath() }
    }

    private func drawItem(_ i: Item, in r: CGRect, _ g: CGContext) {
        g.saveGState(); if i.off == true { g.setAlpha(0.35) }
        g.addPath(CGPath(roundedRect: r, cornerWidth: min(5, r.width / 2), cornerHeight: min(5, r.height / 2), transform: nil)); g.clip()
        g.setFillColor((i.kind == .adjust ? Theme.adjust : i.kind == .title || i.kind == .graphic ? Theme.title : i.isSound ? Theme.sound : Theme.overlay).cgColor); g.fill(r)
        if i.isSound, let c = i.source.flatMap(model.project.clip) { g.saveGState(); g.setAlpha(0.7); wave(c, r, gain: i.volumeDB, g) { i.start + $0 / scale * i.speed }; g.restoreGState() }
        // Fades, as the corners they take away
        g.setFillColor(Theme.card.withAlphaComponent(0.6).cgColor)
        if i.fadeIn > 0 { g.move(to: r.origin); g.addLine(to: CGPoint(x: r.minX + min(i.fadeIn * scale, r.width), y: r.minY)); g.addLine(to: CGPoint(x: r.minX, y: r.maxY)); g.fillPath() }
        if i.fadeOut > 0 { g.move(to: CGPoint(x: r.maxX, y: r.minY)); g.addLine(to: CGPoint(x: r.maxX - min(i.fadeOut * scale, r.width), y: r.minY)); g.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); g.fillPath() }
        var x0 = r
        if !i.isSound, i.title == nil, let s = i.source, let img = model.thumbs.image(s, at: i.start), r.width > 40 {
            let w = r.height * Double(img.width) / Double(img.height); g.saveGState(); g.translateBy(x: r.minX, y: r.maxY); g.scaleBy(x: 1, y: -1); g.draw(img, in: CGRect(x: 0, y: 0, width: w, height: r.height)); g.restoreGState(); x0 = CGRect(x: r.minX + w, y: r.minY, width: r.width - w, height: r.height)
        }
        if x0.width > 22 { text((i.off == true ? "Off  " : "") + name(i), in: x0, y: r.minY + 4) }
        g.restoreGState()
        if model.selection.contains(i.id) { outline(r, 4, g) }
        keys(i.look, r, g)
    }

    // MARK: Snapping

    /// Moves a time onto a nearby edge, marker or the playhead.
    private func snapped(_ time: Double, except: Set<UUID> = []) -> (Double, Double?) {
        guard model.snapping, !NSEvent.modifierFlags.contains(.command), let cut else { return (time, nil) }
        var spots = [0, model.clock.time, cut.duration] + cut.markers.map(\.time)
        if case .mark = drag {} else { spots += [model.markIn, model.markOut].compactMap { $0 } }
        for p in cut.placed { spots.append(p.at) }
        for i in cut.items where !except.contains(i.id) { spots += [i.at, i.end] }
        guard let n = spots.min(by: { abs($0 - time) < abs($1 - time) }), abs(n - time) * scale < 8 else { return (time, nil) }
        return (n, n)
    }

    // MARK: Mouse

    private enum Hit { case main(Cut.Placed, Cut.Edge?), item(Item, Cut.Edge?) }
    private func edge(_ p: NSPoint, _ r: CGRect) -> Cut.Edge? {
        let reach = min(7, r.width / 4); return p.x - r.minX < reach ? .head : r.maxX - p.x < reach ? .tail : nil
    }
    private func hit(_ p: NSPoint) -> Hit? {
        guard let cut, p.y > ruler, p.x >= Self.side else { return nil }
        for i in cut.items.reversed() { let r = rect(i); if r.insetBy(dx: -1, dy: 0).contains(p) { return .item(i, edge(p, r)) } }
        guard p.y >= row.minY - 4, p.y <= row.maxY + 2 else { return nil }
        let time = t(p.x)
        guard let c = cut.placed.first(where: { time >= $0.at && time < $0.end }) else {
            // Just past the last clip still grabs its end.
            if let l = cut.placed.last, abs(p.x - x(cut.duration)) < 7 { return .main(l, .tail) }
            return nil
        }
        return .main(c, edge(p, rect(c)))
    }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseExited(with e: NSEvent) { show(nil) }
    /// A thin line and the time, under the mouse.
    private func show(_ px: Double?) {
        guard let px, let cut, !cut.segments.isEmpty || !cut.items.isEmpty, px >= pad - 1, t(px) <= span + 0.01, !model.playing else { hover.isHidden = true; tip.isHidden = true; return }
        hover.isHidden = false; tip.isHidden = false; tip.contentsScale = window?.backingScaleFactor ?? 2
        hover.frame = CGRect(x: px, y: ruler - 2, width: 1, height: bounds.height - ruler - 4)
        tip.string = clock(t(px), tenths: true); tip.frame = CGRect(x: min(max(px - 24, Self.side), bounds.width - 50), y: 4, width: 48, height: 15)
    }
    /// The caption under a point, and which end of it.
    private func caption(at p: NSPoint) -> (Subtitle, Cut.Edge?)? {
        guard subs > 0, p.x >= Self.side, p.y > ruler, subRow.insetBy(dx: 0, dy: -2).contains(p) else { return nil }
        return lines.first { rect($0).contains(CGPoint(x: p.x, y: subRow.midY)) }.map { ($0, edge(p, rect($0))) }
    }
    override func mouseMoved(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil); show(p.x)
        if let (_, e) = caption(at: p) { (e == nil ? NSCursor.arrow : .resizeLeftRight).set(); return }
        if key(at: p) != nil || edgeOfRange(p) != nil { NSCursor.resizeLeftRight.set(); return }
        if let h = hit(p), locked(h) { NSCursor.arrow.set(); return }
        switch hit(convert(e.locationInWindow, from: nil)) { case .main(_, .some), .item(_, .some): NSCursor.resizeLeftRight.set(); default: NSCursor.arrow.set() }
    }

    private func edgeOfRange(_ p: NSPoint) -> Bool? {
        guard p.y < ruler, p.x >= Self.side, let r = model.range else { return nil }
        return model.markIn != nil && abs(p.x - x(r.start)) < 5 ? true : model.markOut != nil && abs(p.x - x(r.end)) < 5 ? false : nil
    }
    private func locked(_ h: Hit) -> Bool { switch h { case .main: cut?.isLocked("main") == true; case .item(let i, _): cut?.isLocked(i.track) == true } }
    /// True when the click was on a track's name or buttons.
    private func header(_ p: NSPoint) -> Bool {
        guard p.x < Self.side, let cut else { return false }
        if mainSound, mainPicture, voiceButton.insetBy(dx: -2, dy: -2).contains(p) { let off = cut.mixer["voice"]?.mute == true; model.edit(off ? "Unmute the main sound" : "Mute the main sound") { $0.mixer["voice", default: Channel()].mute = !off }; return true }
        if subs > 0, CGRect(x: 40, y: subRow.midY - 9, width: 20, height: 18).contains(p) { model.edit("Hide captions") { $0.captions.on = false }; return true }
        for (n, sound) in [(0, false)] + lanes {
            let b = buttons(n, sound), key = name(n, sound), now = cut.tracks[key] ?? Track(), said = n == 0 ? "main track" : "\(sound ? "sound" : "video") track \(n)"
            if b.lock.contains(p) { model.setTrack(key, now.locked ? "Unlock \(said)" : "Lock \(said)") { $0.locked.toggle() } }
            else if b.show.contains(p) { model.setTrack(key, now.hidden ? "Show \(said)" : "Hide \(said)") { $0.hidden.toggle() } }
        }
        return true
    }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self); model.endLive(); refresh()
        let p = convert(e.locationInWindow, from: nil), more = e.modifierFlags.contains(.command) || e.modifierFlags.contains(.shift)
        if header(p) { return }
        show(nil)
        if let (l, e2) = caption(at: p) {
            if e.clickCount == 2 { model.browser = .captions; model.seek(l.start + 0.01); return }
            let n = lines.firstIndex { $0.id == l.id } ?? 0
            model.selection = []; model.captionPick = l.id; held = scale
            drag = .caption(l.id, e2, was: l, room: (n > 0 ? lines[n - 1].end : 0)...(n + 1 < lines.count ? max(l.end, lines[n + 1].start) : .infinity), grab: t(p.x)); needsDisplay = true; return
        }
        if model.captionPick != nil { model.captionPick = nil }
        if invites, inviteRow.contains(p) { model.browser = .audio; return }
        if model.watchingSource { model.showCut() }
        if let start = edgeOfRange(p) { drag = .mark(start: start); return }
        if p.y < ruler, let m = cut?.markers.first(where: { p.x >= x($0.time) - 3 && p.x <= x($0.time) + 11 && p.y < 18 }), let cut {
            if e.clickCount == 2 { model.showMarkers = true } else { model.seek(m.time); drag = .marker(m.id, from: cut, grab: t(p.x)) }
            return
        }
        if !more, let (id, t) = key(at: p), let cut { model.selection = [id]; held = scale; drag = .key(id, from: cut, was: t); return }
        guard let cut, let h = hit(p) else {
            if p.y > ruler + 4, !more, e.clickCount == 1, self.cut != nil { drag = .box(p, p, []); return }
            model.selection = []; drag = .scrub; model.seek(t(p.x)); return
        }
        let (id, edge): (UUID, Cut.Edge?) = switch h { case .main(let c, let e): (c.segment.id, e); case .item(let i, let e): (i.id, e) }
        // A locked track can be selected and scrubbed, not changed.
        if locked(h) { if more { model.selection.formSymmetricDifference([id]) } else { model.selection = [id]; drag = .scrub; model.seek(t(p.x)) }; return }
        // Option changes where a join sits, or which part of the footage shows, without moving anything else.
        if e.modifierFlags.contains(.option), case .main(let c, let at) = h {
            let slide = e.modifierFlags.contains(.command)
            model.selection = [id]; held = scale
            if at == .tail, c.index + 1 < cut.segments.count { drag = .fine(cut.segments[c.index + 1].id, .roll, from: cut, grab: t(p.x)) }
            else { drag = .fine(id, slide ? .slide : at == .head && c.index > 0 ? .roll : .slip, from: cut, grab: t(p.x)) }
            return
        }
        if let edge, !more { held = scale; model.selection = [id]; drag = .trim(id, edge, from: cut, grab: t(p.x)); return }
        if more { model.selection.formSymmetricDifference([id]); return }
        if e.clickCount == 2 { if let c = model.nestedTarget { drag = nil; model.openNest(c); return }; model.side = .adjust }
        if case .item = h { model.selection = [id]; held = scale; drag = .item(id, from: cut, grab: p); return }
        model.selection = [id]; model.seek(t(p.x)); drag = .press(id, p)
    }

    override func mouseDragged(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil), rate = model.project.rate
        switch drag {
        case .scrub: model.seek(t(p.x))
        case .mark(let start):
            let (at, g) = snapped(max(0, t(p.x))), f = rate.frame, v = rate.snap(at); guide = g
            if start { model.markIn = min(v, (model.markOut ?? .infinity) - f) } else { model.markOut = max(v, (model.markIn ?? 0) + f) }
            needsDisplay = true
        case .key(let id, let from, let was):
            var c = from
            if let i = c.segments.firstIndex(where: { $0.id == id }) { let at = from.placed[i].at; c.segments[i].look.moveKeys(from: was, to: rate.snap(min(max(0, t(p.x) - at), from.segments[i].length))) }
            else if let i = c.items.firstIndex(where: { $0.id == id }) { c.items[i].look.moveKeys(from: was, to: rate.snap(min(max(0, t(p.x) - from.items[i].at), from.items[i].length))) }
            cut = c; needsDisplay = true
        case .caption(let id, let edge, let was, let room, let grab):
            let d = t(p.x) - grab; guard abs(d) * scale > 2 || lines.first(where: { $0.id == id }) != was, let i = lines.firstIndex(where: { $0.id == id }) else { return }
            var l = was; let lo = min(room.lowerBound, was.start), hi = room.upperBound, len = was.end - was.start
            switch edge {
            case .head: l.start = min(max(snapped(was.start + d).0, lo), was.end - 0.2)
            case .tail: l.end = min(max(snapped(was.end + d).0, was.start + 0.2), hi)
            case nil: l.start = min(max(was.start + d, lo), max(lo, hi - len)); l.end = l.start + len
            }
            l.start = rate.snap(l.start); l.end = rate.snap(l.end); lines[i] = l; needsDisplay = true
        case .marker(let id, let from, let grab):
            guard let m = from.markers.first(where: { $0.id == id }), abs(t(p.x) - grab) * scale > 2 || cut != from else { return }
            var c = from; let v = rate.snap(max(0, m.time + t(p.x) - grab)); for i in c.markers.indices where c.markers[i].id == id { c.markers[i].time = v }
            cut = c; needsDisplay = true
        case .trim(let id, let edge, let from, let grab):
            var c = from, d = t(p.x) - grab
            if let i = from.items.first(where: { $0.id == id }) {
                let old = edge == .head ? i.at : i.end, (s, g) = snapped(old + d, except: [id]); d = s - old; guide = g
                c.trimItem(id, edge: edge, by: d, clip: i.source.flatMap(model.project.clip), rate: rate)
            } else if let pl = from.placed.first(where: { $0.segment.id == id }), let src = model.project.clip(pl.segment.source) {
                if edge == .tail { let near = model.clock.time; if model.snapping, abs(pl.end + d - near) * scale < 8 { d = near - pl.end; guide = near } else { guide = nil } }
                c.trim(id, edge: edge, by: d, clip: src, rate: rate)
            }
            cut = c; needsDisplay = true
        case .fine(let id, let kind, let from, let grab):
            var c = from; let d = t(p.x) - grab
            switch kind { case .roll: c.roll(id, by: d, project: model.project); case .slip: c.slip(id, by: -d * (from.segments.first { $0.id == id }?.speed ?? 1), project: model.project); case .slide: c.slide(id, by: d, project: model.project) }
            cut = c; needsDisplay = true
        case .press(let id, let start):
            if hypot(p.x - start.x, p.y - start.y) > 5 { drag = .move(id, slot: slot(p.x), x: p.x); needsDisplay = true; NSCursor.closedHand.set() }
        case .move(let id, _, _): drag = .move(id, slot: slot(p.x), x: p.x); needsDisplay = true
        case .item(let id, let from, let grab):
            guard let i = from.items.first(where: { $0.id == id }), hypot(p.x - grab.x, p.y - grab.y) > 3 else { return }
            var at = max(0, i.at + (p.x - grab.x) / scale)
            let (a, g1) = snapped(at, except: [id]), (b, g2) = snapped(at + i.length, except: [id])
            if g1 != nil { at = a; guide = g1 } else if g2 != nil { at = max(0, b - i.length); guide = g2 } else { guide = nil }
            let lanes = Int(((i.isSound ? p.y - grab.y : grab.y - p.y) / (i.isSound ? down : up)).rounded())
            var c = from; c.moveItem(id, to: at, lane: min(max(1, i.lane + lanes), (i.isSound ? from.items.filter(\.isSound) : from.items.filter { !$0.isSound }).map(\.lane).max()! + 1), rate: rate)
            cut = c; clampOffset(); needsDisplay = true
        case .box(let a, _, _):
            let r = CGRect(x: min(a.x, p.x), y: min(a.y, p.y), width: abs(a.x - p.x), height: abs(a.y - p.y))
            let ids = Set((cut?.placed ?? []).filter { rect($0).intersects(r) }.map(\.segment.id) + (cut?.items ?? []).filter { rect($0).intersects(r) }.map(\.id))
            drag = .box(a, p, ids); if model.selection != ids { model.selection = ids }; needsDisplay = true
        case nil: break
        }
    }
    private func slot(_ px: Double) -> Int {
        guard let cut else { return 0 }
        return cut.placed.firstIndex { px < x($0.at + $0.segment.length / 2) } ?? cut.segments.count
    }

    override func mouseUp(with e: NSEvent) {
        let d = drag, c = cut; drag = nil; held = nil; guide = nil
        switch d {
        case .trim(let id, _, let from, _): if let c, c != from { model.edit("Trim") { if from.items.contains(where: { $0.id == id }) { $0.items = c.items } else { $0.segments = c.segments } } }
        case .key(let id, let from, _): if let c, c != from { model.edit("Move keyframe") { n in
            if let l = c.segments.first(where: { $0.id == id })?.look, let i = n.segments.firstIndex(where: { $0.id == id }) { n.segments[i].look = l }
            if let l = c.items.first(where: { $0.id == id })?.look, let i = n.items.firstIndex(where: { $0.id == id }) { n.items[i].look = l } } } else { model.seek(t(convert(e.locationInWindow, from: nil).x)) }
        case .caption(let id, _, let was, _, _):
            if let l = lines.first(where: { $0.id == id }), l.start != was.start || l.end != was.end { linesOf = nil; model.captions("Time caption") { ls in if let i = ls.firstIndex(where: { $0.id == id }) { ls[i].start = l.start; ls[i].end = l.end; if l.end - l.start != was.end - was.start { ls[i].words = nil } } } }
            else { model.seek(max(was.start + 0.01, min(was.end - 0.01, t(convert(e.locationInWindow, from: nil).x)))) }
        case .marker(_, let from, _): if let c, c != from { model.edit("Move marker") { $0.markers = c.markers } }
        case .fine(_, let kind, let from, _): if let c, c != from { model.edit(kind.rawValue) { $0.segments = c.segments } }
        case .move(let id, let slot, _): model.edit("Move") { $0.move(id, toSlot: slot) }
        case .item(_, let from, _): if let c, c != from { model.edit("Move") { $0.items = c.items } } else { model.seek(t(convert(e.locationInWindow, from: nil).x)) }
        case .box(let a, let b, _): if hypot(a.x - b.x, a.y - b.y) < 4 { model.selection = []; model.seek(t(a.x)) }
        default: break
        }
        NSCursor.arrow.set(); refresh()
    }

    override func menu(for e: NSEvent) -> NSMenu? {
        if let (l, _) = caption(at: convert(e.locationInWindow, from: nil)) {
            model.captionPick = l.id; let m = NSMenu(), model = model, last = lines.last?.id == l.id
            func add(_ t: String, _ on: Bool = true, _ f: @escaping () -> Void) { let i = Action(t, f); if !on { i.action = nil }; m.addItem(i) }
            add("Edit words") { model.browser = .captions; model.seek(l.start + 0.01) }
            add("Split in two", l.text.contains(" ")) { model.captions("Split caption") { $0.split(l.id) } }
            add("Join with the next", !last) { model.captions("Join captions") { $0.merge(l.id) } }
            m.addItem(.separator()); add("Delete") { model.captions("Delete caption") { $0.removeAll { $0.id == l.id } } }
            return m
        }
        guard let h = hit(convert(e.locationInWindow, from: nil)) else { return nil }
        let id: UUID = switch h { case .main(let c, _): c.segment.id; case .item(let i, _): i.id }
        if !model.selection.contains(id) { model.selection = [id] }
        let m = NSMenu(), model = model
        func add(_ t: String, _ f: @escaping () -> Void) { let i = Action(t, f); m.addItem(i) }
        add("Adjust…") { model.side = .adjust }
        add("Mention in chat") { model.mentionSelection() }
        add("Split at the playhead") { model.splitAtPlayhead() }
        add("Copy") { model.copySelection() }; if model.canPaste { add("Paste at the playhead") { model.paste() } }
        add("Duplicate") { model.duplicate() }
        if model.copiedSettings != nil {
            let sub = NSMenu(); for (t, w) in [("Everything but speed", Cut.Paste.usual), ("Colour", [.look(.colour)]), ("Position", [.look(.position)]), ("Effects", [.look(.effects)]), ("Volume", [.volume]), ("Speed", [.speed])] as [(String, Set<Cut.Paste>)] { sub.addItem(Action(t) { model.pasteSettings(w) }) }
            let i = NSMenuItem(title: "Paste settings", action: nil, keyEquivalent: ""); i.submenu = sub; m.addItem(i)
        }
        let isOff = cut.map { c in c.segments.contains { $0.id == id && $0.off } || c.items.contains { $0.id == id && $0.off == true } } ?? false
        add(isOff ? "Turn on" : "Turn off") { model.toggleOff() }
        if case .item(let i, _) = h, !i.isSound, i.kind != .adjust, i.look.model?.worn == nil { let b = i.look.behind != nil; add(b ? "Bring in front of the person" : "Put behind the person") { model.look(b ? "Bring in front" : "Put behind the person") { $0.behind = b ? nil : Cutout() } } }
        if let c = model.nestedTarget { add("Open it") { model.openNest(c) }; add("Take it apart") { model.takeApart() } } else { add(model.selection.count > 1 ? "Nest these clips" : "Nest this clip") { model.nest() } }
        if let s: UUID = { switch h { case .main(let c, _): c.segment.source; case .item(let i, _): i.source } }(), let clip = model.project.clip(s), !clip.isSolid, clip.nest == nil {
            let at: Double = switch h { case .main(let c, _): c.segment.start; case .item(let i, _): i.start }
            add("Watch the whole recording") { model.watch(clip, at: at) }
        }
        if case .main(let c, _) = h {
            m.addItem(.separator())
            add("Slow in the middle") { let r = model.project.rate; model.edit("Speed ramp") { $0.rampMiddle(id, to: 0.4, rate: r) } }
            if c.index > 0 { add(c.segment.lead > 0 ? "Start sound with the picture" : "Start sound early (J cut)") { model.edit("Sound start") { $0.segments[c.index].lead = c.segment.lead > 0 ? 0 : 0.5 } } }
            add(model.showCameras ? "Close the cameras" : "Switch cameras live") { model.toggleCameras() }
            let cams = model.project.clips.filter { $0.hasVideo && $0.hasAudio && $0.id != c.segment.source && $0.nest == nil }
            if !cams.isEmpty { let sub = NSMenu(); for k in cams { sub.addItem(Action(k.name) { model.secondCamera(k) }) }; let i = NSMenuItem(title: "Show another camera", action: nil, keyEquivalent: ""); i.submenu = sub; m.addItem(i) }
            add("Detach sound") { model.detachSound() }
            add("Hold a still frame here") { model.freezeFrame() }
            if c.segment.transition != nil { add("Remove transition") { model.transition(nil as Transition?) } }
        }
        m.addItem(.separator()); add("Take out and leave a gap") { model.lift() }; add("Delete") { model.deleteSelection() }
        return m
    }
    private final class Action: NSMenuItem {
        let f: () -> Void
        init(_ t: String, _ f: @escaping () -> Void) { self.f = f; super.init(title: t, action: #selector(go), keyEquivalent: ""); target = self }
        required init(coder: NSCoder) { fatalError() }
        @objc func go() { f() }
    }

    override func scrollWheel(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if e.modifierFlags.contains(.command) { zoom(by: 1 + e.scrollingDeltaY * 0.01, around: p.x); return }
        let k = e.hasPreciseScrollingDeltas ? 1.0 : 12.0
        if content > bounds.height + 1, abs(e.scrollingDeltaY) > abs(e.scrollingDeltaX) { lift -= e.scrollingDeltaY * k }
        else { offset -= (abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.scrollingDeltaY) * k }
        clampOffset(); needsDisplay = true; placeHead(model.clock.time, follow: false)
    }
    override func magnify(with e: NSEvent) { zoom(by: 1 + e.magnification, around: convert(e.locationInWindow, from: nil).x) }
    private func zoom(by f: Double, around px: Double) {
        let at = t(px), z = min(400, scale * max(0.2, f))
        model.zoom = z <= fit ? 0 : z
        offset = pad + at * scale - px; clampOffset(); needsDisplay = true; placeHead(model.clock.time, follow: false)
    }

    // MARK: Dropping media

    private func clip(_ i: NSDraggingInfo) -> SourceClip? {
        guard let s = i.draggingPasteboard.string(forType: .string), s.hasPrefix("maniaic-media:"), let id = UUID(uuidString: String(s.dropFirst("maniaic-media:".count))) else { return nil }
        return model.project.clip(id)
    }
    private func files(_ i: NSDraggingInfo) -> [URL] { i.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [] }
    override func draggingEntered(_ i: NSDraggingInfo) -> NSDragOperation { draggingUpdated(i) }
    override func draggingUpdated(_ i: NSDraggingInfo) -> NSDragOperation {
        guard let now = cut, clip(i) != nil || !files(i).isEmpty else { return [] }
        let p = convert(i.draggingLocation, from: nil), c = clip(i), sound = c.map { !$0.hasVideo } ?? (p.y > row.maxY)
        let n = sound ? max(1, Int((p.y - row.maxY) / down) + 1) : max(1, Int((row.minY - p.y) / up) + 1)
        let most = cut!.items.filter { $0.isSound == sound }.map(\.lane).max() ?? 0
        dropAt = (snapped(max(0, t(p.x))).0, { var k = max(1, min(n, most + 1)); while now.isLocked(name(k, sound)) { k += 1 }; return k }(), sound)
        needsDisplay = true; return .copy
    }
    override func draggingExited(_ i: NSDraggingInfo?) { dropAt = nil; needsDisplay = true }
    override func performDragOperation(_ i: NSDraggingInfo) -> Bool {
        guard let d = dropAt else { return false }
        dropAt = nil
        if let c = clip(i) { model.place(c, at: d.time, lane: d.lane) } else { model.add(files(i), extra: true, at: d.time) }
        needsDisplay = true; return true
    }
}
