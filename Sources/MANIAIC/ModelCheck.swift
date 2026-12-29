import ManiaicCore
import SwiftUI

/// Uses 3D models in the real window. MANIAIC_EXTRAS names a .glb with an animation, a still model, a .blend file and another .glb, in that order.
extension DevTools {
    static func modelling(_ m: AppModel, _ dir: URL, _ say: @escaping (Bool, String) -> Void, _ shot: (String) async -> Void) async {
        func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func idle() async { for _ in 0..<300 { await wait(100); if m.imports.allSatisfy({ $0.error != nil }), !m.busy { break } } }
        func ready() async { await wait(300); for _ in 0..<80 { await wait(50); if m.player.currentItem?.status == .readyToPlay { break } }; await wait(300) }
        /// The video underneath can come out a shade different each time it's decoded, so tiny differences don't count.
        func bytes(_ i: CGImage?) -> [UInt8] {
            guard let i else { return [] }; var o = [UInt8](repeating: 0, count: 160 * 90 * 4)
            o.withUnsafeMutableBytes { p in let c = CGContext(data: p.baseAddress, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 640, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue); c?.interpolationQuality = .high; c?.draw(i, in: CGRect(x: 0, y: 0, width: 160, height: 90)) }
            return o
        }
        func same(_ a: [UInt8], _ b: [UInt8]) -> Bool { !a.isEmpty && a.count == b.count && zip(a, b).allSatisfy { abs(Int($0) - Int($1)) <= 4 } }
        let l = (ProcessInfo.processInfo.environment["MANIAIC_EXTRAS"] ?? "").split(separator: ":").map { URL(fileURLWithPath: String($0)) }
        guard l.count == 4 else { say(false, "MANIAIC_EXTRAS names four models"); return }

        // Without Blender, .blend files explain themselves
        let had = ProcessInfo.processInfo.environment["MANIAIC_BLENDER"]; setenv("MANIAIC_BLENDER", "/nowhere", 1)
        m.add([l[2]], extra: true); await idle(); let why = m.imports.first?.error ?? ""; say(why.contains("blender.org"), "without Blender: \(why)"); await shot("70-no-blender")
        for i in m.imports { m.dismissImport(i.id) }; if let had { setenv("MANIAIC_BLENDER", had, 1) } else { unsetenv("MANIAIC_BLENDER") }

        let live = dir.appendingPathComponent("live.glb"); try? FileManager.default.removeItem(at: live); try? FileManager.default.copyItem(at: l[0], to: live)
        m.add([live, l[1], l[2]]); await idle()
        let c = m.project.clips.filter(\.isModel); say(c.count == 3 && m.imports.isEmpty, "three models came in: \(c.map(\.name)) \(m.imports.compactMap(\.error))"); guard c.count == 3 else { return }
        await wait(1500); say(c.allSatisfy { m.thumbs.image($0.id, at: 0) != nil }, "each has a picture in the media panel")

        m.browser = .media; m.side = .adjust; m.place(c[0], at: 1); m.seek(2); await ready(); await shot("71-placed")
        guard let a = m.cut?.items.last else { say(false, "it's on the timeline"); return }
        say(a.look.model != nil && a.look.model!.spin == 0 && a.look[.tip] == 12, "it starts with its own look"); let one = bytes(await frame(m.player))
        m.look("Turn") { $0[.turn] = 90 }; await ready(); let turned = bytes(await frame(m.player)); say(!same(turned, one), "turning it changes the picture")
        m.look("Material") { $0.model!.finish = .gold; $0.model!.light = .sunset }; await ready(); await shot("72-gold")
        m.undo(); m.undo(); await ready(); let back = bytes(await frame(m.player)); say(same(back, one), "undo brings back the very same picture")

        // A split must not make it jump
        m.look("Spin") { $0.model!.spin = 60 }; m.seek(3); await ready(); let whole = bytes(await frame(m.player))
        m.seek(2.5); m.selection = [a.id]; m.splitAtPlayhead(); let n = m.cut!.items.filter { $0.source == c[0].id }.count; m.seek(3); await ready()
        let half = bytes(await frame(m.player)); say(n == 2 && same(half, whole), "it turns on through a split (\(n) pieces)"); m.undo()

        // Saving over the file, as Blender does
        await wait(2500); let old = m.cut, was = bytes(await frame(m.player)); try? Data(contentsOf: l[3]).write(to: live, options: .atomic)
        for _ in 0..<80 { await wait(100); if m.banner?.text.contains("changed on disk") == true { break } }; await ready()
        var fresh = was; for _ in 0..<20 { fresh = bytes(await frame(m.player)); if !same(fresh, was) { break }; await wait(150) }
        say(m.banner?.text.hasPrefix("Updated") == true, "it notices a new save"); say(m.cut == old, "the edit stays as it was"); say(!same(fresh, was), "saving the model again updates the picture: \(m.banner?.text ?? "nothing")"); await shot("73-updated")
        try? Data("broken".utf8).write(to: live, options: .atomic); m.banner = nil; for _ in 0..<80 { await wait(100); if m.banner != nil { break } }
        say(m.banner?.text.contains("still see the old one") == true, "a broken save keeps the old one: \(m.banner?.text ?? "nothing")")

        m.watch(c[1]); await wait(2500); await shot("74-source"); m.useOnTop(); await ready(); say(m.cut?.items.contains { $0.source == c[1].id && $0.look.model?.spin == 30 } == true, "placing it from the viewer works, and a still model turns slowly")
        m.append(c[2]); say(m.cut?.segments.last?.source == c[2].id && m.cut?.segments.last?.look.model != nil, "a model can go on the main track"); m.selection = [m.cut!.segments.last!.id]; m.seek(m.cut!.duration - 1); await ready(); await shot("75-main")
    }
}
