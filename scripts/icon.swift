// Draws the app icon: an M cut in two by a blade. Usage: icon <out.iconset>
import AppKit
let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
func c(_ h: UInt32, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }
/// The letter as four strokes, so it needs no font.
let m = NSBezierPath()
for (i, p) in [(292, 262), (292, 762), (432, 762), (512, 520), (592, 762), (732, 762), (732, 262), (608, 262), (608, 540), (548, 362), (476, 362), (416, 540), (416, 262)].enumerated() { let q = NSPoint(x: p.0, y: p.1); if i == 0 { m.move(to: q) } else { m.line(to: q) } }
m.close()
/// Height of the cut at x.
func cut(_ x: CGFloat) -> CGFloat { 500 + (x - 512) * 0.16 }
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: c(0x26262C), ending: c(0x0B0B0D))!.draw(in: tile, angle: -90); tile.addClip()
    let gap: CGFloat = px < 64 ? 30 : 17
    for top in [true, false] {
        NSGraphicsContext.saveGraphicsState()
        let half = NSBezierPath(), far: CGFloat = top ? 1100 : -100, g = top ? gap : -gap
        half.move(to: NSPoint(x: 0, y: cut(0) + g)); half.line(to: NSPoint(x: 1024, y: cut(1024) + g)); half.line(to: NSPoint(x: 1024, y: far)); half.line(to: NSPoint(x: 0, y: far)); half.close(); half.addClip()
        let s = NSAffineTransform(); s.translateX(by: top ? -26 : 26, yBy: top ? 8 : -8); s.concat()
        NSColor.white.setFill(); m.fill()
        NSGraphicsContext.restoreGraphicsState()
    }
    let blade = NSBezierPath(); blade.move(to: NSPoint(x: 60, y: cut(60))); blade.line(to: NSPoint(x: 964, y: cut(964)))
    let glow = NSShadow(); glow.shadowColor = c(0xFF9A2E, 0.9); glow.shadowBlurRadius = 46 * CGFloat(px) / 1024; glow.set()
    c(0xFF9A2E).setStroke(); blade.lineWidth = px < 64 ? 34 : 17; blade.stroke()
    NSGraphicsContext.restoreGraphicsState()
    try r.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("icon_\(name).png"))
}
