import AppKit
import AVFoundation

/// The ways footage goes onto the timeline, and edits that work from the playhead or a range.
extension Cut {
    public enum Way: String, CaseIterable, Sendable {
        case insert, overwrite, append, replace, fit
        public var title: String { switch self { case .insert: "Insert"; case .overwrite: "Overwrite"; case .append: "Add to the end"; case .replace: "Replace"; case .fit: "Fit to fill" } }
    }

    /// A stretch of footage as a main clip on whole frames. Pictures are held for the length of the stretch.
    public static func piece(_ clip: SourceClip, _ span: TimeSpan, rate: FrameRate) -> Segment {
        if clip.isImage {
            var s = Segment(source: clip.id, start: 0, end: 0); s.freeze = max(rate.frame, rate.snap(span.length)); if clip.isSolid { s.look.fit = .fill }; s.look = clip.isModel ? clip.firstLook : s.look
            return s
        }
        let last = max(rate.frame, rate.snapDown(clip.duration)), a = min(max(0, rate.snap(span.start)), last - rate.frame)
        return Segment(source: clip.id, start: a, end: min(last, a + rate.seconds(max(1, rate.frames(span.length)))))
    }

    /// Splits whatever plays at a time and says where new clips go.
    private mutating func open(at time: Double, _ rate: FrameRate) -> Int {
        guard time < duration - rate.frame / 2 else { return segments.count }
        split(at: time, rate: rate)
        return placed.first { $0.at >= time - rate.frame * 0.5 }?.index ?? segments.count
    }
    /// Pushes everything after `time` later.
    public mutating func insert(_ s: [Segment], at time: Double, rate: FrameRate) { let i = open(at: rate.snap(max(0, time)), rate); segments.insert(contentsOf: s, at: i) }
    /// Covers what was there, so nothing after it moves.
    public mutating func overwrite(_ s: [Segment], at time: Double, rate: FrameRate) {
        let t = min(rate.snap(max(0, time)), duration), len = s.reduce(0) { $0 + $1.length }
        clear(t, t + len, rate: rate); segments.insert(contentsOf: s, at: open(at: t, rate))
    }
    /// Takes a range out of the main track and closes the gap.
    public mutating func clear(_ from: Double, _ to: Double, rate: FrameRate) {
        let a = rate.snap(max(0, from)), b = rate.snap(min(to, duration)); guard b - a > rate.frame / 2 else { return }
        split(at: a, rate: rate); split(at: b, rate: rate)
        let gone = Set(placed.filter { $0.at + $0.segment.length / 2 > a && $0.at + $0.segment.length / 2 < b }.map(\.segment.id))
        segments.removeAll { gone.contains($0.id) }
    }
    /// Takes a range out of everything: main track, and whatever sat only inside it.
    public mutating func deleteRange(_ from: Double, _ to: Double, rate: FrameRate) {
        items = items.filter { $0.at < from - 1e-6 || $0.end > to + 1e-6 || $0.pinned || isLocked($0.track) }
        clear(from, to, rate: rate)
    }
    /// Swaps clips for a gap of the same length, so nothing after them moves.
    public mutating func lift(_ ids: Set<UUID>, leaving gap: SourceClip) {
        for i in segments.indices where ids.contains(segments[i].id) {
            var s = Segment(id: segments[i].id, source: gap.id, start: 0, end: 0); s.freeze = segments[i].length; s.look.fit = .fill; segments[i] = s
        }
        items.removeAll { ids.contains($0.id) }
    }
    public mutating func lift(_ from: Double, _ to: Double, leaving gap: SourceClip, rate: FrameRate) {
        let a = rate.snap(max(0, from)), b = rate.snap(min(to, duration)); guard b - a > rate.frame / 2 else { return }
        overwrite([Cut.piece(gap, TimeSpan(0, b - a), rate: rate)], at: a, rate: rate)
    }

    /// Puts other footage in a clip's place. Length, look and volume stay. False when the footage is too short.
    @discardableResult
    public mutating func replace(_ id: UUID, with clip: SourceClip, from: Double, rate: FrameRate) -> Bool {
        if let i = segments.firstIndex(where: { $0.id == id }) {
            let len = segments[i].length; guard clip.isImage || clip.duration >= len - rate.frame else { return false }
            let a = clip.isImage ? 0 : rate.snapDown(min(max(0, from), max(0, clip.duration - len)))
            var n = Cut.piece(clip, TimeSpan(a, a + len), rate: rate); let s = segments[i]
            n.id = id; n.volumeDB = s.volumeDB; n.muted = s.muted; n.transition = s.transition; n.off = s.off; let fit = n.look.fit; n.look = s.look; if clip.isSolid { n.look.fit = fit }; if clip.isModel != (n.look.model != nil) { if clip.isModel { n.look = clip.firstLook } else { n.look.model = nil } }; segments[i] = n
            return true
        }
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].source != nil, items[i].isSound ? clip.hasAudio : clip.hasVideo else { return false }
        let len = items[i].length; guard clip.isImage || clip.duration >= len - rate.frame else { return false }
        if !items[i].isSound { items[i].kind = clip.isImage ? .image : .video }
        if clip.isModel, items[i].look.model == nil { items[i].look = clip.firstLook } else if !clip.isModel { items[i].look.model = nil }
        items[i].source = clip.id; items[i].speed = 1; items[i].start = clip.isImage ? 0 : min(max(0, from), max(0, clip.duration - len))
        return true
    }
    /// Speeds footage up or slows it down so it exactly covers a stretch of the cut.
    @discardableResult
    public mutating func fit(_ clip: SourceClip, _ span: TimeSpan, over range: TimeSpan, rate: FrameRate) -> Bool {
        let a = rate.snap(max(0, range.start)), len = rate.snap(range.end) - a; guard len > rate.frame / 2 else { return false }
        var s = Cut.piece(clip, clip.isImage ? TimeSpan(0, len) : span, rate: rate)
        if !clip.isImage { let v = (s.end - s.start) / len; guard v >= 0.1, v <= 16 else { return false }; s.speed = abs(v - 1) < 1e-9 ? 1 : v }
        overwrite([s], at: a, rate: rate); return true
    }

    /// Cuts the start or end off the clip under a time. Following clips close up.
    @discardableResult
    public mutating func trim(_ edge: Edge, to time: Double, rate: FrameRate) -> Bool {
        guard let (i, _) = locate(time), split(at: time, rate: rate) else { return false }
        if edge == .tail { segments.remove(at: i + 1); return true }
        // The kept part is the same clip to everything that refers to it.
        segments[i + 1].id = segments[i].id; segments[i + 1].transition = segments[i].transition
        segments.remove(at: i); return true
    }
    /// Moves the nearest join to a time, by lengthening one side and shortening the other.
    @discardableResult
    public mutating func extend(to time: Double, project: Project) -> Bool {
        guard let p = placed.dropFirst().min(by: { abs($0.at - time) < abs($1.at - time) }) else { return false }
        let was = segments; roll(p.segment.id, by: time - p.at, project: project); return segments != was
    }

    // MARK: Tracks

    public func isLocked(_ track: String) -> Bool { tracks[track]?.locked == true }
    /// False for anything switched off or on a hidden track.
    public func shows(_ i: Item) -> Bool { i.off != true && tracks[i.track]?.hidden != true }
    /// What plays and exports.
    var visible: Cut { items.allSatisfy(shows) && !segments.contains(where: \.off) ? self : { var c = self; c.items = items.filter(shows); for i in c.segments.indices where c.segments[i].off { c.segments[i].muted = true }; return c }() }
    public mutating func setTrack(_ name: String, _ f: (inout Track) -> Void) { var t = tracks[name] ?? Track(); f(&t); tracks[name] = t == Track() ? nil : t }
    public mutating func turnOff(_ ids: Set<UUID>, _ off: Bool) {
        for i in segments.indices where ids.contains(segments[i].id) { segments[i].off = off }
        for i in items.indices where ids.contains(items[i].id) { items[i].off = off ? true : nil }
    }

    /// Puts locked tracks back as they were. Returns true if the edit had touched one.
    @discardableResult
    public mutating func keepLocked(from old: Cut) -> Bool {
        let locked = Set(old.tracks.filter { $0.value.locked && isLocked($0.key) }.map(\.key)); guard !locked.isEmpty else { return false }
        var hit = false
        if locked.contains("main"), segments != old.segments { segments = old.segments; removals = old.removals; hit = true }
        let mine = old.items.filter { locked.contains($0.track) }, ids = Set(mine.map(\.id))
        if items.filter({ ids.contains($0.id) }) != mine { hit = true }
        items.removeAll { ids.contains($0.id) }
        // New things aimed at a locked track go on the next free one.
        for i in items.indices { while locked.contains(items[i].track) { items[i].lane += 1 } }
        items = mine + items
        if items == old.items { return hit }
        // Same order as before, so nothing looks changed when it isn't.
        let order = Dictionary(uniqueKeysWithValues: old.items.enumerated().map { ($1.id, $0) })
        items = items.enumerated().sorted { (order[$0.element.id] ?? 1 << 20 + $0.offset, $0.offset) < (order[$1.element.id] ?? 1 << 20 + $1.offset, $1.offset) }.map(\.element)
        settle(); return hit
    }

    /// Runs after every edit: puts locked tracks back, then moves whatever belongs to footage that moved. True if the edit tried to change a locked track.
    @discardableResult public mutating func finish(from old: Cut, moving: Bool = true) -> Bool {
        let hit = keepLocked(from: old)
        if moving { follow(from: old); keepLocked(from: old) }
        return hit
    }

    // MARK: Copying settings and levelling

    public struct Settings: Sendable { public var look: Look, volumeDB: Double, speed: Double, fadeIn = 0.0, fadeOut = 0.0 }
    public enum Paste: Hashable, Sendable { case look(Look.Part), volume, speed
        public static let usual: Set<Paste> = [.look(.colour), .look(.position), .look(.effects), .volume] }
    public func settings(of id: UUID) -> Settings? {
        if let s = segments.first(where: { $0.id == id }) { return Settings(look: s.look, volumeDB: s.volumeDB, speed: s.speed) }
        return items.first { $0.id == id }.map { Settings(look: $0.look, volumeDB: $0.volumeDB, speed: $0.speed, fadeIn: $0.fadeIn, fadeOut: $0.fadeOut) }
    }
    public mutating func paste(_ s: Settings, _ what: Set<Paste>, to ids: Set<UUID>, rate: FrameRate) {
        let parts = Set(what.compactMap { if case .look(let p) = $0 { p } else { nil } })
        for i in segments.indices where ids.contains(segments[i].id) { segments[i].look.take(parts, from: s.look); if what.contains(.volume) { segments[i].volumeDB = s.volumeDB } }
        for i in items.indices where ids.contains(items[i].id) { if !items[i].isSound { items[i].look.take(parts, from: s.look) }; if what.contains(.volume), items[i].source != nil { items[i].volumeDB = s.volumeDB } }
        if what.contains(.speed) { ids.forEach { setSpeed($0, s.speed, rate: rate) } }
    }

    /// Sets each clip's volume so its louder parts land at the same level. Returns how many changed.
    @discardableResult
    public mutating func level(_ ids: Set<UUID>, project: Project, to target: Double = -20) -> Int {
        func gain(_ c: SourceClip?, _ s: TimeSpan) -> Double? {
            guard let c, let l = c.speechLevel(in: s) else { return nil }
            let a = max(0, Int(s.start * 100)), b = min(c.levels.count, Int(s.end * 100)), top = Double(c.levels[a..<max(a, b)].max() ?? -90)
            return (min(max(min(target - l, -4 - top), -24), 24) * 10).rounded() / 10   // peaks keep a little room
        }
        var n = 0
        for i in segments.indices where ids.contains(segments[i].id) && segments[i].freeze == 0 { if let g = gain(project.clip(segments[i].source), segments[i].span) { segments[i].volumeDB = g; n += 1 } }
        for i in items.indices where ids.contains(items[i].id) { if let g = gain(items[i].source.flatMap(project.clip), TimeSpan(items[i].start, items[i].start + items[i].length * items[i].speed)) { items[i].volumeDB = g; n += 1 } }
        return n
    }
}

// MARK: Colours and gaps

extension SourceClip {
    static var solids: URL { Library.support.appendingPathComponent("Colours") }
    /// A plain colour made by MANIAIC, used for gaps and backgrounds.
    public var isSolid: Bool { solidHex != nil }
    public var solidHex: String? {
        guard isImage else { return nil }; let u = url; guard u.deletingLastPathComponent().lastPathComponent == "Colours", u.pathExtension == "png" else { return nil }
        let h = u.deletingPathExtension().lastPathComponent; return h.count == 6 && h.allSatisfy(\.isHexDigit) ? "#" + h : nil
    }
    /// Black, or a colour written #RRGGBB.
    public static func solid(_ hex: String) throws -> SourceClip {
        let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# ")).uppercased(); guard h.count == 6, h.allSatisfy(\.isHexDigit) else { throw ManiaicError("A colour looks like #1A2B3C.") }
        let url = solids.appendingPathComponent(h + ".png")
        if !FileManager.default.fileExists(atPath: url.path) {
            let c = RGBA(h), w = 320, ht = 180
            guard let g = CGContext(data: nil, width: w, height: ht, bitsPerComponent: 8, bytesPerRow: 0, space: Grading.srgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw ManiaicError("Couldn't make that colour.") }
            g.setFillColor(CGColor(colorSpace: Grading.srgb, components: [c.r, c.g, c.b, 1])!); g.fill(CGRect(x: 0, y: 0, width: w, height: ht))
            guard let i = g.makeImage(), let d = NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:]) else { throw ManiaicError("Couldn't make that colour.") }
            try FileManager.default.createDirectory(at: solids, withIntermediateDirectories: true); try d.write(to: url, options: .atomic)
        }
        var s = SourceClip(path: url.path, name: h == "000000" ? "Black" : h == "FFFFFF" ? "White" : "Colour #\(h)", duration: 5, width: 320, height: 180, hasAudio: false); s.isImage = true; s.extra = true
        return s
    }
}

extension Project {
    /// The project's clip of a plain colour, added the first time it's needed.
    public mutating func solid(_ hex: String = "#000000") throws -> SourceClip {
        let n = try SourceClip.solid(hex); if let have = clips.first(where: { $0.solidHex == n.solidHex }) { return have }
        clips.append(n); return n
    }
    /// Colours are only pictures MANIAIC made, so on another Mac it can make them again.
    func withSolids() -> Project {
        var p = self
        for i in p.clips.indices { if let h = p.clips[i].solidHex, !FileManager.default.fileExists(atPath: p.clips[i].path), let n = try? SourceClip.solid(h) { p.clips[i].path = n.path } }
        return p
    }
}

// MARK: Subtitle files

public enum Subtitles {
    /// Reads SRT and WebVTT.
    public static func parse(_ text: String) throws -> [Subtitle] {
        func stamp(_ s: Substring) -> Double? {
            let p = s.replacingOccurrences(of: ",", with: ".").split(separator: ":").map { Double($0) }
            guard (2...3).contains(p.count), !p.contains(where: { $0 == nil }) else { return nil }
            return p.reduce(0) { $0 * 60 + $1! }
        }
        var out: [Subtitle] = [], now: (Double, Double)?, said: [String] = []
        func close() { if let n = now, !said.isEmpty, n.1 > n.0 { out.append(Subtitle(start: n.0, end: n.1, text: said.joined(separator: " "))) }; now = nil; said = [] }
        for raw in text.replacingOccurrences(of: "\u{FEFF}", with: "").replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            let l = raw.trimmingCharacters(in: .whitespaces)
            if let r = l.range(of: "-->") {
                close(); let a = l[..<r.lowerBound].split(separator: " ").last, b = l[r.upperBound...].split(separator: " ").first
                if let a = a.flatMap(stamp), let b = b.flatMap(stamp) { now = (a, b) }
            } else if l.isEmpty { close() } else if now != nil {
                let t = l.replacingOccurrences(of: "<[^>]*>|\\{\\\\[^}]*\\}", with: "", options: .regularExpression)
                    .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&").trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { said.append(t) }
            }
        }
        close(); guard !out.isEmpty else { throw ManiaicError("There are no subtitles in that file. MANIAIC reads SRT and VTT.") }
        return out.sorted { $0.start < $1.start }
    }
    public static func read(_ url: URL) throws -> [Subtitle] {
        guard let t = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .utf16)) ?? (try? String(contentsOf: url, encoding: .isoLatin1)) else { throw ManiaicError("Couldn't read \(url.lastPathComponent).") }
        return try parse(t)
    }
}

extension Array where Element == Subtitle {
    /// Splits a line in two at the word nearest its middle, sharing the time by length.
    public mutating func split(_ id: UUID) {
        guard let i = firstIndex(where: { $0.id == id }) else { return }
        let x = self[i], w = x.text.split(separator: " ").map(String.init); guard w.count > 1 else { return }
        var n = 0, k = 1, best = Int.max
        for j in 1..<w.count { n += w[j - 1].count + 1; let d = abs(n * 2 - x.text.count); if d < best { best = d; k = j } }
        let timed = x.words.flatMap { $0.count == w.count && CaptionMaker.join($0) == x.text ? $0 : nil } ?? CaptionMaker.spread(x.text, x.start, x.end)
        let at = k < timed.count ? Swift.min(Swift.max(timed[k].start, x.start + 0.1), x.end - 0.1) : (x.start + x.end) / 2, keep = x.words != nil && timed.count == w.count
        self[i].end = at; self[i].text = w[..<k].joined(separator: " "); self[i].words = keep ? Array<Word>(timed[..<k]) : nil
        insert(Subtitle(start: at, end: x.end, text: w[k...].joined(separator: " "), words: keep ? Array<Word>(timed[k...]) : nil), at: i + 1)
    }
    /// Joins a line with the one after it.
    public mutating func merge(_ id: UUID) {
        guard let i = firstIndex(where: { $0.id == id }), i + 1 < count else { return }
        let b = self[i + 1]; self[i].text += " " + b.text; self[i].end = b.end; self[i].words = self[i].words.flatMap { a in b.words.map { a + $0 } }; remove(at: i + 1)
    }
}
