import Foundation

public struct TimeSpan: Codable, Hashable, Sendable {
    public var start: Double
    public var end: Double
    public init(_ start: Double, _ end: Double) { self.start = start; self.end = end }
    public var length: Double { max(0, end - start) }
    public var mid: Double { (start + end) / 2 }
    public func contains(_ t: Double) -> Bool { t >= start && t < end }
    public func overlap(_ o: TimeSpan) -> Double { max(0, min(end, o.end) - max(start, o.start)) }
}

/// Exact frame rate, so 29.97 stays 30000/1001 and edits land on frames.
public struct FrameRate: Codable, Hashable, Sendable {
    public var num: Int
    public var den: Int
    public init(num: Int, den: Int) { self.num = max(1, num); self.den = max(1, den) }
    public init(approx fps: Double) {
        let known: [(Int, Int)] = [(24000, 1001), (24, 1), (25, 1), (30000, 1001), (30, 1), (48, 1), (50, 1), (60000, 1001), (60, 1), (120, 1)]
        let f = fps.isFinite && fps > 1 ? fps : 30
        let best = known.min { abs(Double($0.0) / Double($0.1) - f) < abs(Double($1.0) / Double($1.1) - f) }!
        if abs(Double(best.0) / Double(best.1) - f) < 0.25 { self.init(num: best.0, den: best.1) } else { self.init(num: Int(f.rounded()), den: 1) }
    }
    public var fps: Double { Double(num) / Double(den) }
    public var frame: Double { Double(den) / Double(num) }
    public func frames(_ s: Double) -> Int { Int((s * fps).rounded()) }
    public func seconds(_ f: Int) -> Double { Double(f) * Double(den) / Double(num) }
    public func snap(_ s: Double) -> Double { seconds(frames(s)) }
    public func snapUp(_ s: Double) -> Double { seconds(Int((s * fps - 0.001).rounded(.up))) }
    public func snapDown(_ s: Double) -> Double { seconds(Int((s * fps + 0.001).rounded(.down))) }
}

public struct Word: Codable, Hashable, Sendable {
    public var text: String
    public var start: Double
    public var end: Double
    /// What speech recognition heard, kept when a person corrects the spelling.
    public var heard: String?
    /// Who said it, once someone has named the speakers.
    public var speaker: String?
    /// How sure speech recognition was, 0 to 1, when it wasn't very sure.
    public var sure: Double?
    public init(_ text: String, _ start: Double, _ end: Double) { self.text = text; self.start = start; self.end = end }
    public var span: TimeSpan { TimeSpan(start, end) }

    /// The same words with closer times from a second hearing. A word only one of them heard fits in between its neighbours.
    static func retimed(_ words: [Word], by other: [Word]) -> [Word] {
        let a = words.map { Script.norm($0.text) }, b = other.map { Script.norm($0.text) }
        var gone = Set<Int>(), new = Set<Int>()
        for c in b.difference(from: a) { switch c { case .remove(let i, _, _): gone.insert(i); case .insert(let i, _, _): new.insert(i) } }
        var out = words, sure = [Bool](repeating: false, count: words.count)
        for (i, j) in zip(a.indices.filter { !gone.contains($0) }, b.indices.filter { !new.contains($0) }) where abs(words[i].start - other[j].start) < 0.6 && other[j].end > other[j].start {
            out[i].start = other[j].start; out[i].end = other[j].end; sure[i] = true
        }
        // Runs of words without a better time keep their share of the room between the ones that have it.
        var i = 0
        while i < out.count {
            guard !sure[i] else { i += 1; continue }
            var z = i; while z + 1 < out.count, !sure[z + 1] { z += 1 }
            let low = i > 0 ? out[i - 1].end : 0, high = z + 1 < out.count ? max(low, out[z + 1].start) : .infinity
            let s = words[i].start, e = words[z].end
            if s < low || e > high {
                let from = max(s, low), to = max(from, min(e, high)), k = e > s && to > from ? (to - from) / (e - s) : 0
                // No room at all means the neighbours took it; the word shares the later one's start.
                for n in i...z { out[n].start = from + (words[n].start - s) * k; out[n].end = from + (words[n].end - s) * k }
            }
            i = z + 1
        }
        return out
    }
}

/// One recording the person imported. The file itself is never changed.
public struct SourceClip: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var path: String
    public var name: String
    public var duration: Double
    public var rate: FrameRate
    public var width: Int
    public var height: Int
    public var hasVideo: Bool
    public var hasAudio: Bool
    public var words: [Word]
    /// Loudness in dBFS, one value per 10 ms.
    public var levels: [Float]
    public var isImage = false
    /// Music, pictures and B-roll: available to place by hand, never cut automatically.
    public var extra = false
    public var voice = VoiceCleanup.off
    /// The language spoken, such as "fr_FR". Nil is English.
    public var language: String?
    /// The cut this clip shows, when it's a nested clip rather than a file.
    public var nest: UUID?
    /// The names of a 3D model's animations. Nil for everything else.
    public var motions: [String]?
    public var locale: Locale { Locale(identifier: language ?? "en_US") }
    public init(id: UUID = UUID(), path: String, name: String, duration: Double, rate: FrameRate = FrameRate(num: 30, den: 1),
                width: Int = 0, height: Int = 0, hasVideo: Bool = true, hasAudio: Bool = true, words: [Word] = [], levels: [Float] = []) {
        self.id = id; self.path = path; self.name = name; self.duration = duration; self.rate = rate
        self.width = width; self.height = height; self.hasVideo = hasVideo; self.hasAudio = hasAudio
        self.words = words; self.levels = levels
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id); path = try c.decode(String.self, forKey: .path); name = try c.decode(String.self, forKey: .name)
        duration = try c.decode(Double.self, forKey: .duration); rate = try c.decode(FrameRate.self, forKey: .rate)
        width = try c.decode(Int.self, forKey: .width); height = try c.decode(Int.self, forKey: .height)
        hasVideo = try c.decode(Bool.self, forKey: .hasVideo); hasAudio = try c.decode(Bool.self, forKey: .hasAudio)
        words = try c.decode([Word].self, forKey: .words); levels = try c.decode([Float].self, forKey: .levels)
        isImage = try c.decodeIfPresent(Bool.self, forKey: .isImage) ?? false
        extra = try c.decodeIfPresent(Bool.self, forKey: .extra) ?? false
        voice = try c.decodeIfPresent(VoiceCleanup.self, forKey: .voice) ?? .off
        language = try c.decodeIfPresent(String.self, forKey: .language)
        nest = try c.decodeIfPresent(UUID.self, forKey: .nest)
        motions = try c.decodeIfPresent([String].self, forKey: .motions)
    }
    public var url: URL { URL(fileURLWithPath: path) }

    public func level(at t: Double) -> Float {
        guard !levels.isEmpty else { return -90 }
        return levels[min(max(Int(t * 100), 0), levels.count - 1)]
    }
    /// The best instant for a join close to a known one: quiet, but not far.
    func quietest(near t: Double, within d: Double = 0.03) -> Double {
        let a = max(0, Int(((t - d) * 100).rounded())), b = min(levels.count - 1, Int(((t + d) * 100).rounded()))
        guard a < b else { return t }
        func cost(_ i: Int) -> Double { Double(levels[i]) + 200 * abs((Double(i) + 0.5) / 100 - t) }
        return (Double((a...b).min { cost($0) < cost($1) }!) + 0.5) / 100
    }
    /// Average energy of the voiced part of a span, in dBFS.
    public func speechLevel(in s: TimeSpan) -> Double? {
        guard !levels.isEmpty else { return nil }
        let a = max(0, Int(s.start * 100)), b = min(levels.count, Int(s.end * 100))
        guard a < b else { return nil }
        let v = levels[a..<b].filter { $0 > -50 }
        guard v.count >= 8 else { return nil }
        let e = v.reduce(0.0) { $0 + pow(10, Double($1) / 10) } / Double(v.count)
        return 10 * log10(e)
    }
}

/// A piece of a source on the main track. Pieces play back to back in array order.
public struct Segment: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var source: UUID
    public var start: Double
    public var end: Double
    public var volumeDB: Double
    /// 2 plays twice as fast. Always chosen so the piece lasts a whole number of frames.
    public var speed = 1.0
    /// With a value, speed changes evenly from `speed` at the first frame to this at the last.
    public var rampTo: Double?
    /// Draws the in-between frames when played slowly.
    public var smooth = false
    public var reversed = false
    /// Above zero, the piece is a still of the frame at `start`, held this many seconds.
    public var freeze = 0.0
    public var muted = false
    public var look = Look()
    /// How this piece comes in from the one before.
    public var transition: Transition?
    /// Seconds this piece's sound starts before its picture (J cut). Below zero, the sound of the piece before carries on under this one (L cut).
    public var lead = 0.0
    /// Keeps its place but shows nothing and makes no sound.
    public var off = false
    /// Seconds of footage that can be written out backwards, or drawn with extra frames.
    public static let longestReverse = 120.0, longestSmooth = 60.0
    public init(id: UUID = UUID(), source: UUID, start: Double, end: Double, volumeDB: Double = 0) {
        self.id = id; self.source = source; self.start = start; self.end = end; self.volumeDB = volumeDB
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id); source = try c.decode(UUID.self, forKey: .source)
        start = try c.decode(Double.self, forKey: .start); end = try c.decode(Double.self, forKey: .end); volumeDB = try c.decode(Double.self, forKey: .volumeDB)
        speed = min(max(try c.decodeIfPresent(Double.self, forKey: .speed) ?? 1, 0.05), 32)
        reversed = try c.decodeIfPresent(Bool.self, forKey: .reversed) ?? false
        freeze = try c.decodeIfPresent(Double.self, forKey: .freeze) ?? 0
        muted = try c.decodeIfPresent(Bool.self, forKey: .muted) ?? false
        look = try c.decodeIfPresent(Look.self, forKey: .look) ?? Look()
        transition = try c.decodeIfPresent(Transition.self, forKey: .transition)
        rampTo = try c.decodeIfPresent(Double.self, forKey: .rampTo).map { min(max($0, 0.05), 32) }
        smooth = try c.decodeIfPresent(Bool.self, forKey: .smooth) ?? false
        lead = try c.decodeIfPresent(Double.self, forKey: .lead) ?? 0
        off = try c.decodeIfPresent(Bool.self, forKey: .off) ?? false
    }
    /// Seconds on the timeline.
    public var length: Double { freeze > 0 ? freeze : max(0, end - start) / (rampTo.map { (speed + $0) / 2 } ?? speed) }
    public func speed(at offset: Double) -> Double { guard let r = rampTo, length > 0 else { return speed }; return speed + (r - speed) * min(max(offset / length, 0), 1) }
    /// Footage used up after this long on the timeline.
    private func used(_ o: Double) -> Double {
        guard let r = rampTo, length > 0 else { return o * speed }
        if o < 0 { return o * speed }
        if o > length { return end - start + (o - length) * r }
        return speed * o + (r - speed) * o * o / (2 * length)
    }
    private func after(_ x: Double) -> Double {
        guard let r = rampTo, length > 0, x > 0 else { return x / speed }
        if x > end - start { return length + (x - (end - start)) / r }
        return 2 * x / (speed + max(0, speed * speed + 2 * (r - speed) / length * x).squareRoot())
    }
    /// The footage it uses. A still uses no footage time.
    public var span: TimeSpan { freeze > 0 ? TimeSpan(start, start) : TimeSpan(start, end) }
    public func source(at offset: Double) -> Double { freeze > 0 ? start : reversed ? end - used(offset) : start + used(offset) }
    public func offset(of t: Double) -> Double { freeze > 0 ? 0 : after(reversed ? end - t : t - start) }
    /// Plays forwards at one speed, so its sound can run past its picture.
    var steady: Bool { freeze == 0 && !reversed && rampTo == nil }
    /// True when the next piece carries straight on, so the join can't be seen or heard.
    public func runs(into n: Segment, rate: FrameRate) -> Bool {
        source == n.source && freeze == 0 && n.freeze == 0 && !reversed && !n.reversed && speed == n.speed && rampTo == nil && n.rampTo == nil && n.lead == 0 && muted == n.muted && off == n.off && abs(end - n.start) < rate.frame * 0.5
    }
}

public enum RemovalKind: String, Codable, CaseIterable, Sendable {
    case pause, filler, retake, tangent, manual
}

/// Something that was left out, and why.
public struct Removal: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var source: UUID
    public var span: TimeSpan
    public var kind: RemovalKind
    public var text: String
    public var reason: String
    /// For retakes: the take that was used instead.
    public var usedInstead: TimeSpan?
    /// Set when leaving this out may change what the speaker meant.
    public var risk: String?
    public var approved: Bool
    /// The footage a cut by hand really took out, so putting it back doesn't bring back pauses that were already gone.
    public var took: [TimeSpan]?
    /// What had already been left out in the same place.
    public var under: [Removal]?
    public init(id: UUID = UUID(), source: UUID, span: TimeSpan, kind: RemovalKind, text: String = "", reason: String,
                usedInstead: TimeSpan? = nil, risk: String? = nil, approved: Bool = false) {
        self.id = id; self.source = source; self.span = span; self.kind = kind; self.text = text
        self.reason = reason; self.usedInstead = usedInstead; self.risk = risk; self.approved = approved
    }
}

public enum CutKind: String, Codable, CaseIterable, Sendable {
    case tight, story, natural, short
    /// What's inside a nested clip.
    case nest
    /// A timeline someone added themselves.
    case own
    /// The three versions made from every recording.
    public static let main: [CutKind] = [.tight, .story, .natural]
    public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    public var blurb: String {
        switch self {
        case .tight: "Shortest version. Short pauses, no repeats, no side remarks."
        case .story: "Keeps the thread and some breathing room. Side remarks go."
        case .natural: "Closest to how you said it. Only repeats and long gaps go."
        case .short: "A short clip from the longer video."
        case .nest: "The inside of a nested clip."
        case .own: "A timeline of your own. New cuts never replace it."
        }
    }
}

public struct ReviewNote: Codable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case clippedWord, wrongWords, longPause, loudnessJump, shortClip, blink, soft, framing, jump, leftOut }
    public var id: UUID
    public var kind: Kind
    /// Position in the cut, in seconds.
    public var time: Double
    public var text: String
    public init(id: UUID = UUID(), kind: Kind, time: Double, text: String) { self.id = id; self.kind = kind; self.time = time; self.text = text }
}

public struct Cut: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var kind: CutKind
    public var segments: [Segment]
    public var removals: [Removal]
    public var notes: [ReviewNote]
    /// What the review did, in words a person can read. Empty until the cut has been reviewed.
    public var reviewLog: [String]
    /// Segments as they were when last reviewed; a mismatch means the review is out of date.
    public var reviewedSegments: [Segment]?
    public var name: String?
    /// Everything that isn't the main track: overlays, titles, music and other sound.
    public var items: [Item] = []
    public var markers: [Marker] = []
    public var canvas = Canvas()
    public var captions = Captions() {
        didSet {   // a lower third still in its usual place keeps clear of the captions
            let was = TitleText.lowerThirdHeight(oldValue), now = TitleText.lowerThirdHeight(captions)
            guard was != now else { return }
            for i in items.indices where items[i].title?.style == .lowerThird && abs(items[i].look[.y] - was) < 1e-6 { items[i].look[.y] = now }
        }
    }
    /// Applied to the whole mix, set by loudness matching.
    public var gainDB = 0.0
    /// Mixer strips: "voice" is the main track, "sound 1" the first sound lane, "overlay 1" the first overlay's sound.
    public var mixer: [String: Channel] = [:]
    /// Locked or hidden tracks: "main", "overlay 1", "sound 1" and so on.
    public var tracks: [String: Track] = [:]
    public init(id: UUID = UUID(), kind: CutKind, segments: [Segment], removals: [Removal] = [], notes: [ReviewNote] = [], reviewLog: [String] = []) {
        self.id = id; self.kind = kind; self.segments = segments; self.removals = removals; self.notes = notes; self.reviewLog = reviewLog
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id); kind = try c.decode(CutKind.self, forKey: .kind)
        segments = try c.decode([Segment].self, forKey: .segments); removals = try c.decode([Removal].self, forKey: .removals)
        notes = try c.decode([ReviewNote].self, forKey: .notes); reviewLog = try c.decode([String].self, forKey: .reviewLog)
        reviewedSegments = try c.decodeIfPresent([Segment].self, forKey: .reviewedSegments)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        items = try c.decodeIfPresent([Item].self, forKey: .items) ?? []
        markers = try c.decodeIfPresent([Marker].self, forKey: .markers) ?? []
        canvas = try c.decodeIfPresent(Canvas.self, forKey: .canvas) ?? Canvas()
        captions = try c.decodeIfPresent(Captions.self, forKey: .captions) ?? Captions()
        gainDB = try c.decodeIfPresent(Double.self, forKey: .gainDB) ?? 0
        mixer = try c.decodeIfPresent([String: Channel].self, forKey: .mixer) ?? [:]
        tracks = try c.decodeIfPresent([String: Track].self, forKey: .tracks) ?? [:]
    }
    public var title: String { name ?? kind.title }
    /// Where the main track ends.
    public var duration: Double { segments.reduce(0) { $0 + $1.length } }
    /// Colour and position changes don't affect what the review listened to.
    public var reviewIsCurrent: Bool {
        guard let r = reviewedSegments, r.count == segments.count else { return false }
        return zip(r, segments).allSatisfy { $0.source == $1.source && $0.start == $1.start && $0.end == $1.end && $0.speed == $1.speed && $0.rampTo == $1.rampTo && $0.lead == $1.lead && $0.reversed == $1.reversed && $0.freeze == $1.freeze && $0.volumeDB == $1.volumeDB && $0.muted == $1.muted && $0.off == $1.off }
    }
}

public struct Project: Codable, Hashable, Sendable {
    public var version = 1
    public var clips: [SourceClip]
    public var cuts: [Cut]
    /// Where the speaker's face is over time, by clip.
    public var faces: [UUID: [Face]] = [:]
    public var brief = Brief()
    /// Cuts as they were at moments someone chose to keep.
    public var versions: [Version] = []
    /// Translated captions: language, then the line as spoken, then the line in that language.
    public var translations: [String: [String: String]] = [:]
    /// What can be seen in footage, for search and B-roll ideas.
    public var sights: [UUID: [Sight]] = [:]
    /// Recordings of the same moment, lined up so the picture can switch between them.
    public var cameras: [[Camera]] = []
    /// Unusual words someone has said are right.
    public var knownWords: [String]?
    public init(clips: [SourceClip] = [], cuts: [Cut] = []) { self.clips = clips; self.cuts = cuts }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        clips = try c.decode([SourceClip].self, forKey: .clips); cuts = try c.decode([Cut].self, forKey: .cuts)
        faces = try c.decodeIfPresent([UUID: [Face]].self, forKey: .faces) ?? [:]
        brief = try c.decodeIfPresent(Brief.self, forKey: .brief) ?? Brief()
        versions = try c.decodeIfPresent([Version].self, forKey: .versions) ?? []
        translations = try c.decodeIfPresent([String: [String: String]].self, forKey: .translations) ?? [:]
        sights = try c.decodeIfPresent([UUID: [Sight]].self, forKey: .sights) ?? [:]
        cameras = try c.decodeIfPresent([[Camera]].self, forKey: .cameras) ?? []
        knownWords = try c.decodeIfPresent([String].self, forKey: .knownWords)
    }
    public func clip(_ id: UUID) -> SourceClip? { clips.first { $0.id == id } }
    public var rate: FrameRate { clips.first(where: { $0.hasVideo && !$0.isImage && !$0.extra })?.rate ?? clips.first(where: { $0.hasVideo && !$0.isImage })?.rate ?? FrameRate(num: 30, den: 1) }

    public func save(to url: URL) throws {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        try e.encode(self).write(to: url, options: .atomic)
    }
    public static func load(_ url: URL) throws -> Project {
        let p = try JSONDecoder().decode(Project.self, from: Data(contentsOf: url))
        guard p.version == 1 else { throw ManiaicError("This project was made with a newer version of MANIAIC.") }
        return p.withSolids()
    }
}

public struct Version: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var name: String
    public var date: Date
    public var cuts: [Cut]
    public init(_ name: String, cuts: [Cut], date: Date = Date()) { self.name = name; self.cuts = cuts; self.date = date }
}

/// What one frame of a clip shows, in plain words.
public struct Sight: Codable, Hashable, Sendable {
    public var time: Double
    public var labels: [String]
    /// Writing in the picture.
    public var text: String
    public init(time: Double, labels: [String], text: String = "") { self.time = time; self.labels = labels; self.text = text }
}

public struct ManiaicError: LocalizedError, Sendable {
    public let message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}
