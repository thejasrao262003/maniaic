import ManiaicCore
import SwiftUI

/// Checks Jev in the real window. Needs a key in the check's own MANIAIC_HOME, and a recording of the script in maniaic-check's Judge.
extension DevTools {
    static func judging(_ m: AppModel, _ say: @escaping (Bool, String) -> Void, _ shot: (String) async -> Void) async {
        func idle() async { for _ in 0..<400 { try? await Task.sleep(for: .milliseconds(100)); if !m.busy { break } } }
        func gone(_ k: CutKind, _ word: String) -> Bool { guard let c = m.project.cuts.first(where: { $0.kind == k }) else { return false }; return !c.spokenWords(m.project).contains { $0.word.text.lowercased().contains(word) } }
        await idle(); say(Jev.current() != nil, "there's a key"); guard Jev.current() != nil else { return }
        say(gone(.story, "recording"), "importing took a remark to the crew out of Story"); say(gone(.tight, "motorbike") && !gone(.story, "motorbike"), "Tight lost the tangent, Story kept it")
        say(!gone(.natural, "recording"), "Natural keeps everything but retakes"); await shot("60-story")

        // Cleaning up a cut that has everything in it
        m.choose(.natural); await idle(); let was = m.cut, steps = m.undoStack.count
        m.cleanUp(); say(m.busy, "says it's working"); await idle(); say(gone(.natural, "recording") && m.undoStack.count == steps + 1, "clean up took it out in one step: \(m.banner?.text ?? m.problem ?? "")"); await shot("61-cleaned")
        m.undo(); await idle(); say(m.cut?.segments == was?.segments, "undo brings it all back")

        m.search("overwatering"); await idle(); say(m.hits?.first?.text.contains("too often") == true, "search finds a line that doesn't use the word: \(m.hits?.first?.text ?? "nothing")"); await shot("62-search"); m.hits = nil
        m.choose(.story); await idle(); let n = m.project.cuts.count; m.findShorts(); await idle(); say(m.project.cuts.count > n && m.banner?.text.contains("Jev picked") == true, m.banner?.text ?? m.problem ?? "no shorts"); await shot("63-shorts")

        // A key that stops working leaves the app working
        let good = Jev.Setup.load()!; try? Jev.Setup(key: "not-a-key").save(); m.search("soil"); await idle()
        say(m.hits?.isEmpty == false && m.banner?.text.contains("own rules") == true, "with a bad key it says so and searches by word: \(m.banner?.text ?? "")"); m.hits = nil; await shot("64-bad-key"); try? good.save()

        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 330), styleMask: [.titled], backing: .buffered, defer: false); w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: Form { JevSettings() }.formStyle(.grouped)); NSApp.windows.first { $0.isVisible }?.addChildWindow(w, ordered: .above); try? await Task.sleep(for: .milliseconds(600)); await shot("65-settings"); w.close()
    }
}
