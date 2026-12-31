import AppKit
import CoreImage

/// Draws the caption styles that move, word by word.
enum CaptionPainter {
    private static let cache: NSCache<NSString, CIImage> = { let c = NSCache<NSString, CIImage>(); c.countLimit = 300; return c }()
    /// How one word looks at a moment.
    private struct State: Hashable {
        var alpha = 1.0, scale = 1.0, lift = 0.0, turn = 0.0
        /// Towards the accent colour, 0 to 1, and how much of the word is filled with it from the left.
        var hot = 0.0, fill = 0.0
        var letters: Int?
        func rounded() -> State { var s = self; s.alpha = (alpha * 50).rounded() / 50; s.scale = (scale * 200).rounded() / 200; s.lift = (lift * 100).rounded() / 100; s.turn = (turn * 200).rounded() / 200; s.hot = (hot * 20).rounded() / 20; s.fill = (fill * 80).rounded() / 80; return s }
    }
    private struct Placed { let text: String, font: NSFont, box: CGRect, line: Int }

    static func font(_ c: Captions, _ size: Double) -> NSFont {
        TextPainter.font(c.font ?? { switch c.style { case .typewriter: "Menlo Bold"; case .film: "Baskerville SemiBold Italic"; case .neon: "Avenir Next Bold"; case .clean, .box, .spotlight, .underline: "Avenir Next Demi Bold"; default: "Avenir Next Heavy" } }(), size)
    }
    private static func ease(_ x: Double) -> Double { let k = min(max(x, 0), 1); return 1 - pow(1 - k, 3) }
    /// Runs a little past the end and comes back.
    private static func spring(_ x: Double) -> Double { let k = min(max(x, 0), 1) - 1; return 1 + 2.7 * k * k * k + 1.7 * k * k }

    private static func state(_ c: Captions, _ l: CaptionLine, _ n: Int, _ active: Int?, _ t: Double) -> State {
        let w = l.words[n], since = t + 0.02 - w.start, live = active == n; var s = State()
        switch c.style {
        case .pop:
            let next = n + 1 < l.words.count ? l.words[n + 1].start - 0.02 : .infinity
            if since >= 0 { s.scale = 1 + 0.17 * (live ? spring(since / 0.16) : 1 - ease((t - next) / 0.1)); s.hot = live ? 1 : 0 }
        case .marker: s.hot = live ? 1 : 0
        case .karaoke: s.fill = min(max(since / max(0.08, w.end - w.start), 0), 1)
        case .build: s.alpha = since < 0 ? 0 : ease(since / 0.18); s.lift = -0.35 * (1 - ease(since / 0.22))
        case .bounce: s.alpha = since < 0 ? 0 : min(1, since / 0.05); s.scale = 0.35 + 0.65 * spring(since / 0.24); s.turn = 0.12 * (1 - ease(since / 0.24)) * (n % 2 == 0 ? 1 : -1); s.hot = n % 3 == 2 || l.words.count < 3 && n == l.words.count - 1 ? 1 : 0
        case .neon: s.alpha = 0.4 + 0.6 * (since < 0 ? 0 : live ? ease(since / 0.1) : 1); s.hot = live ? 1 : 0
        case .spotlight: s.alpha = 0.32 + 0.68 * ease(since / 0.16)
        case .stack: s.alpha = since < 0 ? 0 : ease(since / 0.12); s.scale = 1.35 - 0.35 * ease(since / 0.18); s.hot = n == l.words.count - 1 ? 1 : 0
        case .underline: s.fill = live ? ease(since / 0.28) : 0
        case .typewriter: s.letters = since < 0 ? 0 : Int((min(1, (since + 0.03) / max(0.06, (w.end - w.start) * 0.8)) * Double(w.text.count)).rounded(.up))
        case .film: let f = ease((t - l.start) / 0.35) * min(1, max(0, (l.end - t) / 0.15 + 0.2)); s.alpha = f
        case .clean, .bold, .highlight, .box: break
        }
        return s.rounded()
    }

    private static func layout(_ l: CaptionLine, _ c: Captions, _ size: Double, _ room: Double) -> ([Placed], CGSize) {
        let caps = c.uppercase || [.pop, .bounce, .stack].contains(c.style), texts = l.words.map { caps ? $0.text.uppercased() : $0.text }
        func wide(_ s: String, _ f: NSFont) -> Double { (s as NSString).size(withAttributes: [.font: f]).width }
        var out: [Placed] = [], top = 0.0, broad = 0.0
        if c.style == .stack {
            // One word to a line, each as wide as the block.
            let f = font(c, size), widths = texts.map { max(1, wide($0, f)) }, block = min(room * 0.72, max(size * 4.2, widths.max()!))
            for (n, s) in texts.enumerated() {
                let k = min(max(block / widths[n], 0.75), 2.1), g = font(c, size * k), w = wide(s, g), h = size * k * 1.02
                out.append(Placed(text: s, font: g, box: CGRect(x: -w / 2, y: top, width: w, height: h), line: n)); top += h; broad = max(broad, w)
            }
        } else {
            let f = font(c, size), gap = max(wide(" ", f), c.style == .marker ? size * 0.34 : c.style == .pop ? size * 0.36 : 0), high = size * (c.style == .marker ? 1.5 : 1.28)
            var rows: [[(String, Double)]] = [[]], run = 0.0
            for s in texts { let w = wide(s, f); if run > 0, run + gap + w > room { rows.append([]); run = 0 }; rows[rows.count - 1].append((s, w)); run += (run > 0 ? gap : 0) + w }
            for (y, row) in rows.enumerated() {
                let all = row.reduce(0) { $0 + $1.1 } + gap * Double(row.count - 1); var x = -all / 2; broad = max(broad, all)
                for (s, w) in row { out.append(Placed(text: s, font: f, box: CGRect(x: x, y: top, width: w, height: high), line: y)); x += w + gap }
                top += high
            }
        }
        return (out, CGSize(width: broad, height: top))
    }

    static func draw(_ l: CaptionLine, at t: Double, _ c: Captions, canvas: CGSize) -> CIImage {
        guard !l.words.isEmpty else { return .empty() }
        let active = l.words.lastIndex { $0.start <= t + 0.02 }, states = l.words.indices.map { state(c, l, $0, active, t) }
        // The marker and the underline travel; everything else is told by the words themselves.
        let slide = c.style == .marker && active != nil ? (ease((t + 0.02 - l.words[active!].start) / 0.13) * 40).rounded() / 40 : 1, caret = c.style == .typewriter && Int(t * 2.5) % 2 == 0
        let key = "\(l.start)|\(l.words.map(\.text).joined(separator: " "))|\(states.hashValue)|\(active ?? -1)|\(slide)|\(caret)|\(c.hashValue)|\(canvas)" as NSString
        if let i = cache.object(forKey: key) { return i }
        let size = max(6, c.size * min(canvas.width, canvas.height)), (words, block) = layout(l, c, size, canvas.width * (c.style == .pop ? 0.78 : 0.84)), pad = size * 0.75
        let w = Int(ceil(block.width + pad * 2 + (c.style == .pop ? (words.map(\.box.width).max() ?? 0) * 0.2 : 0))), h = Int(ceil(block.height + pad * 2))
        guard w > 0, h > 0, w < 16000, h < 16000, let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .empty() }
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }; NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: false)
        let base = TextPainter.color(c.color), accent = TextPainter.color(c.accent), dark = NSColor(white: 0.03, alpha: 1)
        let boxes = words.indices.map { n in
            let b = words[n]; var x = b.box.minX + Double(w) / 2
            // Words beside one that grows move aside for it.
            if c.style == .pop { for m in words.indices where m != n && words[m].line == b.line { x += (states[m].scale - 1) * words[m].box.width / 2 * (m < n ? 1 : -1) } }
            return CGRect(x: x, y: Double(h) - pad - b.box.maxY, width: b.box.width, height: b.box.height)
        }
        func shadow(_ blur: Double, _ colour: NSColor, _ drop: Double = 0) { let s = NSShadow(); s.shadowBlurRadius = blur; s.shadowOffset = NSSize(width: 0, height: -drop); s.shadowColor = colour; s.set() }
        /// Draws one word where it belongs, moved as its state says.
        func put(_ n: Int, _ colour: NSColor, stroke: Double = 0, clip: Double? = nil) {
            let p = words[n], s = states[n], b = boxes[n]; guard s.alpha > 0.01 else { return }
            g.saveGState(); defer { g.restoreGState() }
            g.setAlpha(s.alpha); g.translateBy(x: b.midX, y: b.midY + s.lift * size); g.rotate(by: s.turn); g.scaleBy(x: s.scale, y: s.scale)
            if let clip { g.clip(to: CGRect(x: -b.width / 2 - size * 0.1, y: -b.height, width: b.width * clip + size * 0.1, height: b.height * 2)) }
            var a: [NSAttributedString.Key: Any] = [.font: p.font, .foregroundColor: colour]
            if stroke > 0 { a[.strokeColor] = colour; a[.strokeWidth] = stroke * 2 / p.font.pointSize * 100; g.setLineJoin(.round) }
            let text = s.letters.map { String(p.text.prefix($0)) } ?? p.text, line = p.font.ascender - p.font.descender
            (text as NSString).draw(at: NSPoint(x: -b.width / 2, y: -line / 2), withAttributes: a)
        }
        let all = words.indices
        switch c.style {
        case .marker:
            if let a = active {
                func pill(_ n: Int) -> CGRect { boxes[n].insetBy(dx: -size * 0.2, dy: size * 0.1) }
                var r = pill(a); if a > 0, words[a - 1].line == words[a].line { let q = pill(a - 1); r = CGRect(x: q.minX + (r.minX - q.minX) * slide, y: r.minY, width: q.width + (r.width - q.width) * slide, height: r.height) }
                g.saveGState(); shadow(size * 0.18, NSColor(white: 0, alpha: 0.4), size * 0.05); accent.setFill(); NSBezierPath(roundedRect: r, xRadius: size * 0.24, yRadius: size * 0.24).fill(); g.restoreGState()
            }
            let light = 0.299 * accent.redComponent + 0.587 * accent.greenComponent + 0.114 * accent.blueComponent > 0.55
            for n in all where n != active { put(n, dark, stroke: size * 0.1) }
            for n in all { put(n, n == active ? (light ? NSColor(white: 0.06, alpha: 1) : .white) : base) }
        case .neon:
            for n in all { let glow = states[n].hot > 0.5 ? accent : accent.blended(withFraction: 0.35, of: .black) ?? accent; for blur in [0.75, 0.35, 0.12] { g.saveGState(); shadow(size * blur, glow); put(n, glow); g.restoreGState() } }
            for n in all { put(n, base.blended(withFraction: states[n].hot > 0.5 ? 0 : 0.35, of: accent) ?? base) }
        case .typewriter:
            // The box holds the whole line from the start, so nothing jumps while it types.
            NSColor(white: 0.05, alpha: 0.82).setFill(); NSBezierPath(roundedRect: CGRect(x: pad * 0.4, y: pad * 0.55, width: Double(w) - pad * 0.8, height: Double(h) - pad * 1.1), xRadius: size * 0.12, yRadius: size * 0.12).fill()
            for n in all { put(n, base) }
            if caret, let a = active, let k = states[a].letters { let x = boxes[a].minX + boxes[a].width * Double(k) / Double(max(1, words[a].text.count)) + size * 0.06; accent.setFill(); CGRect(x: x, y: boxes[a].midY - size * 0.5, width: size * 0.1, height: size).fill() }
        case .film:
            for n in all { g.saveGState(); shadow(size * 0.16, NSColor(white: 0, alpha: 0.85), size * 0.05); put(n, base.blended(withFraction: 0.35, of: NSColor(srgbRed: 1, green: 0.93, blue: 0.74, alpha: 1)) ?? base); g.restoreGState() }
        case .underline:
            for n in all { g.saveGState(); shadow(size * 0.14, NSColor(white: 0, alpha: 0.65), size * 0.04); put(n, base); g.restoreGState() }
            if let a = active {
                let b = boxes[a], y = b.minY + b.height * 0.06, k = states[a].fill; g.saveGState(); g.clip(to: CGRect(x: b.minX - size * 0.2, y: 0, width: (b.width + size * 0.4) * k, height: Double(h)))
                g.setLineCap(.round); g.setLineWidth(size * 0.11); g.setStrokeColor(accent.cgColor); g.move(to: CGPoint(x: b.minX - size * 0.08, y: y)); g.addQuadCurve(to: CGPoint(x: b.maxX + size * 0.08, y: y + size * 0.05), control: CGPoint(x: b.midX, y: y - size * 0.13)); g.addQuadCurve(to: CGPoint(x: b.minX + b.width * 0.2, y: y - size * 0.1), control: CGPoint(x: b.midX, y: y - size * 0.04)); g.strokePath(); g.restoreGState()
            }
        case .build, .spotlight:
            for n in all { g.saveGState(); shadow(size * 0.2, NSColor(white: 0, alpha: 0.7), size * 0.04); put(n, base); g.restoreGState() }
        default:   // pop, bounce, stack, karaoke: thick dark outline, then the letters
            for n in all { g.saveGState(); shadow(size * 0.12, NSColor(white: 0, alpha: 0.6), size * 0.05); put(n, dark, stroke: size * 0.13); g.restoreGState() }
            for n in all where n != active { put(n, base.blended(withFraction: states[n].hot, of: accent) ?? base); if states[n].fill > 0 { put(n, accent, clip: states[n].fill) } }
            // The word being said sits on top of its neighbours.
            if let n = active { if states[n].scale > 1.02 { put(n, dark, stroke: size * 0.13) }; put(n, base.blended(withFraction: states[n].hot, of: accent) ?? base); if states[n].fill > 0 { put(n, accent, clip: states[n].fill) } }
        }
        let i = g.makeImage().map { CIImage(cgImage: $0) } ?? .empty(); cache.setObject(i, forKey: key); return i
    }
}

extension Captions {
    /// How the translation looks under the words as spoken: plain and smaller.
    var underneath: Captions { var c = self; c.style = .clean; c.size = size * 0.7; c.uppercase = false; c.font = font; c.color = color; return c }
}

extension CaptionMaker {
    /// The captions as they go on screen: a few words at a time if asked, and earlier or later than the voice if asked.
    static func shown(_ cut: Cut, project: Project, maxCharacters: Int) -> [CaptionLine] {
        let c = cut.captions; var l = lines(cut, project: project, maxCharacters: maxCharacters)
        if let n = c.words ?? c.style.words, n > 0 { l = l.flatMap { few($0, n) } }
        return shifted(l, c.shift)
    }
    static func shifted(_ l: [CaptionLine], _ by: Double?) -> [CaptionLine] {
        guard let by, by != 0 else { return l }
        return l.compactMap { x in var y = x; y.start = max(0, x.start + by); y.end = x.end + by; y.words = x.words.map { var w = $0; w.start += by; w.end += by; return w }; return y.end > 0.02 ? y : nil }
    }
    /// Shares a line's words out in even groups, so the last one isn't left alone.
    static func few(_ l: CaptionLine, _ n: Int) -> [CaptionLine] {
        guard l.words.count > n else { return [l] }
        let k = Int((Double(l.words.count) / Double(n)).rounded(.up)), size = l.words.count / k, more = l.words.count % k; var at = 0, out: [CaptionLine] = []
        for i in 0..<k { let m = size + (i < more ? 1 : 0), w = Array(l.words[at..<at + m]); at += m; out.append(CaptionLine(words: w, start: i == 0 ? l.start : w[0].start, end: at < l.words.count ? l.words[at].start : l.end)) }
        return out
    }
}

/// A word the transcript may have wrong.
public struct Doubt: Identifiable, Hashable, Sendable {
    public var id: String { text.lowercased() }
    public let text: String
    /// Where it's said first in the cut, and how often.
    public let time: Double, count: Int
    public let before: String, after: String
    /// What it could have been.
    public let guesses: [String]
}

extension CaptionMaker {
    /// Words that aren't in the dictionary, or that speech recognition wasn't sure of.
    @MainActor public static func doubts(_ cut: Cut, _ project: Project) async -> [Doubt] {
        let said = cut.spokenWords(project).map(\.word).filter { !$0.text.isEmpty }, known = Set((project.knownWords ?? []).map { $0.lowercased() }), check = NSSpellChecker.shared
        let language = project.clips.first { !$0.words.isEmpty }.map { $0.language ?? "en" }.flatMap { l in check.availableLanguages.first { $0 == l.replacingOccurrences(of: "-", with: "_") } ?? check.availableLanguages.first { $0.hasPrefix(l.prefix(2)) } }
        var found: [String: Doubt] = [:], order: [String] = []
        for (i, w) in said.enumerated() {
            if i % 60 == 59 { await Task.yield(); if Task.isCancelled { break } }   // long videos have thousands of words
            let t = w.text.trimmingCharacters(in: .punctuationCharacters.union(.symbols)), k = t.lowercased()
            guard t.count > 1, t.contains(where: \.isLetter), !known.contains(k), w.heard == nil else { continue }
            if let f = found[k] { found[k] = Doubt(text: f.text, time: f.time, count: f.count + 1, before: f.before, after: f.after, guesses: f.guesses); continue }
            let r = NSRange(location: 0, length: (t as NSString).length), wrong = check.checkSpelling(of: t, startingAt: 0, language: language, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).length > 0
            guard wrong || (w.sure ?? 1) < 0.35 else { continue }
            let guesses = wrong ? check.guesses(forWordRange: r, in: t, language: language, inSpellDocumentWithTag: 0) ?? [] : []
            func near(_ a: Int, _ b: Int) -> String { said[max(0, a)..<min(said.count, max(max(0, a), b))].map(\.text).joined(separator: " ") }
            found[k] = Doubt(text: t, time: w.start, count: 1, before: near(i - 3, i), after: near(i + 1, i + 4), guesses: Array(guesses.prefix(3))); order.append(k)
        }
        return order.compactMap { found[$0] }
    }
}
