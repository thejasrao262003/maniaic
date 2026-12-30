import AppKit
import ManiaicCore

/// Contact sheets, to look over everything of one kind at once.
enum Sheets {
    static func picture(_ path: String) -> CGImage? { NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
    /// Rows of pictures with a name under each.
    static func sheet(_ cells: [(String, [CGImage?])], columns: Int, width w: Int, height h: Int, to u: URL) -> Bool {
        let each = cells.first?.1.count ?? 1, cw = w * each + 12, ch = h + 26, rows = (cells.count + columns - 1) / columns
        guard let g = CGContext(data: nil, width: cw * columns, height: ch * rows, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        g.setFillColor(gray: 0.08, alpha: 1); g.fill(CGRect(x: 0, y: 0, width: g.width, height: g.height)); NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: false)
        for (i, c) in cells.enumerated() {
            let x = i % columns * cw, y = g.height - (i / columns + 1) * ch
            for (j, p) in c.1.enumerated() { if let p { g.draw(p, in: CGRect(x: x + j * w, y: y + 24, width: w - 2, height: h)) } }
            NSAttributedString(string: c.0, attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .medium), .foregroundColor: NSColor.white]).draw(at: NSPoint(x: x + 2, y: y + 3))
        }
        guard let i = g.makeImage(), let d = NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:]) else { return false }
        return (try? d.write(to: u)) != nil
    }
    static func transitions(_ a: String, _ b: String, _ out: URL) -> Bool {
        guard let a = picture(a), let b = picture(b) else { print("Can't read the pictures."); return false }
        return sheet(Transition.Kind.allCases.map { k in ("\(k.group.rawValue): \(k.title)", [0.25, 0.5, 0.75].map { Swatch.transition(Transition(k), a, b, $0) }) }, columns: 3, width: 256, height: 144, to: out)
    }
    /// Every filter, then every effect at two moments.
    static func looks(_ a: String, _ out: URL) -> Bool {
        guard let a = picture(a) else { print("Can't read the picture."); return false }
        let f = Filter.allCases.map { x in ("\(x.group.rawValue): \(x.name)", [Swatch.image(a, { var l = Look(); l.filter = x; return l }())]) }
        return sheet(f, columns: 7, width: 330, height: 186, to: out.appending(path: "filters.png")) && sheet(Effect.allCases.map { e in ("\(e.group.rawValue): \(e.title)", [0.15, 0.75].map { Swatch.effect(a, e, at: $0) }) }, columns: 4, width: 290, height: 163, to: out.appending(path: "effects.png"))
    }
    /// How long each effect and transition takes on a 1080p picture, slowest first.
    static func speed(_ a: String) -> Bool {
        guard let a = picture(a), a.width == 1920 else { print("Give it a picture 1920 wide."); return false }
        func time(_ f: (Double) -> CGImage?) -> Double { _ = f(0.4); let c = ContinuousClock(), d = c.measure { for k in 1...6 { _ = f(Double(k) / 7) } }; return Double(d.components.attoseconds) / 1e15 / 6 + Double(d.components.seconds) * 1000 / 6 }
        let plain = time { _ in Swatch.image(a, Look()) }
        let all = Effect.allCases.map { e in (e.title, time { Swatch.effect(a, e, at: $0) } - plain) } + Transition.Kind.allCases.map { k in ("\(k.title) (transition)", time { Swatch.transition(Transition(k), a, a, $0) } - plain) }
        for (n, t) in all.sorted(by: { $0.1 > $1.1 }).prefix(14) { print(String(format: "%5.1f ms  %@", t, n)) }
        return true
    }
    /// Every caption style at four moments of being said.
    static func captions(_ out: URL) -> Bool {
        sheet(Captions.Style.allCases.map { s in (s.title, [0.1, 0.32, 0.5, 0.95].map { t in var c = Captions(); c.style = s; return Swatch.caption(c, at: t, width: 480, height: 256) }) }, columns: 2, width: 300, height: 160, to: out)
    }
    /// Every lettering style, on footage and on grey.
    static func letters(_ a: String, _ out: URL) -> Bool {
        let back = picture(a)
        return sheet(LetterStyle.allCases.map { f in var t = TitleText("Magic"); t.size = 0.36; t.finish = f; t.color = f.colour; return (f.title, [Swatch.title(t, on: back, width: 960, height: 540), Swatch.title(t, width: 960, height: 540)]) }, columns: 3, width: 384, height: 216, to: out)
    }
}
