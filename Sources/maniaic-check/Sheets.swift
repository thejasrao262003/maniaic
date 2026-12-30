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
}
