import AVFoundation
import SwiftUI
import DirectorCore

/// Checks nested clips, cameras, plug-ins, HDR and the 3D looks in the real window.
extension DevTools {
    static func later(_ m: AppModel, _ say: @escaping (Bool, String) -> Void, _ shot: (String) async -> Void) async {
        func wait(_ ms: Int = 200) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func ready() async { await wait(100); for _ in 0..<200 { await wait(50); if m.player.currentItem?.status == .readyToPlay, !m.busy { return } } }
        guard let start = m.cut, start.segments.count > 2, let w = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) }), let root = w.contentView else { say(false, "there's a cut with three clips"); return }
        let f = m.project.rate.frame, depth = m.undoStack.count, clips = m.project.clips.count, cuts = m.project.cuts.count
        func key(_ s: String, _ code: UInt16 = 0) async { NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)!); await wait(80) }
        func back(_ n: Int) async { while m.undoStack.count > n { m.undo() }; await ready() }
        func double(_ t: Double) async {
            guard let tl = find(TimelineNSView.self, root), let p = m.cut?.placed.first(where: { t >= $0.at && t < $0.end }) else { return }
            for n in 1...2 { for k in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { let e = NSEvent.mouseEvent(with: k, location: tl.convert(tl.spot(p.at + p.segment.length / 2, 0), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: n, pressure: 1)!; if k == .leftMouseDown { tl.mouseDown(with: e) } else { tl.mouseUp(with: e) } } }
            await wait()
        }

        // Nested clips
        m.bottom = .timeline; m.zoom = 0; m.snapping = false; let ids = Set(start.segments[0...1].map(\.id)), home = start.id
        m.selection = ids; m.nest(); await ready()
        let one = m.cut!.segments[0]
        say(m.cut!.segments.count == start.segments.count - 1 && abs(m.cut!.duration - start.duration) < f && m.nestedTarget != nil, "two clips become one of the same length"); say(m.problem == nil && m.player.currentItem?.status == .readyToPlay, "and it plays")
        let nested = m.nestedTarget!.id; var took = 0; while took < 6000, m.thumbs.image(nested, at: 1) == nil { await wait(100); took += 100 }
        say(took < 6000, "its little pictures appear (after \(Double(took) / 1000) s)"); await shot("30-nest")
        await double(0.3); await ready(); say(m.cut?.kind == .nest && m.cut?.segments.count == 2, "double-click opens it"); await shot("31-inside")
        let inner = m.cut!.id, long = m.cut!.duration; m.selection = [m.cut!.segments[1].id]; m.deleteSelection(); await ready(); say(m.cut!.segments.count == 1, "clips inside can be changed")
        await key("\u{1b}", 53); await ready(); say(m.cutID == home, "Esc goes back out"); say(abs(m.cut!.duration - start.duration) < long, "and the outside shows it (\(String(format: "%.2f, was %.2f", m.cut!.duration, start.duration)))"); m.undo(); await ready()
        m.choose(home); m.selection = [one.id]; m.look("Size") { $0[.scale] = 0.5 }; await ready(); say(m.cut!.segments[0].look[.scale] == 0.5 && m.problem == nil, "it takes a look as a whole")
        if let n = m.project.clips.first(where: { $0.nest == inner }) { m.choose(inner); let was = m.cut; m.place(n, at: 0, layout: .full); await wait(); say(m.cut == was, "it can't go inside itself"); m.choose(home) }
        m.selection = [one.id]; m.takeApart(); await ready(); say(m.cut!.segments.count == start.segments.count && abs(m.cut!.duration - start.duration) < f, "taking it apart puts the clips back")
        await back(depth); say(m.cut?.plays(like: start) == true && m.project.clips.count == clips && m.project.cuts.count == cuts, "and all of it undoes, leaving nothing behind")

        // Plug-ins
        m.bottom = .mixer; let d1 = m.undoStack.count
        if let p = PlugIns.find("AULowpass") ?? PlugIns.find("Lowpass") {
            m.add(p, to: "voice"); for _ in 0..<60 { await wait(50); if m.plugWindow?.window != nil { break } }
            say(m.cut?.mixer["voice"]?.plugins?.count == 1 && m.plugWindow?.window?.isVisible == true, "a plug-in goes on a channel and its window opens"); await ready(); await wait(500); await shot("32-plugin")
            if let v = m.plugWindow?.window?.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: r); let a = CommandLine.arguments; try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: a[a.firstIndex(of: "--check")! + 1]).appendingPathComponent("32-plugin-window.png")) }
            let q = m.cut!.mixer["voice"]!.plugins![0], u = PlugIns.shown(q)!, name = u.settings[0].name, old = u.settings[0].value, d2 = m.undoStack.count
            for x in [2000.0, 1000, 500] { _ = u.set(name, x); await wait(150) }; await wait(1600)
            say(m.undoStack.count == d2 + 1 && !PlugIns.same(m.cut!.mixer["voice"]!.plugins![0].state, q.state), "turning a knob is kept, as one change (\(m.undoStack.count - d2))")
            m.undo(); await wait(1000); say(abs((PlugIns.shown(m.cut!.mixer["voice"]!.plugins![0])?.settings[0].value ?? 0) - old) < 1 && m.undoStack.count == d2, "undo turns the knob back, and it stays back")
            m.removePlugIn(q.id, "voice"); say(m.cut?.mixer["voice"]?.plugins == nil && m.plugWindow == nil, "removing it closes its window")
        } else { say(false, "there's a low-pass plug-in") }
        m.plugWindow?.close(); await back(d1); m.bottom = .timeline

        // HDR and the 3D looks
        m.edit("HDR") { $0.canvas.hdr = true }; await ready(); say(m.problem == nil && m.player.currentItem?.status == .readyToPlay, "HDR preview plays"); m.showExport = true; await wait(700); await shot("33-hdr"); m.showExport = false; await wait(400); await back(d1)
        m.selection = [start.segments[1].id]; m.side = .adjust; m.seek(start.placed[1].at + 0.5); m.look("Tilt") { $0[.tiltX] = 25; $0[.tiltY] = -30; $0.clean = 0.8 }; await ready(); await wait(800); say(m.problem == nil && m.player.currentItem?.status == .readyToPlay, "a tilted, cleaned clip plays"); await shot("34-tilt"); await back(d1)
        m.addTitle(.headline); m.selection = Set(m.cut!.items.last.map { [$0.id] } ?? []); m.edit("Thickness") { c in let i = c.items.count - 1; c.items[i].title?.depth = 0.7; c.items[i].look[.tiltY] = 30 }; await ready(); m.seek(m.cut!.items.last!.at + 1.5); m.browser = .effects; await wait(600); await shot("35-depth"); await back(d1)

        // Cameras
        guard let c = ProcessInfo.processInfo.environment["DIRECTOR_CAMS"] else { say(false, "DIRECTOR_CAMS names a project with two cameras"); return }
        m.open(URL(fileURLWithPath: c)); await wait(500); await ready(); m.seek(6); m.toggleCameras()
        for _ in 0..<600 { await wait(100); if m.showCameras || m.problem != nil { break } }
        for _ in 0..<60 { await wait(50); if m.cameras.count == 2, m.cameras.allSatisfy({ m.wall.has($0.clip) }) { break } }
        say(m.showCameras && m.cameras.count == 2 && m.cameras.allSatisfy { m.wall.has($0.clip) }, "both cameras are found and shown"); guard m.cameras.count == 2 else { return }
        await wait(400); await shot("36-cameras")
        let before = m.cut!, d3 = m.undoStack.count, first = m.onAir, other = m.cameras.firstIndex { $0.clip != first }!, own = 1 - other
        say(m.wall.drift.values.allSatisfy { abs($0) <= f }, "paused, they show the same moment")
        await key("\(other + 1)"); await ready(); say(m.onAir == m.cameras[other].clip && m.undoStack.count == d3 + 1, "a number key switches at the playhead"); m.undo(); await ready(); say(m.cut == before, "and undoes")
        m.seek(4); await ready(); m.player.volume = 0.0005; m.togglePlay(); for _ in 0..<100 { await wait(20); if m.clock.time > 4.05 { break } }; await wait(1200)
        var path: [String] = [], worst = 0.0, sum = 0.0, n = 0.0, stalled = 0.0, last = m.clock.time, tick = ProcessInfo.processInfo.systemUptime
        func look(_ ms: Int) async { for _ in 0..<(ms / 40) { await wait(40); let e = m.wall.drift.values.map(abs).max() ?? 9; path.append(m.cameras.map { String(format: "%.0f", (m.wall.drift[$0.clip] ?? 9) * 1000) }.joined(separator: "/")); worst = max(worst, e); sum += e; n += 1; let now = ProcessInfo.processInfo.systemUptime; stalled = max(stalled, (now - tick) - (m.clock.time - last)); last = m.clock.time; tick = now } }
        await look(800); let s1 = m.clock.time; await key("\(other + 1)"); await look(600); say(m.pass != nil && m.onAir == m.cameras[other].clip && m.undoStack.count == d3, "switching while playing shows at once and doesn't stop the sound"); 
        await look(800); let s2 = m.clock.time; await key("\(own + 1)"); await look(600); await shot("37-live"); m.togglePlay(); await ready()
        say(worst < 0.15, String(format: "cameras stay in step while playing (%.0f ms off on average, %.0f ms at most)", sum / n * 1000, worst * 1000) + (worst < 0.15 ? "" : path.joined(separator: " "))); say(stalled < 0.25, String(format: "playback never stalls (%.2f s at most)", stalled))
        say(m.pass == nil && m.undoStack.count == d3 + 1, "the live pass goes in as one change")
        let sw = m.cut!.switches; say(m.cut!.items.contains { $0.angle == true && abs($0.at - s1) < 0.15 && abs($0.end - s2) < 0.15 }, String(format: "switched where the keys were pressed (%.2f and %.2f; got %@)", s1, s2, "\(m.cut!.items.filter { $0.angle == true }.map { [$0.at, $0.end] }), \(sw)")); await shot("38-switched")
        m.undo(); say(m.cut == before, "and one undo takes it back"); m.showCameras = false; await wait(200)
    }
}
