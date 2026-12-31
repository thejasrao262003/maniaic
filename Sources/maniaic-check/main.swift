import AVFoundation
import ManiaicCore

// Runs the whole path without the window: maniaic-check <video>... [--claude] [--out dir]
setbuf(stdout, nil)
var args = Array(CommandLine.arguments.dropFirst())
let selfTest = args.contains("--break"); args.removeAll { $0 == "--break" }
let useClaude = args.contains("--claude"); args.removeAll { $0 == "--claude" }
var out: URL?
if let i = args.firstIndex(of: "--out"), i + 1 < args.count { out = URL(fileURLWithPath: args[i + 1]); args.removeSubrange(i...(i + 1)) }
var ask: String?
if let i = args.firstIndex(of: "--ask"), i + 1 < args.count { ask = args[i + 1]; args.removeSubrange(i...(i + 1)) }
// --jev: asks the real Jev about a made-up recording with known answers.
if args == ["--jev"] { do { exit(try await Judge.run()) } catch { print(error.localizedDescription); exit(1) } }
// --edit project.maniaic "what to change": what the app's "Ask for a change" box does, on a copy.
if args.count == 3, args[0] == "--edit" {
    do {
        let p = try Project.load(URL(fileURLWithPath: args[1])), cut = p.cuts.first { $0.kind == .story } ?? p.cuts[0], t = Date()
        let server = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("maniaic-mcp")
        let (events, tell) = AsyncStream.makeStream(of: ChatLine.Event.self)
        let line = try ChatLine(server: server, model: "sonnet", look: false) { tell.yield($0) }
        try line.send(ChatLine.wrap(args[2], mentions: [], project: p, cut: cut, playhead: 0, selection: [], range: nil), shots: [], project: p, cut: cut.id)
        var said = ""; wait: for await e in events { switch e { case .step(let s): print("  … \(s)"); case .done(let s): said = s; break wait; case .failed(let s): throw ManiaicError(s); case .stopped: break wait; default: break } }
        let r = (project: try Project.load(line.file), said: said); line.close()
        let after = r.project.cuts.first { $0.id == cut.id }!
        print(String(format: "%.1f s, cut %.2f → %.2f s, %d → %d other items, captions %@", Date().timeIntervalSince(t), cut.duration, after.duration, cut.items.count, after.items.count, after.captions.on ? "on" : "off"))
        for i in after.items { print(String(format: "  %@ at %.2f for %.2f %@", i.kind.rawValue, i.at, i.length, i.title?.text ?? "")) }
        print("  other cuts untouched: \(p.cuts.filter { $0.id != cut.id } == r.project.cuts.filter { $0.id != cut.id })\n  said: \(r.said)")
        exit(after == cut ? 1 : 0)
    } catch { print("error: \(error.localizedDescription)"); exit(1) }
}
// --models folder: draws every 3D model in it on one sheet.
if args.count == 2, args[0] == "--models" { exit(await Models.run(URL(fileURLWithPath: args[1])) == 0 ? 0 : 1) }
if args.count == 3, args[0] == "--finish" {
    do { print(args[1]); let u = URL(fileURLWithPath: args[2]); exit(try await (Later.parts.contains(args[1]) ? Later.run(args[1], u) : Finish.run(args[1], u)) == 0 ? 0 : 1) } catch { print("  FAIL \(args[1]): \(error.localizedDescription)"); exit(1) }
}
if args.count == 4, args[0] == "--transitions" { exit(Sheets.transitions(args[1], args[2], URL(fileURLWithPath: args[3])) ? 0 : 1) }
if args.count == 3, args[0] == "--looks" { exit(Sheets.looks(args[1], URL(fileURLWithPath: args[2])) ? 0 : 1) }
if args.count == 2, args[0] == "--speed" { exit(Sheets.speed(args[1]) ? 0 : 1) }
if args.count == 2, args[0] == "--captions" { exit(Sheets.captions(URL(fileURLWithPath: args[1])) ? 0 : 1) }
if args.count >= 3, args[0] == "--graphics" { GraphicSheet.run(args[1], args[2], tall: args.contains("tall"), once: args.contains("once"), photos: args.dropFirst(3).filter { $0 != "tall" && $0 != "once" }); exit(0) }
if args == ["--graphic-speed"] { GraphicSheet.speed(); exit(0) }
if args.count == 3, args[0] == "--letters" { exit(Sheets.letters(args[1], URL(fileURLWithPath: args[2])) ? 0 : 1) }
if args.first == "--sounds" {
    var bad = 0; for (t, ok) in SoundCheck.effects() + (await SoundCheck.refits()) { if !ok { bad += 1 }; print(ok ? "ok  " : "FAIL", t) }
    print(bad == 0 ? "All sounds are fine." : "\(bad) problems."); exit(bad == 0 ? 0 : 1)
}
guard !args.isEmpty else { print("usage: maniaic-check <video>... [--claude] [--out folder]"); exit(2) }

func timed<T>(_ name: String, _ f: () async throws -> T) async rethrows -> T {
    let t = Date(); let r = try await f(); print(String(format: "  %@: %.2f s", name, Date().timeIntervalSince(t))); return r
}
var failures = 0
func expect(_ ok: Bool, _ what: String) { print(ok ? "  ok   \(what)" : "  FAIL \(what)"); if !ok { failures += 1 } }

do {
    var project = Project()
    for a in args { project.clips.append(try await timed("analyze \(a)") { try await Analysis.analyze(URL(fileURLWithPath: a)) }) }
    let lines = Script.sentences(project.clips)
    print(Planner.transcript(lines))
    let asides = await timed("on-device model") { await Planner.onDeviceAsides(lines) }
    print("  on-device asides: \(asides)")
    let plans = useClaude ? try await timed("claude") { try await Planner.claude(lines, kinds: ask == nil ? CutKind.allCases : [.story], request: ask, current: ask == nil ? nil : Planner.rules(lines)[1]) } : Planner.rules(lines, extraAsides: asides)
    let cache = MediaCache()
    if selfTest {
        // Break a good cut on purpose: end a clip halfway through a word. The review must notice and repair it.
        var bad = CutBuilder.build(plans[1], project: project, sentences: lines)
        let c = project.clips[0], s = bad.segments[1]
        let w = c.words.last { s.span.contains($0.span.mid) }!
        bad.remove(source: c.id, span: TimeSpan(w.start + 0.12, s.end), rate: project.rate)
        let heard = try await Reviewer.listen(bad, project: project, cache: cache), rules = Reviewer.check(bad, project: project)
        print("  heard: \(heard.map(\.text))\n  rules: \(rules.map(\.text))")
        expect(!(heard + rules).isEmpty, "a word cut in half (“\(w.text)”) is noticed")
        let fixed = try await Reviewer.reviewAndFix(bad, project: project, cache: cache)
        fixed.reviewLog.forEach { print("  \($0)") }
        print("  left: \(fixed.notes.map(\.text))")
        let sound = fixed.notes.filter { ![.blink, .soft, .framing, .jump].contains($0.kind) }   // the picture was never compared before
        expect(sound.count < heard.count + rules.count, "and the repair improves it")
        exit(failures == 0 ? 0 : 1)
    }
    for plan in plans {
        let draft = CutBuilder.build(plan, project: project, sentences: lines)
        let cut = try await timed("review \(plan.kind.rawValue)") { try await Reviewer.reviewAndFix(draft, project: project, cache: cache) }
        print(String(format: "\n== %@  %.2f s, %d pieces", plan.kind.title, cut.duration, cut.segments.count))
        print("  " + cut.spokenWords(project).map(\.word.text).joined(separator: " "))
        for r in cut.removals where r.kind != .pause { print("  - [\(r.kind.rawValue)] \(r.text) :: \(r.reason)\(r.risk.map { " !! " + $0 } ?? "")") }
        for n in cut.notes { print(String(format: "  ? %.2f %@", n.time, n.text)) }
        cut.reviewLog.forEach { print("  \($0)") }
        project.cuts.append(cut)
        if let out {
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            let f = out.appendingPathComponent("\(plan.kind.rawValue).mp4")
            try await timed("export") { try await Exporter.movie(cut, project: project, cache: cache, to: f) }
            let d = try await AVURLAsset(url: f).load(.duration).seconds
            expect(abs(d - cut.duration) < 0.1, String(format: "exported length %.2f matches cut %.2f", d, cut.duration))
            try Exporter.fcpxml(cut, project: project, title: plan.kind.title).write(to: out.appendingPathComponent("\(plan.kind.rawValue).fcpxml"), atomically: true, encoding: .utf8)
            try Exporter.premiereXML(cut, project: project, title: plan.kind.title).write(to: out.appendingPathComponent("\(plan.kind.rawValue).xml"), atomically: true, encoding: .utf8)
            try Exporter.srt(cut, project: project).write(to: out.appendingPathComponent("\(plan.kind.rawValue).srt"), atomically: true, encoding: .utf8)
        }
    }
    if let out {
        let f = out.appendingPathComponent("project.maniaic"); try project.save(to: f)
        expect(try Project.load(f) == project, "project saves and opens unchanged")
    }
    print(failures == 0 ? "\nAll checks passed" : "\n\(failures) checks failed"); exit(failures == 0 ? 0 : 1)
} catch { print("error: \(error.localizedDescription) \(error)"); exit(1) }
