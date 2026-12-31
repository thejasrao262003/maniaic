import Foundation

/// A person's colours, fonts and logo, used for everything they make.
public struct Brand: Codable, Hashable, Sendable {
    public var name = ""
    public var main = "#FFB454"
    public var text = "#FFFFFF"
    public var back = "#111113"
    public var headline = "Avenir Next Heavy"
    public var body = "Avenir Next Demi Bold"
    public var logo: String?
    public init() {}
    static var file: URL { Library.support.appendingPathComponent("brand.json") }
    /// Nil until someone sets one up.
    public static func load() -> Brand? { try? JSONDecoder().decode(Brand.self, from: Data(contentsOf: file)) }
    public func save() throws { try FileManager.default.createDirectory(at: Library.support, withIntermediateDirectories: true); try JSONEncoder().encode(self).write(to: Self.file, options: .atomic) }
    /// Keeps a copy of the logo, so projects still find it if the original moves.
    public mutating func setLogo(_ u: URL) throws {
        let dir = Library.support.appendingPathComponent("Brand"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let to = dir.appendingPathComponent("logo-\(UUID().uuidString.prefix(6)).\(u.pathExtension)"); try FileManager.default.copyItem(at: u, to: to); logo = to.path
    }

    public func style(_ t: inout TitleText) {
        t.font = t.style == .headline || t.style == .boxed ? headline : body
        if t.box != nil { t.box = t.style == .boxed ? main : back + (t.style == .lowerThird ? "E6" : ""); t.color = t.style == .boxed ? Self.readable(on: main) : text } else { t.color = text }
        if t.bar != nil { t.bar = main }
    }
    /// Colourful parts take the main colour, light ones the text colour and dark ones the background. Later colourful parts are shades of the main one.
    public func style(_ g: inout Graphic) {
        // These mean something in their own colours.
        guard ![.live, .like, .phone, .browser, .emoji].contains(g.design) else { return }
        let was = g.design.plan.colours; var shade = 0; g.font = headline
        guard g.colours.count == was.count else { return }
        let strong = was.map { Self.vivid($0) }
        for (i, h) in was.enumerated() {
            let see = h.count == 9 ? String(h.suffix(2)) : ""
            if strong[i] { g.colours[i] = Self.mix(main, back, Double(shade) * 0.35) + see; shade += 1 } else { g.colours[i] = (Self.light(h) > 0.5 ? text : back) + see }
        }
        // Words that sit on the main colour have to be readable on it. In these three they sit on the footage.
        let plain = was.indices.filter { !strong[$0] }
        if plain.count == 1, shade == 1, let i = plain.first, was[i].count == 7, i == 1 || Self.light(was[i]) < 0.5, ![.timeline, .threeStats, .tagHandle].contains(g.design), Self.contrast(g.colours[i], main) < 3 { g.colours[i] = Self.readable(on: main) }
        // Two greys, one drawn on the other, mustn't end up the same.
        if plain.count > 1, let a = plain.first { for i in plain.dropFirst() where g.colours[i] == g.colours[a] && was[i] != was[a] { g.colours[i] = Self.mix(g.colours[a], Self.light(g.colours[a]) > 0.5 ? back : text, 0.22) } }
        switch g.design {
        case .ticker where Self.contrast(back, main) < 3: g.colours[1] = Self.readable(on: main)
        case .wow: g.colours[1] = text
        case .poll where Self.contrast(text, main) < 2.5: g.colours[0] = Self.mix(main, back, 0.45)
        case .bars, .ring, .checklist, .chapter, .endScreen, .countdown: if Self.contrast(main, back) < 2, let i = strong.firstIndex(of: true) { g.colours[i] = Self.mix(main, text, 0.5) }
        default: break
        }
    }
    static func light(_ hex: String) -> Double { let c = RGBA(hex); return 0.299 * c.r + 0.587 * c.g + 0.114 * c.b }
    static func vivid(_ hex: String) -> Bool { let c = RGBA(hex); return max(c.r, c.g, c.b) - min(c.r, c.g, c.b) > 0.15 }
    static func mix(_ a: String, _ b: String, _ t: Double) -> String { let x = RGBA(a), y = RGBA(b), t = min(t, 0.8); return RGBA.hex(x.r + (y.r - x.r) * t, x.g + (y.g - x.g) * t, x.b + (y.b - x.b) * t) }
    static func contrast(_ a: String, _ b: String) -> Double {
        func l(_ h: String) -> Double { let c = RGBA(h); func f(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }; return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b) }
        let x = l(a), y = l(b); return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
    /// Dark or light text, whichever can be read on this colour.
    static func readable(on hex: String) -> String { let c = RGBA(hex); return 0.299 * c.r + 0.587 * c.g + 0.114 * c.b > 0.55 ? "#111113" : "#FFFFFF" }
}

extension Cut {
    /// Restyles titles, designs and captions, and puts the logo in the corner for the whole cut.
    public mutating func apply(_ b: Brand, logo: SourceClip?, rate: FrameRate) {
        for i in items.indices { if var t = items[i].title { b.style(&t); items[i].title = t }; if var g = items[i].graphic { b.style(&g); items[i].graphic = g } }
        captions.accent = b.main; captions.color = b.text
        if let logo, !items.contains(where: { $0.source == logo.id }), duration > 0 {
            var l = Item(kind: .image, source: logo.id, at: 0, length: duration); l.pinned = true; l.look[.scale] = 0.12; l.look[.x] = 0.42; l.look[.y] = 0.4; l.look[.opacity] = 0.9; place(l)
        }
    }
}

/// Titles that come designed: words, look, place and movement together.
public struct TitleTemplate: Identifiable, Sendable {
    public let id: String, name: String, title: TitleText, x: Double, y: Double, seconds: Double
    /// How it leans and turns, for titles with depth.
    var tilt: (x: Double, y: Double, sway: Double) = (0, 0, 0)
    public func item(at: Double, captions: Captions = Captions()) -> Item {
        var i = Item(kind: .title, at: at, length: seconds); i.title = title; i.look[.x] = x
        i.look[.y] = title.style == .lowerThird ? TitleText.lowerThirdHeight(captions) : y; i.fadeIn = 0.3; i.fadeOut = 0.3
        i.look[.tiltX] = tilt.x; i.look[.tiltY] = tilt.y
        if tilt.sway != 0 { i.look.setKey(.tiltY, at: 0, tilt.y - tilt.sway); i.look.setKey(.tiltY, at: seconds, tilt.y + tilt.sway) }
        return i
    }
    /// A big word made of gold, glass, neon and so on.
    public static func letters(_ f: LetterStyle) -> TitleTemplate { make("letters-" + f.rawValue, f.title, "TITLE", .headline, .pop) { $0.size = 0.2; $0.finish = f; $0.color = f.colour } }
    static func named(_ id: String) -> TitleTemplate? { all.first { $0.id == id } ?? (id.hasPrefix("letters-") ? LetterStyle(rawValue: String(id.dropFirst(8))).map(letters) : nil) }
    private static func make(_ id: String, _ name: String, _ text: String, _ style: TitleText.Style, _ m: TextMotion, x: Double = 0, y: Double = 0, seconds: Double = 3, _ f: (inout TitleText) -> Void = { _ in }) -> TitleTemplate {
        var t = TitleText(text, style: style); t.motion = m; f(&t); return TitleTemplate(id: id, name: name, title: t, x: x, y: y, seconds: seconds)
    }
    public static let all: [TitleTemplate] = [
        make("opener", "Opener", "The big idea", .headline, .rise) { $0.size = 0.13 },
        make("name", "Name tag", "Your name\nWhat you do", .lowerThird, .slide, x: -0.27, seconds: 4) { $0.bar = "#FFB454" },
        make("punch", "Punch word", "WAIT", .headline, .pop, seconds: 1.4) { $0.size = 0.2; $0.outline = 0.6; $0.color = "#FFD23F" },
        make("typed", "Typed out", "It started with a question", .plain, .typewriter, seconds: 4) { $0.font = "Menlo"; $0.size = 0.05; $0.box = "#111113CC"; $0.shadow = false; $0.align = .left },
        make("quote", "Quote", "“Say the line\nworth repeating.”", .plain, .words, seconds: 4.5) { $0.font = "Baskerville"; $0.size = 0.085 },
        make("chapter", "Chapter", "Part one\nWhere it begins", .plain, .wipe, x: -0.22, y: 0, seconds: 3) { $0.font = "Avenir Next Demi Bold"; $0.size = 0.07; $0.align = .left; $0.bar = "#FFB454" },
        make("label", "Label", "Step 1", .boxed, .pop, x: -0.36, y: 0.38, seconds: 4) { $0.size = 0.05; $0.box = "#FFB454" },
        make("soft", "Soft focus", "Some time later", .plain, .blur, seconds: 3) { $0.font = "Avenir Next Medium"; $0.size = 0.07 },
        { var t = make("deep", "Solid letters", "BIG NEWS", .headline, .turn, seconds: 3.5) { $0.size = 0.18; $0.color = "#FFD23F"; $0.depth = 0.6; $0.shadow = false }; t.tilt = (-8, -18, 16); return t }(),
        make("end", "End card", "Thanks for watching", .headline, .rise, y: 0.08, seconds: 5) { $0.size = 0.09 }
    ]
}

/// The finish of a cut, kept to use again: shape, captions, mix, titles, transitions and colour.
public struct SavedTemplate: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var canvas: Canvas, captions: Captions, mixer: [String: Channel]
    /// Titles near the start keep their time; ones near the end keep their distance from it.
    public var opening: [Item], closing: [Item]
    public var look: Look?
    public var transition: Transition?
    public init(_ name: String, from c: Cut) {
        self.name = name; canvas = c.canvas; captions = c.captions; mixer = c.mixer
        // Photos belong to the project, so designs come along without theirs.
        let t = c.items.filter { $0.kind == .title || $0.kind == .adjust || $0.kind == .graphic }.map { var i = $0; i.graphic?.photos = nil; return i }, d = c.duration
        opening = t.filter { $0.at + $0.length / 2 < d / 2 }
        closing = t.filter { $0.at + $0.length / 2 >= d / 2 }.map { var i = $0; i.at -= d; return i }
        var l = c.segments.first?.look; for p in [Param.scale, .x, .y, .volume] { l?.clearKeys(p); l?[p] = p.neutral }; l?.mask = nil; l?.steady = nil
        look = l.flatMap { $0.isPlain ? nil : $0 }
        let used = c.segments.dropFirst().compactMap(\.transition); transition = used.count * 2 > c.segments.count - 1 ? used.first : nil
    }
    public func apply(to c: inout Cut) {
        c.canvas = canvas; c.captions = captions; c.mixer = mixer; let d = c.duration
        for i in opening where i.at < d { var n = i; n.id = UUID(); n.length = min(n.length, d - n.at); c.place(n) }
        for i in closing where d + i.at >= 0 { var n = i; n.id = UUID(); n.at = d + i.at; c.place(n) }
        for i in c.segments.indices { if let look { c.segments[i].look = look }; if i > 0, let transition { c.segments[i].transition = transition } }
    }
    static var folder: URL { Library.support.appendingPathComponent("Templates") }
    public static func all() -> [SavedTemplate] { ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }.compactMap { try? JSONDecoder().decode(Self.self, from: Data(contentsOf: $0)) }.sorted { $0.name < $1.name } }
    public func save() throws { try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true); try JSONEncoder().encode(self).write(to: Self.folder.appendingPathComponent(id.uuidString + ".json"), options: .atomic) }
    public func delete() { try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(id.uuidString + ".json")) }
}

/// Stars and folders for projects, kept apart from the files themselves.
public struct Shelf: Codable, Hashable, Sendable {
    public var starred: Set<String> = []
    public var folder: [String: String] = [:]
    public init() {}
    static var file: URL { Library.support.appendingPathComponent("shelf.json") }
    public static func load() -> Shelf { (try? JSONDecoder().decode(Shelf.self, from: Data(contentsOf: file))) ?? Shelf() }
    public func save() { try? FileManager.default.createDirectory(at: Library.support, withIntermediateDirectories: true); try? JSONEncoder().encode(self).write(to: Self.file, options: .atomic) }
    public var folders: [String] { Array(Set(folder.values)).sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
    public mutating func moved(_ a: String, to b: String) { if starred.remove(a) != nil { starred.insert(b) }; if let f = folder.removeValue(forKey: a) { folder[b] = f } }
}

extension Exporter {
    /// OpenTimelineIO, an open format that many editors and studio tools read.
    public static func otio(_ cut: Cut, project: Project, title: String) throws -> String {
        let r = project.rate, fps = r.fps, cut = cut.visible
        func time(_ s: Double, _ rate: Double) -> [String: Any] { ["OTIO_SCHEMA": "RationalTime.1", "rate": rate, "value": (s * rate).rounded()] }
        func range(_ a: Double, _ d: Double, _ rate: Double) -> [String: Any] { ["OTIO_SCHEMA": "TimeRange.1", "start_time": time(a, rate), "duration": time(d, rate)] }
        func gap(_ d: Double) -> [String: Any] { ["OTIO_SCHEMA": "Gap.1", "name": "", "source_range": range(0, d, fps), "effects": [], "markers": [], "metadata": [:] as [String: Any]] }
        /// Source range covers timeline time; the speed effect says how much footage that uses.
        func clip(_ c: SourceClip, _ from: Double, _ len: Double, speed: Double = 1, freeze: Bool = false, name: String? = nil) -> [String: Any] {
            var fx: [[String: Any]] = []
            if freeze { fx = [["OTIO_SCHEMA": "FreezeFrame.1", "name": "", "effect_name": "FreezeFrame", "time_scalar": 0.0, "metadata": [:] as [String: Any]]] }
            else if speed != 1 { fx = [["OTIO_SCHEMA": "LinearTimeWarp.1", "name": "", "effect_name": "LinearTimeWarp", "time_scalar": speed, "metadata": [:] as [String: Any]]] }
            return ["OTIO_SCHEMA": "Clip.1", "name": name ?? c.name, "source_range": range(from, len, fps), "effects": fx, "markers": [], "metadata": [:] as [String: Any],
                    "media_reference": ["OTIO_SCHEMA": "ExternalReference.1", "target_url": c.url.absoluteString, "available_range": range(0, c.duration, fps), "metadata": [:] as [String: Any]] as [String: Any]]
        }
        func track(_ name: String, _ kind: String, _ kids: [[String: Any]]) -> [String: Any] { ["OTIO_SCHEMA": "Track.1", "name": name, "kind": kind, "children": kids, "source_range": NSNull(), "effects": [], "markers": [], "metadata": [:] as [String: Any]] }
        var v: [[String: Any]] = [], a: [[String: Any]] = []
        for s in cut.segments {
            guard let c = project.clip(s.source) else { continue }
            if s.off || c.isSolid { v.append(gap(s.length)); a.append(gap(s.length)); continue }
            let speed = (s.rampTo.map { ($0 + s.speed) / 2 } ?? s.speed) * (s.reversed ? -1 : 1), k = clip(c, s.start, s.length, speed: speed, freeze: s.freeze > 0)
            v.append(c.hasVideo ? k : gap(s.length)); a.append(c.hasAudio && !s.muted && s.freeze == 0 ? k : gap(s.length))
        }
        var tracks = [track("Main", "Video", v)]
        func lanes(_ sound: Bool, _ kind: String) -> [[String: Any]] {
            Set(cut.items.filter { $0.isSound == sound && $0.source != nil }.map(\.lane)).sorted().map { n in
                var at = 0.0, kids: [[String: Any]] = []
                for i in cut.items.filter({ $0.isSound == sound && $0.lane == n && $0.source != nil }).sorted(by: { $0.at < $1.at }) { guard let c = project.clip(i.source!) else { continue }; if i.at - at > r.frame / 2 { kids.append(gap(i.at - at)) }; kids.append(clip(c, i.start, i.length, speed: i.speed)); at = i.end }
                return track("\(sound ? "Sound" : "Overlay") \(n)", kind, kids)
            }
        }
        tracks += lanes(false, "Video"); tracks.append(track("Voice", "Audio", a)); tracks += lanes(true, "Audio")
        let marks = cut.markers.map { ["OTIO_SCHEMA": "Marker.2", "name": $0.text, "color": "YELLOW", "marked_range": range($0.time, 0, fps), "metadata": [:] as [String: Any]] as [String: Any] }
        let o: [String: Any] = ["OTIO_SCHEMA": "Timeline.1", "name": title, "global_start_time": NSNull(), "metadata": [:] as [String: Any],
                                "tracks": ["OTIO_SCHEMA": "Stack.1", "name": "tracks", "children": tracks, "source_range": NSNull(), "effects": [], "markers": marks, "metadata": [:] as [String: Any]] as [String: Any]]
        return String(decoding: try JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
    }
}
