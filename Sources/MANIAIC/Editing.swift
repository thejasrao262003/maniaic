import AVFoundation
import SwiftUI
import UniformTypeIdentifiers
import ManiaicCore

/// Footage being watched before it's used.
struct SourceView: Equatable {
    var clip: UUID
    var from: Double? = nil, to: Double? = nil
    /// On screen now. When it isn't, the marks stay, so it can still be added from the timeline.
    var showing = true
}

/// Working from the playhead, a marked range, or footage in the source view.
extension AppModel {
    // MARK: A marked range

    /// What the marks cover. One mark alone reaches to the start or the end.
    var range: TimeSpan? {
        guard let cut, markIn != nil || markOut != nil else { return nil }
        let a = max(0, markIn ?? 0), b = min(markOut ?? cut.fullDuration, cut.fullDuration)
        return b - a > project.rate.frame / 2 ? TimeSpan(a, b) : nil
    }
    func mark(start: Bool) {
        if watchingSource, var s = source {
            let t = sourceClock.time, r = project.rate
            if start { s.from = r.snap(t); if let e = s.to, e <= t { s.to = nil } } else { s.to = r.snap(t); if let b = s.from, b >= t { s.from = nil } }
            source = s; return
        }
        guard cut != nil else { return }
        let t = clock.time; selection = []   // the marks are what the next edit is about
        if start { markIn = t; if let e = markOut, e <= t { markOut = nil } } else { markOut = t; if let b = markIn, b >= t { markIn = nil } }
    }
    func clearMarks() { if watchingSource { source?.from = nil; source?.to = nil } else { markIn = nil; markOut = nil } }
    func markSelection() {
        guard let cut else { return }
        let s = cut.placed.filter { targets.contains($0.segment.id) }.map { ($0.at, $0.end) } + cut.items.filter { targets.contains($0.id) }.map { ($0.at, $0.end) }
        guard let a = s.map(\.0).min(), let b = s.map(\.1).max() else { return }; markIn = a; markOut = b
    }
    func deleteRange() {
        guard let x = range else { say("Mark a range first: I where it starts, O where it ends."); return }
        let r = project.rate
        if edit("Delete range", { $0.deleteRange(x.start, x.end, rate: r) }) { markIn = nil; markOut = nil; seek(x.start) }
    }
    /// Takes clips or the marked range out and leaves a gap, so nothing after them moves.
    func lift() {
        guard let cut else { return }
        let r = project.rate, ids = selection, x = range
        guard !ids.isEmpty || x != nil else { say("Select clips, or mark a range, to take them out and leave a gap."); return }
        var p = project; guard let gap = try? p.solid() else { return }
        if ids.isEmpty || cut.segments.contains(where: { ids.contains($0.id) }), project.clips != p.clips { project.clips = p.clips; thumbs.load(gap) }
        edit("Lift") { c in if ids.isEmpty, let x { c.lift(x.start, x.end, leaving: gap, rate: r) } else { c.lift(ids, leaving: gap) } }
        if ids.isEmpty { markIn = nil; markOut = nil }
    }
    func addSolid(_ hex: String, seconds: Double = 2, over: Bool = false) {
        guard cut != nil else { return }
        var p = project; let t = range?.start ?? clock.time, r = project.rate, len = range?.length ?? seconds
        do { let c = try p.solid(hex); if project.clips != p.clips { project.clips = p.clips; thumbs.load(c) }
            let s = Cut.piece(c, TimeSpan(0, len), rate: r); edit("Add \(c.name.lowercased())") { over ? $0.overwrite([s], at: t, rate: r) : $0.insert([s], at: t, rate: r) }; selection = [s.id]
        } catch { problem = error.localizedDescription }
    }
    func trimToPlayhead(_ e: Cut.Edge) {
        let r = project.rate, t = clock.time, back = e == .head ? cut?.locate(t).flatMap { cut?.placed[$0.index].at } : nil
        if edit(e == .head ? "Trim start to playhead" : "Trim end to playhead", { $0.trim(e, to: t, rate: r) }), let back { seek(back) }
    }
    func joinToPlayhead() { let p = project, t = clock.time; if !edit("Move join to playhead", { $0.extend(to: t, project: p) }) { say("There isn't enough footage to move a join here.") } }
    func toggleOff() {
        guard let cut else { return }; let ids = targets
        let on = cut.segments.contains { ids.contains($0.id) && !$0.off } || cut.items.contains { ids.contains($0.id) && $0.off != true }
        edit(on ? "Turn off" : "Turn on") { $0.turnOff(ids, on) }
    }
    func setTrack(_ name: String, _ title: String, _ f: @escaping (inout Track) -> Void) { edit(title) { $0.setTrack(name, f) } }
    func evenOut() { let ids = targets, p = project; var n = 0; edit("Even out level") { n = $0.level(ids, project: p) }; if n == 0 { say("Those clips have no sound to measure.") } }
    func pasteSettings(_ what: Set<Cut.Paste>) {
        guard let s = copiedSettings else { say("Copy a clip first. Its settings can then go on others."); return }
        let ids = targets, r = project.rate; edit("Paste settings") { $0.paste(s, what, to: ids, rate: r) }
    }
    func say(_ s: String) { banner = Banner(text: s) }

    // MARK: Keyframes

    /// The selected piece, when it starts, and its look.
    var focus: (id: UUID, at: Double, look: Look)? {
        guard let cut else { return nil }; let t = targets
        return cut.placed.first { t.contains($0.segment.id) }.map { ($0.segment.id, $0.at, $0.segment.look) } ?? cut.items.first { t.contains($0.id) }.map { ($0.id, $0.at, $0.look) }
    }
    func jumpKey(forward: Bool) {
        guard let f = focus else { return }; let now = clock.time - f.at, k = f.look.keyTimes, e = project.rate.frame / 2
        if let t = forward ? k.first(where: { $0 > now + e }) : k.last(where: { $0 < now - e }) { let keep = selection; selection = [f.id]; seek(f.at + t); if keep.isEmpty { selection = [f.id] } }
    }

    // MARK: Playing faster, slower and backwards

    /// J, K and L. Pressing again doubles the speed; the other direction starts at normal speed.
    func shuttle(_ way: Int) {
        if watchingSource { shuttleSource(way); return }
        guard player.currentItem != nil, cut != nil else { return }
        if auditioning { togglePlay(); return }
        let now = playing ? (pace == 0 ? 1 : pace) : 0
        if way == 0 { if playing { togglePlay() }; return }
        let next = now * Double(way) > 0 ? min(8, abs(now) * 2) * Double(way) : Double(way)
        backTimer?.invalidate(); backTimer = nil
        if next < 0 {
            player.pause(); pace = next; playing = true
            let step = 1.0 / 15
            backTimer = Timer.scheduledTimer(withTimeInterval: step, repeats: true) { [weak self] _ in MainActor.assumeIsolated {
                guard let self, self.pace < 0 else { return }
                let t = self.clock.time + self.pace * step; if t <= 0 { self.togglePlay(); self.seek(0) } else { self.seek(t) }
            } }
        } else {
            if clock.time >= total - 0.1 { seek(0) }
            playing = true; pace = next; player.rate = Float(next)
        }
    }

    // MARK: Source view

    var watchingSource: Bool { source?.showing == true }
    var sourceClip: SourceClip? { source.flatMap { s in project.clip(s.clip) } }
    var sourceSpan: TimeSpan? {
        guard let s = source, let c = sourceClip else { return nil }
        if c.isImage { return TimeSpan(0, c.held) }
        let a = s.from ?? 0, b = min(s.to ?? c.duration, c.duration); return b - a > project.rate.frame / 2 ? TimeSpan(a, b) : nil
    }
    func watch(_ c: SourceClip, at t: Double? = nil) {
        if c.nest != nil { openNest(c); return }
        guard !isMissing(c) else { locate(c.id); return }
        if playing { togglePlay() }
        if source?.clip == c.id { source?.showing = true } else {
            source = SourceView(clip: c.id); sourceClock.time = 0; stopSource()
            if c.isImage { sourcePlayer.replaceCurrentItem(with: nil) } else { sourcePlayer.replaceCurrentItem(with: AVPlayerItem(url: c.url)) }
            // Some files open part way in unless told where to start.
            if t == nil, !c.isImage { seekSource(0) }
        }
        if let t { seekSource(t) }
    }
    func showCut() { stopSource(); source?.showing = false }
    func closeSource() { stopSource(); source = nil; sourcePlayer.replaceCurrentItem(with: nil) }
    func stopSource() { sourceBack?.invalidate(); sourceBack = nil; sourcePlayer.pause(); sourceRate = 0 }
    func toggleSource() {
        if sourceRate != 0 { stopSource(); return }
        guard let c = sourceClip, !c.isImage else { return }
        if sourceClock.time >= (source?.to ?? c.duration) - 0.05 { seekSource(source?.from ?? 0) }
        sourceRate = 1; sourcePlayer.rate = 1
    }
    func seekSource(_ t: Double) {
        guard let c = sourceClip else { return }; sourceClock.time = min(max(0, project.rate.snap(t)), max(0, c.duration - project.rate.frame))
        sourcePlayer.seek(to: CMTime(seconds: sourceClock.time, preferredTimescale: 60000), toleranceBefore: .zero, toleranceAfter: .zero)
    }
    private func shuttleSource(_ way: Int) {
        guard let c = sourceClip, !c.isImage else { return }
        if way == 0 { stopSource(); return }
        let next = sourceRate * Double(way) > 0 ? min(8, abs(sourceRate) * 2) * Double(way) : Double(way); stopSource(); sourceRate = next
        if next > 0 { sourcePlayer.rate = Float(next); return }
        sourceBack = Timer.scheduledTimer(withTimeInterval: 1.0 / 15, repeats: true) { [weak self] _ in MainActor.assumeIsolated {
            guard let self, self.sourceRate < 0 else { return }; let t = self.sourceClock.time + self.sourceRate / 15; self.seekSource(t); if t <= 0 { self.stopSource() }
        } }
    }

    /// Puts the marked footage in the cut.
    func use(_ way: Cut.Way) {
        guard let c = sourceClip, let span = sourceSpan else { say("Open some footage first: double-click it in Media."); return }
        guard let cut else { return }
        guard c.hasVideo || c.hasAudio else { return }
        let r = project.rate, t = range?.start ?? clock.time, s = Cut.piece(c, span, rate: r)
        var new = s.id, done = true, end = t + s.length
        switch way {
        case .insert: done = edit("Insert") { $0.insert([s], at: t, rate: r) }
        case .overwrite: done = edit("Overwrite") { $0.overwrite([s], at: t, rate: r) }; end = min(t, cut.duration) + s.length
        case .append: done = edit("Add to the end") { $0.insert([s], at: $0.duration, rate: r) }; end = cut.duration
        case .replace:
            guard let id = targets.first else { say("Select the clip to replace."); return }
            var ok = false; done = edit("Replace") { ok = $0.replace(id, with: c, from: span.start, rate: r) }; new = id; end = clock.time
            if !ok { say("\(c.name) is too short, or the wrong kind, for that clip."); return }
        case .fit:
            guard let over = range ?? cut.placed.first(where: { targets.contains($0.segment.id) }).map({ TimeSpan($0.at, $0.end) }) else { say("Mark the range to fill first, with I and O."); return }
            var ok = false; done = edit("Fit to fill") { ok = $0.fit(c, span, over: over, rate: r) }; end = over.end
            if !ok { say("That would need a speed outside 0.1× to 16×."); return }
            new = self.cut?.placed.first { abs($0.at - over.start) < r.frame / 2 }?.segment.id ?? new
        }
        guard done else { return }
        markIn = nil; markOut = nil; showCut(); selection = [new]; seek(end)
    }
    func useOnTop() {
        guard let c = sourceClip, let span = sourceSpan, cut != nil else { say("Open some footage first: double-click it in Media."); return }
        let r = project.rate, t = range?.start ?? clock.time, len = min(span.length, range?.length ?? .infinity)
        var it = Item(kind: c.isImage ? .image : c.hasVideo ? .video : .audio, source: c.id, start: c.isImage ? 0 : span.start, at: r.snap(t), length: r.snap(len)); if it.kind == .video { it.volumeDB = -60 }; if !it.isSound { it.look.fit = .fill }; it.dress(c)
        if edit("Place on top", { $0.place(it) }) { showCut(); selection = [it.id]; markIn = nil; markOut = nil; seek(t + len) }
    }

    // MARK: Captions, line by line

    var captionLines: [Subtitle] { cut.map { CaptionMaker.editable($0, project) } ?? [] }
    func captions(_ name: String, _ f: @escaping (inout [Subtitle]) -> Void) {
        let now = captionLines; edit(name) { c in var l = now; f(&l); c.captions.lines = l.sorted { $0.start < $1.start }; c.captions.on = true }
    }
    func setCaption(_ id: UUID, _ text: String) {
        let t = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces); guard let l = captionLines.first(where: { $0.id == id }), l.text != t else { return }
        captions(t.isEmpty ? "Delete caption" : "Edit caption") { ls in if t.isEmpty { ls.removeAll { $0.id == id } } else if let i = ls.firstIndex(where: { $0.id == id }) { ls[i].text = t } }
    }
    func importCaptions(_ u: URL? = nil) {
        var url = u
        if url == nil {
            let p = NSOpenPanel(); p.allowedContentTypes = ["srt", "vtt"].compactMap { UTType(filenameExtension: $0) }; p.message = "Choose a subtitle file (SRT or VTT)"
            guard p.runModal() == .OK else { return }; url = p.url
        }
        guard let url else { return }
        do { let l = try Subtitles.read(url); edit("Import captions") { $0.captions.lines = l; $0.captions.on = true }; say("Loaded \(l.count) caption lines.") } catch { problem = error.localizedDescription }
    }

    // MARK: Colour

    func autoColour(matching other: UUID? = nil) {
        guard let cut, !busy else { return }
        let ids = Array(targets).filter { i in i != other && (cut.segments.contains { $0.id == i } || cut.items.contains { $0.id == i && !$0.isSound }) }, p = project; guard !ids.isEmpty else { return }
        Task {
            working = other == nil ? "Balancing the colour" : "Matching the colour"; defer { working = nil }
            do { let s = try await AutoColour.settings(for: ids, in: cut, project: p, matching: other); edit(other == nil ? "Auto colour" : "Match colour", in: cut.id) { $0.apply(s) } } catch { problem = error.localizedDescription }
        }
    }
    /// Picks the colour under a click in the picture. `p` is a share of the frame from the bottom left.
    func pickColour(at p: CGPoint) {
        pickingColour = false
        guard let cut, let f = focus else { return }
        var plain = cut; for i in plain.segments.indices { plain.segments[i].look.pick = nil }; for i in plain.items.indices { plain.items[i].look.pick = nil }
        let t = clock.time, proj = project, id = f.id, was = f.look.pick; plain.captions.on = false; let shown = plain
        Task {
            do {
                let i = try await Exporter.still(shown, project: proj, cache: cache, at: t, maxSide: 960)
                guard var k = ColourPick(sampling: i, at: p) else { say("That spot is grey. Click something with a clear colour."); return }
                if let was { k.turn = was.turn; k.saturation = was.saturation; k.brightness = was.brightness; k.rest = was.rest }
                edit("Pick colour", in: cut.id) { c in if let i = c.segments.firstIndex(where: { $0.id == id }) { c.segments[i].look.pick = k } else if let i = c.items.firstIndex(where: { $0.id == id }) { c.items[i].look.pick = k } }
            } catch { problem = error.localizedDescription }
        }
    }

    // MARK: Markers

    func marker(_ id: UUID, _ name: String, _ f: @escaping (inout Marker) -> Void) { edit(name) { c in if let i = c.markers.firstIndex(where: { $0.id == id }) { f(&c.markers[i]) } } }
    func deleteMarker(_ id: UUID) { edit("Delete marker") { $0.markers.removeAll { $0.id == id } } }
}
