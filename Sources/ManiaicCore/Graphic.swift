import CoreGraphics
import CoreImage
import Foundation

/// A moving design on the timeline: a template with your words, colours and photos, or a single shape, arrow, sticker or background.
public struct Graphic: Codable, Hashable, Sendable {
    public var design: Design
    /// Its words, in the order the design asks for them.
    public var words: [String]
    public var colours: [String]
    public var font: String?
    /// Photos or footage from the project it shows.
    public var photos: [UUID]?
    /// How fast it moves. 1 is as designed.
    public var pace: Double?
    public init(_ d: Design) { design = d; words = d.plan.words.map(\.1); colours = d.plan.colours }
    /// Swaps the design and keeps what still fits: words that were changed, the font and the photos.
    public mutating func become(_ d: Design) {
        let was = design.plan.words.map(\.1); var n = Graphic(d); for i in n.words.indices where words.indices.contains(i) && (!was.indices.contains(i) || words[i] != was[i]) { n.words[i] = words[i] }
        n.font = font; n.pace = pace; if d.plan.photos > 0 { n.photos = photos }; self = n
    }
    public var name: String { words.first { !$0.isEmpty }.map { "\(design.title): \($0.replacingOccurrences(of: "\n", with: ", "))" } ?? design.title }
}

public enum Design: String, Codable, CaseIterable, Sendable {
    // Big words
    case slam, poster, rolling, echo, ticker, split, marker, drop, wave, decode, badge
    // Name tags
    case tagLine, tagBlock, tagTwo, tagFace, tagNews, tagCorner, tagHandle
    // Photos
    case cardStack, photoWall, carousel, polaroids, filmStrip, panels, floating, beforeAfter, tiles, phone, browser
    // Numbers and lists
    case counter, bars, ring, checklist, steps, versus, timeline, threeStats, progress
    // Social
    case subscribe, like, chat, comment, notification, search, nowPlaying, poll
    // Openers and ends
    case countdown, chapter, curtains, endScreen, credits, bigQuote
    // Shapes
    case square, round, circle, triangle, star, heart, hexagon, diamond, hoop, frame, burst, bubble, blob
    // Arrows and lines
    case arrow, curved, both, handArrow, line, dashes, underline, scribble, circled, crossOut, tick, bracket
    // Stickers
    case emoji, stamp, ribbon, live, wow, sale, tape, sparkle
    // Backdrops
    case gradient, aurora, rays, dots, grid, waves, paper, spotlight, bokeh, stripes, confettiDots

    public enum Group: String, CaseIterable, Sendable {
        case words = "Big words", tags = "Name tags", photos = "Photos", numbers = "Numbers and lists", social = "Social", ends = "Openers and ends"
        case shapes = "Shapes", lines = "Arrows and lines", stickers = "Stickers", backdrops = "Backdrops"
        /// Templates move by themselves and carry words or photos; elements are single pieces.
        public var isElement: Bool { switch self { case .shapes, .lines, .stickers, .backdrops: true; default: false } }
        public var designs: [Design] { Design.allCases.filter { $0.plan.group == self } }
    }

    public struct Plan: Sendable {
        public let title: String, group: Group, seconds: Double
        /// What each piece of text is for, and what it says until it's changed.
        public let words: [(String, String)]
        public let colours: [String]
        /// How many photos it shows. 0 when it shows none.
        public let photos: Int
        /// Its own size when it isn't the whole frame, in shares of the shorter side, and where it starts out.
        let size: CGSize?, x: Double, y: Double
        /// Other words people use for it.
        public let also: String
    }
    public var title: String { plan.title }
    public var plan: Plan { Self.plans[self]! }
    /// The picture's size in points on a canvas of this size.
    func size(_ canvas: CGSize) -> CGSize { let u = unit(canvas); return plan.size.map { CGSize(width: $0.width * u, height: $0.height * u) } ?? canvas }
    /// What 1 is in points: the shorter side, or less when the design would be too wide for the frame.
    func unit(_ canvas: CGSize) -> Double { let u = min(canvas.width, canvas.height); return plan.size.map { min(u, canvas.width * 0.94 / $0.width) } ?? u }
    /// Where it starts out in a frame of this shape, wholly inside it.
    func home(_ canvas: CGSize) -> (x: Double, y: Double) {
        guard plan.size != nil, canvas.width > 0, canvas.height > 0 else { return (plan.x, plan.y) }
        let s = size(canvas), w = max(0, 0.48 - s.width / canvas.width / 2), h = max(0, 0.48 - s.height / canvas.height / 2)
        return (min(max(plan.x, -w), w), min(max(plan.y, -h), h))
    }
    public var fillsFrame: Bool { plan.size == nil }

    private static let plans: [Design: Plan] = {
        var o: [Design: Plan] = [:]; var g = Group.words
        func p(_ d: Design, _ title: String, _ seconds: Double, _ words: [(String, String)] = [], _ colours: [String], photos: Int = 0, size: (Double, Double)? = nil, x: Double = 0, y: Double = 0, _ also: String = "") {
            o[d] = Plan(title: title, group: g, seconds: seconds, words: words, colours: colours, photos: photos, size: size.map { CGSize(width: $0.0, height: $0.1) }, x: x, y: y, also: also)
        }
        let amber = "#FFB454", ink = "#111113", white = "#FFFFFF", coral = "#FF5A4E", blue = "#3D7BFF", green = "#2FBF71"
        p(.slam, "Slam", 3, [("Words", "Every word hits hard")], [white, amber], "kinetic typography one by one punch")
        p(.poster, "Poster", 3.5, [("Lines", "Make it\nbig and\nloud")], [white, amber], "kinetic typography stack lines")
        p(.rolling, "Rolling word", 5, [("Start", "We make"), ("Words that change", "videos\nfilms\nshorts\nmagic")], [white, amber], "rotate swap changing slot")
        p(.echo, "Echo", 4, [("Word", "ON REPEAT")], [white, coral], "repeat outline rows")
        p(.ticker, "Ticker", 5, [("Words", "Out now"), ("Second band", "Watch till the end")], [amber, ink, coral], "marquee scrolling band tape")
        p(.split, "Rising line", 3.5, [("Top", "The story"), ("Bottom", "behind the shot")], [white, amber], "reveal split title")
        p(.marker, "Marker", 3.5, [("Words", "This is the part\nthat matters")], [ink, "#FFE14D"], "highlighter highlight sweep")
        p(.drop, "Falling letters", 3, [("Word", "Bounce")], [white, amber], "letters drop bounce")
        p(.wave, "Wave", 4, [("Word", "Good vibes")], [white, "#7FD6FF"], "letters wobble float")
        p(.decode, "Decode", 3, [("Words", "TOP SECRET")], ["#7DFFB2", ink], "scramble hacker matrix")
        p(.badge, "Spinning badge", 5, [("Around", "Brand new episode"), ("Middle", "★")], [ink, amber], size: (0.42, 0.42), x: 0.36, y: 0.26, "circle seal rotating text")
        g = .tags
        p(.tagLine, "Line", 4, [("Name", "Your name"), ("What you do", "What you do")], [white, amber], size: (0.86, 0.2), x: -0.2, y: -0.32, "lower third")
        p(.tagBlock, "Block", 4, [("Name", "Your name"), ("What you do", "What you do")], [amber, ink], size: (0.86, 0.2), x: -0.2, y: -0.32, "lower third box")
        p(.tagTwo, "Two tone", 4, [("Name", "Your name"), ("What you do", "What you do")], [blue, white], size: (0.86, 0.2), x: -0.2, y: -0.32, "lower third slanted sport")
        p(.tagFace, "With a photo", 4, [("Name", "Your name"), ("What you do", "What you do")], [ink, amber], photos: 1, size: (0.86, 0.2), x: -0.2, y: -0.32, "lower third avatar portrait")
        p(.tagNews, "Headline", 5, [("Headline", "Something just happened"), ("Label", "UPDATE"), ("Line below", "More on this in a moment")], [coral, white, ink], size: (1.5, 0.24), y: -0.33, "news breaking lower third bar")
        p(.tagCorner, "Corner", 4, [("Words", "Bengaluru, India")], [white, coral], size: (0.6, 0.1), x: -0.3, y: 0.4, "place location pin")
        p(.tagHandle, "Handle", 4, [("Handle", "@yourname"), ("Above", "Follow along")], [coral, white], size: (0.62, 0.17), x: -0.28, y: -0.34, "social username lower third")
        g = .photos
        p(.cardStack, "Card stack", 5, [], [], photos: 5, "photos deal deck")
        p(.photoWall, "Photo wall", 6, [], ["#0E0F13"], photos: 12, "grid collage 3d")
        p(.carousel, "3D carousel", 6, [], [], photos: 7, "spin ring rotate gallery")
        p(.polaroids, "Polaroids", 5, [("Captions", "Day one\nOn the road\nMade it")], [ink], photos: 3, "instant photos memories")
        p(.filmStrip, "Film strip", 6, [], [ink], photos: 6, "cinema reel roll")
        p(.panels, "Panels", 4, [], [white], photos: 4, "split screen columns")
        p(.floating, "Floating photo", 5, [("Caption", "")], [white], photos: 1, "3d tilt screenshot hero")
        p(.beforeAfter, "Before and after", 5, [("Left", "Before"), ("Right", "After")], [white], photos: 2, "compare wipe slider")
        p(.tiles, "Tiles", 5, [], [], photos: 9, "mosaic flip grid")
        p(.phone, "Phone", 5, [], ["#16171B"], photos: 1, size: (0.5, 0.96), "mobile app screen device mockup")
        p(.browser, "Browser", 5, [("Address", "yourwebsite.com")], ["#E9EAEE"], photos: 1, size: (1.3, 0.86), "website window mockup screenshot")
        g = .numbers
        p(.counter, "Counter", 3.5, [("Number", "10,000"), ("Below", "people watched this")], [white, amber], "count up statistic")
        p(.bars, "Bar chart", 5, [("Title", "Views each month"), ("Bars, one on a line", "Jan 20\nFeb 34\nMar 48\nApr 90")], [amber, white, ink], size: (1.3, 0.8), "graph chart data")
        p(.ring, "Ring", 4, [("Percent", "72%"), ("Below", "finished")], [amber, white, "#3A3B42"], size: (0.56, 0.6), "circle chart percent pie donut")
        p(.checklist, "Checklist", 5, [("Title", "Before you start"), ("Things, one on a line", "Charge the camera\nClear the card\nPress record")], [green, white, ink], size: (1.1, 0.8), "todo ticks list")
        p(.steps, "Steps", 6, [("Steps, one on a line", "Film it\nDrop it in\nShare it")], [amber, white, ink], "how to numbers process")
        p(.versus, "Versus", 4, [("Left", "Then"), ("Right", "Now"), ("Middle", "VS")], [coral, blue, white], "compare battle against split")
        p(.timeline, "Timeline", 6, [("Moments, one on a line", "2021 The idea\n2023 First version\n2025 Out in the world")], [amber, white], "history dates years")
        p(.threeStats, "Three numbers", 4.5, [("Numbers, one on a line", "24 countries\n180 days\n1 backpack")], [amber, white], "statistics facts")
        p(.progress, "Progress bar", 5, [("Label", "")], [coral, "#FFFFFF55"], size: (1.5, 0.07), y: 0.46, "loading time left")
        g = .social
        p(.subscribe, "Subscribe", 4, [("Button", "Subscribe"), ("After the press", "Subscribed")], ["#FF2D3D", white, "#4A4C55"], size: (0.7, 0.2), y: -0.3, "youtube button bell click")
        p(.like, "Hearts", 3.5, [("Count", "1,204")], ["#FF3B6B", white], size: (0.5, 0.7), x: 0.3, y: -0.1, "like love reaction")
        p(.chat, "Messages", 6, [("Messages, one on a line. Start yours with >", "Did you see it?\n>See what?\nThe new video!\n>On my way")], [blue, "#E9E9EE"], size: (0.9, 0.9), "text imessage bubbles conversation")
        p(.comment, "Comment", 4.5, [("Name", "Someone nice"), ("Comment", "This is the best thing I have watched all week")], [white, ink, amber], photos: 1, size: (1.1, 0.34), "reply review testimonial")
        p(.notification, "Notification", 4, [("App", "MESSAGES"), ("Title", "You have news"), ("Words", "Open this before everyone else does")], ["#F4F4F7", ink, blue], size: (0.95, 0.24), y: 0.34, "alert phone popup")
        p(.search, "Search", 4, [("Words", "how to edit a video fast")], [white, ink], size: (1.1, 0.16), "google type box query")
        p(.nowPlaying, "Now playing", 6, [("Song", "Song name"), ("By", "Who made it")], [ink, white, amber], photos: 1, size: (0.92, 0.26), x: -0.2, y: -0.3, "music spotify audio player sound")
        p(.poll, "Poll", 5, [("Question", "Which one is better?"), ("Answers, one on a line", "The first 68%\nThe second 32%")], [blue, white, ink], size: (1.0, 0.62), "vote question survey")
        g = .ends
        p(.countdown, "Countdown", 4, [("From", "3"), ("Last word", "GO")], [white, ink, amber], "timer 321 leader start")
        p(.chapter, "Chapter card", 3.5, [("Number", "01"), ("Title", "Where it begins")], ["#14151A", white, amber], "section part title card")
        p(.curtains, "Colour sweep", 3, [("Title", "Here we go")], [coral, amber, blue, white], "opener intro panels wipe")
        p(.endScreen, "End screen", 8, [("Title", "Thanks for watching"), ("Left", "Watch next"), ("Right", "Subscribe")], ["#14151A", white, amber], "outro youtube")
        p(.credits, "Credits", 8, [("Lines", "Filmed by\nYour name\n\nEdited by\nYour name\n\nMusic\nWho made it")], [white, amber], "rolling scroll names outro")
        p(.bigQuote, "Big quote", 5, [("Quote", "Say the line worth repeating"), ("Who said it", "Someone wise")], [white, amber], "testimonial words")
        g = .shapes
        for (d, n, c, a) in [(Design.square, "Square", amber, "rectangle box"), (.round, "Rounded square", blue, "rectangle box"), (.circle, "Circle", coral, "dot round"), (.triangle, "Triangle", green, ""), (.star, "Star", "#FFD23F", ""), (.heart, "Heart", "#FF3B6B", "love"), (.hexagon, "Hexagon", "#8A63FF", ""), (.diamond, "Diamond", "#38C6E8", ""), (.hoop, "Ring", white, "circle outline"), (.frame, "Frame", white, "box outline rectangle"), (.burst, "Burst", amber, "explosion spiky"), (.bubble, "Speech bubble", white, "talk chat"), (.blob, "Blob", "#FF8FB1", "organic")] {
            p(d, n, 3, d == .bubble || d == .burst ? [("Words", d == .bubble ? "Hello!" : "")] : [], [c], size: (0.4, 0.4), a)
        }
        g = .lines
        for (d, n, c, w, h, a) in [(Design.arrow, "Arrow", white, 0.5, 0.2, "point"), (.curved, "Curved arrow", amber, 0.42, 0.36, "point bend"), (.both, "Two-way arrow", white, 0.5, 0.2, "double"), (.handArrow, "Hand-drawn arrow", coral, 0.46, 0.34, "point sketch loop"), (.line, "Line", white, 0.6, 0.06, "rule divider"), (.dashes, "Dashed line", white, 0.6, 0.06, "route"), (.underline, "Underline", amber, 0.6, 0.1, "hand drawn"), (.scribble, "Scribble", coral, 0.5, 0.18, "zigzag hand drawn"), (.circled, "Circle it", coral, 0.56, 0.32, "hand drawn ring highlight"), (.crossOut, "Cross", coral, 0.32, 0.32, "wrong no x"), (.tick, "Tick", green, 0.36, 0.3, "check yes right"), (.bracket, "Brackets", white, 0.6, 0.4, "corners focus viewfinder")] {
            p(d, n, 3, [], [c], size: (w, h), a)
        }
        g = .stickers
        p(.emoji, "Emoji", 3, [("Emoji", "🔥")], [], size: (0.32, 0.32), "smiley face reaction")
        p(.stamp, "Stamp", 3, [("Words", "APPROVED")], ["#E23B3B"], size: (0.6, 0.24), "rubber ink")
        p(.ribbon, "Ribbon", 3, [("Words", "Best of all")], [coral, white], size: (0.7, 0.16), "banner award")
        p(.live, "Live", 5, [("Words", "LIVE")], ["#FF2D3D", white], size: (0.3, 0.11), x: -0.38, y: 0.4, "rec recording")
        p(.wow, "Comic burst", 3, [("Words", "WOW!")], ["#FFD23F", coral, ink], size: (0.56, 0.5), "pow boom bang")
        p(.sale, "Price tag", 3, [("Words", "50% off")], [green, white], size: (0.5, 0.2), "sale discount shop")
        p(.tape, "Tape", 3, [("Words", "do not touch")], ["#F5D90A", ink], size: (0.8, 0.13), "warning label")
        p(.sparkle, "Sparkles", 3, [], ["#FFF3C4"], size: (0.4, 0.4), "shine twinkle magic")
        g = .backdrops
        for (d, n, c, a) in [(Design.gradient, "Gradient", ["#FF7A59", "#6A3DE8"], "colour fade"), (.aurora, "Aurora", ["#0B1030", "#2EE6A8", "#6B5BFF"], "northern lights glow"), (.rays, "Sun rays", ["#FFB03A", "#FF8A1F"], "burst comic retro"), (.dots, "Dots", ["#17181D", "#3A3C46"], "pattern halftone"), (.grid, "Neon grid", ["#12061F", "#FF3EA5", "#35E0FF"], "synthwave retro 80s"), (.waves, "Waves", ["#0E2A47", "#1F6FB2", "#48B6E8"], "sea water"), (.paper, "Paper", ["#F3EDE0"], "texture notebook"), (.spotlight, "Spotlight", ["#101116", "#3A4058"], "stage studio dark"), (.bokeh, "Soft lights", ["#1A1026", "#FFB454", "#FF6B9A"], "blur bubbles"), (.stripes, "Stripes", ["#2B2D36", "#33363F"], "diagonal pattern"), (.confettiDots, "Party", ["#FFF6E5", "#FF5A4E", "#3D7BFF", "#2FBF71", "#FFB454"], "birthday confetti")] {
            p(d, n, 5, [], c, "background " + a)
        }
        return o
    }()
}

public extension Item {
    /// A design ready for the timeline, where it usually sits.
    static func graphic(_ g: Graphic, at: Double, seconds: Double? = nil, canvas: CGSize = CGSize(width: 1920, height: 1080)) -> Item {
        var i = Item(kind: .graphic, at: at, length: seconds ?? g.design.plan.seconds); i.graphic = g; let h = g.design.home(canvas); i.look[.x] = h.x; i.look[.y] = h.y; return i
    }
}

public extension Cut {
    /// Changes the frame's shape. Designs that haven't been moved find their place in the new one.
    mutating func reshape(_ s: Canvas.Shape, _ p: Project) {
        let was = Compositor.renderSize(self, p, short: 1080); canvas.shape = s; let now = Compositor.renderSize(self, p, short: 1080)
        for i in items.indices { guard let d = items[i].graphic?.design, items[i].look.keys[.x] == nil, items[i].look.keys[.y] == nil else { continue }; let a = d.home(was), b = d.home(now); if abs(items[i].look[.x] - a.x) < 1e-6, abs(items[i].look[.y] - a.y) < 1e-6 { items[i].look[.x] = b.x; items[i].look[.y] = b.y } }
    }
}

public extension Project {
    /// Pictures a design can start with: photos first, then footage.
    func pictures(_ most: Int) -> [UUID] { let c = clips.filter { $0.hasVideo && !$0.isSolid && $0.nest == nil && !$0.isModel }; return Array((c.filter(\.isImage) + c.filter { !$0.isImage }).prefix(most).map(\.id)) }
}
