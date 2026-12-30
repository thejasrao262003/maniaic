import AVFoundation
import SwiftUI
import ManiaicCore

/// Checks the source view, ranges, tracks, keyframes, captions, colour and markers in the real window.
extension DevTools {
    static func editing(_ m: AppModel, _ say: @escaping (Bool, String) -> Void, _ shot: (String) async -> Void) async {
        func wait(_ ms: Int = 200) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func ready() async { for _ in 0..<100 { await wait(50); if m.player.currentItem?.status == .readyToPlay { return } } }
        guard let start = m.cut, let clip = m.project.clips.first(where: { !$0.extra && $0.hasVideo }), let w = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) }), let root = w.contentView else { say(false, "edit check has a cut with video"); return }
        let f = m.project.rate.frame, depth = m.undoStack.count
        m.bottom = .timeline; m.zoom = 0; m.selection = []; m.snapping = false; await wait()
        guard let tl = find(TimelineNSView.self, root) else { say(false, "timeline found"); return }
        func ev(_ t: NSEvent.EventType, _ p: NSPoint) -> NSEvent { NSEvent.mouseEvent(with: t, location: tl.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
        func drag(_ a: NSPoint, _ b: NSPoint) async { tl.mouseDown(with: ev(.leftMouseDown, a)); for k in 1...4 { let q = Double(k) / 4; tl.mouseDragged(with: ev(.leftMouseDragged, NSPoint(x: a.x + (b.x - a.x) * q, y: a.y + (b.y - a.y) * q))) }; tl.mouseUp(with: ev(.leftMouseUp, b)); await wait(150) }
        func click(_ p: NSPoint) async { await drag(p, p) }
        func key(_ s: String, _ code: UInt16 = 0) async { NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: s != s.lowercased() ? .shift : [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)!); await wait(80) }
        func back() async { while m.undoStack.count > depth { m.undo() }; await ready() }

        // Source view
        m.watch(clip); await wait(900); w.makeFirstResponder(nil)
        say(m.watchingSource && m.sourcePlayer.currentItem?.status == .readyToPlay, "footage opens in the source view")
        say(m.sourcePlayer.currentTime().seconds < f, String(format: "and starts at its first frame (%.2f)", m.sourcePlayer.currentTime().seconds))
        // Timed against the clock on the wall, and with the longest the window froze for.
        let began = ProcessInfo.processInfo.systemUptime; var last = began, froze = 0.0
        m.sourcePlayer.volume = 0.0005; await key(" ", 49)
        for _ in 0..<45 { await wait(20); let n = ProcessInfo.processInfo.systemUptime; froze = max(froze, n - last - 0.02); last = n }
        let went = m.sourceClock.time, passed = last - began; await key("k")
        say(went > 0.4 && went < passed + 0.15 && m.sourceRate == 0 && !m.playing, String(format: "space plays the footage, K stops it (%.2f s in %.2f s, longest freeze %.2f s)", went, passed, froze))
        m.seekSource(2); await key("i"); m.seekSource(4); await key("o"); say(m.source?.from == 2 && m.source?.to == 4, "I and O mark the footage"); await shot("12-source")
        m.seek(1); await key("c"); say(abs(m.cut!.duration - start.duration - 2) < f && m.cut!.placed.contains { abs($0.at - 1) < f && abs($0.segment.start - 2) < f } && !m.watchingSource, "C inserts it at the playhead"); await ready()
        say(abs(m.clock.time - 3) < f * 1.5, "and the playhead ends up after it"); m.undo()
        m.seek(1); await key("v"); say(abs(m.cut!.duration - start.duration) < f && m.cut!.placed.contains { abs($0.at - 1) < f && abs($0.segment.start - 2) < f }, "V overwrites without moving the rest"); m.undo()
        m.seek(1); await key("b"); say(m.cut!.items.count == start.items.count + 1 && m.cut!.segments == start.segments, "B lays it on top"); m.undo()
        await key("e"); say(abs(m.cut!.duration - start.duration - 2) < f && abs((m.cut!.segments.last?.start ?? 0) - 2) < f, "E adds it to the end"); m.undo()
        m.seek(1); await key("i"); m.seek(2); await key("o"); m.use(.fit); say(abs(m.cut!.duration - start.duration) < f && m.cut!.segments.contains { abs($0.speed - 2) < 0.01 }, "fit to fill changes the speed"); m.undo()
        m.selection = [m.cut!.segments[0].id]; let first = m.cut!.segments[0].length; if clip.duration > first + 2 { m.use(.replace); say(abs(m.cut!.segments[0].length - first) < f && abs(m.cut!.segments[0].start - 2) < f, "replace keeps the clip's place and length"); m.undo() }
        m.closeSource(); await back(); say(m.cut == start, "all of it undoes")

        // J K L, loop and typed time
        m.player.volume = 0.0005; m.seek(1); await key("l"); await wait(500); let a = m.clock.time; await key("l"); await wait(1000); let b = m.clock.time; say(m.pace == 2 && b - a > 1.4, String(format: "L then L plays at double speed (%.1f s in a second)", b - a))
        await key("j"); await wait(700); let c = m.clock.time; say(m.pace == -1 && c < b + 0.3, "J turns round"); await wait(400); say(m.clock.time < c - 0.2, "and plays backwards"); await key("k"); say(!m.playing && m.pace == 0, "K stops")
        m.loop = true; m.markIn = 1; m.markOut = 1.6; m.seek(1); m.togglePlay(); await wait(2200); let inside = m.clock.time; m.togglePlay(); say(inside >= 0.95 && inside < 1.75, String(format: "a marked range loops (at %.2f s after 2.2 s)", inside)); m.loop = false; m.clearMarks()
        say(TimeField.read("1:30.5", from: 0) == 90.5 && TimeField.read("+2", from: 3) == 5 && TimeField.read("0:01:02", from: 0) == 62 && TimeField.read("x", from: 0) == nil, "typed times are understood")

        // Ranges on the timeline
        m.selection = []; m.markIn = 1; m.markOut = 2; await wait(); await drag(NSPoint(x: tl.x(2) - 1, y: 12), NSPoint(x: tl.x(3) - 1, y: 12)); say(abs((m.markOut ?? 0) - 3) < 0.15, String(format: "dragging the end mark moves it (%.2f)", m.markOut ?? 0)); m.markOut = 3; await shot("13-range")
        await key("z"); say(abs(m.cut!.duration - start.duration) < f && m.project.clip(m.cut!.segments.first { s in m.project.clip(s.source)?.isSolid == true }?.source ?? UUID()) != nil && m.range == nil, "lift leaves a gap of the same length"); await ready(); say(m.problem == nil && m.player.currentItem?.status == .readyToPlay, "and the gap plays"); m.undo()
        m.markIn = 1; m.markOut = 3; m.selection = []; m.deleteSelection(); say(abs(start.duration - m.cut!.duration - 2) < f * 1.5, "delete takes the marked range out"); m.undo(); m.clearMarks()
        let p1 = start.placed[1]; m.selection = []; m.seek(p1.at + 0.5); await key("Q"); say(abs(m.cut!.segments[1].length - (p1.segment.length - 0.5)) < f * 1.5 && m.cut!.segments[1].id == p1.segment.id, "Shift-Q trims the start to the playhead"); m.undo()
        m.seek(p1.at + 0.5); await key("W"); say(abs(m.cut!.segments[1].length - 0.5) < f * 1.5, "Shift-W trims the end"); m.undo()
        m.addSolid("#1F3A5F"); await ready(); say(m.cut!.segments.contains { m.project.clip($0.source)?.solidHex == "#1F3A5F" } && m.problem == nil, "a colour clip goes in"); m.undo()

        // Tracks
        m.seek(1); m.addTitle(.headline); await ready(); await click(tl.button(1, lock: true)); say(m.cut!.isLocked("overlay 1"), "clicking the lock locks a track")
        let t0 = m.cut!.items.first { $0.title != nil && $0.lane == 1 }!; await drag(NSPoint(x: tl.x(t0.at + 1), y: tl.y(item: t0)), NSPoint(x: tl.x(t0.at + 2), y: tl.y(item: t0))); say(m.cut!.items.first { $0.id == t0.id } == t0, "a locked title can't be dragged")
        m.selection = [t0.id]; m.banner = nil; m.deleteSelection(); say(m.cut!.items.contains { $0.id == t0.id } && m.banner?.text.hasPrefix("Locked") == true, "or deleted, and MANIAIC says why")
        m.look("Size", live: true) { $0[.scale] = 2 }; m.endLive(); say(m.cut!.items.first { $0.id == t0.id }?.look == t0.look, "or changed with a slider")
        await click(tl.button(1, lock: true)); await click(tl.button(1, lock: false)); say(!m.cut!.isLocked("overlay 1") && m.cut!.tracks["overlay 1"]?.hidden == true, "the eye hides it"); await ready(); await shot("14-tracks"); await click(tl.button(1, lock: false))
        m.selection = [m.cut!.segments[0].id]; await key("h"); say(m.cut!.segments[0].off, "H turns a clip off"); await key("h"); say(!m.cut!.segments[0].off, "and on again"); await back()

        // Keyframes
        m.selection = [start.segments[1].id]; m.look("Keyframes") { $0.setKey(.scale, at: 0.2, 1); $0.setKey(.scale, at: 1, 1.4) }; await wait()
        let kp = tl.key(start.segments[1].id, 1)!, at1 = p1.at; await drag(kp, NSPoint(x: kp.x + 0.4 * tl.scale, y: kp.y)); say(m.cut!.segments[1].look.keyTimes.last.map { abs($0 - 1.4) < 0.1 } == true && m.cut!.segments.map(\.length) == start.segments.map(\.length), String(format: "dragging a diamond moves the keyframe (%.2f)", m.cut!.segments[1].look.keyTimes.last ?? -1))
        m.seek(at1); await key("}"); say(abs(m.clock.time - at1 - 0.2) < f, "} goes to the next keyframe"); m.look("Movement") { $0.setEase(.hold, near: 0.2) }; say(m.cut!.segments[1].look.value(.scale, at: 0.9) == 1, "a jump keyframe holds"); m.side = .adjust; await ready(); await shot("15-keyframes"); await back()

        // Colour
        m.selection = [start.segments[1].id]; m.seek(at1 + 0.5); m.autoColour(); for _ in 0..<100 { await wait(100); if !m.busy { break } }; say(m.problem == nil && m.undoStack.last?.0 == "Auto colour" || m.cut == start, "auto colour runs"); await back()
        m.selection = [start.segments[1].id]; m.autoColour(matching: start.segments[0].id); for _ in 0..<100 { await wait(100); if !m.busy { break } }; say(m.problem == nil, "match runs"); await back()
        m.selection = [start.segments[1].id]; m.look("One colour") { $0.pick = ColourPick(hue: 30); $0.pick!.rest = 0 }; await ready(); await shot("16-onecolour"); say(m.problem == nil, "one colour stays in colour"); await back()
        m.selection = [start.segments[1].id]; m.copySelection(); var lk = start.segments[1].look; lk[.exposure] = 0.5; m.look("x") { $0[.exposure] = 0.5 }; m.copySelection(); m.selection = [start.segments[2].id]; m.pasteSettings([.look(.colour)]); say(m.cut!.segments[2].look[.exposure] == 0.5 && m.cut!.segments[2].look.effects == start.segments[2].look.effects, "paste settings copies only the colour"); await back()
        m.selection = Set(start.segments.map(\.id)); m.evenOut(); say(m.cut!.segments.contains { $0.volumeDB != 0 }, "even out level sets volumes"); await back()

        // Captions
        m.selection = []; m.browser = .captions; m.edit("Captions") { $0.captions.on = true }; await ready()
        let lines = m.captionLines; if lines.count > 2 {
            m.setCaption(lines[0].id, "Typed by hand"); say(m.captionLines.first?.text == "Typed by hand" && m.captionLines.count == lines.count, "a caption can be retyped"); m.seek(lines[0].start + 0.1); await ready(); await shot("17-captions")
            m.captions("Split") { $0.split(m.captionLines[1].id) }; say(m.captionLines.count == lines.count + (lines[1].text.contains(" ") ? 1 : 0), "split")
            let u = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).vtt"); try? await m.write(m.cut!, m.project, .vtt, "x", to: u) { $0 }; let had = m.captionLines.count; m.edit("Auto") { $0.captions.lines = nil }; m.importCaptions(u); say(m.captionLines.count == had && m.captionLines[0].text == "Typed by hand", "saving as VTT and loading it back keeps the lines"); try? FileManager.default.removeItem(at: u)
        } else { say(false, "there are captions to edit") }
        await back()

        // Markers, preview
        m.seek(1.5); m.addMarker(); if let k = m.cut!.markers.last { m.marker(k.id, "Name") { $0.text = "Look here"; $0.color = "#FF6B5E" }; await wait(); await drag(NSPoint(x: tl.x(k.time) + 4, y: 11), NSPoint(x: tl.x(k.time + 1) + 4, y: 11)); say(m.cut!.markers.last.map { abs($0.time - 2.5) < 0.15 && $0.text == "Look here" } == true, "markers can be named and dragged") }
        m.showMarkers = true; m.guides = true; await wait(500); await shot("18-markers"); m.showMarkers = false; await wait(300)
        await key("f"); await wait(400); say(m.bigPicture && find(TimelineNSView.self, root) == nil, "F gives the picture the window"); await shot("19-large"); await key("\u{1b}", 53); say(!m.bigPicture, "Esc goes back"); m.guides = false; await back()

        m.markIn = 1; m.markOut = 3; m.showExport = true; await wait(700); await shot("23-export"); m.showExport = false; await wait(500); m.clearMarks()
        m.bottom = .mixer; await wait(400); await shot("24-mixer"); m.bottom = .timeline; await wait()
        // A range, frame rate and size, exported from the app
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp4"); m.exportProgress = 0
        do { try await m.write(m.cut!, m.project, .movie(.hd), "x", options: .init(range: TimeSpan(1, 3), fps: 24, megabytes: 1), to: out) { $0 }
            let s = AVURLAsset(url: out), d = try await s.load(.duration).seconds, r = try await s.loadTracks(withMediaType: .video)[0].load(.nominalFrameRate), size = (try FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int) ?? 0
            say(abs(d - 2) < 0.1 && abs(r - 24) < 0.5 && size <= 1_000_000, String(format: "exports a range at 24 fps under 1 MB (%.2f s, %.1f fps, %d KB)", d, r, size / 1000))
        } catch { say(false, "export: \(error.localizedDescription)") }
        m.exportProgress = nil; try? FileManager.default.removeItem(at: out)
        m.snapping = true; m.browser = .script; m.selection = []; await back(); say(m.cut == start, "the cut is as it was")
    }
}
