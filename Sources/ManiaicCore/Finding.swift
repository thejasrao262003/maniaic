import AVFoundation
import CoreImage
import NaturalLanguage
import Vision

/// Looks at footage and describes it, all on this Mac.
public enum Sights {
    public static func look(_ clip: SourceClip, progress: (@Sendable (Double) -> Void)? = nil) async -> [Sight] {
        guard clip.hasVideo, FileManager.default.fileExists(atPath: clip.path) else { return [] }
        if clip.isModel { return (try? await Model.load(clip.url))?.poster().map { [describe(CIImage(cgImage: $0).composited(over: CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 512, height: 512))), 0)] } ?? [] }
        if clip.isImage { return Still(clip.url).map { [describe($0.frames[0].0, 0)] } ?? [] }
        let step = max(2, clip.duration / 150), g = AVAssetImageGenerator(asset: AVURLAsset(url: clip.url))
        g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 720, height: 720)
        g.requestedTimeToleranceBefore = CMTime(seconds: step / 3, preferredTimescale: 600); g.requestedTimeToleranceAfter = g.requestedTimeToleranceBefore
        let times = stride(from: min(0.5, clip.duration / 2), to: clip.duration, by: step).map { CMTime(seconds: $0, preferredTimescale: 600) }
        var out: [Sight] = [], n = 0
        for await r in g.images(for: times) {
            if Task.isCancelled { return [] }
            n += 1; progress?(Double(n) / Double(times.count))
            if case .success(_, let img, let t) = r { out.append(describe(CIImage(cgImage: img), t.seconds)) }
        }
        return out.sorted { $0.time < $1.time }
    }
    private static func describe(_ i: CIImage, _ t: Double) -> Sight {
        let c = VNClassifyImageRequest(), x = VNRecognizeTextRequest(); x.recognitionLevel = .fast
        try? VNImageRequestHandler(ciImage: i).perform([c, x])
        let sure = (c.results ?? []).filter { $0.hasMinimumRecall(0.01, forPrecision: 0.85) }.sorted { $0.confidence > $1.confidence }
        let labels = sure.prefix(10).map { $0.identifier.replacingOccurrences(of: "_", with: " ") }
        let read = (x.results ?? []).compactMap { $0.topCandidates(1).first }
        let words = read.filter { $0.confidence > 0.4 && $0.string.count > 2 }.map(\.string).joined(separator: " ")
        return Sight(time: t, labels: labels, text: String(words.prefix(200)))
    }
}

/// Finds moments by what's said or shown, and footage that suits what's being said.
public enum Finder {
    public struct Hit: Identifiable, Hashable, Sendable {
        public enum Why: String, Sendable { case said, shown, written, name }
        public var id: String { "\(clip)\(span.start)\(why)" }
        public let clip: UUID, span: TimeSpan, why: Why, text: String, score: Double
    }
    static let dull: Set<String> = ["the", "and", "that", "this", "with", "from", "have", "what", "when", "your", "you", "are", "for", "was", "were", "will", "they", "them", "then", "than", "just", "about", "into", "like", "some", "very", "really", "thing", "things", "because", "would", "could", "should", "there", "here", "how", "who", "why", "can", "all", "one", "out", "not", "but", "his", "her", "our", "its", "get", "got", "make", "made", "people", "time", "way", "lot", "know", "going", "want", "need", "say", "said", "video"]
    static func terms(_ s: String) -> [String] { s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 && !dull.contains($0) } }
    static func stem(_ w: String) -> String {
        for e in ["ies": "y", "ing": "", "es": "", "s": "", "ed": ""].sorted(by: { $0.key.count > $1.key.count }) where w.hasSuffix(e.key) && w.count - e.key.count >= 3 && !(e.key == "s" && w.hasSuffix("ss")) { return String(w.dropLast(e.key.count)) + e.value }
        return w
    }
    private static let folk: Set<String> = ["person", "people", "man", "men", "woman", "women", "adult", "human", "someone", "face"]
    private static let near = NLEmbedding.wordEmbedding(for: .english)
    /// 1 for the same word, less for related ones, 0 for unrelated.
    static func alike(_ a: String, _ b: String) -> Double {
        if stem(a) == stem(b) || (folk.contains(a) && folk.contains(b)) { return 1 }
        guard let e = near, e.contains(a), e.contains(b) else { return 0 }
        let d = e.distance(between: a, and: b); return d < 0.95 ? 1 - d / 2 : 0   // measured: related pairs sit under 0.95, unrelated ones over 1.05
    }

    public static func search(_ q: String, in p: Project, limit: Int = 30) -> [Hit] {
        let want = terms(q), phrase = q.lowercased().trimmingCharacters(in: .whitespaces); guard !phrase.isEmpty else { return [] }
        var out: [Hit] = []
        for s in Script.sentences(p.clips) {
            let t = s.text.lowercased(), have = Set(terms(t).map(stem)), n = want.filter { have.contains(stem($0)) }.count
            if t.contains(phrase) { out.append(Hit(clip: s.source, span: s.span, why: .said, text: s.text, score: 2)) }
            else if !want.isEmpty, n * 2 > want.count || n == want.count { out.append(Hit(clip: s.source, span: s.span, why: .said, text: s.text, score: Double(n) / Double(want.count))) }
        }
        for c in p.clips {
            if c.name.lowercased().contains(phrase) { out.append(Hit(clip: c.id, span: TimeSpan(0, c.duration), why: .name, text: c.name, score: 1.5)) }
            var run: Hit?
            for s in p.sights[c.id] ?? [] {
                let step = c.isImage ? c.duration : max(2, c.duration / 150)
                var hit: (Hit.Why, String, Double)?
                if s.text.lowercased().contains(phrase) { hit = (.written, s.text, 1.4) }
                let words = s.labels.flatMap { l in terms(l).map { ($0, l) } }
                let each = want.map { w in words.map { (alike(w, $0.0), $0.1) }.max { $0.0 < $1.0 } ?? (0, "") }
                let v = each.isEmpty ? 0 : each.map(\.0).reduce(0, +) / Double(each.count)
                if v > 0.35, v > hit?.2 ?? 0 { hit = (.shown, each.max { $0.0 < $1.0 }!.1, v) }
                if let h = hit {
                    if let r = run, r.why == h.0, r.text == h.1 { run = Hit(clip: c.id, span: TimeSpan(r.span.start, min(c.duration, s.time + step)), why: r.why, text: r.text, score: max(r.score, h.2)) }
                    else { if let r = run { out.append(r) }; run = Hit(clip: c.id, span: TimeSpan(max(0, s.time - 0.5), min(c.duration, s.time + step)), why: h.0, text: h.1, score: h.2) }
                } else if let r = run { out.append(r); run = nil }
            }
            if let r = run { out.append(r) }
        }
        return Array(out.sorted { $0.score > $1.score }.prefix(limit))
    }

    public struct Idea: Identifiable, Hashable, Sendable {
        public var id: String { "\(clip)\(at)" }
        /// Where it goes in the cut, what to show, and the words that suggested it.
        public let clip: UUID, from: Double, at: Double, length: Double, line: String, because: String, score: Double
    }
    /// The sentences of a cut, as they're heard.
    static func lines(_ cut: Cut, _ p: Project) -> [[Word]] {
        var lines: [[Word]] = [[]]
        for (w, _) in cut.spokenWords(p) { lines[lines.count - 1].append(w); if w.text.last.map({ ".?!".contains($0) }) ?? false { lines.append([]) } }
        return lines.filter { !$0.isEmpty }
    }
    /// What a clip shows, in words: its name and the things seen most.
    static func about(_ c: SourceClip, _ p: Project) -> String {
        var n: [String: Int] = [:]; for s in p.sights[c.id] ?? [] { for l in s.labels { n[l, default: 0] += 1 } }
        let most = n.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(8).map(\.key)
        return ([(c.name as NSString).deletingPathExtension.replacingOccurrences(of: "[_-]+", with: " ", options: .regularExpression)] + most).joined(separator: ", ")
    }
    /// The different things a clip shows, and when.
    static func seen(_ c: SourceClip, _ p: Project) -> [Hit] {
        var out: [Hit] = []; let step = c.isImage ? c.duration : max(2, c.duration / 150)
        for s in p.sights[c.id] ?? [] where !s.labels.isEmpty {
            let t = s.labels.prefix(6).joined(separator: ", "), end = min(c.duration, s.time + step)
            if let l = out.last, l.text == t { out[out.count - 1] = Hit(clip: c.id, span: TimeSpan(l.span.start, end), why: .shown, text: t, score: 0) }
            else { out.append(Hit(clip: c.id, span: TimeSpan(max(0, s.time - 0.5), end), why: .shown, text: t, score: 0)) }
        }
        return out
    }
    struct Fit: Hashable, Sendable { let line: Int, clip: UUID }

    /// B-roll from the person's own footage that matches what's being said. Each clip is suggested once.
    /// `fit` says how well each clip suits each line. Without it, words that match decide.
    public static func broll(_ cut: Cut, _ p: Project, limit: Int = 8) -> [Idea] { broll(cut, p, limit: limit, fit: nil) }
    static func broll(_ cut: Cut, _ p: Project, limit: Int, fit: [Fit: Double]?) -> [Idea] {
        let busy = cut.items.filter { $0.kind == .video || $0.kind == .image }.map { TimeSpan($0.at, $0.end) }
        var all: [Idea] = []
        for (n, l) in lines(cut, p).enumerated() {
            let text = l.map(\.text).joined(separator: " ")
            for c in p.clips where c.extra && c.hasVideo {
                let names = terms((c.name as NSString).deletingPathExtension)
                var best: (Double, Word, String, Double)?
                for w in l { for t in terms(w.text) {
                    for n in names { let v = alike(t, n) * 1.1; if v > best?.0 ?? 0.5 { best = (v, w, n, 0) } }
                    for s in p.sights[c.id] ?? [] { for x in s.labels { for k in terms(x) { let v = alike(t, k); if v > best?.0 ?? 0.5 { best = (v, w, x, s.time) } } } }
                } }
                if let fit {
                    guard let v = fit[Fit(line: n, clip: c.id)], v > 0.7 else { continue }
                    best = best.map { (v, $0.1, $0.2, $0.3) } ?? (v, l[0], "", 0)
                }
                guard let b = best else { continue }
                let at = p.rate.snap(max(l[0].start, b.1.start - 0.3)), len = min(4, max(1.5, l.last!.end - at), c.isImage ? 4 : c.duration - max(0, b.3 - 0.5), cut.duration - at)
                guard len > 0.8, !busy.contains(where: { $0.overlap(TimeSpan(at, at + len)) > 0 }) else { continue }
                all.append(Idea(clip: c.id, from: c.isImage ? 0 : max(0, b.3 - 0.5), at: at, length: p.rate.snap(len), line: text, because: b.2.isEmpty ? "Shows what this line is about" : "“\(b.1.text.trimmingCharacters(in: .punctuationCharacters))” and \(b.2)", score: b.0))
            }
        }
        var out: [Idea] = []
        for i in all.sorted(by: { $0.score > $1.score }) where !out.contains(where: { $0.clip == i.clip || ($0.at < i.at + i.length && i.at < $0.at + $0.length) }) { out.append(i); if out.count == limit { break } }
        return out.sorted { $0.at < $1.at }
    }
}
