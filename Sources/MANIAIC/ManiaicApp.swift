import AVFoundation
import SwiftUI
import ManiaicCore

final class Delegate: NSObject, NSApplicationDelegate {
    @MainActor static let model = AppModel()
    private var keys: Any?
    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.regular)
        Theme.wear()
        NSApp.activate()
        let model = Self.model
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            MainActor.assumeIsolated {
                // Leave typing, dialogs and shortcuts alone.
                let r = NSApp.keyWindow?.firstResponder
                if let t = r as? NSText, t.isEditable { return e }
                guard NSApp.modalWindow == nil, NSApp.keyWindow?.sheetParent == nil, NSApp.keyWindow?.attachedSheet == nil, NSApp.keyWindow?.identifier?.rawValue.contains("Settings") != true,
                      e.modifierFlags.intersection([.command, .control, .option]).isEmpty, model.cut != nil else { return e }
                switch e.keyCode {
                case 123, 124:
                    let n = (e.keyCode == 123 ? -1 : 1) * (e.modifierFlags.contains(.shift) ? 10 : 1)
                    if model.watchingSource { model.stopSource(); model.seekSource(model.sourceClock.time + Double(n) * model.project.rate.frame) } else { model.step(n) }
                    return nil
                case 51, 117:
                    if let s = r as? ScriptTextView, s.selectedRange().length > 0 { return e }
                    model.deleteSelection(); return nil
                case 115: Shortcut.start.run(model); return nil
                case 119: Shortcut.end.run(model); return nil
                case 125: Shortcut.next.run(model); return nil
                case 126: Shortcut.previous.run(model); return nil
                case 53 where model.trackBox != nil: model.trackBox = nil; return nil
                case 53 where model.maskWork != nil: model.stopMask(); return nil
                case 36 where model.maskWork != nil, 76 where model.maskWork != nil: if case .drawing = model.maskWork { model.closeMask() } else { model.stopMask() }; return nil
                case 53 where model.pickingColour: model.pickingColour = false; return nil
                case 53 where model.bigPicture: model.bigPicture = false; return nil
                case 53 where model.watchingSource: model.showCut(); return nil
                case 53 where model.trail.last != nil && model.cut?.kind == .nest: model.closeNest(); return nil
                default:
                    if model.showCameras, !model.watchingSource, let n = e.characters.flatMap({ Int($0) }), n > 0 { if !e.isARepeat { model.show(camera: n - 1) }; return nil }
                    guard let k = e.characters, let s = Shortcut.on(k) else { return e }
                    if !(e.isARepeat && [.play, .back, .forward, .loop, .big, .off, .insert, .overwrite, .onTop, .append].contains(s)) { s.run(model) }
                    return nil
                }
            }
        }
        if !Driver.start(model) { DevTools.run(model) }
    }
    func application(_ a: NSApplication, open urls: [URL]) { MainActor.assumeIsolated { Self.model.add(urls) } }
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply { MainActor.assumeIsolated { Self.model.mayLeave() } ? .terminateNow : .terminateCancel }
    func applicationWillTerminate(_ n: Notification) { MainActor.assumeIsolated { Self.model.saveOnQuit() } }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
}

@main struct ManiaicApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    @ObservedObject private var model = Delegate.model
    var body: some Scene {
        Window("MANIAIC", id: "main") { MainView(model: model).frame(minWidth: 1080, minHeight: 680) }
            .windowStyle(.hiddenTitleBar)
            .defaultSize(width: 1440, height: 900)
            .commands {
                CommandGroup(replacing: .newItem) {
                    Button("New Project") { model.newProject() }.keyboardShortcut("n")
                    Button("Record…") { model.showRecorder = true }.keyboardShortcut("r", modifiers: [.command, .shift])
                    Button("Open…") { model.openPanel() }.keyboardShortcut("o")
                    Divider()
                    Button("Add Recordings…") { model.addFootage() }.keyboardShortcut("i").disabled(model.atHome)
                    Button("Add Pictures, 3D Models, B-roll or Music…") { model.addFootage(extra: true) }.keyboardShortcut("i", modifiers: [.command, .shift]).disabled(model.cut == nil)
                }
                CommandGroup(replacing: .saveItem) {
                    Button("Save Now") { model.saveNow() }.keyboardShortcut("s").disabled(!model.dirty)
                    Button("Save a Copy…") { model.saveCopy() }.keyboardShortcut("s", modifiers: [.command, .shift]).disabled(model.project.clips.isEmpty)
                    Divider()
                    Button("Export…") { model.showExport = true }.keyboardShortcut("e").disabled(model.cut?.segments.isEmpty ?? true)
                }
                CommandGroup(replacing: .help) {
                    Button("Keyboard Shortcuts") { model.sheet = .keys }.keyboardShortcut("/")
                    Button("A Few Moves to Start") { model.showMoves = true }.disabled(model.cut == nil)
                }
                CommandGroup(replacing: .undoRedo) {
                    Button(model.undoStack.last.map { "Undo \($0.0)" } ?? "Undo") { undo(true) }.keyboardShortcut("z")
                    Button(model.redoStack.last.map { "Redo \($0.0)" } ?? "Redo") { undo(false) }.keyboardShortcut("z", modifiers: [.command, .shift])
                }
                CommandGroup(replacing: .pasteboard) {
                    Button("Cut") { if !text("cut:") { model.copySelection(); model.deleteSelection() } }.keyboardShortcut("x")
                    Button("Copy") { if !text("copy:") { model.copySelection() } }.keyboardShortcut("c")
                    Button("Paste") { if !text("paste:") { model.paste() } }.keyboardShortcut("v")
                    Menu("Paste Settings") {
                        Button("Colour, Position, Effects and Volume") { model.pasteSettings(Cut.Paste.usual) }.keyboardShortcut("v", modifiers: [.command, .option])
                        Divider()
                        Button("Colour Only") { model.pasteSettings([.look(.colour)]) }; Button("Position Only") { model.pasteSettings([.look(.position)]) }; Button("Effects Only") { model.pasteSettings([.look(.effects)]) }
                        Button("Volume Only") { model.pasteSettings([.volume]) }; Button("Speed Only") { model.pasteSettings([.speed]) }
                    }.disabled(model.copiedSettings == nil)
                    Button("Duplicate") { model.duplicate() }.keyboardShortcut("d").disabled(model.cut == nil)
                    Button("Select All") { if !text("selectAll:") { model.selection = Set((model.cut?.segments.map(\.id) ?? []) + (model.cut?.items.map(\.id) ?? [])) } }.keyboardShortcut("a")
                }
                CommandMenu("Cut") {
                    Button("Play or Pause") { model.togglePlay() }
                    Button("Split at Playhead") { model.splitAtPlayhead() }.keyboardShortcut("b")
                    Button("Delete Selected Clips") { model.deleteSelection() }.disabled(model.selection.isEmpty)
                    Button("Hold a Still Frame") { model.freezeFrame() }
                    Button("Detach Sound") { model.detachSound() }
                    Button("Add Title") { model.addTitle(.headline) }
                    Button("Add Marker") { model.addMarker() }
                    Button("Markers…") { model.bottom = .timeline; model.showMarkers = true }.disabled(model.cut == nil)
                    Divider()
                    MoreEdits(model: model)
                    Divider()
                    Button("Show Timeline") { model.bottom = .timeline }.keyboardShortcut("1", modifiers: [.command, .option])
                    Button("Show Mixer") { model.bottom = .mixer }.keyboardShortcut("2", modifiers: [.command, .option])
                    Divider()
                    ForEach(Array(CutKind.main.enumerated()), id: \.1) { i, k in Button("Show \(k.title)") { model.choose(k) }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)"))) }
                    Menu("New Timeline") { Button("Copy of This One") { model.addTimeline(copy: true) }; Button("Empty") { model.addTimeline(copy: false) } }.disabled(model.cut == nil)
                    Divider()
                    Button("Listen Again") { model.reviewAgain() }.disabled(model.cut == nil || model.busy)
                    Button("Script") { model.browser = .script }.keyboardShortcut("j").disabled(model.cut == nil)
                    Button("Suggest Finishing Touches") { model.side = .ideas; model.lookForIdeas() }.disabled(model.cut == nil)
                    Button("Chat with Claude") { model.side = .chat; model.mentionSelection() }.keyboardShortcut("k").disabled(model.cut == nil)
                    Button("Snapshot for Claude") { model.chat.snapPicture() }.keyboardShortcut("k", modifiers: [.command, .shift]).disabled(model.cut == nil)
                    Button("Recut with Claude") { model.recut() }.disabled(model.cut == nil || model.busy)
                }
            }
        Settings { SettingsView(model: model) }
    }
    /// Text with a cursor or a selection keeps its own copy and paste. Everything else copies clips.
    private func text(_ action: String) -> Bool {
        guard let t = NSApp.keyWindow?.firstResponder as? NSText, t.isEditable || (t.selectedRange.length > 0 && action == "copy:") || action == "selectAll:" else { return false }
        return NSApp.sendAction(NSSelectorFromString(action), to: nil, from: nil)
    }
    /// Typing in a text field undoes typing; everywhere else undoes edits.
    private func undo(_ back: Bool) {
        if let t = NSApp.keyWindow?.firstResponder as? NSTextView, t.isEditable, let u = t.undoManager { back ? u.undo() : u.redo(); return }
        back ? model.undo() : model.redo()
    }
}

/// Lets a script open footage, drive some edits and save a picture of the window: MANIAIC --check <folder> <video>...
@MainActor enum DevTools {
    static func run(_ model: AppModel) {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--check"), i + 2 < a.count else { return }
        guard ProcessInfo.processInfo.environment["MANIAIC_HOME"] != nil else { print("Set MANIAIC_HOME to an empty folder first, so the check can't touch real projects."); exit(2) }
        model.prefs = Preferences()
        let dir = URL(fileURLWithPath: a[i + 1]), files = a[(i + 2)...].prefix { !$0.hasPrefix("-") }.map { URL(fileURLWithPath: $0) }
        Task {
            var bad = 0
            func say(_ ok: Bool, _ s: String) { FileHandle.standardOutput.write(Data("\(ok ? "ok  " : "FAIL") \(s)\n".utf8)); if !ok { bad += 1 } }
            @MainActor func shot(_ name: String) async {
                try? await Task.sleep(for: .milliseconds(500))
                guard let w = NSApp.windows.first(where: { $0.contentView != nil && $0.isVisible && $0.styleMask.contains(.titled) }), let v = w.contentView?.superview ?? w.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { say(false, "window for \(name)"); return }
                // Video layers don't draw into a cached picture, so stand a still in for them, under whatever lies on top.
                var stand: NSImageView?
                if let s = find(PlayerSurface.V.self, v), let img = await frame(model.watchingSource ? model.sourcePlayer : model.player) { let n = NSImageView(frame: s.bounds); n.image = NSImage(cgImage: img, size: .zero); n.imageScaling = .scaleProportionallyUpOrDown; s.addSubview(n); stand = n }
                v.cacheDisplay(in: v.bounds, to: r); stand?.removeFromSuperview()
                try? r.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
                // Popovers and sheets are windows of their own.
                for (n, p) in (w.childWindows ?? []).filter(\.isVisible).enumerated() { if let v = p.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(name)-pop\(n).png")) } }
                if let v = w.attachedSheet?.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(name)-sheet.png")) }
            }
            func wait(_ ms: Int = 150) async { try? await Task.sleep(for: .milliseconds(ms)) }
            func ready() async { for _ in 0..<80 { await wait(50); if model.player.currentItem?.status == .readyToPlay { return } } }
            try? await Task.sleep(for: .seconds(2.5)); await shot("01-start")
            if ProcessInfo.processInfo.environment["MANIAIC_FULL"]?.isEmpty == false { await full(model, say) }
            if ProcessInfo.processInfo.environment["MANIAIC_PART"] == "start" { await starts(model, files, say, shot); exit(bad == 0 ? 0 : 1) }
            model.start(.talking); await shot("02-setup")
            model.add(files)
            for _ in 0..<600 { await wait(100); if model.cut != nil, !model.busy { break } }
            say(model.cut != nil && !model.busy, "import, cut and review finished")
            say(model.problem == nil, "no problem shown: \(model.problem ?? "none")")
            guard let start = model.cut else { exit(1) }
            await ready(); say(model.player.currentItem?.status == .readyToPlay, "preview is ready to play")
            if ProcessInfo.processInfo.environment["MANIAIC_PART"] == "7" { await modelling(model, dir, say, shot); say(model.problem == nil, "no problem shown: \(model.problem ?? "none")"); exit(bad == 0 ? 0 : 1) }
            if ProcessInfo.processInfo.environment["MANIAIC_PART"] == "6" { await judging(model, say, shot); say(model.problem == nil, "no problem shown: \(model.problem ?? "none")"); exit(bad == 0 ? 0 : 1) }
            if ProcessInfo.processInfo.environment["MANIAIC_PART"] == "5" { await chatting(model, say, shot); say(model.problem == nil, "no problem shown: \(model.problem ?? "none")"); exit(bad == 0 ? 0 : 1) }
            if ProcessInfo.processInfo.environment["MANIAIC_PART"] == "4" { await later(model, say, shot); say(model.problem == nil, "no problem shown: \(model.problem ?? "none")"); exit(bad == 0 ? 0 : 1) }
            if ProcessInfo.processInfo.environment["MANIAIC_PART"] == "3" { await editing(model, say, shot); say(model.problem == nil, "no problem shown: \(model.problem ?? "none")"); exit(bad == 0 ? 0 : 1) }
            await shot("03-script")
            model.player.volume = 0.0005   // not isMuted: macOS stops feeding a muted player after a second, which empties the meters
            model.togglePlay(); var late = 0; while model.clock.time < 0.05, late < 3000 { await wait(20); late += 20 }
            let from = model.clock.time, tick = Date(); await wait(2000); let rate = (model.clock.time - from) / Date().timeIntervalSince(tick)
            say(late < 1500 && rate > 0.93 && rate < 1.07, String(format: "plays at normal speed (%.2f), starting after %.2f s", rate, Double(late) / 1000))
            say(model.meters.take()["voice"].map { $0 > -60 } ?? false, "meters hear the voice"); model.togglePlay()
            model.seek(3); model.splitAtPlayhead(); say(model.cut!.segments.count == start.segments.count + 1, "split adds a clip")
            model.selection = [model.cut!.segments[1].id]; model.deleteSelection(); say(model.cut!.duration < start.duration - 0.1, "delete closes the gap")
            model.undo(); model.undo(); say(model.cut == start, "undo returns to the start"); model.redo(); model.redo(); model.undo(); model.undo(); say(model.cut == start, "redo then undo too")
            if let r = start.removals.first(where: { $0.kind == .retake }) {
                model.putBack(r); say(model.cut!.covers(r.source, r.span.mid), "put back restores a line"); model.undo()
                model.useThisTake(start.removals.last { $0.kind == .retake }!); say(model.cut!.covers(r.source, start.removals.last { $0.kind == .retake }!.span.mid), "use this take swaps takes"); model.undo()
            }
            if let c = model.project.clips.first, c.words.count > 4 {
                model.cutWords(c.id, 2..<4); say(!model.cut!.covers(c.id, c.words[2].span.mid), "cutting words works"); model.putBackWords(c.id, 2..<4); say(abs(model.cut!.duration - start.duration) < 0.05, String(format: "putting words back restores the length (%.2f s off)", model.cut!.duration - start.duration)); model.undo(); model.undo()
                model.correct(.init(clip: c.id, words: 0..<1, text: "Changed")); say(model.sentences[0].text.hasPrefix("Changed"), "spelling fix reaches the script"); model.undo(); say(model.project.clips[0].words == c.words, "and can be undone")
            }
            await ready(); await wait(300); await mouse(model, say)
            if model.project.clips.contains(where: \.hasVideo) { await ready(); await pictures(model, say) }
            // Extras
            if let e = ProcessInfo.processInfo.environment["MANIAIC_EXTRAS"] {
                model.add(e.split(separator: ":").map { URL(fileURLWithPath: String($0)) }, extra: true)
                for _ in 0..<200 { await wait(50); if model.imports.isEmpty { break } }
                for c in model.project.clips where c.extra { model.place(c, at: c.hasVideo ? 2 : 0, layout: c.isImage ? .bottomRight : .topRight) }
                say(model.cut!.items.count == model.project.clips.filter(\.extra).count, "pictures, B-roll and music go on the timeline")
                model.seek(3); await ready(); await wait(200)
                await itemMouse(model, say)
            }
            model.seek(3); model.addTitle(.lowerThird); model.edit("Captions") { $0.captions.on = true }; model.selection = Set(model.cut!.items.last.map { [$0.id] } ?? []); await ready(); await shot("04-adjust")
            model.selection = []; model.browser = .script; model.browser = .effects; model.transition(.dissolve); await ready(); await shot("05-effects")
            model.browser = .text; model.bottom = .mixer; model.live("Mixer") { $0.mixer["voice"] = { var c = Channel(); c.compress = 0.3; c.high = 3; return c }() }; model.endLive(); await ready(); model.togglePlay(); await wait(2600); await shot("06-mixer"); model.togglePlay()
            if model.cut!.items.contains(where: { $0.kind == .video }) {
                // The mixer panel is hidden so its own meters don't take these readings first.
                model.bottom = .timeline
                for (what, shaped) in [("flat", false), ("shaped", true)] {
                    model.live("Mixer") { $0.mixer = [:]; if shaped { $0.mixer["voice"] = { var c = Channel(); c.compress = 0.3; c.high = 3; return c }() } }; model.endLive()
                    model.seek(1); await wait(400); _ = model.meters.take(); model.togglePlay(); await wait(1500); let m = model.meters.take(); model.togglePlay()
                    say((m["voice"] ?? -100) > -40 && m.filter { $0.key.hasPrefix("overlay") }.allSatisfy { $0.value < -60 }, "\(what) meters: " + m.sorted { $0.key < $1.key }.map { "\($0.key) \(Int($0.value))" }.joined(separator: ", "))
                }
            }
            model.browser = .audio; model.bottom = .timeline; model.edit("Frame shape") { $0.canvas.shape = .tall }; model.selection = [model.cut!.segments[0].id]; model.side = .adjust; await ready(); await shot("07-vertical")
            model.copySelection(); let n = model.cut!.segments.count; model.paste(); say(model.cut!.segments.count == n + 1, "copy and paste"); model.undo()
            model.freezeFrame(); await ready(); say(model.problem == nil && model.player.currentItem?.status == .readyToPlay, "still frame plays"); model.undo()
            model.findShorts(); say(model.problem == nil, "looking for shorts works (\(model.project.cuts.filter { $0.kind == .short }.count) found)"); await ready(); await shot("08-short")
            model.choose(.tight); model.zoom = 80; model.seek(4); await ready(); await shot("09-tight")
            model.choose(start.id); model.zoom = 0; await ready(); if model.project.clips.contains(where: \.hasVideo) { await studio(model, say, shot) }
            if let ask = ProcessInfo.processInfo.environment["MANIAIC_ASK"] {   // uses the real Claude; needs -maySendTranscript YES
                let was = model.cut; model.ask(ask); await wait(300); say(model.chat.working, "Claude is asked")
                for _ in 0..<1200 { await wait(100); if !model.chat.working { break } }
                say(model.problem == nil && model.cut != was, "Claude changed the cut: \(model.chat.messages.last?.text ?? model.problem ?? "nothing said")"); await ready(); await shot("11-asked")
                model.undo(); say(model.cut?.segments == was?.segments && model.cut?.items == was?.items && model.cut?.captions == was?.captions, "one undo takes it back")
            }
            // Saving, and edits made elsewhere
            if let u = model.fileURL {
                for _ in 0..<60 { await wait(100); if !model.dirty { break } }
                say(!model.dirty && (try? Project.load(u)) == model.project, "the project saved itself")
                if var p = try? Project.load(u) { p.cuts[0].markers.append(Marker(time: 1, text: "From outside")); try? p.save(to: u); await wait(1600); say(model.project.cuts[0].markers.last?.text == "From outside", "picks up edits made outside the app"); model.undo(); say(model.project.cuts[0].markers.last?.text != "From outside", "which can be undone") }
                model.goHome(); say(model.library.contains { $0.url.lastPathComponent == u.lastPathComponent }, "the project is on the start screen"); await wait(700); await shot("10-projects")
                model.open(u); await ready(); say(model.cut != nil && model.problem == nil, "and opens again")
            } else { say(false, "project has a file") }
            say(model.problem == nil, "still no problem shown: \(model.problem ?? "none")")
            exit(bad == 0 ? 0 : 1)
        }
    }

    /// Average brightness of what the player itself is showing, not a separately made frame.
    static func brightness(_ o: AVPlayerItemVideoOutput, _ t: CMTime) -> Double? {
        guard let b = o.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) else { return nil }
        CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard let p = CVPixelBufferGetBaseAddress(b)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), r = CVPixelBufferGetBytesPerRow(b); var s = 0, n = 0
        for y in stride(from: 0, to: h, by: 16) { for x in stride(from: 0, to: w, by: 16) { s += Int(p[y * r + x * 4 + 1]); n += 1 } }
        return Double(s) / Double(max(n, 1))
    }

    /// A paused preview must follow sliders at once, and dragging in the picture must move things.
    static func pictures(_ model: AppModel, _ say: (Bool, String) -> Void) async {
        guard let item = model.player.currentItem, let before = model.cut else { return }
        let o = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]); item.add(o)
        model.selection = []; model.seek(1); try? await Task.sleep(for: .milliseconds(500))
        let a = brightness(o, item.currentTime()) ?? -1
        for k in 1...10 { model.look("Exposure", live: true) { $0[.exposure] = -0.25 * Double(k) }; try? await Task.sleep(for: .milliseconds(16)) }
        model.endLive(); try? await Task.sleep(for: .milliseconds(500))
        let b = brightness(o, item.currentTime()) ?? -1
        say(a > 0 && b >= 0 && b < a * 0.7, String(format: "a slider changes the paused picture (%.0f to %.0f)", a, b))
        say(model.player.currentItem === item, "without laying the footage out again")
        model.undo(); say(model.cut == before, "one undo for the whole drag"); item.remove(o)
        try? await Task.sleep(for: .milliseconds(200))
    }

    static func itemMouse(_ model: AppModel, _ say: (Bool, String) -> Void) async {
        guard let w = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) }), let root = w.contentView, let tl = find(TimelineNSView.self, root), let it = model.cut?.items.first(where: { !$0.isSound }) else { say(false, "an overlay on the timeline"); return }
        func ev(_ t: NSEvent.EventType, _ p: NSPoint) -> NSEvent { NSEvent.mouseEvent(with: t, location: tl.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
        func drag(_ a: NSPoint, _ dx: Double) async { tl.mouseDown(with: ev(.leftMouseDown, a)); for k in 1...4 { tl.mouseDragged(with: ev(.leftMouseDragged, NSPoint(x: a.x + dx * Double(k) / 4, y: a.y))) }; tl.mouseUp(with: ev(.leftMouseUp, NSPoint(x: a.x + dx, y: a.y))); try? await Task.sleep(for: .milliseconds(150)) }
        model.zoom = 40; model.snapping = false; try? await Task.sleep(for: .milliseconds(200))
        let y = tl.y(item: it)
        await drag(NSPoint(x: tl.x(it.at + it.length / 2), y: y), 80)
        let m = model.cut!.items.first { $0.id == it.id }!; say(abs(m.at - it.at - 2) < 0.05, String(format: "dragging an overlay moves it (%.2f s)", m.at - it.at))
        await drag(NSPoint(x: tl.x(m.end) - 2, y: tl.y(item: m)), -40)
        let n = model.cut!.items.first { $0.id == it.id }!; say(abs(m.length - n.length - 1) < 0.05, String(format: "dragging its end trims it (%.2f s)", m.length - n.length))
        model.undo(); model.undo(); say(model.cut!.items.first { $0.id == it.id } == it, "both undo"); model.zoom = 0; model.snapping = true
    }

    static func find<T: NSView>(_ k: T.Type, _ v: NSView) -> T? { (v as? T) ?? v.subviews.lazy.compactMap { find(k, $0) }.first }

    static func frame(_ player: AVPlayer) async -> CGImage? {
        guard let i = player.currentItem else { return nil }
        let g = AVAssetImageGenerator(asset: i.asset); g.appliesPreferredTrackTransform = true; g.videoComposition = i.videoComposition
        g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        return try? await g.image(at: i.currentTime()).image
    }

    /// Uses the timeline and script with real mouse and key events.
    static func mouse(_ model: AppModel, _ say: (Bool, String) -> Void) async {
        model.browser = .script; try? await Task.sleep(for: .milliseconds(500))
        guard let w = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) }), let root = w.contentView else { say(false, "a window"); return }
        guard let tl = find(TimelineNSView.self, root), let sv = find(ScriptTextView.self, root), let ps = find(PlayerSurface.V.self, root), let before = model.cut, before.segments.count > 3 else { say(false, "views found: timeline \(find(TimelineNSView.self, root) != nil), script \(find(ScriptTextView.self, root) != nil), picture \(find(PlayerSurface.V.self, root) != nil), \(model.cut?.segments.count ?? 0) clips, \(model.browser)"); return }
        // The controls in the top bar sit under the title bar area; make sure clicks still reach them.
        if let frame = root.superview {
            for f in [0.4, 0.5, 0.86, 0.96] {
                let p = NSPoint(x: root.bounds.width * f, y: 26), at = root.isFlipped ? root.convert(p, to: frame) : NSPoint(x: p.x, y: frame.bounds.height - 26)
                let h = frame.superview == nil ? frame.hitTest(at) : frame.hitTest(frame.convert(at, to: frame.superview))
                if h?.isDescendant(of: root) != true { say(false, "clicks reach the top bar at \(f) (got \(h.map { String(describing: type(of: $0)) } ?? "nothing"))") }
            }
        }
        if model.project.clips.contains(where: \.hasVideo) { say(ps.pl.isReadyForDisplay, "preview is showing a picture") }
        func ev(_ t: NSEvent.EventType, _ v: NSView, _ p: NSPoint) -> NSEvent { NSEvent.mouseEvent(with: t, location: v.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
        func drag(_ a: NSPoint, _ b: NSPoint) async { tl.mouseDown(with: ev(.leftMouseDown, tl, a)); for k in 1...4 { let f = Double(k) / 4; tl.mouseDragged(with: ev(.leftMouseDragged, tl, NSPoint(x: a.x + (b.x - a.x) * f, y: a.y))) }; tl.mouseUp(with: ev(.leftMouseUp, tl, b)); try? await Task.sleep(for: .milliseconds(150)) }
        let k = tl.scale, y = tl.y(item: nil), p = before.placed
        func x(_ t: Double) -> Double { tl.x(t) }
        // Footage can open on a very short clip, so trim one that has a second to spare.
        guard let i = p.indices.dropLast().first(where: { before.segments[$0].length > 1.6 }) else { say(false, "a clip long enough to trim"); return }
        await drag(NSPoint(x: x(p[i + 1].at) - 3, y: y), NSPoint(x: x(p[i + 1].at) - 3 - k, y: y))
        say(abs(before.duration - model.cut!.duration - 1) < 1 / k + 0.034, String(format: "dragging a clip's end trims it (%.2f s)", before.duration - model.cut!.duration)); model.undo()
        try? await Task.sleep(for: .milliseconds(150))
        await drag(NSPoint(x: x(p[1].at / 2), y: y), NSPoint(x: x(p[2].at + 0.3), y: y))
        say(model.cut!.segments.map(\.id) == [1, 0, 2].map { before.segments[$0].id } + before.segments.dropFirst(3).map(\.id), "dragging a clip moves it"); model.undo()
        try? await Task.sleep(for: .milliseconds(150))
        if let r = (sv.string as NSString?)?.range(of: model.sentences[0].text), r.location != NSNotFound {
            w.makeFirstResponder(sv); sv.setSelectedRange(r)
            let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "\u{7f}", charactersIgnoringModifiers: "\u{7f}", isARepeat: false, keyCode: 51)!
            sv.keyDown(with: key)
            say(!model.cut!.covers(model.sentences[0].source, model.sentences[0].span.mid), "selecting a line and pressing delete cuts it"); model.undo()
        } else { say(false, "script shows the first line") }
        say(model.cut == before, "undo restores the cut")
        try? await Task.sleep(for: .milliseconds(150))
    }
}
