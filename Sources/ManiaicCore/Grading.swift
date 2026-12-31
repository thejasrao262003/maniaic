import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

/// Colour tables, wheels, curves, masks and person cut-outs.
enum Grading {
    final class Cube { let n: Int, data: Data; init(_ n: Int, _ d: [Float]) { self.n = n; data = d.withUnsafeBufferPointer { Data(buffer: $0) } } }
    private static let cache: NSCache<NSString, Cube> = { let c = NSCache<NSString, Cube>(); c.countLimit = 60; return c }()
    static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

    static func apply(_ c: Cube, to i: CIImage) -> CIImage {
        i.applyingFilter("CIColorCubeWithColorSpace", parameters: ["inputCubeDimension": c.n, "inputCubeData": c.data, "inputColorSpace": srgb])
    }

    /// Reads a .cube file. Handles 3D tables up to 65 steps and 1D tables.
    static func read(_ url: URL) throws -> Cube {
        guard let text = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1)) else { throw ManiaicError("Couldn't read \(url.lastPathComponent).") }
        var n3 = 0, n1 = 0, v: [Float] = [], lo: [Float] = [0, 0, 0], hi: [Float] = [1, 1, 1]
        for raw in text.split(whereSeparator: \.isNewline) {
            let p = raw.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard let f = p.first, !f.hasPrefix("#") else { continue }
            switch f.uppercased() {
            case "LUT_3D_SIZE": n3 = p.count > 1 ? Int(p[1]) ?? 0 : 0
            case "LUT_1D_SIZE": n1 = p.count > 1 ? Int(p[1]) ?? 0 : 0
            case "DOMAIN_MIN": if p.count > 3 { lo = p[1...3].map { Float($0) ?? 0 } }
            case "DOMAIN_MAX": if p.count > 3 { hi = p[1...3].map { Float($0) ?? 1 } }
            default: if p.count >= 3, let a = Float(p[0]), let b = Float(p[1]), let c = Float(p[2]), a.isFinite, b.isFinite, c.isFinite { v += [a, b, c] }
            }
        }
        let bad = ManiaicError("\(url.lastPathComponent) isn't a colour table MANIAIC can use. It needs a .cube file.")
        guard zip(lo, hi).allSatisfy({ abs($0) < 0.001 && abs($1 - 1) < 0.001 }) else { throw ManiaicError("\(url.lastPathComponent) is made for a colour range MANIAIC can't use yet.") }
        if n3 >= 2, n3 <= 65, v.count == n3 * n3 * n3 * 3 {
            var rgba = [Float](); rgba.reserveCapacity(n3 * n3 * n3 * 4)
            for (i, x) in v.enumerated() {
                rgba.append(min(max(x, 0), 1))
                if i % 3 == 2 { rgba.append(1) }
            }
            return Cube(n3, rgba)
        }
        guard n1 >= 2, n1 <= 65536, v.count == n1 * 3 else { throw bad }
        func at(_ x: Float, _ c: Int) -> Float { let p = x * Float(n1 - 1), i = min(Int(p), n1 - 2), f = p - Float(i); return min(max(v[i * 3 + c] * (1 - f) + v[i * 3 + 3 + c] * f, 0), 1) }
        return bake(33) { (at($0, 0), at($1, 1), at($2, 2)) }
    }

    static func bake(_ n: Int, _ f: (Float, Float, Float) -> (Float, Float, Float)) -> Cube {
        var d = [Float](); d.reserveCapacity(n * n * n * 4); let k = Float(n - 1)
        for b in 0..<n { for g in 0..<n { for r in 0..<n { let o = f(Float(r) / k, Float(g) / k, Float(b) / k); d += [o.0, o.1, o.2, 1] } } }
        return Cube(n, d)
    }

    static func lut(_ i: CIImage, _ l: LUT) -> CIImage {
        guard l.strength > 0 else { return i }
        let url = URL(fileURLWithPath: l.path), stamp = (try? FileManager.default.attributesOfItem(atPath: l.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "\(l.path)|\(stamp)" as NSString
        guard let c = cache.object(forKey: key) ?? { let c = try? read(url); if let c { cache.setObject(c, forKey: key) }; return c }() else { return i }
        let o = apply(c, to: i)
        return l.strength > 0.99 ? o : Renderer.opacity(o, l.strength).composited(over: i)
    }

    static func grade(_ i: CIImage, _ g: Grade) -> CIImage {
        if g.isPlain { return i }
        let key = "g|\(g.hashValue)" as NSString
        let c = cache.object(forKey: key) ?? {
            func line(_ c: Grade.Curve) -> [Float] { (0...1024).map { Float(g.curve(c, Double($0) / 1024)) } }
            let all = line(.all), own = [line(.red), line(.green), line(.blue)]
            let s = g.shadows.rgb, m = g.mids.rgb, h = g.highlights.rgb
            let lift = [s.0, s.1, s.2].map { Float($0 * 0.25 + g.shadows.level * 0.25) }, gain = [h.0, h.1, h.2].map { Float(1 + $0 * 0.4 + g.highlights.level * 0.5) }
            let gamma = [m.0, m.1, m.2].map { Float(pow(2, -($0 * 0.7 + g.mids.level))) }
            func one(_ x: Float, _ k: Int) -> Float {
                let a = max(0, x * gain[k] + lift[k] * (1 - x)), b = min(pow(a, gamma[k]), 1)
                return own[k][Int(all[Int(b * 1024)] * 1024)]
            }
            let c = bake(33) { (one($0, 0), one($1, 1), one($2, 2)) }
            cache.setObject(c, forKey: key); return c
        }()
        return apply(c, to: i)
    }

    /// Less grain and speckle, frame by frame. Edges stay because the filter follows them.
    static func quiet(_ i: CIImage, _ k: Double) -> CIImage {
        guard k > 0 else { return i }
        let o = i.clampedToExtent().applyingFilter("CINoiseReduction", parameters: ["inputNoiseLevel": 0.01 + 0.09 * k, "inputSharpness": 0.3])
        return o.cropped(to: i.extent)
    }

    static func hsv(_ r: Double, _ g: Double, _ b: Double) -> (h: Double, s: Double, v: Double) {
        let v = max(r, g, b), d = v - min(r, g, b); guard d > 1e-9 else { return (0, 0, v) }
        let h = v == r ? (g - b) / d : v == g ? 2 + (b - r) / d : 4 + (r - g) / d
        return ((h < 0 ? h + 6 : h) * 60, d / v, v)
    }
    static func rgb(_ h: Double, _ s: Double, _ v: Double) -> (Double, Double, Double) {
        let x = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        func f(_ n: Double) -> Double { let k = (n + x).truncatingRemainder(dividingBy: 6); return v - v * s * max(0, min(k, 4 - k, 1)) }
        return (f(5), f(3), f(1))
    }
    /// How much a colour belongs to the range, 0 to 1.
    static func belongs(_ c: (h: Double, s: Double, v: Double), _ p: ColourPick) -> Double {
        func step(_ x: Double) -> Double { let t = min(max(x, 0), 1); return t * t * (3 - 2 * t) }
        let away = abs((c.h - p.hue + 540).truncatingRemainder(dividingBy: 360) - 180), edge = max(1, p.width * p.soft), s = 0.02 + 0.15 * p.soft
        return step((p.width - away) / edge + 1) * step((c.s - p.minSaturation) / s + 0.5) * (p.dark <= 0 ? 1 : step((c.v - p.dark) / s + 0.5)) * (p.light >= 1 ? 1 : step((p.light - c.v) / s + 0.5))
    }
    static func pick(_ i: CIImage, _ p: ColourPick) -> CIImage {
        if p.isPlain { return i }
        let key = "p|\(p.hashValue)" as NSString
        let c = cache.object(forKey: key) ?? {
            let c = bake(49) { r, g, b in
                let c = hsv(Double(r), Double(g), Double(b)), w = belongs(c, p)
                let s = min(1, c.s * (1 + (p.saturation - 1) * w) * (p.rest + (1 - p.rest) * w)), v = min(1, c.v * pow(2, p.brightness * w))
                let grey = 0.2126 * Double(r) + 0.7152 * Double(g) + 0.0722 * Double(b)
                // Taking colour out should leave the grey the eye saw, not the brightest channel.
                let o = rgb(c.h + p.turn * w, s, c.s > 0 && s < c.s ? grey + (v - grey) * s / c.s : v)
                return (Float(o.0), Float(o.1), Float(o.2))
            }
            cache.setObject(c, forKey: key); return c
        }()
        return apply(c, to: i)
    }

    /// White where the picture stays.
    static func mask(_ m: Mask, in r: CGRect, move: CGPoint = .zero, scale: Double = 1) -> CIImage {
        let side = min(r.width, r.height), soft = max(0.002, m.feather) * side
        let w = r.width * m.w * scale, h = r.height * m.h * scale, c = CGPoint(x: r.midX + r.width * (m.x + move.x), y: r.midY + r.height * (m.y + move.y))
        let turn = CGAffineTransform(translationX: c.x, y: c.y).rotated(by: -m.rotation * .pi / 180)
        var o: CIImage
        switch m.shape {
        case .oval:
            let g = CIFilter.radialGradient(), k = max(w, 1) / 2
            g.center = .zero; g.radius0 = Float(max(0, k - soft / 2)); g.radius1 = Float(k + soft / 2); g.color0 = .white; g.color1 = CIColor(red: 0, green: 0, blue: 0)
            o = g.outputImage!.transformed(by: CGAffineTransform(scaleX: 1, y: h / max(w, 1)).concatenating(turn))
        case .box:
            let g = CIFilter.roundedRectangleGenerator(); g.extent = CGRect(x: -w / 2, y: -h / 2, width: w, height: h); g.radius = Float(min(soft, w / 2, h / 2)); g.color = .white
            o = g.outputImage!.composited(over: CIImage(color: CIColor(red: 0, green: 0, blue: 0))).transformed(by: turn)
            if m.feather > 0.002 { o = o.clampedToExtent().applyingGaussianBlur(sigma: soft / 3) }
        case .split:
            let g = CIFilter.linearGradient(); g.point0 = CGPoint(x: 0, y: -soft / 2); g.point1 = CGPoint(x: 0, y: soft / 2); g.color0 = CIColor(red: 0, green: 0, blue: 0); g.color1 = .white
            o = g.outputImage!.transformed(by: turn)
        default:
            o = cutOut(m, w, h).transformed(by: turn).composited(over: CIImage(color: CIColor(red: 0, green: 0, blue: 0)))
            if m.feather > 0.002 { o = o.applyingGaussianBlur(sigma: soft / 3) }
        }
        o = o.cropped(to: r)
        return m.inverted ? o.applyingFilter("CIColorInvert") : o
    }
    private static let cutOuts: NSCache<NSString, CIImage> = { let c = NSCache<NSString, CIImage>(); c.countLimit = 60; c.totalCostLimit = 200_000_000; return c }()
    /// A white shape with nothing around it, its box in the middle of 0, 0. Painted once for each size.
    private static func cutOut(_ m: Mask, _ w: Double, _ h: Double) -> CIImage {
        let k = min(1, 2400 / max(w, h, 1)), p = m.path(CGRect(x: -w * k / 2, y: -h * k / 2, width: w * k, height: h * k)), b = p.boundingBoxOfPath.insetBy(dx: -2, dy: -2).integral; guard !p.isEmpty, b.width < 9000, b.height < 9000 else { return .empty() }
        let key = "\(m.shape.rawValue)|\(m.points?.hashValue ?? 0)|\(m.corners == true)|\(Int(w * 4))|\(Int(h * 4))" as NSString; if let i = cutOuts.object(forKey: key) { return i }
        guard let x = CGContext(data: nil, width: Int(b.width), height: Int(b.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .empty() }
        x.translateBy(x: -b.minX, y: -b.minY); x.setFillColor(CGColor(gray: 1, alpha: 1)); x.addPath(p); x.fillPath()
        let i = x.makeImage().map { CIImage(cgImage: $0).transformed(by: CGAffineTransform(translationX: b.minX, y: b.minY).concatenating(CGAffineTransform(scaleX: 1 / k, y: 1 / k))) } ?? .empty()
        cutOuts.setObject(i, forKey: key, cost: Int(b.width * b.height * 4)); return i
    }
    static func masked(_ i: CIImage, by m: CIImage, over b: CIImage = .empty()) -> CIImage { i.applyingFilter("CIBlendWithMask", parameters: ["inputMaskImage": m, "inputBackgroundImage": b]) }

    /// Finds the person in a frame. Nil when there's nobody.
    static func person(_ i: CIImage, _ how: Cutout = Cutout()) -> CIImage? {
        let r = VNGeneratePersonSegmentationRequest(); r.qualityLevel = how.fine ? .accurate : .balanced; r.outputPixelFormat = kCVPixelFormatType_OneComponent8
        // The model works at a small size anyway, so hand it a small picture.
        let k = min(1, (how.fine ? 2048 : 1024) / max(i.extent.width, i.extent.height)), small = i.transformed(by: CGAffineTransform(scaleX: k, y: k))
        guard let c = Renderer.ctx.createCGImage(small, from: small.extent) else { return nil }
        try? VNImageRequestHandler(cgImage: c).perform([r])
        guard let b = r.results?.first?.pixelBuffer else { return nil }
        tidy(b)
        var m = CIImage(cvPixelBuffer: b, options: [.colorSpace: NSNull()]); let whole = m.extent, tall = whole.height
        if abs(how.edge) > 0.01 { m = m.clampedToExtent().applyingFilter(how.edge > 0 ? "CIMorphologyMaximum" : "CIMorphologyMinimum", parameters: ["inputRadius": abs(how.edge) * tall * 0.02]).cropped(to: whole) }
        if how.soft > 0.01 { m = m.clampedToExtent().applyingGaussianBlur(sigma: how.soft * tall * 0.02).cropped(to: whole) }
        return m.transformed(by: CGAffineTransform(scaleX: i.extent.width / m.extent.width, y: i.extent.height / m.extent.height).concatenating(CGAffineTransform(translationX: i.extent.minX, y: i.extent.minY)))
    }
    /// Posters and furniture sometimes pass for people. They show up as faint or tiny blobs apart from the real one; clear those.
    static func tidy(_ b: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(b, []); defer { CVPixelBufferUnlockBaseAddress(b, []) }
        guard let p = CVPixelBufferGetBaseAddress(b)?.assumingMemoryBound(to: UInt8.self) else { return }
        // Large masks are looked at in squares, or this would take longer than finding the person.
        let W = CVPixelBufferGetWidth(b), H = CVPixelBufferGetHeight(b), row = CVPixelBufferGetBytesPerRow(b), z = max(1, W / 500), w = (W + z - 1) / z, h = (H + z - 1) / z
        func at(_ x: Int, _ y: Int) -> UInt8 { p[min(H - 1, y * z + z / 2) * row + min(W - 1, x * z + z / 2)] }
        var seen = [Bool](repeating: false, count: w * h), blobs: [(px: [Int32], solid: Int)] = [], stack: [Int32] = []
        for start in 0..<(w * h) where !seen[start] && at(start % w, start / w) > 24 {
            seen[start] = true; stack.append(Int32(start)); var px: [Int32] = [], solid = 0
            while let q = stack.popLast() {
                let i = Int(q), x = i % w, y = i / w; px.append(q); if at(x, y) > 215 { solid += 1 }
                for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where nx >= 0 && nx < w && ny >= 0 && ny < h {
                    let n = ny * w + nx; if !seen[n], at(nx, ny) > 24 { seen[n] = true; stack.append(Int32(n)) }
                }
            }
            blobs.append((px, solid))
        }
        let most = blobs.map(\.solid).max() ?? 0
        var keep = [Bool](repeating: false, count: w * h)
        for b in blobs where b.solid > 0 && b.solid * 20 >= most && b.solid * 3 >= b.px.count {
            for i in b.px {
                keep[Int(i)] = true; guard z > 1 else { continue }
                // Fine hair can fall between the points looked at, so the squares next to a person stay too.
                let x = Int(i) % w, y = Int(i) / w; for ny in max(0, y - 1)...min(h - 1, y + 1) { for nx in max(0, x - 1)...min(w - 1, x + 1) { keep[ny * w + nx] = true } }
            }
        }
        for y in 0..<h { var x = 0
            while x < w { if keep[y * w + x] { x += 1; continue }
                var e = x; while e < w, !keep[y * w + e] { e += 1 }
                for r in (y * z)..<min(H, (y + 1) * z) { memset(p + r * row + x * z, 0, min(W, e * z) - x * z) }; x = e } }
    }
    static func backdrop(_ i: CIImage, _ b: Backdrop, person m: CIImage) -> CIImage {
        switch b.kind {
        case .remove: return masked(i, by: m)
        case .blur: return masked(i, by: m, over: i.clampedToExtent().applyingGaussianBlur(sigma: i.extent.height * (0.004 + 0.04 * b.amount)).cropped(to: i.extent))
        case .color: let c = RGBA(b.color); return masked(i, by: m, over: CIImage(color: CIColor(red: c.r, green: c.g, blue: c.b, colorSpace: srgb)!).cropped(to: i.extent))
        }
    }
}

/// Colour tables the person has added.
public enum LUTs {
    public static var folder: URL { Library.support.appendingPathComponent("LUTs") }
    public static func all() -> [LUT] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension.lowercased() == "cube" }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }.map { LUT($0.path) }
    }
    /// Checks a .cube file and keeps a copy, so looks still work if the original moves.
    public static func add(_ url: URL) throws -> LUT {
        _ = try Grading.read(url)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let to = folder.appendingPathComponent(url.lastPathComponent)
        if to.standardizedFileURL != url.standardizedFileURL { if FileManager.default.fileExists(atPath: to.path) { _ = try FileManager.default.replaceItemAt(to, withItemAt: copy(url)) } else { try FileManager.default.copyItem(at: url, to: to) } }
        return LUT(to.path)
    }
    private static func copy(_ u: URL) throws -> URL { let t = Analysis.tempFile("cube"); try FileManager.default.copyItem(at: u, to: t); return t }
}

/// Live measurements of a frame, drawn as pictures.
public enum Scope: String, CaseIterable, Sendable {
    case waveform = "Waveform", parade = "RGB parade", vector = "Vectorscope", histogram = "Histogram"

    /// Every `step`th pixel of a BGRA frame, as red, green, blue.
    static func samples(_ b: CVPixelBuffer) -> (w: Int, h: Int, px: [(UInt8, UInt8, UInt8)]) {
        CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard CVPixelBufferGetPixelFormatType(b) == kCVPixelFormatType_32BGRA, let p = CVPixelBufferGetBaseAddress(b)?.assumingMemoryBound(to: UInt8.self) else { return (0, 0, []) }
        let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), row = CVPixelBufferGetBytesPerRow(b), s = max(1, max(w, h) / 256)
        var o: [(UInt8, UInt8, UInt8)] = []; let cw = (w + s - 1) / s, ch = (h + s - 1) / s; o.reserveCapacity(cw * ch)
        for y in stride(from: 0, to: h, by: s) { for x in stride(from: 0, to: w, by: s) { let i = y * row + x * 4; o.append((p[i + 2], p[i + 1], p[i])) } }
        return (cw, ch, o)
    }

    public func draw(_ b: CVPixelBuffer) -> CGImage? {
        let (w, h, px) = Self.samples(b), W = 256, H = 160
        guard w > 0 else { return nil }
        var hit = [SIMD3<Float>](repeating: .zero, count: W * H)
        func add(_ x: Int, _ y: Int, _ c: SIMD3<Float>) { if x >= 0, x < W, y >= 0, y < H { hit[(H - 1 - y) * W + x] += c } }
        func luma(_ p: (UInt8, UInt8, UInt8)) -> Float { 0.2126 * Float(p.0) + 0.7152 * Float(p.1) + 0.0722 * Float(p.2) }
        let k = Float(W * 12) / Float(max(1, w * h)) * 6
        switch self {
        case .waveform: for (i, p) in px.enumerated() { add(i % w * W / w, Int(luma(p) / 255 * Float(H - 1)), SIMD3(repeating: k)) }
        case .parade:
            for (i, p) in px.enumerated() { let x = i % w * (W / 3) / w
                add(x, Int(p.0) * (H - 1) / 255, SIMD3(k * 2.4, k * 0.5, k * 0.5)); add(x + W / 3, Int(p.1) * (H - 1) / 255, SIMD3(k * 0.5, k * 2.2, k * 0.6)); add(x + 2 * W / 3, Int(p.2) * (H - 1) / 255, SIMD3(k * 0.6, k * 0.9, k * 2.6)) }
        case .vector:
            for p in px { let y = luma(p), cb = (Float(p.2) - y) / 1.8556, cr = (Float(p.0) - y) / 1.5748
                add(W / 2 + Int(cb / 255 * Float(H) * 0.95), H / 2 + Int(cr / 255 * Float(H) * 0.95), SIMD3(Float(p.0) + 60, Float(p.1) + 60, Float(p.2) + 60) / 315 * k * 0.8) }
        case .histogram:
            var bins = [SIMD3<Float>](repeating: .zero, count: W); for p in px { bins[Int(p.0)].x += 1; bins[Int(p.1)].y += 1; bins[Int(p.2)].z += 1 }
            let top = max(1, bins[2..<254].map { max($0.x, $0.y, $0.z) }.max() ?? 1)
            for x in 0..<W { for c in 0..<3 { for y in 0..<min(H, Int(bins[x][c] / top * Float(H - 4))) { var v = SIMD3<Float>(repeating: 0.06); v[c] = 0.62; add(x, y, v) } } }
        }
        var out = [UInt8](repeating: 0, count: W * H * 4)
        for i in 0..<(W * H) { for c in 0..<3 { out[i * 4 + c] = UInt8(min(1, 0.055 + hit[i][c]) * 255) }; out[i * 4 + 3] = 255 }
        return out.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: Grading.srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage() }
    }
}
