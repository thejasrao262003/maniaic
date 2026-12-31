import AVFoundation
import SwiftUI
import ManiaicCore

/// Works the app from outside with mouse and key events, and films its own window: MANIAIC --drive <folder>.
/// Reads commands from <folder>/in, a line each, and writes what happened to <folder>/out. Needs MANIAIC_HOME, so it can't touch real projects.
/// Places are in points from the window's top left.
@objc private protocol Told {
    @objc optional func accessibilityLabel() -> Any?
    @objc optional func accessibilityTitle() -> Any?
    @objc optional func accessibilityValue() -> Any?
    @objc optional func accessibilityMinValue() -> Any?
    @objc optional func accessibilityMaxValue() -> Any?
    @objc optional func accessibilityRole() -> Any?
    @objc optional func accessibilityPerformPress() -> Bool
    @objc optional func accessibilityFrame() -> NSRect
    @objc optional func accessibilityChildren() -> [Any]?
}

@MainActor final class Driver {
    static var live: Driver?
    private let dir: URL
    fileprivate let model: AppModel
    private var read = 0, cursor = CGPoint(x: 700, y: 450), menu: NSMenu?, film: Film?
    /// "window 2" works in the second window that's open, such as Settings; "window 1" goes back.
    private var nth = 0, sheet = false
    private var win: NSWindow? { let w = NSApp.windows.filter { $0.isVisible && $0.styleMask.contains(.titled) && $0.sheetParent == nil && !($0 is NSPanel) }, own = w.indices.contains(nth) ? w[nth] : w.first; return sheet ? own?.attachedSheet ?? own : own }

    static func start(_ m: AppModel) -> Bool {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--drive"), i + 1 < a.count else { return false }
        guard ProcessInfo.processInfo.environment["MANIAIC_HOME"] != nil else { print("Set MANIAIC_HOME first."); exit(2) }
        m.prefs = Preferences(); live = Driver(URL(fileURLWithPath: a[i + 1]), m); return true
    }
    private init(_ d: URL, _ m: AppModel) {
        dir = d; model = m
        for (n, on) in [(NSMenu.didBeginTrackingNotification, true), (NSMenu.didEndTrackingNotification, false)] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: nil) { x in let o = x.object as? NSMenu; MainActor.assumeIsolated { if on { if self.menu == nil { self.menu = o } } else if self.menu === o { self.menu = nil } } }
        }
        nap = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Being driven")   // or macOS slows it down behind other windows
        pretend()
        // Common modes, so it carries on while a menu or a dialog is open.
        let t = Timer(timeInterval: 0.03, repeats: true) { _ in MainActor.assumeIsolated { self.poll() } }
        RunLoop.main.add(t, forMode: .common)
    }
    private var nap: NSObjectProtocol?, queue: [() -> Bool] = []   // each step returns true when it's finished

    private func say(_ s: String) { let h = dir.appendingPathComponent("out"); let d = Data((s + "\n").utf8); if let f = try? FileHandle(forWritingTo: h) { f.seekToEndOfFile(); f.write(d); try? f.close() } else { try? d.write(to: h) } }
    private func poll() {
        film?.cursor = cursor
        while let s = queue.first { if s() { if !queue.isEmpty { queue.removeFirst() } } else { return } }
        guard let t = try? String(contentsOf: dir.appendingPathComponent("in"), encoding: .utf8) else { return }
        let l = t.components(separatedBy: "\n").dropLast(); guard read < l.count else { return }
        let c = l[l.startIndex + read]; read += 1; if !c.isEmpty { run(c) }; let n = read; queue.append { self.say("done \(n)"); return true }
    }
    private func after(_ s: Double) { var end: Double?; queue.append { let n = CACurrentMediaTime(); if end == nil { end = n + s }; return n >= end! } }

    // MARK: Mouse and keys
    /// The window under a point of the main window: a popover or sheet if one is there.
    private func target(_ p: CGPoint) -> (NSWindow, NSPoint)? {
        guard let w = win else { return nil }
        let s = NSPoint(x: w.frame.minX + p.x, y: w.frame.maxY - p.y)
        if let t = w.attachedSheet, t.frame.contains(s) { return (t, t.convertPoint(fromScreen: s)) }
        let front = NSApp.orderedWindows.first { $0.isVisible && $0.frame.contains(s) && !$0.ignoresMouseEvents && $0.alphaValue > 0.1 } ?? w
        return (front, front.convertPoint(fromScreen: s))
    }
    // MARK: Controls by name, from the app's own accessibility tree
    struct Part { var role: String, name: String, value: String, r: CGRect, node: NSObject; var number: Double? { (unsafeBitCast(node, to: Told.self).accessibilityValue?() ?? nil).flatMap { ($0 as? NSNumber)?.doubleValue ?? Double("\($0)") } } }
    /// Lets the window take clicks and typing as if it were in front, without taking the keyboard from whoever is using the Mac.
    private func pretend() {
        func swap(_ c: AnyClass, _ n: String, _ b: Any) { if let m = class_getInstanceMethod(c, Selector((n))) { let i = imp_implementationWithBlock(b); if !class_addMethod(c, Selector((n)), i, method_getTypeEncoding(m)) { method_setImplementation(class_getInstanceMethod(c, Selector((n)))!, i) } } }
        let yes: @convention(block) (AnyObject, AnyObject?) -> Bool = { _, _ in true }
        for c: AnyClass in [NSView.self, NSControl.self, NSTextView.self, NSTextField.self, ScriptTextView.self] { swap(c, "acceptsFirstMouse:", yes) }
        let front: @convention(block) (AnyObject) -> NSWindow? = { _ in MainActor.assumeIsolated { Driver.live.flatMap { $0.straight ? nil : $0.front } } }
        let isFront: @convention(block) (NSWindow) -> Bool = { w in MainActor.assumeIsolated { Driver.live?.front === w } }
        let isMain: @convention(block) (NSWindow) -> Bool = { w in MainActor.assumeIsolated { Driver.live?.win === w } }
        let active: @convention(block) (AnyObject) -> Bool = { _ in true }
        swap(NSApplication.self, "keyWindow", front); swap(NSApplication.self, "isActive", active)
        swap(NSWindow.self, "isKeyWindow", isFront); swap(NSWindow.self, "isMainWindow", isMain)
    }
    /// The window that gets the typing: a sheet or popover if there is one.
    fileprivate var front: NSWindow? { win.flatMap { $0.attachedSheet ?? $0.childWindows?.last { $0.isVisible && $0.canBecomeKey } ?? $0 } }
    private var awake = false
    func parts() -> [Part] {
        guard let m = win else { return [] }; var out: [Part] = []
        func walk(_ n: Any, _ deep: Int) {
            guard deep < 60, let o = n as? NSObject else { return }
            let a = unsafeBitCast(o, to: Told.self), f = a.accessibilityFrame?() ?? .zero, r = CGRect(x: f.minX - m.frame.minX, y: m.frame.maxY - f.maxY, width: f.width, height: f.height)
            let name = [a.accessibilityLabel?(), a.accessibilityTitle?()].compactMap { ($0 ?? nil) as? String }.first { !$0.isEmpty } ?? "", v = a.accessibilityValue?() ?? nil
            if !name.isEmpty || v != nil { out.append(Part(role: (((a.accessibilityRole?() ?? nil) as? String) ?? "").replacingOccurrences(of: "AX", with: ""), name: name, value: v.map { "\($0)" } ?? "", r: r, node: o)) }
            for c in a.accessibilityChildren?() ?? [] { walk(c, deep + 1) }
        }
        // SwiftUI only builds the tree once something asks for it the way VoiceOver does.
        if !awake { awake = true; let on = Selector(("accessibilitySetValue:forAttribute:")); if NSApp.responds(to: on) { NSApp.perform(on, with: true, with: "AXEnhancedUserInterface") } }
        for w in NSApp.orderedWindows where w.isVisible { if let v = w.contentView { walk(v, 0) } }
        return out
    }
    /// "Scale", "Slider:Scale" or "Button:Export#2" for the second one from the top.
    private func part(_ q: String) -> Part? {
        var q = q, n = 1; if let i = q.lastIndex(of: "#"), let k = Int(q[q.index(after: i)...]) { n = k; q = String(q[..<i]) }
        var role: String?; if let i = q.firstIndex(of: ":"), q[..<i].allSatisfy(\.isLetter) { role = String(q[..<i]); q = String(q[q.index(after: i)...]) }
        let l = parts().filter { role == nil || $0.role == role }.filter { $0.r.width > 1 }, e = l.filter { $0.name == q || ($0.role == "StaticText" && $0.value == q) }
        let f = (e.isEmpty ? l.filter { $0.name.hasPrefix(q) || (role != nil && $0.value.hasPrefix(q)) } : e).sorted { ($0.r.minY, $0.r.minX) < ($1.r.minY, $1.r.minX) }
        return n <= f.count ? f[n - 1] : nil
    }
    private func scrolls(_ v: NSView?) -> [NSScrollView] { v.map { [$0].compactMap { $0 as? NSScrollView } + $0.subviews.flatMap(scrolls) } ?? [] }
    private func box(_ v: NSView) -> CGRect { guard let w = v.window, let m = win else { return .zero }; let r = w.convertToScreen(v.convert(v.visibleRect, to: nil)); return CGRect(x: r.minX - m.frame.minX, y: m.frame.maxY - r.maxY, width: r.width, height: r.height) }
    /// Scrolls until it can be seen, then does something with it.
    private func reach(_ q: String, _ then: @escaping (Part) -> Void) {
        var tries = 0, end = CACurrentMediaTime() + 1e9, was = CGRect.zero, still = 0
        queue.append {
            if tries == 0 { end = CACurrentMediaTime() + 6 }; tries += 1
            guard let p = self.part(q) else {
                if CACurrentMediaTime() > end { self.say("FAIL no control \(q)"); return true }
                // Grids only make what's near; look further down the left panel, then from its top again.
                if tries > 8, let s = self.scrolls(self.win?.contentView).first(where: { let b = self.box($0); return b.maxX < 260 && b.height > 100 }) {
                    let c = s.contentView, room = (s.documentView?.frame.height ?? 0) - c.bounds.height, next = c.bounds.minY >= room - 0.5 ? 0 : min(room, c.bounds.minY + 26)
                    if room > 1 { c.scroll(to: NSPoint(x: 0, y: next)); s.reflectScrolledClipView(c) }
                }
                return false
            }
            let s = self.scrolls(self.win?.contentView).filter { let b = self.box($0); return $0.window === self.win && b.minX - 2 <= p.r.midX && b.maxX + 2 >= p.r.midX && b.height > 60 && ($0.documentView?.frame.height ?? 0) > $0.contentView.bounds.height + 2 }.min { self.box($0).width < self.box($1).width }
            if let s, tries < 200 {
                let b = self.box(s), top = b.minY + 26, low = b.maxY - 26, d = p.r.midY > low ? p.r.midY - (b.midY + 40) : p.r.midY < top ? p.r.midY - (b.midY - 40) : 0
                if abs(d) > 1, NSApp.orderedWindows.first(where: { $0.isVisible })?.contentView != nil, p.r.minX >= b.minX - 2 {
                    let c = s.contentView, was = c.bounds.minY, room = (s.documentView?.frame.height ?? 0) - c.bounds.height, step = max(-26, min(26, d * 0.3 + (d > 0 ? 1 : -1)))
                    let to = max(0, min(room, was + step)); if to != was { c.scroll(to: NSPoint(x: c.bounds.minX, y: to)); s.reflectScrolledClipView(c); return false }
                }
            }
            if was != p.r { was = p.r; still = 0 }; still += 1; if still < 5, tries < 300 { return false }   // it may still be moving
            self.queue.removeFirst(); let rest = self.queue; self.queue = [{ true }]; then(p); self.queue += rest; return true
        }
    }
    private func press(_ p: CGPoint, right: Bool = false, twice: Bool = false, flags: NSEvent.ModifierFlags = []) {
        glide(to: p); after(0.1)
        for c in 1...(twice ? 2 : 1) { act { self.film?.press(); self.mouse(right ? .rightMouseDown : .leftMouseDown, p, count: c, flags: flags); self.mouse(right ? .rightMouseUp : .leftMouseUp, p, count: c, flags: flags) }; after(0.07) }
        after(0.18)
    }
    private func slide(_ name: String, to v: Double) {
        let q = "Slider:" + name
        reach(q) { p in
            let s = unsafeBitCast(p.node, to: Told.self), n = { (x: Any??) in ((x ?? nil) as? NSNumber)?.doubleValue }
            guard let now = p.number, let a = n(s.accessibilityMinValue?()), let b = n(s.accessibilityMaxValue?()), b > a else { self.say("FAIL no slider \(q) \(p)"); return }
            let per = (p.r.width - 12) / (b - a), at = { (v: Double) in CGPoint(x: p.r.minX + 6 + (v - a) * per, y: p.r.midY) }
            self.glide(to: at(now)); self.after(0.1); self.act { self.film?.press(); self.mouse(.leftMouseDown, at(now)) }; self.after(0.06)
            self.glide(to: at(v), min(0.7, 0.25 + abs(v - now) * per / 200), dragging: true)
            var k = 0, x = at(v), wait = 0
            self.queue.append {
                wait += 1; if wait % 3 != 0 { return false }; k += 1
                let e = v - (p.number ?? v); if k > 14 || abs(e) * per < 0.25 { return true }
                x.x += e * per * 0.8; self.cursor = x; self.mouse(.leftMouseDragged, x); return false
            }
            self.act { self.mouse(.leftMouseUp, x) }; self.after(0.15)
            self.act { if abs((self.part(q)?.number ?? v) - v) > (b - a) * 0.012 { self.say("FAIL slider \(q) is \(self.part(q)?.number ?? -1), wanted \(v)") } }
        }
    }
    /// Drags across words in the script, as a person would to select them. A long stretch is a click at one end and a shift-click at the other.
    private func words(_ t: String) {
        func place(_ i: Int, _ end: Bool) -> CGPoint? {
            guard let v = win?.contentView.flatMap({ DevTools.find(ScriptTextView.self, $0) }), let lm = v.layoutManager, let tc = v.textContainer else { return nil }
            lm.ensureLayout(for: tc)
            let g = lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: NSRange(location: i, length: 1), actualCharacterRange: nil), in: tc), o = v.textContainerOrigin
            let q = v.convert(NSPoint(x: (end ? g.maxX + 1 : g.minX) + o.x, y: g.midY + o.y), to: nil); return CGPoint(x: q.x, y: (win?.frame.height ?? 0) - q.y)
        }
        /// Brings a character into view and waits until it holds still, because laying out more of the text can move it.
        func show(_ i: @escaping () -> Int, _ end: Bool) {
            var was = CGPoint.zero, still = 0
            queue.append {
                guard let v = self.win?.contentView.flatMap({ DevTools.find(ScriptTextView.self, $0) }), let s = v.enclosingScrollView, i() >= 0, let a = place(i(), end) else { return true }
                let b = self.box(s), c = s.contentView
                if a.y < b.minY + 45 || a.y > b.maxY - 62 {
                    let d = a.y - (b.minY + (end ? 200 : 70)), to = max(0, min(v.frame.height - c.bounds.height, c.bounds.minY + max(-30, min(30, d * 0.3 + (d > 0 ? 1 : -1)))))
                    if abs(to - c.bounds.minY) > 0.5 { c.scroll(to: NSPoint(x: 0, y: to)); s.reflectScrolledClipView(c); still = 0; return false }
                }
                if was != a { was = a; still = 0 }; still += 1; return still >= 6
            }
        }
        var from = -1, to = -1
        queue.append {
            guard let v = self.win?.contentView.flatMap({ DevTools.find(ScriptTextView.self, $0) }) else { self.say("FAIL no script"); return true }
            // "first words >> last words" takes everything between
            let ends = t.components(separatedBy: " >> "), all = v.string as NSString; var r = all.range(of: ends[0], options: .caseInsensitive)
            if ends.count > 1, r.location != NSNotFound { let z = all.range(of: ends[1], options: .caseInsensitive, range: NSRange(location: r.upperBound, length: all.length - r.upperBound)); r = z.location == NSNotFound ? z : NSRange(location: r.location, length: z.upperBound - r.location) }
            if r.location == NSNotFound { self.say("FAIL not in the script: \(t)") } else { from = r.location; to = r.upperBound - 1 }; return true
        }
        show({ from }, false)
        queue.append {
            guard from >= 0, let a = place(from, false), let z = place(to, true), let v = self.win?.contentView.flatMap({ DevTools.find(ScriptTextView.self, $0) }), let s = v.enclosingScrollView else { return true }
            self.queue.removeFirst(); let rest = self.queue; self.queue = [{ true }]
            if z.y < self.box(s).maxY - 50 {
                self.glide(to: a); self.after(0.1); self.act { self.film?.press(); self.mouse(.leftMouseDown, a) }; self.after(0.08); self.glide(to: z, 0.55, dragging: true); self.after(0.05); self.act { self.mouse(.leftMouseUp, z) }; self.after(0.2)
            } else {
                self.press(a); show({ to }, true)
                self.queue.append { self.queue.removeFirst(); let more = self.queue; self.queue = [{ true }]; if let e = place(to, true) { self.press(e, flags: .shift) }; self.queue += more; return true }
            }
            self.act { let n = v.selectedRange(); if abs(n.location - from) > 1 || abs(n.upperBound - to - 1) > 1 { self.say("FAIL selected \(n), wanted \(from)..\(to) for \(t)") } }
            self.queue += rest; return true
        }
    }
    /// A time and a track in the timeline.
    private func spot(_ t: Double, _ track: String) -> CGPoint {
        guard let v = win?.contentView.flatMap({ DevTools.find(TimelineNSView.self, $0) }) else { return .zero }
        let q = v.convert(v.spot(t, Int(track)), to: nil); return CGPoint(x: q.x, y: win!.frame.height - q.y)
    }
    private var chosen: [URL]?
    /// Files for the dialog that's about to open. macOS runs its dialogs in another program, which can't be worked from here.
    func answer() -> [URL]? { defer { chosen = nil }; return chosen }
    /// The keys held in the last mouse event, since events given straight to a window don't become the current one.
    private(set) var held: NSEvent.ModifierFlags = []
    private var grabbed: NSWindow?, presses = 1, straight = false
    private func mouse(_ t: NSEvent.EventType, _ p: CGPoint, count: Int = 1, flags: NSEvent.ModifierFlags = []) {
        guard var (w, q) = target(p) else { return }
        if t == .leftMouseDown || t == .rightMouseDown { grabbed = w } else if let h = grabbed, let m = win { w = h; q = h.convertPoint(fromScreen: NSPoint(x: m.frame.minX + p.x, y: m.frame.maxY - p.y)) }
        if t == .leftMouseUp || t == .rightMouseUp { grabbed = nil }
        held = flags
        if t == .leftMouseDown || t == .rightMouseDown { presses += 1 }
        // Tracking areas only hear the real mouse.
        if t == .mouseMoved, let v = w.contentView.flatMap({ DevTools.find(TimelineNSView.self, $0) }), let e = NSEvent.mouseEvent(with: t, location: q, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) { v.bounds.contains(v.convert(q, from: nil)) ? v.mouseMoved(with: e) : v.mouseExited(with: e) }
        if let e = NSEvent.mouseEvent(with: t, location: q, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: presses, clickCount: count, pressure: t == .leftMouseUp ? 0 : 1) { if straight { w.sendEvent(e) } else { NSApp.postEvent(e, atStart: false) } }
    }
    private func glide(to p: CGPoint, _ sec: Double? = nil, dragging: Bool = false, flags: NSEvent.ModifierFlags = []) {
        var from = CGPoint.zero, t0: Double?, len = 0.0
        queue.append {
            let n = CACurrentMediaTime()
            if t0 == nil { t0 = n; from = self.cursor; len = sec ?? min(0.85, 0.22 + hypot(p.x - from.x, p.y - from.y) / 1500) }
            let u = len > 0 ? min(1, (n - t0!) / len) : 1, e = u * u * (3 - 2 * u)
            self.cursor = CGPoint(x: from.x + (p.x - from.x) * e, y: from.y + (p.y - from.y) * e)
            self.mouse(dragging ? .leftMouseDragged : .mouseMoved, self.cursor, flags: flags); return u >= 1
        }
    }
    private func act(_ f: @escaping () -> Void) { queue.append { f(); return true } }
    private static let codes: [String: (UInt16, String)] = ["return": (36, "\r"), "escape": (53, "\u{1b}"), "delete": (51, "\u{7f}"), "tab": (48, "\t"), "space": (49, " "), "left": (123, "\u{F702}"), "right": (124, "\u{F703}"), "down": (125, "\u{F701}"), "up": (126, "\u{F700}"), "home": (115, "\u{F729}"), "end": (119, "\u{F72B}")]
    private func key(_ k: String, _ f: NSEvent.ModifierFlags = []) {
        let (c, s) = Self.codes[k] ?? (0, k), w = front
        // AppKit hands posted keys to the window it thinks is in front, which is never a sheet here, so a sheet gets its typing directly.
        let sheet = w?.sheetParent != nil ? w : nil
        if let sheet, k == "a", f == .command { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: sheet.firstResponder, from: nil); return }
        // macOS gives typed text only to the app that's really in front, so the words go straight in.
        if let t = w?.firstResponder as? NSTextView, t.isEditable, f.subtracting(.shift).isEmpty {
            let does: [String: Selector] = ["return": #selector(NSResponder.insertNewline(_:)), "delete": #selector(NSResponder.deleteBackward(_:)), "esc": #selector(NSResponder.cancelOperation(_:)), "up": #selector(NSResponder.moveUp(_:)), "down": #selector(NSResponder.moveDown(_:)), "tab": #selector(NSResponder.insertTab(_:))]
            if let d = does[k] { t.doCommand(by: d); return }; if Self.codes[k] == nil { t.insertText(k, replacementRange: NSRange(location: NSNotFound, length: 0)); return }
            if k == "space" { t.insertText(" ", replacementRange: NSRange(location: NSNotFound, length: 0)); return }
        }
        if k == "delete", let v = w?.contentView.flatMap({ DevTools.find(ScriptTextView.self, $0) }), v.selectedRange().length > 0 { v.cutSelection(); return }   // the same as its Delete key, which only reaches it when the app is in front
        for t in [NSEvent.EventType.keyDown, .keyUp] { if let e = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: f, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w?.windowNumber ?? 0, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: c) { if let sheet { sheet.sendEvent(e) } else { NSApp.postEvent(e, atStart: false) } } }
    }

    private func run(_ line: String) {
        let a = line.split(separator: " ").map(String.init), rest = String(line.dropFirst(a[0].count + 1)), n = a.dropFirst().compactMap(Double.init)
        var f: NSEvent.ModifierFlags = []; if a.contains("cmd") { f.insert(.command) }; if a.contains("shift") { f.insert(.shift) }; if a.contains("opt") { f.insert(.option) }
        switch a[0] {
        case "move": glide(to: CGPoint(x: n[0], y: n[1]), n.count > 2 ? n[2] : nil)
        case "click", "double", "right":
            let p = n.count > 1 ? CGPoint(x: n[0], y: n[1]) : cursor; glide(to: p); after(0.12)   // no place means where the pointer is
            let (d, u): (NSEvent.EventType, NSEvent.EventType) = a[0] == "right" ? (.rightMouseDown, .rightMouseUp) : (.leftMouseDown, .leftMouseUp)
            for c in 1...(a[0] == "double" ? 2 : 1) { act { self.film?.press(); self.mouse(d, p, count: c, flags: f); self.mouse(u, p, count: c, flags: f) }; after(0.07) }
            after(0.18)
        case "straight": act { self.straight = rest == "on" }   // SwiftUI's own gestures need the event given to the window itself, and no made-up key window; everything else needs both
        case "drag":
            glide(to: CGPoint(x: n[0], y: n[1])); after(0.12); act { self.film?.press(); self.mouse(.leftMouseDown, CGPoint(x: n[0], y: n[1]), flags: f) }; after(0.1)
            glide(to: CGPoint(x: n[2], y: n[3]), n.count > 4 ? n[4] : 0.8, dragging: true, flags: f); after(0.1); act { self.mouse(.leftMouseUp, CGPoint(x: n[2], y: n[3]), flags: f) }; after(0.15)
        case "scroll":
            glide(to: CGPoint(x: n[0], y: n[1])); var left = n[2]
            queue.append {
                let s = max(-14, min(14, left)); left -= s
                if let (w, q) = self.target(self.cursor), let c = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(s), wheel2: 0, wheel3: 0) {
                    let o = w.convertPoint(toScreen: q); c.location = CGPoint(x: o.x, y: (NSScreen.screens.first?.frame.height ?? 0) - o.y)
                    if let e = NSEvent(cgEvent: c) { w.contentView?.hitTest(w.contentView!.superview?.convert(q, from: nil) ?? q)?.scrollWheel(with: e) }
                }
                return left == 0
            }
        case "type": for ch in rest { act { ch == "¶" ? self.key("return") : self.key(String(ch), ch.isUppercase ? .shift : []) }; after(0.035) }
        case "key": act { self.key(a[1], f) }; after(0.15)
        case "pick":   // an item of the menu that's open
            after(0.35); var t0 = CACurrentMediaTime() + 3
            queue.append {
                guard let m = self.menu else { if t0 < CACurrentMediaTime() { self.say("FAIL no menu open for \(rest)"); return true }; return false }
                t0 = 0; let path = rest.components(separatedBy: " > "); var at: NSMenu? = m, hit: (NSMenu, Int)?
                for p in path { guard let x = at, let i = x.items.firstIndex(where: { $0.title == p }) else { hit = nil; self.say("FAIL no item \(p) in: \(at?.items.map(\.title) ?? [])"); break }; hit = (x, i); at = x.items[i].submenu }
                m.cancelTracking(); if let (x, i) = hit { DispatchQueue.main.async { x.performActionForItem(at: i) } }; return true
            }
            after(0.3)
        case "open": let u = rest.components(separatedBy: "|").map { URL(fileURLWithPath: $0) }; act { NSApp.delegate?.application?(NSApp, open: u) }   // the same as dropping files on the Dock icon
        case "choose": let u = rest.components(separatedBy: "|").map { URL(fileURLWithPath: $0) }; act { self.chosen = u }   // what the next open or save dialog answers
        case "tree": act { self.say("tree\n" + self.parts().map { "\($0.role) | \($0.name) | \($0.value) | \(Int($0.r.minX)),\(Int($0.r.minY)) \(Int($0.r.width))x\(Int($0.r.height))" }.joined(separator: "\n")) }
        case "tap", "rtap", "dtap": reach(rest) { p in
            // A scripted click on the title bar strip is taken for a window drag, and a sheet can ignore one, so buttons there are pressed the way VoiceOver does it.
            if p.r.midY < 48 || self.win?.attachedSheet != nil, p.role == "Button", a[0] == "tap" {
                self.glide(to: CGPoint(x: p.r.midX, y: p.r.midY)); self.after(0.12); self.act { self.film?.press(); DispatchQueue.main.async { _ = unsafeBitCast(p.node, to: Told.self).accessibilityPerformPress?() } }; self.after(0.3); return
            }
            self.press(CGPoint(x: p.r.midX, y: p.r.midY), right: a[0] == "rtap", twice: a[0] == "dtap") }
        case "slide": slide(a.dropFirst().dropLast().joined(separator: " "), to: Double(a.last!)!)
        case "words": words(rest)
        case "tl":   // tl click|right|double time track, tl drag time track time track [seconds]; the track "ruler" moves the playhead
            var cmd = Array(a.dropFirst()); cmd.removeAll { ["cmd", "shift", "opt"].contains($0) }
            queue.append {
                self.queue.removeFirst(); let rest = self.queue; self.queue = [{ true }]
                let p = self.spot(Double(cmd[1])!, cmd[2])
                if cmd[0] == "drag" {
                    let z = self.spot(Double(cmd[3])!, cmd[4])
                    self.glide(to: p); self.after(0.12); self.act { self.film?.press(); self.mouse(.leftMouseDown, p, flags: f) }; self.after(0.08)
                    self.glide(to: z, cmd.count > 5 ? Double(cmd[5])! : 0.7, dragging: true, flags: f); self.after(0.1); self.act { self.mouse(.leftMouseUp, z, flags: f) }; self.after(0.2)
                } else { self.press(p, right: cmd[0] == "right", twice: cmd[0] == "double", flags: f) }
                self.queue += rest; return true
            }
        case "wait": after(n[0])
        case "idle":
            after(0.4); let end = CACurrentMediaTime() + (n.first ?? 90)
            queue.append { if CACurrentMediaTime() > end { self.say("FAIL still busy"); return true }; return !self.model.busy && !self.model.chat.working && self.model.exportProgress == nil }; after(0.4)
        case "shot": act { if let w = self.win { _ = Film.gather(w, self.model.player) } }; after(0.4); act { let o = self.dir.appendingPathComponent(rest + ".png"); if let w = self.win, let i = Film.picture(w, self.model.player, self.cursor) { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: o) } else { self.say("FAIL shot") } }
        case "pop":   // a picture of the open popover
            act { let w = NSApp.windows.first { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
                if let v = w?.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: self.dir.appendingPathComponent(rest + ".png")) } else { self.say("FAIL no popover") } }
        case "size": act { if let w = self.win { w.isMovable = false; w.setFrame(NSRect(x: w.frame.minX, y: w.frame.maxY - n[1], width: n[0], height: n[1]), display: true); w.center() } }
        case "film": if rest == "stop" { act { self.film?.stop { self.say("film saved") }; self.film = nil } } else { act { if let w = self.win { self.film = Film(w, self.model.player, self.dir.appendingPathComponent(rest), self.cursor) } } }
        case "note": act { self.say("note \(self.film.map { String(format: "%.2f", $0.time) } ?? "-") \(rest)") }
        case "info": act {
            guard let c = self.model.cut else { self.say("info {}"); return }
            let name = { (i: UUID?) in i.flatMap(self.model.project.clip)?.name ?? "" }
            let d: [String: Any] = ["len": c.fullDuration, "at": self.model.clock.time,
                "main": c.placed.map { ["at": $0.at, "end": $0.end, "a": $0.segment.span.start, "b": $0.segment.span.end, "clip": name($0.segment.source)] as [String: Any] },
                "items": c.items.map { ["at": $0.at, "end": $0.end, "lane": $0.isSound ? -$0.lane : $0.lane, "name": $0.title?.text ?? name($0.source)] as [String: Any] }]
            self.say("info " + (((try? JSONSerialization.data(withJSONObject: d)).flatMap { String(data: $0, encoding: .utf8) }) ?? "{}"))
        }
        case "window": act { self.sheet = rest == "sheet"; if !self.sheet { self.nth = max(0, Int(n[0]) - 1) }; Film.alone = self.sheet || self.nth > 0 }   // a number, or the sheet on the window
        case "press": act { if let p = self.part(rest) { _ = p.node.perform(Selector(("accessibilityPerformPress"))) } else { self.say("FAIL no control \(rest)") } }   // for a window that isn't in front
        case "wins": act { for w in NSApp.windows { self.say("\(type(of: w)) \(w.windowNumber) visible \(w.isVisible) \(w.frame) sheet \(w.sheetParent != nil) alpha \(w.alphaValue)") }; self.say("export \(self.model.showExport) ordered \(NSApp.orderedWindows.map(\.windowNumber))") }
        case "keys": act { self.say("key app=\(NSApp.keyWindow?.title ?? "nil") undo=\(self.model.undoStack.count) \(self.win?.isKeyWindow as Any) main \(self.win?.isMainWindow as Any) active \(NSApp.isActive) movable \(self.win?.isMovableByWindowBackground as Any) front \(String(describing: self.front?.title)) responder \(self.front?.firstResponder.map { String(reflecting: type(of: $0)) } ?? "none")") }
        case "own":   // own copy|empty|delete|rename Name: timelines of your own, whose menu can't be opened from here
            act { switch a.count > 1 ? a[1] : "" { case "copy": self.model.addTimeline(copy: true); case "empty": self.model.addTimeline(copy: false); case "delete": if let c = self.model.cut { self.model.deleteCut(c.id) }
                default: if let c = self.model.cut { self.model.renameCut(c.id, a.dropFirst(2).joined(separator: " ")) } } }; after(0.3)
        case "moves": act { self.model.showMoves = rest != "off" }
        case "state": act { self.say("state cut=\(self.model.cut?.title ?? "none") len=\(self.model.cut.map { String(format: "%.2f", $0.duration) } ?? "-") at=\(String(format: "%.2f", self.model.clock.time)) shows=\(String(format: "%.2f", self.model.player.currentTime().seconds)) selected=\(self.model.selection.count) picking=\(self.model.pickingColour) problem=\(self.model.problem ?? "") banner=\(self.model.banner?.text ?? "")") }
        case "hit": act { guard let (w, q) = self.target(CGPoint(x: n[0], y: n[1])) else { return }; var v = w.contentView?.hitTest(w.contentView!.superview?.convert(q, from: nil) ?? q), l: [String] = []; while let x = v, l.count < 6 { l.append("\(type(of: x)) \(x.frame)"); v = x.superview }; self.say("hit \(type(of: w)) \(l.joined(separator: " < "))") }
        case "quit": act { exit(0) }
        default: say("FAIL unknown \(line)")
        }
    }
}

/// Films the app's own window, with the frame the player is on and the pointer drawn in.
final class Film: @unchecked Sendable {
    var cursor: CGPoint { get { lock.withLock { spot } } set { lock.withLock { spot = newValue } } }
    var time: Double { CACurrentMediaTime() - t0 }
    private let lock = NSLock(), q = DispatchQueue(label: "film", qos: .userInitiated), w: NSWindow, player: AVPlayer, writer: AVAssetWriter, input: AVAssetWriterInput, pix: AVAssetWriterInputPixelBufferAdaptor
    private var spot: CGPoint, pressed = -9.0, timer: DispatchSourceTimer?, t0 = CACurrentMediaTime(), last = -1, log = "", url: URL
    private let size: CGSize

    @MainActor init?(_ w: NSWindow, _ p: AVPlayer, _ url: URL, _ c: CGPoint) {
        self.w = w; player = p; spot = c; self.url = url; try? FileManager.default.removeItem(at: url)
        guard let wr = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return nil }
        writer = wr; let k = w.backingScaleFactor, s = CGSize(width: (w.frame.width * k / 2).rounded() * 2, height: (w.frame.height * k / 2).rounded() * 2); size = s   // every pixel of the window
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: s.width, AVVideoHeightKey: s.height, AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 70_000_000]])
        input.expectsMediaDataInRealTime = true
        pix = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: s.width, kCVPixelBufferHeightKey as String: s.height])
        writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: .zero)
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] x in MainActor.assumeIsolated { guard let self, self.timerOn else { x.invalidate(); return }; self.tick() } }
        RunLoop.main.add(t, forMode: .common)
    }
    private var timerOn = true, working = false
    func press() { pressed = CACurrentMediaTime() }

    @MainActor private func tick() {
        guard lock.withLock({ if working { return false }; working = true; return true }) else { return }
        let n = Int(time * 30); guard n > last else { lock.withLock { working = false }; return }
        last = n; let set = Self.gather(w, player), c = cursor, p = CACurrentMediaTime() - pressed
        q.async { [self] in
            defer { lock.withLock { working = false } }
            guard input.isReadyForMoreMediaData, let pool = pix.pixelBufferPool else { return }
            var b: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, pool, &b); guard let b else { return }
            CVPixelBufferLockBaseAddress(b, []); defer { CVPixelBufferUnlockBaseAddress(b, []) }
            guard let g = CGContext(data: CVPixelBufferGetBaseAddress(b), width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
            Self.draw(set, c, p, g, size); pix.append(b, withPresentationTime: CMTime(value: CMTimeValue(n), timescale: 30))
            log += String(format: "%.3f %@ %.3f\n", Double(n) / 30, set.playing ? "play" : "-", set.at)
        }
    }
    @MainActor func stop(_ done: @escaping @MainActor () -> Void) {
        timerOn = false
        q.async { [self] in try? log.write(to: url.appendingPathExtension("log"), atomically: true, encoding: .utf8); input.markAsFinished(); writer.finishWriting { DispatchQueue.main.async { MainActor.assumeIsolated { done(); _ = self } } } }
    }

    struct Pieces: @unchecked Sendable { var layers: [(UInt32, CGRect)], frame: CGRect, video: CVPixelBuffer?, hole: CGRect, dim: Bool, playing: Bool, at: Double }
    private typealias Grab = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    private static let grab: Grab? = dlsym(dlopen(nil, RTLD_NOW), "CGWindowListCreateImage").map { unsafeBitCast($0, to: Grab.self) }   // an app may always picture its own windows
    @MainActor private static var output: (AVPlayerItem, AVPlayerItemVideoOutput)?
    @MainActor private static var shown: CVPixelBuffer?

    @MainActor static var alone = false
    @MainActor static func gather(_ w: NSWindow, _ player: AVPlayer) -> Pieces {
        if let i = player.currentItem {
            if output?.0 !== i { let o = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]); i.add(o); output = (i, o); if player.rate == 0 { Driver.live?.model.reseek() } }   // a paused frame already drawn isn't handed out again. The app's own seek, as a new item is still on its way to the playhead
            if let b = output?.1.copyPixelBuffer(forItemTime: i.currentTime(), itemTimeForDisplay: nil) { shown = b }
        } else { shown = nil }
        let hole = w.contentView.flatMap { DevTools.find(PlayerSurface.V.self, $0) }.flatMap { $0.window === w && !$0.isHiddenOrHasHiddenAncestor ? $0.convert($0.bounds, to: nil) : nil } ?? .zero
        let wins = alone ? [] : NSApp.orderedWindows.prefix { $0 !== w }.filter { $0.isVisible && $0.frame.intersects(w.frame) }.reversed() as [NSWindow]
        return Pieces(layers: ([w] + wins).map { (UInt32($0.windowNumber), $0.frame) }, frame: w.frame, video: shown, hole: hole, dim: w.attachedSheet != nil, playing: player.rate != 0, at: player.currentTime().seconds)
    }
    static func draw(_ s: Pieces, _ c: CGPoint, _ since: Double, _ g: CGContext, _ size: CGSize) {
        g.setFillColor(CGColor(gray: 0.05, alpha: 1)); g.fill(CGRect(origin: .zero, size: size)); g.interpolationQuality = .high
        let k = min(size.width / s.frame.width, size.height / s.frame.height), ox = (size.width - s.frame.width * k) / 2, oy = (size.height - s.frame.height * k) / 2
        func place(_ r: CGRect) -> CGRect { CGRect(x: ox + (r.minX - s.frame.minX) * k, y: oy + (r.minY - s.frame.minY) * k, width: r.width * k, height: r.height * k) }
        for (n, l) in s.layers.enumerated() {
            if let i = grab?(.null, 8, l.0, 1)?.takeRetainedValue() { g.draw(i, in: place(l.1)) }
            if n == 0, let v = s.video, s.hole.width > 20 {
                CVPixelBufferLockBaseAddress(v, .readOnly); defer { CVPixelBufferUnlockBaseAddress(v, .readOnly) }
                let vw = CVPixelBufferGetWidth(v), vh = CVPixelBufferGetHeight(v)
                if let x = CGContext(data: CVPixelBufferGetBaseAddress(v), width: vw, height: vh, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(v), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.makeImage() {
                    let hole = place(s.hole.offsetBy(dx: s.frame.minX, dy: s.frame.minY))
                    g.draw(x, in: AVMakeRect(aspectRatio: CGSize(width: vw, height: vh), insideRect: hole))
                    // Whatever the app draws on top of the picture goes back over it.
                    if let i = grab?(.null, 8, l.0, 1)?.takeRetainedValue() { g.saveGState(); g.clip(to: hole); g.setBlendMode(.lighten); g.draw(i, in: place(l.1)); g.restoreGState() }
                    if s.dim { g.setFillColor(CGColor(gray: 0.08, alpha: 0.5)); g.fill(place(s.hole.offsetBy(dx: s.frame.minX, dy: s.frame.minY))) }
                }
            }
        }
        // Pointer, with a ring that spreads when it clicks
        let p = CGPoint(x: ox + c.x * k, y: size.height - oy - c.y * k)
        if since < 0.45 { let u = since / 0.45, r = (8 + 26 * u) * k / 1.33; g.setStrokeColor(CGColor(red: 1, green: 0.72, blue: 0.3, alpha: 1 - u)); g.setLineWidth(3 * k); g.strokeEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)) }
        let a = CGMutablePath(); a.addLines(between: [(0, 0), (0, -27), (6.2, -21.4), (10.4, -31), (15, -29), (10.8, -19.6), (19, -19)].map { CGPoint(x: p.x + $0.0 * k / 1.33, y: p.y + $0.1 * k / 1.33) }); a.closeSubpath()
        g.setShadow(offset: CGSize(width: 0, height: -2), blur: 5, color: CGColor(gray: 0, alpha: 0.6)); g.addPath(a); g.setFillColor(CGColor(gray: 0, alpha: 1)); g.fillPath(); g.setShadow(offset: .zero, blur: 0)
        g.addPath(a); g.setStrokeColor(CGColor(gray: 1, alpha: 1)); g.setLineWidth(1.6 * k); g.setLineJoin(.round); g.strokePath()
    }
    @MainActor static func picture(_ w: NSWindow, _ p: AVPlayer, _ c: CGPoint) -> CGImage? {
        let g = CGContext(data: nil, width: Int(w.frame.width), height: Int(w.frame.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let g else { return nil }; draw(gather(w, p), c, 9, g, w.frame.size); return g.makeImage()
    }
}
