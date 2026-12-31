import AVFoundation
import SwiftUI
import ManiaicCore

/// The second half of the scripted check: finishing tools, versions, search, music and movement.
extension DevTools {
    static func studio(_ m: AppModel, _ say: (Bool, String) -> Void, _ shot: (String) async -> Void) async {
        func wait(_ ms: Int = 150) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func idle(_ s: Int = 60) async { await wait(200); for _ in 0..<(s * 10) { if !m.busy { break }; await wait(100) }; for _ in 0..<80 { if m.player.currentItem?.status == .readyToPlay { break }; await wait(50) } }
        guard let start = m.cut, start.segments.count > 3 else { return }
        let marks = m.undoStack.count, part = ProcessInfo.processInfo.environment["MANIAIC_PART"]
        m.banner = nil
        if part != "2" {
        // Speed ramp, early sound, colour
        m.selection = [start.segments[1].id]
        let r = m.project.rate; m.edit("Speed ramp") { $0.setRamp(start.segments[1].id, from: 1, to: 2, rate: r) }; say(m.cut!.segments[1].rampTo != nil && m.cut!.duration < start.duration, "speed ramp shortens the clip")
        m.edit("Sound start") { $0.segments[2].lead = 0.4 }; await idle(); say(m.problem == nil && m.cut!.lead(2) > 0, String(format: "sound starts early (%.2f s) and plays", m.cut!.lead(2)))
        m.seek(m.cut!.placed[1].at + 0.3); m.side = .adjust; m.selection = [m.cut!.segments[1].id]
        m.look("Colour wheels") { var g = Grade(); g.shadows = .init(x: -0.3, y: -0.4, level: -0.1); g.highlights = .init(x: 0.3, y: 0.2, level: 0.1); g.curves[.all] = [.init(0, 0), .init(0.3, 0.22), .init(0.7, 0.8), .init(1, 1)]; $0.grade = g }
        m.look("Mask") { $0.mask = Mask(.oval) }; m.look("Background") { $0.backdrop = Backdrop(.blur) }; await idle(); await shot("20-grade"); say(m.problem == nil, "grade, mask and background together")
        // Adjustment layer
        m.addAdjustment(); say(m.cut!.items.last?.kind == .adjust, "adjustment layer on the timeline"); m.look("Filter") { $0.filter = .mono }; m.browser = .text; await idle(); await shot("21-adjustment")
        // Designed title that follows something
        m.selection = []; m.seek(1); m.add(TitleTemplate.all[1]); m.trackBox = CGRect(x: 0.35, y: 0.35, width: 0.3, height: 0.45); await wait(400); await shot("22-follow")
        let id = m.selection.first; m.follow(); await idle(90)
        say(m.cut!.items.first { $0.id == id }?.look.keys[.x] != nil, "a title follows something in the picture: \(m.problem ?? m.banner?.text ?? "all the way")"); m.problem = nil; m.banner = nil
        // Stabilise
        m.selection = [m.cut!.segments[0].id]; m.setSteady(0.6); await idle(90); say(m.cut!.segments[0].look.steady == 0.6 && m.problem == nil, "stabilise")
        // Versions and history
        m.saveVersion("Before changes"); let kept = m.cut; m.edit("Delete") { $0.segments.removeLast() }; m.restore(m.project.versions[0]); say(m.cut == kept, "a saved version comes back"); m.banner = nil
        let now = m.undoStack.count; m.jump(to: marks); say(m.cut == start, "history jumps back over \(now - marks) changes"); m.jump(to: now); say(m.cut == kept, "and forward again")
        }
        if part != "1" {
        // Words
        if let w = m.project.clips.first(where: { $0.words.count > 20 }) {
            m.setSpeaker("Alex", w.id, 0..<12); say(m.project.speakers == ["Alex"], "naming a speaker"); m.browser = .script; await wait(300)
            m.showNames(); say(m.cut!.items.contains { $0.title?.text == "Alex" }, "name tag on screen"); m.banner = nil; m.undo(); m.undo(); say(m.project.speakers.isEmpty, "undo takes the name away")
            let word = w.words.first { $0.text.count > 5 }!.text.filter(\.isLetter); let n = m.replaceWords(word, with: "Zebra"); say(n > 0 && !m.project.find("Zebra").isEmpty, "replaced “\(word)” \(n) times"); m.undo()
            m.reveal = m.project.find(word).first; await wait(300); await shot("23-script")
            if let o = m.project.cuts.first(where: { $0.id != m.cutID && $0.kind != .short }), let s = m.sentences.first(where: { s in s.source == w.id && o.covers(s.source, s.span.mid) }) { m.adopt(w.id, s.words, from: o); say(m.cut!.covers(s.source, s.span.mid), "use a line as it's cut in \(o.title)"); m.undo(); m.banner = nil }
            m.translate(to: "es"); await idle(); say(m.cut!.captions.language == "es" && m.untranslated == 0, "captions in Spanish, on this Mac: \(m.problem ?? m.banner?.text ?? "ok")"); m.browser = .text; await shot("24-spanish"); m.problem = nil; m.banner = nil
        }
        // Search
        m.browser = .media; m.search(ProcessInfo.processInfo.environment["MANIAIC_FIND"] ?? "person"); await idle(); await wait(500); say(m.hits?.isEmpty == false, "search finds \(m.hits?.count ?? 0) moments"); await shot("25-search"); m.hits = nil
        // Timeline: roll and slip with Option
        m.selection = []; m.zoom = 0; await wait(200); await fine(m, say)
        // Music
        if m.music != nil {
            m.beats(every: 1, marksOnly: true); await idle(); say(m.problem == nil, "beats: \(m.banner?.text ?? "")"); m.banner = nil; m.browser = .audio; await shot("26-beats")
            if let s = m.music?.1 { let was = m.cutID; m.makeMontage(s); await idle(); say(m.cut?.name == "Montage", "montage: \(m.banner?.text ?? m.problem ?? "")"); m.banner = nil; m.problem = nil; await shot("27-montage"); m.undo(); if let was { m.choose(was) } }
        }
        // Finish
        var b = Brand(); b.name = "Test"; b.main = "#4FD1A5"; b.headline = "Futura"; try? b.save(); m.brand = b; m.applyBrand(); await wait(600); say(m.cut!.captions.accent == "#4FD1A5", "brand kit colours the captions")
        m.saveTemplate("Test finish"); say(m.saved.contains { $0.name == "Test finish" }, "template saved"); m.banner = nil
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("maniaic-check-\(UUID().uuidString.prefix(6))"); try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let files = await m.exportAll(Array(m.project.cuts.prefix(2)), .captions, to: out).value + (await m.exportAll([m.cut!], .otio, to: out).value); say(files.count == 3 && files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }, "several cuts export into a folder"); try? FileManager.default.removeItem(at: out); m.banner = nil
        // Scopes read the frame that's on screen
        if let i = m.player.currentItem { let o = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]); i.add(o); m.seek(2); await wait(500); let p = o.copyPixelBuffer(forItemTime: i.currentTime(), itemTimeForDisplay: nil); say(p.map { b in Scope.allCases.allSatisfy { $0.draw(b) != nil } } ?? false, "scopes read the player"); i.remove(o) }
        m.sheet = .brand; await wait(700); await sheet("28-brand", say, shot); m.sheet = nil; await wait(500)
        m.kit = PostKit(titles: ["A first title", "Another one"], description: "What this is about.", tags: ["space"], chapters: [.init(0, "Start"), .init(12, "Middle"), .init(30, "End")]); m.sheet = .post; await wait(700); await sheet("29-post", say, shot); m.sheet = nil; await wait(500); m.kit = nil
        }
        say(!m.changedOutside && !NSApp.windows.contains { $0.attachedSheet != nil }, "no dialog left open")
        m.jump(to: marks); await idle(); say(m.cut == start, "all of it undoes"); m.selection = []
    }
    private static func sheet(_ n: String, _ say: (Bool, String) -> Void, _ shot: (String) async -> Void) async {
        guard let s = NSApp.windows.compactMap(\.attachedSheet).first, let v = s.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { say(false, "sheet \(n)"); return }
        v.cacheDisplay(in: v.bounds, to: r); let a = CommandLine.arguments, d = URL(fileURLWithPath: a[a.firstIndex(of: "--check")! + 1]); try? r.representation(using: .png, properties: [:])?.write(to: d.appendingPathComponent(n + ".png"))
    }
    private static func fine(_ m: AppModel, _ say: (Bool, String) -> Void) async {
        guard let w = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) }), let root = w.contentView, let tl = find(TimelineNSView.self, root), let was = m.cut else { say(false, "timeline"); return }
        func ev(_ t: NSEvent.EventType, _ p: NSPoint, _ f: NSEvent.ModifierFlags) -> NSEvent { NSEvent.mouseEvent(with: t, location: tl.convert(p, to: nil), modifierFlags: f, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
        func drag(_ x: Double, _ dx: Double, _ f: NSEvent.ModifierFlags) async { let y = tl.y(item: nil); tl.mouseDown(with: ev(.leftMouseDown, NSPoint(x: x, y: y), f)); for k in 1...4 { tl.mouseDragged(with: ev(.leftMouseDragged, NSPoint(x: x + dx * Double(k) / 4, y: y), f)) }; tl.mouseUp(with: ev(.leftMouseUp, NSPoint(x: x + dx, y: y), f)); try? await Task.sleep(for: .milliseconds(150)) }
        m.zoom = 60; try? await Task.sleep(for: .milliseconds(250))
        let p = was.placed[1]
        await drag(tl.x(p.at) + 2, -12, .option); let a = m.cut!; say(abs(a.duration - was.duration) < 0.02 && a.placed[1].at < p.at - 0.05, String(format: "Option-drag on a join moves only the join (%.2f s)", a.placed[1].at - p.at)); if a != was { m.undo() }
        await drag(tl.x(p.at + p.segment.length / 2), 12, .option); let b = m.cut!; say(b.segments[1].start != was.segments[1].start && abs(b.duration - was.duration) < 0.001, String(format: "Option-drag on a clip slips it (%.2f s)", b.segments[1].start - was.segments[1].start)); if b != was { m.undo() }
        await drag(tl.x(p.at + p.segment.length / 2), -12, [.option, .command]); let c = m.cut!; say(c.segments[1].start == was.segments[1].start && abs(c.duration - was.duration) < 0.02 && c.placed[1].at < p.at, "with Command it slides"); if c != was { m.undo() }
        m.zoom = 0
    }
    /// Everything the start screen offers. Uses the real Claude when MANIAIC_ASK is set.
    static func starts(_ m: AppModel, _ files: [URL], _ say: (Bool, String) -> Void, _ shot: (String) async -> Void) async {
        func wait(_ ms: Int = 150) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func idle(_ s: Int = 60) async { await wait(300); var calm = 0; for _ in 0..<(s * 10) { calm = m.busy ? 0 : calm + 1; if calm > 6 { break }; await wait(100) }; for _ in 0..<60 { if m.player.currentItem?.status == .readyToPlay { break }; await wait(50) } }
        func scroll(_ y: Double) async { if let r = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) })?.contentView { for v in all(NSScrollView.self, r) where (v.documentView?.frame.height ?? 0) > v.frame.height + 40 { v.contentView.scroll(to: NSPoint(x: 0, y: min(y, v.documentView!.frame.height - v.contentView.bounds.height))); v.reflectScrolledClipView(v.contentView) } }; await wait(900) }
        let extras = (ProcessInfo.processInfo.environment["MANIAIC_EXTRAS"] ?? "").split(separator: ":").map { URL(fileURLWithPath: String($0)) }, was = m.library
        if let e = was.last { m.shelf.starred = [e.id]; m.shelf.folder[e.id] = "Client work"; await scroll(2000); await shot("30-home-lower"); m.library = []; await scroll(0); await shot("31-home-empty"); m.library = was; m.shelf = Shelf() }
        func still<V: View>(_ n: String, _ v: V, _ s: CGSize) async { let h = NSHostingView(rootView: v.background(Theme.card.ui).foregroundStyle(Theme.text.ui)); h.appearance = NSAppearance(named: .darkAqua); h.frame = CGRect(origin: .zero, size: s); let w = NSWindow(contentRect: h.frame, styleMask: [], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.contentView = h; w.setFrameOrigin(NSPoint(x: 40, y: 40)); w.orderFront(nil); await wait(900); defer { w.orderOut(nil) }; if let r = h.bitmapImageRepForCachingDisplay(in: h.bounds) { h.cacheDisplay(in: h.bounds, to: r); let a = CommandLine.arguments; try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: a[a.firstIndex(of: "--check")! + 1]).appendingPathComponent(n + ".png")) } }
        // Montage
        m.start(.montage); m.add(files + extras); await idle(); await shot("32-montage-setup"); say(m.project.clips.count == files.count + extras.count && m.cut == nil, "a montage waits for a song and a pace")
        if let s = m.project.clips.first(where: { !$0.hasVideo }) { m.makeMontage(s, every: 2); await idle(); say(m.cut?.name == "Montage" && m.setup == nil, "montage from the start screen: \(m.banner?.text ?? m.problem ?? "")"); m.banner = nil }
        // One job each
        m.start(.blank, goal: .captions); m.add(files); await idle(); say(m.cut?.captions.on == true && m.cut?.segments.count == 1, "captions goal keeps the video whole and turns captions on")
        m.start(.blank, goal: .sound); m.add(files); await idle(); say(m.project.clips.first?.voice == .strong && m.cut?.gainDB != 0, "sound goal cleans and levels: \(m.banner?.text ?? m.problem ?? "")"); m.banner = nil
        m.start(.talking, goal: .shorts); m.add(files); await idle(); say(m.problem == nil && (m.cut?.kind == .short || m.banner != nil), "shorts goal: \(m.banner?.text ?? "")"); m.banner = nil
        m.learnStyle(files[0]); await idle(); say(m.prefs.style != nil, "learned a pace: \(m.prefs.style?.summary ?? m.problem ?? "")"); m.banner = nil; m.problem = nil
        if let p = ProcessInfo.processInfo.environment["MANIAIC_CAM"], let c = m.project.cuts.first(where: { $0.kind == .story }) {
            m.choose(.story); m.add([URL(fileURLWithPath: p)] + extras.filter { $0.pathExtension == "mp4" }, extra: true); await idle(); m.selection = Set(c.segments.map(\.id)); if let k = m.project.clips.first(where: { $0.path == p }) { m.secondCamera(k); await idle(); say(m.cut!.items.contains { $0.source == k.id }, "second camera: \(m.banner?.text ?? m.problem ?? "")") }; m.undo(); m.selection = []
            m.suggestBroll(); await idle(); say(m.ideas != nil && m.problem == nil, "B-roll ideas: \(m.ideas?.count ?? -1)"); if let i = m.ideas?.first { m.use(i); say(m.cut!.items.contains { $0.source == i.clip }, "used one: \(i.because)"); m.undo() }; m.banner = nil
        }
        m.choose(.story); m.saveVersion("First pass"); m.banner = nil; m.splitAtPlayhead(); m.look("Exposure") { $0[.exposure] = 0.4 }; m.addTitle(.headline); m.undo()
        await still("34-settings", SettingsView(model: m), CGSize(width: 540, height: 1500)); await still("35-history", HistoryPopover(model: m), CGSize(width: 320, height: 420))
        await still("36-colour", VStack(spacing: 24) { WheelsEditor(grade: { var g = Grade(); g.shadows = .init(x: -0.3, y: -0.4, level: -0.2); g.highlights = .init(x: 0.4, y: 0.2, level: 0.1); return g }(), set: { _, _ in }, done: {}); CurvesEditor(grade: { var g = Grade(); g.curves[.all] = [.init(0, 0), .init(0.3, 0.2), .init(0.7, 0.85), .init(1, 1)]; g.curves[.red] = [.init(0, 0.1), .init(1, 0.9)]; return g }(), set: { _, _ in }, done: {}); Scopes(model: m) }.padding(16), CGSize(width: 390, height: 760))
        if ProcessInfo.processInfo.environment["MANIAIC_ASK"] != nil {
            m.choose(.story); m.writePost(); await idle(100); say((m.kit?.titles.count ?? 0) > 1 && m.kit?.description.isEmpty == false, "Claude wrote: \(m.kit?.titles.first ?? m.problem ?? "nothing"), \(m.kit?.chapters.count ?? 0) chapters"); await sheet("33-post", say, shot); m.sheet = nil
            do { let r = try await Planner.translate(["The payload is fully automated.", "We grow bone marrow on chips."], to: "nl"); say(r.count == 2, "Claude translated: \(r.values.joined(separator: " / "))") } catch { say(false, "translate: \(error.localizedDescription)") }
        }
    }
    static func all<T: NSView>(_ k: T.Type, _ v: NSView) -> [T] { (v as? T).map { [$0] } ?? [] + v.subviews.flatMap { all(k, $0) } }
    /// Full screen must not put a grey strip over the top bar.
    static func full(_ m: AppModel, _ say: (Bool, String) -> Void) async {
        guard let w = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) }) else { return }
        NSApp.activate(); w.toggleFullScreen(nil); for _ in 0..<80 { try? await Task.sleep(for: .milliseconds(100)); if w.styleMask.contains(.fullScreen), m.fullScreen { break } }; try? await Task.sleep(for: .seconds(1.5))
        let strips = NSApp.windows.filter { $0 !== w && $0.isVisible && String(describing: type(of: $0)).contains("FullScreen") && $0.frame.height > 1 && $0.frame.width > w.frame.width / 2 }
        say(w.styleMask.contains(.fullScreen) && m.fullScreen && w.toolbar == nil, "full screen drops the toolbar (style \(w.styleMask.contains(.fullScreen)), flag \(m.fullScreen), toolbar \(w.toolbar != nil), behaviour \(w.collectionBehavior.rawValue), active \(NSApp.isActive))"); say(abs((w.contentView?.frame.height ?? 0) - w.frame.height) < 1, "content fills the screen, windows on top: \(strips.map { "\(type(of: $0)) \($0.frame) alpha \($0.alphaValue)" })")
        if let v = w.contentView?.superview, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: r); let a = CommandLine.arguments; try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: a[a.firstIndex(of: "--check")! + 1]).appendingPathComponent("00-full.png")) }
        w.toggleFullScreen(nil); for _ in 0..<80 { try? await Task.sleep(for: .milliseconds(100)); if !w.styleMask.contains(.fullScreen), !m.fullScreen { break } }; try? await Task.sleep(for: .seconds(1)); say(w.toolbar != nil && !m.fullScreen, "and brings it back")
    }
}
