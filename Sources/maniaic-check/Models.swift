import AVFoundation
import CoreImage
import ImageIO
@testable import ManiaicCore

/// maniaic-check --models <folder>: draws every 3D model in a folder on one sheet, and times it.
enum Models {
    static func save(_ g: CGImage, _ u: URL) { let d = CGImageDestinationCreateWithURL(u as CFURL, "public.png" as CFString, 1, nil)!; CGImageDestinationAddImage(d, g, nil); CGImageDestinationFinalize(d) }
    static func sheet(_ l: [CIImage], cols: Int, side: Int, to u: URL) {
        let rows = (l.count + cols - 1) / cols, all = CGRect(x: 0, y: 0, width: cols * side, height: rows * side)
        var o = CIImage(color: CIColor(red: 0.32, green: 0.34, blue: 0.38)).cropped(to: all)
        for (k, i) in l.enumerated() { let s = Double(side) / i.extent.width; o = i.transformed(by: CGAffineTransform(scaleX: s, y: s)).transformed(by: CGAffineTransform(translationX: Double(k % cols * side), y: Double((rows - 1 - k / cols) * side))).composited(over: o) }
        save(Renderer.ctx.createCGImage(o, from: all)!, u)
    }
    static func run(_ dir: URL) async -> Int {
        var bad = 0, all: [CIImage] = []
        let files = ((try? FileManager.default.subpathsOfDirectory(atPath: dir.path)) ?? []).map { dir.appendingPathComponent($0) }.filter { Model.reads($0) }.sorted { $0.path < $1.path }
        for f in files {
            let t = Date()
            do {
                let m = try await Model.load(f), open = -t.timeIntervalSinceNow; var l = ModelLook(); l.lightTurn = 0
                for k in [0.0, 0.5] { if let i = m.image(at: k * max(m.length, 2) * 0.98, yaw: -25, pitch: 14, l, side: 640) { all.append(i) } else { bad += 1; print("  FAIL \(f.lastPathComponent) can't be drawn") } }
                let u = Date(); for k in 0..<60 { _ = m.image(at: Double(k) / 30, yaw: Double(k), pitch: 10, l, side: 1080) }
                print(String(format: "  ok   %@: opens in %.2f s, moves for %.2f s, %.1f ms a frame at 1080", f.lastPathComponent, open, m.length, -u.timeIntervalSinceNow / 60 * 1000))
            } catch { bad += 1; print("  FAIL \(f.lastPathComponent): \(error.localizedDescription)") }
        }
        if !all.isEmpty { sheet(all, cols: 6, side: 320, to: dir.appendingPathComponent("sheet.png")) }
        if let f = files.first(where: { $0.pathExtension == "glb" }), let m = try? await Model.load(f) {
            var l: [CIImage] = []
            for light in ModelLook.Light.allCases { for fin in ModelLook.Finish.allCases { var k = ModelLook(); k.light = light; k.finish = fin; if let i = m.image(at: 0.6, yaw: -25, pitch: 14, k, side: 640) { l.append(i) } } }
            sheet(l, cols: 5, side: 400, to: dir.appendingPathComponent("looks.png"))
        }
        return bad
    }
}
