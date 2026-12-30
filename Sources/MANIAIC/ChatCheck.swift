import AVFoundation
import SwiftUI
import ManiaicCore

/// Checks the chat in the real window. Put a stand-in `claude` first in PATH to make it repeatable.
extension DevTools {
    static func chatting(_ m: AppModel, _ say: @escaping (Bool, String) -> Void, _ shot: (String) async -> Void) async {
        func wait(_ ms: Int = 200) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func ready() async { for _ in 0..<200 { await wait(50); if m.player.currentItem?.status == .readyToPlay, !m.busy { return } } }
        guard let w = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) }), let root = w.contentView else { say(false, "there's a window"); return }
        let chat = m.chat, old = UserDefaults.standard.object(forKey: "maySendTranscript"); UserDefaults.standard.set(true, forKey: "maySendTranscript"); defer { UserDefaults.standard.set(old, forKey: "maySendTranscript") }
        func box() -> NSTextView? {
            func look(_ v: NSView) -> NSTextView? { if let t = v as? NSTextView, t.accessibilityLabel() == "Message to Claude" { return t }; for s in v.subviews { if let f = look(s) { return f } }; return nil }
            return look(root)
        }
        func type(_ s: String) { for c in s { box()?.insertText(String(c), replacementRange: NSRange(location: NSNotFound, length: 0)) } }
        func press(_ s: Selector) async { box()?.doCommand(by: s); await wait(120) }
        func answered() async { for _ in 0..<300 { await wait(50); if !chat.working { break } }; await wait(150) }
        let enter = #selector(NSResponder.insertNewline(_:)), depth = m.undoStack.count
        chat.startOver(); m.seek(1); m.side = .chat; await wait(500); await shot("40-empty")
        guard box() != nil else { say(false, "the chat has a box to write in"); return }; w.makeFirstResponder(box())

        // Mentions
        let tl = find(TimelineNSView.self, root), at = tl.map { $0.convert($0.bounds, to: nil).maxY } ?? 0
        type("Make @"); await wait(300); say(abs((tl.map { $0.convert($0.bounds, to: nil).maxY } ?? 0) - at) < 1, "the list opens without moving the window's other parts"); await shot("41-mentions"); type("clip 2"); await wait(); await press(enter); say(box()!.string == "Make @Clip 2 ", "Return picks a mention (“\(box()!.string)”)")
        await press(#selector(NSResponder.deleteBackward(_:))); await press(#selector(NSResponder.deleteBackward(_:))); say(box()!.string == "Make ", "a mention is deleted as a whole (“\(box()!.string)”)")
        type("mail me@"); await wait(); let n = box()!.string; await press(#selector(NSResponder.cancelOperation(_:))); say(n == "Make mail me@", "an @ inside a word is only an @"); chat.insert.post(name: Chat.fill, object: "")
        w.makeFirstResponder(box()); m.selection = [m.cut!.segments[0].id]; m.mentionSelection(); await wait(400); say(box()!.string == "@Clip 1 ", "Mention in chat adds the selected clip (“\(box()!.string)”)")

        // Pictures
        chat.snapPicture(); for _ in 0..<100 { await wait(50); if chat.shots.count == 1 { break } }
        chat.snapTimeline(); await wait(400); say(chat.shots.count == 2 && chat.shots.allSatisfy { $0.jpeg.count > 4000 }, "snapshots of the picture and the timeline are attached (\(chat.shots.map(\.jpeg.count)))")
        let a = CommandLine.arguments, dir = URL(fileURLWithPath: a[a.firstIndex(of: "--check")! + 1])
        for (n, s) in chat.shots.enumerated() { try? s.jpeg.write(to: dir.appendingPathComponent("snap\(n).jpg")) }
        chat.marking = chat.shots.first; await wait(700)
        if let sheet = w.attachedSheet, let pad = sheet.contentView.flatMap({ find(Pad.V.self, $0) }) {
            for (n, p) in [(0.2, 0.7), (0.3, 0.72), (0.4, 0.9), (0.4, 0.9)].enumerated() { let k: NSEvent.EventType = n == 0 ? .leftMouseDown : n == 3 ? .leftMouseUp : .leftMouseDragged; if let e = NSEvent.mouseEvent(with: k, location: pad.convert(NSPoint(x: pad.bounds.width * p.0, y: pad.bounds.height * p.1), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber, context: nil, eventNumber: 90, clickCount: 1, pressure: 1) { sheet.sendEvent(e) } }
            await wait(200); say(pad.lines.count == 1 && pad.lines[0].count == 3 && pad.bounds.width > 600, "dragging on the picture draws (\(pad.lines.first?.count ?? 0) points, \(Int(pad.bounds.width)) wide)")
        } else { say(false, "the drawing sheet opens") }
        await shot("42-marks"); chat.marking = nil; await wait(400)
        if let s = chat.shots.first { chat.finishMarks(s, [[CGPoint(x: 0.3, y: 0.3), CGPoint(x: 0.7, y: 0.3), CGPoint(x: 0.7, y: 0.7)]]); say(chat.shots[0].marked && chat.shots[0].jpeg != s.jpeg, "red lines are drawn onto it"); try? chat.shots[0].jpeg.write(to: dir.appendingPathComponent("marked.jpg")) }

        // A change
        type("put a title here"); await wait(); say(abs((tl.map { $0.convert($0.bounds, to: nil).maxY } ?? 0) - at) < 1, "nor do pictures"); await shot("43-ready"); let titles = m.cut!.items.count; await press(enter); say(chat.working && box()!.string.isEmpty && chat.shots.isEmpty, "Return sends it"); await wait(350); await shot("44-working"); await answered(); await ready()
        say(m.cut!.items.count == titles + 1 && m.cut!.items.last?.title?.text == "From Claude" && m.undoStack.count == depth + 1, "Claude's title is in the cut, as one change")
        if let r = chat.messages.last { say(r.changed?.contains("1 title added") == true && chat.canUndo(r.id) && r.steps.contains("Added a title"), "the answer says what changed (\(r.changed ?? "nothing"))"); await shot("45-answer"); chat.undo(r.id); await ready(); say(m.cut!.items.count == titles && chat.messages.last?.fate == .undone, "Undo this takes it out again") }

        // A question, and going on in the same conversation
        chat.send("does it drag?"); await answered(); say(chat.messages.last?.changed == nil && chat.messages.last?.failed == false && m.undoStack.count == depth, "a question changes nothing (\(chat.messages.last?.changed ?? chat.messages.last?.text ?? "no answer"))")

        // Editing meanwhile
        chat.send("wait, then add a title"); await wait(300); m.seek(2); m.addMarker(); await answered(); let r = chat.messages.last
        say(r.map { chat.kept[$0.id] != nil && $0.fate == .unused } == true && m.cut!.items.count == titles, "edits made meanwhile are not overwritten"); await shot("46-meanwhile")
        if let r { chat.useAnyway(r.id); await ready(); say(m.cut!.items.count == titles + 1 && chat.messages.last?.fate == nil, "Claude's version can still be used"); m.undo(); await ready() }

        // Stopping, failing, keeping
        chat.send("talk slowly"); for _ in 0..<60 { await wait(50); if chat.partial.count > 20 { break } }; chat.stop(); await answered(); say(chat.messages.last?.text.hasSuffix("Stopped.") == true && chat.messages.last?.failed == false, "Stop stops")
        chat.send("die"); await answered(); say(chat.messages.last?.failed == true, "a crash is told plainly"); await shot("47-failed")
        chat.send("does it work again?"); await answered(); say(chat.messages.last?.failed == false, "and the next message works")
        for _ in 0..<60 { if m.fileURL != nil { break }; await wait(100) }
        await wait(400); let said = chat.messages.map(\.text), u = m.fileURL; chat.open(u); say(u != nil && chat.messages.map(\.text) == said && said.count == 12, "the conversation is kept with the project (\(chat.messages.count) of \(said.count))")
        m.browser = .script; await wait(300); m.side = .chat; await wait(300); chat.insert.post(name: Chat.fill, object: "half a thought"); m.browser = .script; await wait(300); m.side = .chat; await wait(400); say(box()?.string == "half a thought", "what's half written stays when the panel changes"); chat.insert.post(name: Chat.fill, object: "")
        chat.startOver(); await wait(300); say(chat.messages.isEmpty, "a new chat is empty"); while m.undoStack.count > depth { m.undo() }; await ready()
    }
}
