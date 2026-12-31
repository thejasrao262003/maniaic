import Foundation

/// What MANIAIC has learned from corrections. Plain, readable, and deletable.
public struct Preferences: Codable, Hashable, Sendable {
    public enum Rule: String, Codable, CaseIterable, Sendable {
        case longerPauses, keepFillers, keepAsides
        public var text: String {
            switch self {
            case .longerPauses: "Leave longer pauses"
            case .keepFillers: "Keep “um” and “uh”"
            case .keepAsides: "Keep side remarks"
            }
        }
        var kind: RemovalKind { switch self { case .longerPauses: .pause; case .keepFillers: .filler; case .keepAsides: .tangent } }
    }
    public static let needed = 3
    public var rules: Set<Rule> = []
    /// Times the person put something back, by kind, since the last time they agreed with a cut of that kind.
    public var putBack: [String: Int] = [:]
    /// Learned from a finished video the person likes.
    public var style: EditStyle?
    /// Which engine writes down speech. Nil is the best one for each language.
    public var speech: SpeechChoice?
    public init() {}

    /// Story leaves 0.42 s between sentences unless told otherwise.
    public var pauseScale: Double { (style.map { min(max($0.pause / 0.42, 0.4), 3) } ?? 1) * (rules.contains(.longerPauses) ? 1.6 : 1) }
    public var keepFillers: Bool { rules.contains(.keepFillers) || (style?.fillersPer100 ?? 0) > 1.5 }
    public var keepAsides: Bool { rules.contains(.keepAsides) }

    /// Returns a rule when this correction was the one that settled it.
    public mutating func notePutBack(_ kind: RemovalKind) -> Rule? {
        putBack[kind.rawValue, default: 0] += 1
        guard let r = Rule.allCases.first(where: { $0.kind == kind }), !rules.contains(r), putBack[kind.rawValue]! >= Self.needed else { return nil }
        rules.insert(r); return r
    }
    public mutating func noteUndoPutBack(_ kind: RemovalKind) { putBack[kind.rawValue] = 0 }
    public mutating func forget(_ r: Rule) { rules.remove(r); putBack[r.kind.rawValue] = 0 }

    public static func load(_ url: URL) -> Preferences { (try? JSONDecoder().decode(Self.self, from: Data(contentsOf: url))) ?? Preferences() }
    public func save(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(self).write(to: url, options: .atomic)
    }
}
