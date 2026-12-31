import Foundation

/// Ready-made changes of speed. Each splits a clip into parts that ramp into one another, so every part can still be changed on its own.
public enum SpeedCurve: String, CaseIterable, Sendable {
    case hero, bullet, montage, pulse, rushIn, rushOut, drift, hit
    public var title: String { switch self { case .hero: "Hero"; case .bullet: "Bullet"; case .montage: "Montage"; case .pulse: "Pulse"; case .rushIn: "Rush in"; case .rushOut: "Rush out"; case .drift: "Drift"; case .hit: "Hit" } }
    public var hint: String {
        switch self {
        case .hero: "Fast, then slow for the best moment, then fast"
        case .bullet: "Normal, nearly stops, then snaps back"
        case .montage: "Normal at both ends, very fast between"
        case .pulse: "Fast and slow, again and again"
        case .rushIn: "Starts very fast and settles"
        case .rushOut: "Starts normal and rushes off"
        case .drift: "Slows down gently to the end"
        case .hit: "Speeds up, then slow from the hit on"
        }
    }
    /// How far through the footage, 0 to 1, and how fast there.
    public var points: [(at: Double, speed: Double)] {
        switch self {
        case .hero: [(0, 3), (0.34, 3), (0.44, 0.4), (0.62, 0.4), (0.72, 3), (1, 3)]
        case .bullet: [(0, 1), (0.42, 1), (0.5, 0.2), (0.62, 0.2), (0.7, 1), (1, 1)]
        case .montage: [(0, 1), (0.18, 1), (0.32, 6), (0.68, 6), (0.82, 1), (1, 1)]
        case .pulse: [(0, 0.6), (0.2, 3), (0.4, 0.6), (0.6, 3), (0.8, 0.6), (1, 3)]
        case .rushIn: [(0, 8), (0.55, 1), (1, 1)]
        case .rushOut: [(0, 1), (0.45, 1), (1, 8)]
        case .drift: [(0, 1), (1, 0.35)]
        case .hit: [(0, 1), (0.5, 5), (0.56, 0.4), (1, 0.4)]
        }
    }
}

public extension Cut {
    /// Gives a main clip one of the ready-made speed curves. Returns its parts, or nothing when the clip is too short.
    @discardableResult mutating func setSpeedCurve(_ id: UUID, _ c: SpeedCurve, rate: FrameRate) -> [UUID] {
        guard let i = segments.firstIndex(where: { $0.id == id }), segments[i].freeze == 0 else { return [] }
        let p = c.points, natural = segments[i].end - segments[i].start
        // Every part needs a few frames of its own once it's sped up.
        guard zip(p, p.dropFirst()).allSatisfy({ natural * ($1.at - $0.at) / (($0.speed + $1.speed) / 2) >= rate.frame * 2.5 }) else { return [] }
        let was = self; setSpeed(id, 1, rate: rate)
        let at = placed[i].at, l = segments[i].length
        for q in p.dropFirst().dropLast().reversed() { guard split(at: rate.snap(at + l * q.at), rate: rate) else { self = was; return [] } }
        let ids = segments[i..<(i + p.count - 1)].map(\.id)
        for (n, id) in ids.enumerated() { setRamp(id, from: p[n].speed, to: p[n + 1].speed, rate: rate) }
        return ids
    }
}
