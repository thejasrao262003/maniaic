// Draws the app icon: a page of revision paper with the lined-script margin mark. Usage: icon <out.iconset>
import AppKit
let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
func c(_ h: UInt32) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
    c(0x2B2F33).setFill(); NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185).fill()
    for (i, k) in [0xC9DCEA, 0xF3E3A6, 0xF0CDD0].enumerated() { c(UInt32(k)).setFill(); NSBezierPath(roundedRect: NSRect(x: 252 + i * 34, y: 292 - i * 38, width: 452, height: 540), xRadius: 16, yRadius: 16).fill() }
    let p = NSBezierPath(); p.lineWidth = 26; p.lineCapStyle = .round
    p.move(to: NSPoint(x: 400, y: 700)); p.line(to: NSPoint(x: 400, y: 560)); c(0x2F4FA8).setStroke(); p.stroke()
    let q = NSBezierPath(); q.lineWidth = 26; q.lineCapStyle = .round; q.move(to: NSPoint(x: 400, y: 500))
    for i in 0..<4 { let y = 500 - CGFloat(i) * 60, s: CGFloat = i % 2 == 0 ? 44 : -44; q.curve(to: NSPoint(x: 400, y: y - 60), controlPoint1: NSPoint(x: 400 + s, y: y - 20), controlPoint2: NSPoint(x: 400 + s, y: y - 40)) }
    c(0xA3262A).setStroke(); q.stroke()
    c(0x23272B).withAlphaComponent(0.75).setFill()
    for (y, w) in [(680, 250), (610, 290), (540, 180), (450, 270), (380, 220), (310, 280)] { NSBezierPath(roundedRect: NSRect(x: 460, y: y, width: w, height: 24), xRadius: 12, yRadius: 12).fill() }
    NSGraphicsContext.restoreGraphicsState()
    try r.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("icon_\(name).png"))
}
