import Foundation

/// Asks Jev, TypeSafe's judgment model, small questions about words. It answers with probabilities, never text, so it can't invent an edit.
/// Used only when the person has added a key of their own. See https://docs.typesafe.ai
public struct Jev: Sendable {
    /// The person's key and whether to use it. Kept in a file only they can read, because the app, its tools and the command line all need it.
    public struct Setup: Codable, Hashable, Sendable {
        public var key: String, on: Bool
        public init(key: String, on: Bool = true) { self.key = key.trimmingCharacters(in: .whitespacesAndNewlines); self.on = on }
        static var file: URL { Library.support.appendingPathComponent("jev.json") }
        public static func load() -> Setup? { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Setup.self, from: $0) } }
        public func save() throws {
            let fm = FileManager.default; try fm.createDirectory(at: Library.support, withIntermediateDirectories: true)
            // Private from the moment it exists, not a moment later.
            let draft = Library.support.appendingPathComponent(".jev-\(UUID().uuidString)"); defer { try? fm.removeItem(at: draft) }
            guard fm.createFile(atPath: draft.path, contents: try JSONEncoder().encode(self), attributes: [.posixPermissions: 0o600]) else { throw ManiaicError("Couldn't save the key.") }
            _ = try fm.replaceItemAt(Self.file, withItemAt: draft)
        }
        public static func remove() { try? FileManager.default.removeItem(at: file) }
    }

    /// Nil without a key, or when it's switched off.
    public static func current() -> Jev? { Setup.load().flatMap { $0.on && !$0.key.isEmpty ? Jev(key: $0.key) : nil } }

    static let model = "jev-1.16.0"   // thresholds below were set with this one
    /// How likely a line must be to go. On the made-up recordings in maniaic-check, right answers score 0.89 and up, and lines that belong stay under 0.5.
    static let sure = 0.8
    static let address = URL(string: "https://api.typesafe.ai/v1/systemone")!
    let key: String
    let send: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    public init(key: String) { self.init(key: key) { try await URLSession.shared.data(for: $0) } }
    init(key: String, send: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse)) { self.key = key; self.send = send }

    enum Question {
        case yes([String: String], yes: String, no: String)
        case rate([String: String], [String])
        var json: [String: Any] {
            switch self {
            case .yes(let i, let y, let n): ["type": "noul", "instructions": i, "criteria": ["true": y, "false": n]]
            case .rate(let i, let l): ["type": "score", "instructions": i, "criteria": l]
            }
        }
        /// The top of the scale, so every answer can be read from 0 to 1.
        var top: Double { if case .rate(_, let l) = self { return Double(l.count - 1) }; return 1 }
    }

    /// Answers from 0 to 1 by question name. A question without a readable answer is an error, not a zero.
    func ask(_ state: [String: Any], _ questions: [String: Question]) async throws -> [String: Double] {
        guard !questions.isEmpty else { return [:] }
        var r = URLRequest(url: Self.address, timeoutInterval: 30); r.httpMethod = "POST"
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization"); r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["model": Self.model, "state": state, "questions": questions.mapValues(\.json)])
        for go in 0... {
            let (d, resp) = try await send(r), code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 200 {
                guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let a = o["answers"] as? [String: [String: Any]] else { throw ManiaicError("Jev's answer couldn't be read.") }
                var out: [String: Double] = [:]
                for (k, q) in questions {
                    guard let v = (a[k]?["noul"] ?? a[k]?["score"]) as? Double, v.isFinite else { throw ManiaicError("Jev left a question unanswered.") }
                    out[k] = min(max(v / q.top, 0), 1)
                }
                return out
            }
            if code == 401 || code == 403 { throw ManiaicError("Jev didn't accept the key. Check it in Settings.") }
            guard code == 429 || code >= 500, go < 3 else { throw ManiaicError(code == 429 ? "Jev is getting too many requests. Try again in a minute." : "Jev couldn't answer (error \(code)).") }
            try await Task.sleep(for: .seconds(0.5 * pow(2, Double(go))))
        }
        return [:]
    }

    /// Checks that a key works.
    public func check() async throws { _ = try await ask(["line": "Hello"], ["a": .yes(["question": "Is `line` a greeting?"], yes: "It greets someone", no: "It doesn't")]) }

    /// Runs a few requests at a time.
    func each<T: Sendable, R: Sendable>(_ all: [T], _ f: @escaping @Sendable (T) async throws -> R) async throws -> [R] {
        try await withThrowingTaskGroup(of: (Int, R).self) { g in
            var out: [Int: R] = [:], next = 0
            func add() { if next < all.count { let i = next, x = all[i]; next += 1; g.addTask { (i, try await f(x)) } } }
            for _ in 0..<4 { add() }
            while let (i, r) = try await g.next() { out[i] = r; add() }
            return all.indices.compactMap { out[$0] }
        }
    }

    // MARK: Reading a transcript

    /// What Jev noticed in a transcript.
    public struct Reading: Sendable {
        /// Lines meant for the crew, or for nobody.
        public var asides: Set<Int> = []
        /// Lines that wander off from what the video is about.
        public var wander: Set<Int> = []
        /// The same thing said again in other words: the earlier line, and the later one to use.
        public var again: [Int: Int] = [:]
        public init() {}
    }

    public func read(_ sentences: [Sentence], brief: Brief = Brief()) async throws -> Reading {
        let parts = stride(from: 0, to: sentences.count, by: 50).map { Array(sentences[max(0, $0 - 4)..<min($0 + 50, sentences.count)]) }
        let about = brief.keep, known = Set(Script.retakes(sentences).map { sentences[$0.dropped].id })
        let found = try await each(parts) { part -> Reading in
            var q: [String: Question] = [:], pairs: [String: (Int, Int)] = [:]
            for (i, s) in part.enumerated() where !known.contains(s.id) {
                q["a\(s.id)"] = .yes(["line": s.text, "question": "In this recording, is `line` something the speaker said off the record: to the crew, to someone in the room, or to themselves about the recording?"],
                                     yes: "Checking the camera or microphone, asking to start again, losing their place, or talking to someone who walked in", no: "Anything a viewer of the finished video is meant to hear, including greetings, jokes, examples and goodbyes")
                q["w\(s.id)"] = .yes(["line": s.text, "question": "Does `line` wander off to something unrelated to what the rest of the recording is about?"],
                                     yes: "A side story or remark the video would lose nothing without", no: "Part of the subject, an example of it, an introduction, a transition or a goodbye")
                guard s.tokens.count >= 4 else { continue }
                let mine = Set(Finder.terms(s.text).map(Finder.stem))
                for l in part[(i + 1)...].prefix(4) where l.source == s.source && l.tokens.count >= 4 && !known.contains(l.id) && MeaningGuard.retakeRisk(dropped: s, kept: l) == nil && !mine.isDisjoint(with: Finder.terms(l.text).map(Finder.stem)) {
                    let k = "r\(s.id)-\(l.id)"; pairs[k] = (s.id, l.id)
                    q[k] = .yes(["earlier": s.text, "later": l.text, "question": "Is `later` another attempt at saying what `earlier` says, so that a finished video should only keep one of them?"],
                                yes: "Both make the same point; the later one rephrases or corrects the earlier one", no: "The later one adds a new point, a detail, an example, a contrast or a next step")
                }
            }
            var state: [String: Any] = ["recording": part.map(\.text)]; if !about.isEmpty { state["must_stay"] = about }
            let a = try await ask(state, q); var r = Reading()
            for s in part { if a["a\(s.id)"] ?? 0 > Self.sure { r.asides.insert(s.id) } else if a["w\(s.id)"] ?? 0 > Self.sure { r.wander.insert(s.id) } }
            for (k, p) in pairs.sorted(by: { $0.value.1 < $1.value.1 }) where a[k] ?? 0 > Self.sure { r.again[p.0] = p.1 }
            return r
        }
        var all = Reading(); for r in found { all.asides.formUnion(r.asides); all.wander.formUnion(r.wander); all.again.merge(r.again) { max($0, $1) } }
        // A reading that would throw out much of the recording has misunderstood it.
        // Words are counted, not lines: people talk to the crew in short bursts.
        let size = Dictionary(uniqueKeysWithValues: sentences.map { ($0.id, $0.tokens.count) }), whole = size.values.reduce(0, +)
        func tooMuch(_ lines: some Sequence<Int>) -> Bool { lines.reduce(0) { $0 + (size[$1] ?? 0) } * 3 > max(whole, 60) }
        if tooMuch(all.asides) { all.asides = [] }; if tooMuch(all.wander) { all.wander = [] }; if tooMuch(all.again.keys) { all.again = [:] }
        // Said three times: both earlier ones give way to the last.
        for (line, used) in all.again { var u = used; while let n = all.again[u], n > u { u = n }; all.again[line] = u }
        return all
    }

    // MARK: Shorts

    /// Picks the stretches that open strongly, make sense alone and end on something.
    public func shorts(_ sentences: [Sentence], in cut: Cut, count: Int = 3) async throws -> [Shorts.Pick] {
        // The best ending for each line that could open one.
        var starts: Set<Int> = []
        let all = Shorts.stretches(sentences, in: cut).filter { starts.insert($0.lines[0].id).inserted }.prefix(24); guard !all.isEmpty else { return [] }
        var clips: [String: [String: String]] = [:], q: [String: Question] = [:]
        for (n, s) in all.enumerated() {
            let c = "clip\(n)"; clips[c] = ["opening": s.lines[0].text, "all": s.lines.map(\.text).joined(separator: " ")]
            q["h\(n)"] = .rate(["question": "How strongly does `\(c).opening` make a stranger who is scrolling past want to hear what comes next?"],
                               ["It sets the scene or continues an earlier thought, with nothing to be curious about", "It's clear and mildly interesting", "It makes a bold claim, asks a question people want answered, or opens on something surprising"])
            q["s\(n)"] = .yes(["question": "Would someone who has seen nothing else understand `\(c).all`?"], yes: "Everything it refers to is explained in it", no: "It refers to something said or shown earlier")
            q["e\(n)"] = .yes(["question": "Does `\(c).all` end on a finished point?"], yes: "The last sentence answers, concludes or lands the thought", no: "It stops while leading into something else")
        }
        let a = try await ask(["clips": clips], q)
        let rated = all.enumerated().map { n, s -> (Shorts.Stretch, Double, Double, Double) in
            let h = a["h\(n)"] ?? 0, alone = a["s\(n)"] ?? 0, end = a["e\(n)"] ?? 0
            return (s, h * 0.45 + alone * 0.35 + end * 0.2, h, alone)
        }
        var out: [(Shorts.Stretch, Double, Double, Double)] = []
        for r in rated.sorted(by: { $0.1 > $1.1 }) where r.3 > 0.35 && !out.contains(where: { $0.0.overlaps(r.0) }) { out.append(r); if out.count == count { break } }
        return out.sorted { $0.0.lines[0].id < $1.0.lines[0].id }.map { s, _, h, alone in s.pick(h > 0.7 ? "Opens on a line that makes people stay" : alone > 0.8 ? "Makes sense to someone who's seen nothing else" : "The strongest stretch that stands on its own") }
    }

    // MARK: Finding footage

    /// Finds moments by meaning, on top of the ones that match by word.
    public func search(_ what: String, in p: Project, limit: Int = 30) async throws -> [Finder.Hit] {
        let plain = Finder.search(what, in: p, limit: 200)
        var all: [Finder.Hit] = Script.sentences(p.clips).map { Finder.Hit(clip: $0.source, span: $0.span, why: .said, text: $0.text, score: 0) }
        for c in p.clips { all += Finder.seen(c, p) }
        guard !all.isEmpty else { return plain }
        let parts = stride(from: 0, to: min(all.count, 2000), by: 100).map { Array(all[$0..<min($0 + 100, all.count, 2000)]) }
        let found = try await each(parts) { part -> [Finder.Hit] in
            var q: [String: Question] = [:]
            for (i, h) in part.enumerated() {
                q["\(i)"] = h.why == .said
                    ? .yes(["said": h.text, "question": "Is `said` about what `looking_for` describes?"], yes: "It talks about that, in the same or other words", no: "It's about something else, or only shares a word with it")
                    : .yes(["in_the_picture": h.text, "question": "Does a picture of `in_the_picture` show what `looking_for` describes?"], yes: "It would show that, or an example of it", no: "It would show something else")
            }
            let a = try await ask(["looking_for": what], q)
            return part.enumerated().compactMap { i, h in let v = a["\(i)"] ?? 0; return v > 0.6 ? Finder.Hit(clip: h.clip, span: h.span, why: h.why, text: h.text, score: v * 1.9) : nil }
        }.flatMap { $0 }
        // The exact words and names always count. A loose match counts only if Jev agrees.
        let sure = plain.filter { $0.score >= 1.4 }
        return Array((sure + found.filter { f in !sure.contains { $0.clip == f.clip && $0.span.overlap(f.span) > 0 } }).sorted { $0.score > $1.score }.prefix(limit))
    }

    /// B-roll that would help the viewer picture what's being said.
    public func broll(_ cut: Cut, _ p: Project, limit: Int = 8) async throws -> [Finder.Idea] {
        let lines = Finder.lines(cut, p).map { $0.map(\.text).joined(separator: " ") }, clips = p.clips.filter { $0.extra && $0.hasVideo && !$0.isSolid }
        var ask: [(Int, UUID, String, String)] = []
        for (n, l) in lines.enumerated() where Finder.terms(l).count >= 2 { for c in clips { ask.append((n, c.id, l, Finder.about(c, p))) } }
        guard !ask.isEmpty else { return [] }
        let parts = stride(from: 0, to: min(ask.count, 1500), by: 100).map { Array(ask[$0..<min($0 + 100, ask.count, 1500)]) }
        let fit = try await each(parts) { part -> [Finder.Fit: Double] in
            var q: [String: Question] = [:]
            for (i, x) in part.enumerated() { q["\(i)"] = .yes(["line": x.2, "footage": x.3, "question": "Does `footage` show the thing, place or action that `line` talks about?"], yes: "A viewer hearing the line would see what it means", no: "The link is loose, or it would confuse the viewer") }
            let a = try await self.ask(["task": "An editor is choosing footage to show while a speaker talks."], q)
            return Dictionary(uniqueKeysWithValues: part.enumerated().map { i, x in (Finder.Fit(line: x.0, clip: x.1), a["\(i)"] ?? 0) })
        }.reduce(into: [:]) { $0.merge($1) { a, _ in a } }
        return Finder.broll(cut, p, limit: limit, fit: fit)
    }
}
