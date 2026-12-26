import Foundation

/// Where projects live when the person hasn't chosen a place, and what they opened recently.
public enum Library {
    public struct Piece: Hashable, Sendable { public let path: String, start: Double, length: Double, speed: Double }
    /// MANIAIC_HOME points checks at a folder of their own.
    public static let support = ProcessInfo.processInfo.environment["MANIAIC_HOME"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MANIAIC")
    public static let folder = support.appendingPathComponent("Projects")
    /// Files from before the app was called MANIAIC end in .director. They still open, and keep their name when saved.
    public static func isProject(_ u: URL) -> Bool { ["maniaic", "director"].contains(u.pathExtension.lowercased()) }
    static let opened = support.appendingPathComponent("opened.json")

    public struct Entry: Identifiable, Hashable, Sendable {
        public let url: URL, name: String, changed: Date, seconds: Double, shape: Canvas.Shape, clips: Int, cuts: Int
        /// The first pieces of the cut, for the strip on the start screen: footage path, where it starts and how long it runs.
        public let pieces: [Piece]
        /// First recording, for the picture.
        public let footage: String?
        public var id: String { url.path }
        public var minutes: String { String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60) }
    }

    /// Just enough of a project file to show a card.
    private struct Peek: Decodable {
        struct C: Decodable { let id: UUID; let path: String; let hasVideo: Bool }
        struct S: Decodable {
            let source: UUID; let start, end: Double; let speed, freeze, rampTo: Double?
            var held: Double? { (freeze ?? 0) > 0 ? freeze : nil }
            /// Seconds it lasts in the cut.
            var length: Double {
                if let held { return held }
                let v = speed ?? 1, average = rampTo.map { ($0 + v) / 2 } ?? v
                return (end - start) / average
            }
            func piece(_ path: String) -> Piece {
                let v = speed ?? 1
                return Piece(path: path, start: start, length: held ?? (end - start) / v, speed: held == nil ? v : 0)
            }
        }
        struct K: Decodable { let kind: String; let segments: [S]; let canvas: Canvas? }
        let clips: [C]; let cuts: [K]
    }

    public static func list() -> [Entry] {
        let fm = FileManager.default
        var urls = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        urls += ((try? JSONDecoder().decode([String].self, from: Data(contentsOf: opened))) ?? []).map { URL(fileURLWithPath: $0) }
        var seen: Set<String> = []
        return urls.filter { isProject($0) && seen.insert($0.standardizedFileURL.path).inserted }.compactMap { u in
            guard let d = try? Data(contentsOf: u), let p = try? JSONDecoder().decode(Peek.self, from: d) else { return nil }
            let c = p.cuts.first { $0.kind == "story" } ?? p.cuts.first
            let len = c?.segments.reduce(0.0) { $0 + $1.length } ?? 0
            let paths = Dictionary(p.clips.filter(\.hasVideo).map { ($0.id, $0.path) }) { a, _ in a }
            let pieces = (c?.segments ?? []).prefix(400).compactMap { s in paths[s.source].map(s.piece) }
            return Entry(url: u, name: u.deletingPathExtension().lastPathComponent, changed: (try? fm.attributesOfItem(atPath: u.path)[.modificationDate] as? Date) ?? .distantPast, seconds: len, shape: c?.canvas?.shape ?? .source, clips: p.clips.count, cuts: p.cuts.filter { $0.kind != "nest" }.count, pieces: pieces, footage: p.clips.first { $0.hasVideo }?.path)
        }.sorted { $0.changed > $1.changed }
    }

    /// Remembers a project kept outside the library.
    public static func noteOpened(_ u: URL) {
        guard !u.path.hasPrefix(folder.path) else { return }
        var l = ((try? JSONDecoder().decode([String].self, from: Data(contentsOf: opened))) ?? []).filter { $0 != u.path }
        l.insert(u.path, at: 0)
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try? JSONEncoder().encode(Array(l.prefix(40))).write(to: opened, options: .atomic)
    }

    /// A free file name in the library.
    public static func place(_ name: String, in dir: URL = folder) -> URL {
        let bad = CharacterSet(charactersIn: "/:\\").union(.newlines).union(.controlCharacters)
        var base = name.components(separatedBy: bad).joined(separator: " ").trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".")))
        base = String((base.isEmpty ? "Untitled" : base).prefix(80))
        var u = dir.appendingPathComponent(base + ".maniaic"), n = 2
        while FileManager.default.fileExists(atPath: u.path) { u = dir.appendingPathComponent("\(base) \(n).maniaic"); n += 1 }
        return u
    }
}
