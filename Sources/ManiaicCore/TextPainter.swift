import AppKit
import CoreImage

public struct CaptionLine: Sendable { public var words: [Word]; public var start: Double; public var end: Double }

public enum CaptionMaker {
    /// The cut's words, a sentence at a time.
    public static func sentences(_ cut: Cut, project: Project) -> [[Word]] {
        var out: [[Word]] = [], cur: [Word] = []
        for (w, _) in cut.spokenWords(project) where !w.text.isEmpty {
            if let l = cur.last, l.text.last.map({ ".?!。？！।".contains($0) }) ?? false || w.start - l.end > 1.2 { out.append(cur); cur = [] }
            cur.append(w)
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }
    static func join(_ w: [Word]) -> String { w.map(\.text).joined(separator: " ") }

    /// Lines in another language. Each sentence keeps its own time, shared out by length. Sentences without a translation stay as spoken.
    static func translated(_ cut: Cut, project: Project, language: String, maxCharacters: Int) -> [Word] {
        let book = project.translations[language] ?? [:]
        return sentences(cut, project: project).flatMap { s -> [Word] in book[join(s)].map { spread($0, s[0].start, s.last!.end) } ?? s }
    }
    /// Shares a stretch of time between words by how long they are.
    static func spread(_ t: String, _ from: Double, _ to: Double) -> [Word] {
            // Languages without spaces are cut into short runs.
            let spaced = t.contains(" ") || t.count < 8
            var w = spaced ? t.split(separator: " ").map(String.init) : stride(from: 0, to: t.count, by: 4).map { i in let a = t.index(t.startIndex, offsetBy: i); return String(t[a..<(t.index(a, offsetBy: 4, limitedBy: t.endIndex) ?? t.endIndex)]) }
            w = w.filter { !$0.isEmpty }; let n = Double(w.reduce(0) { $0 + $1.count + 1 }), len = to - from
            var at = 0.0
            return w.map { x in defer { at += Double(x.count + 1) }; return Word(x, from + len * at / n, from + len * (at + Double(x.count + 1)) / n) }
    }

    /// The translation, for showing under the words as spoken. Sentences that aren't translated yet have none.
    static func under(_ cut: Cut, project: Project, maxCharacters: Int) -> [CaptionLine] {
        guard cut.captions.both == true, let l = cut.captions.language, let book = project.translations[l] else { return [] }
        let all = sentences(cut, project: project); var out: [CaptionLine] = []
        for (n, s) in all.enumerated() {
            guard let t = book[join(s)] else { continue }; let next = n + 1 < all.count ? all[n + 1][0].start : .infinity; var rows: [[Word]] = [[]]
            for w in spread(t, s[0].start, s.last!.end) { if !rows.last!.isEmpty, rows.last!.reduce(rows.last!.count, { $0 + $1.text.count }) + w.text.count > maxCharacters { rows.append([]) }; rows[rows.count - 1].append(w) }
            for (k, r) in rows.enumerated() where !r.isEmpty { out.append(CaptionLine(words: r, start: r[0].start, end: k + 1 < rows.count ? rows[k + 1][0].start : min(next, r.last!.end + 0.25))) }
        }
        return shifted(out, cut.captions.shift)
    }

    /// Groups the cut's words into short lines that never run across a sentence or a join in thought.
    public static func lines(_ cut: Cut, project: Project, maxCharacters: Int) -> [CaptionLine] {
        if let own = cut.captions.lines {
            let l = own.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.end > $0.start }.sorted { $0.start < $1.start }
            return l.enumerated().map { i, x in
                let end = i + 1 < l.count ? min(x.end, l[i + 1].start) : x.end, off = (x.words?.first?.start).map { x.start - $0 } ?? 0
                if let w = x.words, join(w) == x.text { return CaptionLine(words: w.map { var y = $0; y.start += off; y.end += off; return y }, start: x.start, end: end) }
                return CaptionLine(words: spread(x.text.replacingOccurrences(of: "\n", with: " "), x.start, x.end), start: x.start, end: end)
            }
        }
        var out: [[Word]] = [], cur: [Word] = []
        let words = (cut.captions.both == true ? nil : cut.captions.language).map { translated(cut, project: project, language: $0, maxCharacters: maxCharacters) } ?? cut.spokenWords(project).map(\.word).filter { !$0.text.isEmpty }
        for w in words {
            if let l = cur.last, l.text.last.map({ ".?!。？！।".contains($0) }) ?? false || w.start - l.end > 0.9 || l.speaker != w.speaker || cur.map(\.text.count).reduce(cur.count, +) + w.text.count > maxCharacters { out.append(cur); cur = [] }
            cur.append(w)
        }
        if !cur.isEmpty { out.append(cur) }
        return out.enumerated().map { i, l in
            let next = i + 1 < out.count ? out[i + 1][0].start : .infinity
            return CaptionLine(words: l, start: l[0].start, end: min(next, l.last!.end + 0.25))
        }
    }
}

extension CaptionMaker {
    /// Letters that fit on one caption in this cut's shape.
    public static func width(_ cut: Cut, _ project: Project) -> Int { let s = Compositor.renderSize(cut, project), r = s.width / s.height; return r < 1 ? 20 : r < 1.2 ? 26 : 40 }
    /// The captions as they show now, as lines to edit.
    /// Automatic lines keep the same id for as long as they start at the same moment, so an editor can refer to them.
    public static func editable(_ cut: Cut, _ project: Project) -> [Subtitle] {
        if let l = cut.captions.lines { return l }
        return lines(cut, project: project, maxCharacters: width(cut, project)).map { Subtitle(start: $0.start, end: $0.end, text: join($0.words), words: $0.words) }.enumerated().map { n, s in
            var s = s; let t = UInt64(max(0, s.start) * 1000)
            func b(_ v: UInt64, _ k: UInt64) -> UInt8 { UInt8(truncatingIfNeeded: v >> (k * 8)) }
            let i = UInt64(n); s.id = UUID(uuid: (0xCA, 0x97, b(t, 5), b(t, 4), b(t, 3), b(t, 2), b(t, 1), b(t, 0), b(i, 7), b(i, 6), b(i, 5), b(i, 4), b(i, 3), b(i, 2), b(i, 1), b(i, 0))); return s
        }
    }
}

/// Draws titles and captions once and keeps the pictures.
enum TextPainter {
    private static let cache: NSCache<NSString, CIImage> = { let c = NSCache<NSString, CIImage>(); c.countLimit = 400; return c }()

    private static let lock = NSLock()
    nonisolated(unsafe) private static var fonts: [String: NSFont?] = [:]
    /// Each font is looked up once, one at a time: when many threads ask macOS for fonts at the same moment, they can all wait forever.
    static func font(_ name: String, _ size: Double) -> NSFont {
        lock.lock(); defer { lock.unlock() }
        let known = fonts[name] ?? { let f = NSFont(name: name, size: 100) ?? NSFont(name: name.replacingOccurrences(of: " ", with: ""), size: 100) ?? NSFontManager.shared.font(withFamily: name, traits: [], weight: 5, size: 100); fonts[name] = .some(f); return f }()
        return known.map { CTFontCreateCopyWithAttributes($0 as CTFont, size, nil, nil) as NSFont } ?? .systemFont(ofSize: size, weight: .semibold)
    }
    static func color(_ hex: String) -> NSColor { let c = RGBA(hex); return NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a) }

    /// The letter size, or less when one word alone is too wide for a line. Breaking a word in two never looks right.
    static func fitted(_ t: TitleText, _ canvas: CGSize) -> Double {
        let size = max(6, t.size * min(canvas.width, canvas.height)), s = t.text as NSString, all = CFRange(location: 0, length: s.length)
        guard s.length > 0, let z = CFStringTokenizerCreate(nil, s, all, kCFStringTokenizerUnitLineBreak, nil) else { return size }
        let f = font(t.font, size); var most = 0.0
        while !CFStringTokenizerAdvanceToNextToken(z).isEmpty {
            let r = CFStringTokenizerGetCurrentTokenRange(z), w = s.substring(with: NSRange(location: r.location, length: r.length)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !w.isEmpty { most = max(most, NSAttributedString(string: w, attributes: [.font: f]).size().width) }
        }
        let room = canvas.width * 0.86, edge = size * (t.box == nil ? 0.7 : 0.84)
        return most + edge <= room ? size : max(6, size * (room - 2) / (most + edge))
    }

    /// `shown` hides every letter after that many, without moving the rest.
    static func title(_ t: TitleText, canvas: CGSize, shown: Int? = nil, bare: Bool = false) -> CIImage {
        let key = "t|\(t.hashValue)|\(canvas)|\(shown ?? -1)|\(bare)" as NSString
        if let i = cache.object(forKey: key) { return i }
        let size = fitted(t, canvas), st = NSMutableParagraphStyle()
        st.alignment = t.align == .left ? .left : t.align == .right ? .right : .center; st.lineHeightMultiple = 0.98
        let a = NSAttributedString(string: t.text.isEmpty ? " " : t.text, attributes: [.font: font(t.font, size), .foregroundColor: color(t.color), .paragraphStyle: st])
        if let f = t.finish, !t.text.isEmpty {
            // Plain white letters first, then the material over them, then anything behind.
            let hide = shown.map { n in let k = (String(t.text.prefix(n)) as NSString).length; return NSRange(location: k, length: max(0, a.length - k)) }
            func plain(_ colour: NSColor, box: NSColor? = nil, bar: NSColor? = nil) -> CIImage {
                let b = NSMutableAttributedString(attributedString: a); b.addAttribute(.foregroundColor, value: colour, range: NSRange(location: 0, length: b.length))
                return draw(b, maxWidth: canvas.width * 0.86 + size * (Lettering.pad - 0.35) * 2, pad: size * Lettering.pad, box: box, radius: size * 0.18, outline: 0, shadow: 0, bar: bar, barWidth: t.bar == nil ? 0 : size * 0.16, hide: hide)
            }
            let letters = plain(.white, bar: t.bar == nil ? nil : .clear); if bare { cache.setObject(letters, forKey: key); return letters }
            var o = Lettering.paint(letters, f, size: size, color: t.color, shadow: t.shadow && t.box == nil)
            if t.box != nil || t.bar != nil { o = o.composited(over: plain(.clear, box: t.box.map(color), bar: t.bar.map(color))) }
            let done = Renderer.ctx.createCGImage(o, from: letters.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)).map { CIImage(cgImage: $0) } ?? letters
            cache.setObject(done, forKey: key); return done
        }
        let i = draw(a, maxWidth: canvas.width * 0.86, pad: size * (t.box == nil ? 0.35 : 0.42), box: t.box.map(color), radius: size * 0.18, outline: t.outline * size * 0.16, shadow: t.shadow ? size * 0.12 : 0,
                     bar: t.bar.map(color), barWidth: size * 0.16, hide: shown.map { n in let k = (String(t.text.prefix(n)) as NSString).length; return NSRange(location: k, length: max(0, a.length - k)) })
        cache.setObject(i, forKey: key); return i
    }

    private static let reached: NSCache<NSString, NSValue> = { let c = NSCache<NSString, NSValue>(); c.countLimit = 200; return c }()
    /// How big a title looks: its picture without the clear margin, still centred on the same point.
    static func reach(_ t: TitleText, canvas: CGSize) -> CGSize {
        let key = "\(t.hashValue)|\(canvas)" as NSString; if let v = reached.object(forKey: key) { return v.sizeValue }
        var x = t; x.shadow = false; let all = title(x, canvas: canvas, bare: true).extent.size, ink = seen(t, canvas: canvas), m = max(6, t.size * min(canvas.width, canvas.height)) * 0.12
        func half(_ a: Double, _ b: Double, _ w: Double) -> Double { min(w, 2 * (max(abs(a - w / 2), abs(b - w / 2)) + m)) }
        let s = CGSize(width: half(ink.minX, ink.maxX, all.width), height: half(ink.minY, ink.maxY, all.height)); reached.setObject(NSValue(size: s), forKey: key); return s
    }

    /// The part of a title's picture that's seen: the letters themselves, or the background if it has one. In points of the picture, from its bottom left.
    static func seen(_ t: TitleText, canvas: CGSize) -> CGRect {
        var x = t; x.shadow = false; let i = title(x, canvas: canvas, bare: true), e = CGRect(origin: .zero, size: i.extent.size)
        guard t.box == nil, t.bar == nil, let g = i.cgImage else { return e }
        let k = min(1, 700 / max(e.width, e.height, 1)), w = max(1, Int(e.width * k)), h = max(1, Int(e.height * k)); var a = [UInt8](repeating: 0, count: w * h)
        let drawn = a.withUnsafeMutableBytes { b in
            guard let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
            c.draw(g, in: CGRect(x: 0, y: 0, width: w, height: h)); return true
        }
        guard drawn else { return e }
        var x0 = w, x1 = -1, y0 = h, y1 = -1
        for y in 0..<h { for x in 0..<w where a[y * w + x] > 40 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = y } }
        guard x1 >= x0 else { return e }
        let u = e.width / Double(w), v = e.height / Double(h)   // rows come from the top
        return CGRect(x: Double(x0) * u, y: Double(h - 1 - y1) * v, width: Double(x1 - x0 + 1) * u, height: Double(y1 - y0 + 1) * v)
    }
    /// The biggest letters that keep a title inside a space, without breaking a word in two.
    static func size(_ t: TitleText, canvas: CGSize, room: CGSize) -> Double {
        let side = min(canvas.width, canvas.height), words = t.text.split(whereSeparator: \.isWhitespace).map(String.init)
        func fits(_ s: Double) -> Bool {
            var x = t; x.size = s; let pt = max(6, s * side), font = font(t.font, pt), line = canvas.width * 0.86 - pt * (t.box == nil ? 0.7 : 0.84) - (t.bar == nil ? 0 : pt * 0.4)
            guard words.allSatisfy({ ($0 as NSString).size(withAttributes: [.font: font]).width <= line }) else { return false }
            let e = seen(x, canvas: canvas); return e.width > 0 && e.width <= room.width && e.height <= room.height
        }
        var a = 0.015, b = 0.6
        for _ in 0..<12 { let m = (a + b) / 2; if fits(m) { a = m } else { b = m } }
        return a
    }

    static func caption(_ l: CaptionLine, active: Int?, _ c: Captions, canvas: CGSize) -> CIImage {
        let hot = c.style == .highlight ? active : nil
        let key = "c|\(l.start)|\(l.words.map(\.text).joined(separator: " "))|\(hot ?? -1)|\(c.hashValue)|\(canvas)" as NSString
        if let i = cache.object(forKey: key) { return i }
        let size = max(6, c.size * min(canvas.width, canvas.height)), st = NSMutableParagraphStyle(); st.alignment = .center
        let f = CaptionPainter.font(c, size)
        let a = NSMutableAttributedString()
        for (n, w) in l.words.enumerated() {
            let s = (n > 0 ? " " : "") + (c.uppercase || c.style == .bold ? w.text.uppercased() : w.text)
            a.append(NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: color(n == hot ? c.accent : c.color), .paragraphStyle: st]))
        }
        let i = draw(a, maxWidth: canvas.width * 0.86, pad: size * 0.35, box: c.style == .box ? NSColor(white: 0.05, alpha: 0.78) : nil, radius: size * 0.22,
                     outline: c.style == .bold || c.style == .highlight ? size * 0.13 : 0, shadow: c.style == .box ? 0 : size * 0.1)
        cache.setObject(i, forKey: key); return i
    }

    private static func draw(_ a: NSAttributedString, maxWidth: Double, pad: Double, box: NSColor?, radius: Double, outline: Double, shadow: Double, bar: NSColor? = nil, barWidth: Double = 0, hide: NSRange? = nil) -> CIImage {
        let a = NSMutableAttributedString(attributedString: a), side = bar == nil ? 0 : barWidth + pad * 0.5
        if let hide, NSMaxRange(hide) <= a.length { a.addAttribute(.foregroundColor, value: NSColor.clear, range: hide) }
        let opt: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let room = maxWidth - pad * 2 - side, r = a.boundingRect(with: NSSize(width: room, height: 1e5), options: opt)
        let w = Int(ceil(r.width + pad * 2 + side + 2)), h = Int(ceil(r.height + pad * 2))
        guard w > 0, h > 0, w < 16000, h < 16000, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return CIImage.empty() }
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        if let box { box.setFill(); NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: w, height: h), xRadius: radius, yRadius: radius).fill() }
        if let bar { bar.setFill(); NSRect(x: box == nil ? pad : 0, y: box == nil ? pad : 0, width: barWidth, height: Double(h) - (box == nil ? pad * 2 : 0)).fill() }
        // Draw in the same width it was measured in. A box cut to the measured size can be a hair too narrow and push a word's last letter onto a new line.
        let edge = (a.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.alignment, spare = Double(w) - pad * 2 - side - room
        let area = NSRect(x: pad + side + (edge == .center ? spare / 2 : edge == .right ? spare : 0), y: pad, width: room, height: Double(h) - pad * 2)
        if shadow > 0 { let s = NSShadow(); s.shadowBlurRadius = shadow; s.shadowOffset = NSSize(width: 0, height: -shadow * 0.35); s.shadowColor = NSColor(white: 0, alpha: 0.65); ctx.saveGState(); s.set(); a.draw(with: area, options: opt); ctx.restoreGState() }
        if outline > 0 {
            // Outline first, letters on top, so thick outlines never eat into thin strokes.
            let o = NSMutableAttributedString(attributedString: a), all = NSRange(location: 0, length: a.length)
            let pt = (a.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize ?? 1
            o.addAttributes([.strokeColor: NSColor(white: 0.03, alpha: 1), .strokeWidth: outline * 2 / pt * 100, .foregroundColor: NSColor(white: 0.03, alpha: 1)], range: all)
            if let hide, NSMaxRange(hide) <= o.length { o.addAttributes([.strokeColor: NSColor.clear, .foregroundColor: NSColor.clear], range: hide) }
            ctx.setLineJoin(.round); o.draw(with: area, options: opt)
        }
        a.draw(with: area, options: opt)
        return ctx.makeImage().map { CIImage(cgImage: $0) } ?? CIImage.empty()
    }
}
