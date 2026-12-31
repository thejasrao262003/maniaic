import AppKit
import CoreImage
@testable import ManiaicCore

/// Every design at a few moments, over a picture: --graphics background.png out-folder [tall] [once] photos…
enum GraphicSheet {
    static func run(_ back: String, _ out: String, tall: Bool, once: Bool = false, photos: [String]) {
        let ctx = CIContext(), size = tall ? CGSize(width: 270, height: 480) : CGSize(width: 480, height: 270), srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let b = CIImage(contentsOf: URL(fileURLWithPath: back)) else { print("no picture"); return }
        let k = max(size.width / b.extent.width, size.height / b.extent.height), under = b.transformed(by: CGAffineTransform(scaleX: k, y: k)).cropped(to: CGRect(origin: .zero, size: size)), pics = photos.compactMap { p in CIImage(contentsOf: URL(fileURLWithPath: p)).map { Board.Photo(key: p, image: $0) } }
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        let sheets: [(String, [Design], Bool)] = once ? [("Templates", Design.allCases.filter { !$0.plan.group.isElement }, true)] : Design.Group.allCases.map { ($0.rawValue, $0.designs, $0.isElement) }
        for (name, ds, one) in sheets {
            let moments = [0.12, 0.5, 0.97], perRow = once ? 13 : one ? 6 : 1, cols = one ? perRow : 3, cell = CGSize(width: size.width, height: size.height + 26), rows = (ds.count + perRow - 1) / perRow
            guard let x = CGContext(data: nil, width: Int(cell.width) * cols, height: Int(cell.height) * rows, bitsPerComponent: 8, bytesPerRow: 0, space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            x.setFillColor(CGColor(gray: 0.1, alpha: 1)); x.fill(CGRect(x: 0, y: 0, width: x.width, height: x.height))
            for (i, d) in ds.enumerated() {
                let g = Graphic(d), len = d.plan.seconds, s = d.size(size), at = d.home(size), dx = size.width * (0.5 + at.x) - s.width / 2, dy = size.height * (0.5 + at.y) - s.height / 2
                for (j, m) in (one ? [0.5] : moments).enumerated() {
                    let q = Graphics.draw(g, at: len * m, length: len, size: s, unit: d.unit(size), photos: d.plan.photos > 0 ? pics : []).transformed(by: CGAffineTransform(translationX: dx, y: dy)).composited(over: under).cropped(to: under.extent)
                    let col = one ? i % perRow : j, row = one ? i / perRow : i, r = CGRect(x: Double(col) * cell.width, y: Double(rows - 1 - row) * cell.height, width: size.width, height: size.height)
                    if let c = ctx.createCGImage(q, from: under.extent, format: .RGBA8, colorSpace: srgb) { x.draw(c, in: r) }
                    if j == 0 { x.textPosition = CGPoint(x: r.minX + 8, y: r.maxY + 8); CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: d.title, attributes: [.font: CTFontCreateWithName("Avenir Next Demi Bold" as CFString, 14, nil), NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1)])), x) }
                }
            }
            let u = URL(fileURLWithPath: out).appendingPathComponent("\(name.replacingOccurrences(of: " ", with: "-")).png"); if let i = x.makeImage(), let dst = CGImageDestinationCreateWithURL(u as CFURL, "public.png" as CFString, 1, nil) { CGImageDestinationAddImage(dst, i, nil); CGImageDestinationFinalize(dst) }
        }
    }
    /// How long each design takes at full size, slowest first.
    static func speed() {
        let ctx = CIContext(options: [.cacheIntermediates: false]), size = CGSize(width: 1920, height: 1080); var o: CVPixelBuffer?; CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &o); guard let o else { return }
        let r = Design.allCases.map { d -> (Design, Double, Double) in
            let g = Graphic(d), s = d.size(size); func one(_ t: Double) -> Double { let a = Date(); autoreleasepool { ctx.render(Graphics.draw(g, at: t, length: d.plan.seconds, size: s, unit: 1080, photos: []).composited(over: CIImage(color: .black)).cropped(to: CGRect(origin: .zero, size: size)), to: o) }; CVPixelBufferLockBaseAddress(o, .readOnly); CVPixelBufferUnlockBaseAddress(o, .readOnly); return Date().timeIntervalSince(a) * 1000 }
            let all = (0..<24).map { one(d.plan.seconds * 0.05 + Double($0) / 30) }.sorted(); return (d, all[12], all[23])
        }.sorted { $0.1 > $1.1 }
        for x in r.prefix(14) { print(x.0.rawValue, String(format: "usual %.1f ms, worst %.1f ms", x.1, x.2)) }
    }
}
