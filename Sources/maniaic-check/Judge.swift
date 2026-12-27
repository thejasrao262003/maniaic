import Foundation
import ManiaicCore

/// Asks the real Jev about a made-up recording with known answers, to see that the questions and thresholds still work. Needs a key in Settings.
enum Judge {
    static func clip(_ name: String, _ lines: [String]) -> SourceClip {
        var t = 0.5; var words: [Word] = []
        for l in lines { for w in l.split(separator: " ") { words.append(Word(String(w), t, t + 0.3)); t += 0.34 }; t += 0.6 }
        return SourceClip(path: "/none/\(name)", name: name, duration: t + 1, width: 1920, height: 1080, words: words)
    }
    /// a: off the record, w: wanders off, r: said again in the next line, nothing: belongs.
    static let script: [(String, String)] = [
        ("", "Most people water their tomato plants far too often."), ("", "Today I'll show you how to get twice the fruit from the same plant."),
        ("a", "Hang on, is the red light on, are we recording?"), ("", "Start with the soil, because everything else depends on it."),
        ("r", "Tomatoes like deep soil with plenty of compost mixed in."), ("", "What you want for tomatoes is lots of compost worked deep into the soil."),
        ("", "Push your finger in two inches, and if it feels dry, water it."), ("w", "My brother just bought a motorbike and he won't stop talking about it."),
        ("", "Never water the leaves, because wet leaves get blight."), ("a", "Sorry, can you close that door, the dog keeps coming in."),
        ("", "Pinch off the side shoots every week so the plant puts its energy into fruit."), ("", "I once skipped that for a month and got a jungle with four tomatoes on it."),
        ("a", "Let me say that again, I lost my place."), ("", "Tie the stem loosely to a stake as it grows."),
        ("", "Feed it once a fortnight when the first flowers open."), ("r", "Pick them when they're fully red and come off with a gentle twist."),
        ("", "They're ready to pick once they've gone red all over and twist off easily."), ("", "Do that and you'll have more tomatoes than you can eat."),
        ("", "Thanks for watching, and tell me what you're growing this year.")]

    /// The same kind of recording as speech recognition hears it: split into short lines, with wrong words.
    static let heard: [(String, String)] = [
        ("", "This is the fastest way to back up your phone."), ("", "It takes 5 minutes and you only do it once."), ("a", "Hang on."), ("a", "Is the red light on?"), ("a", "Are we recording?"),
        ("", "Open settings and tap your name at the top."), ("", "Then tap the word cloud and wait for the list."), ("r", "Turn on photos 1st because those you can never get back."), ("", "Switch photos on before anything else, since you can't replace those if there lost."),
        ("a", "Sorry, can you shut that door?"), ("a", "The dog keeps coming in."), ("", "Next, turn on messages."), ("", "Messages take the least space of all."), ("a", "Let me say that again."), ("a", "I lost my place."),
        ("w", "I had the best tacos yesterday at the place by the beach."), ("", "Leave the phone plugged in overnight."), ("", "In the morning, check that the date says today."), ("", "If the date is old, start again on better wifi."), ("", "Do this tonight, not next week.")]

    static func run() async throws -> Int32 {
        guard let jev = Jev.current() else { print("Add a Jev key in Settings first."); return 1 }
        var bad = 0; func say(_ ok: Bool, _ s: String) { print(ok ? "ok  " : "FAIL", s); if !ok { bad += 1 } }
        let main = clip("garden.mov", script.map(\.1)); var p = Project(clips: [main]); let lines = Script.sentences(p.clips)
        guard lines.count == script.count else { print("The script was split into \(lines.count) lines, not \(script.count)."); return 1 }
        var t = Date(); let r = try await jev.read(lines); print(String(format: "read in %.2f s", Date().timeIntervalSince(t)))
        func mark(_ r: Jev.Reading, _ lines: [Sentence], _ script: [(String, String)]) {
            for (l, s) in zip(lines, script) {
                let got = r.asides.contains(l.id) ? "a" : r.wander.contains(l.id) ? "w" : r.again[l.id] != nil ? "r" : ""
                if got != s.0 || !got.isEmpty { say(got == s.0, "[\(got)] wanted [\(s.0)]: \(s.1)") }
            }
        }
        mark(r, lines, script)
        let rough = Script.sentences([clip("phone.mov", heard.map(\.1))]); guard rough.count == heard.count else { print("The second script was split into \(rough.count) lines, not \(heard.count)."); return 1 }
        mark(try await jev.read(rough), rough, heard)
        let plans = Planner.rules(lines, reading: r); p.cuts = plans.map { CutBuilder.build($0, project: p, sentences: lines) }
        say(plans.first { $0.kind == .natural }!.dropLines.count <= plans.first { $0.kind == .story }!.dropLines.count, "lines left out: " + plans.map { "\($0.kind.rawValue) \($0.dropLines.count)" }.joined(separator: ", "))
        t = Date(); let story = p.cuts.first { $0.kind == .story }!, picks = try await jev.shorts(lines, in: story)
        say(!picks.isEmpty, String(format: "shorts in %.2f s: ", Date().timeIntervalSince(t)) + picks.map { "\($0.title) (\($0.why))" }.joined(separator: "; "))
        for (name, seen) in [("IMG_1", ["compost", "soil", "shovel"]), ("IMG_2", ["motorcycle", "road"]), ("IMG_3", ["tomato", "vegetable", "basket"]), ("IMG_4", ["office", "computer"])] {
            var c = SourceClip(path: "/none/\(name).jpg", name: name + ".jpg", duration: 5, width: 1920, height: 1080, hasAudio: false); c.extra = true; p.clips.append(c); p.sights[c.id] = [Sight(time: 0, labels: seen)]
        }
        for (q, want) in [("overwatering", "far too often"), ("plant disease", "blight"), ("harvest", "fully red"), ("vehicles", "motorcycle"), ("quantum physics", "")] {
            t = Date(); let h = try await jev.search(q, in: p), plain = Finder.search(q, in: p)
            say(want.isEmpty ? h.isEmpty : h.contains { $0.text.contains(want) }, String(format: "search “\(q)” in %.2f s: ", Date().timeIntervalSince(t)) + "\(h.prefix(3).map(\.text)); by word alone: \(plain.count)")
        }
        t = Date(); let ideas = try await jev.broll(p.cuts.first { $0.kind == .story }!, p)
        say(!ideas.isEmpty && !ideas.contains { p.clip($0.clip)!.name == "IMG_4.jpg" }, String(format: "B-roll in %.2f s: ", Date().timeIntervalSince(t)) + ideas.map { "\(p.clip($0.clip)!.name) over “\($0.line)”" }.joined(separator: "; "))
        print(bad == 0 ? "All good." : "\(bad) wrong."); return bad == 0 ? 0 : 1
    }
}
