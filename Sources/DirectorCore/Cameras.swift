import Foundation

/// One camera of a scene filmed from several places. `offset` is when it starts on the first camera's clock.
public struct Camera: Codable, Hashable, Sendable {
    public var clip: UUID
    public var offset: Double
    public init(_ clip: UUID, offset: Double) { self.clip = clip; self.offset = offset }
}

extension Project {
    /// The cameras that filmed the same moment as this clip, itself included.
    public func cameras(with clip: UUID) -> [Camera] {
        (cameras.first { $0.contains { $0.clip == clip } } ?? []).filter { self.clip($0.clip)?.hasVideo == true }
    }
    /// Lines clips up by their sound and keeps them as one set. Returns the names of those that don't match.
    @discardableResult
    public mutating func lineUp(_ ids: [UUID]) throws -> [String] {
        let c = ids.compactMap(clip).filter { $0.hasVideo && !$0.isImage && !$0.isSolid && $0.nest == nil }
        guard c.count > 1 else { throw DirectorError("Choose at least two recordings of the same moment.") }
        guard c.count <= 9 else { throw DirectorError("Up to nine cameras fit in one set.") }
        // The longest recording overlaps the others most, so it's the clock to compare with.
        let base = c.max { $0.duration < $1.duration }!; var off: [UUID: Double] = [base.id: 0], missed: [String] = []
        for x in c where x.id != base.id { if let o = Sync.offset(base, x) { off[x.id] = o } }
        // A camera that started late may only overlap one of the others.
        for x in c where off[x.id] == nil { for y in c where off[y.id] != nil { if let o = Sync.offset(y, x) { off[x.id] = off[y.id]! + o; break } } }
        for x in c where off[x.id] == nil { missed.append(x.name) }
        let set = c.compactMap { x in off[x.id].map { Camera(x.id, offset: $0) } }
        guard set.count > 1 else { throw DirectorError("These don't sound like the same moment, so they can't be lined up.") }
        let who = Set(set.map(\.clip))
        cameras = cameras.map { $0.filter { !who.contains($0.clip) } }.filter { $0.count > 1 } + [set]
        return missed
    }
}

extension Cut {
    /// The camera on screen at a time, and nil where there's no clip.
    public func camera(at t: Double) -> UUID? {
        if let i = items.last(where: { $0.angle == true && $0.off != true && t >= $0.at - 1e-6 && t < $0.end - 1e-6 }) { return i.source }
        return placed.last { t >= $0.at - 1e-6 && t < $0.end - 1e-6 }?.segment.source
    }
    /// When, in a camera's own footage, this moment of the cut happens. Nil when it wasn't filming.
    public func moment(_ t: Double, on cam: UUID, project: Project) -> Double? {
        guard let p = placed.last(where: { t >= $0.at - 1e-6 && t < $0.end - 1e-6 }), p.segment.steady else { return nil }
        let s = p.segment.source(at: t - p.at); if p.segment.source == cam { return s }
        let set = project.cameras(with: p.segment.source)
        guard let a = set.first(where: { $0.clip == p.segment.source }), let b = set.first(where: { $0.clip == cam }), let c = project.clip(cam) else { return nil }
        let x = s + a.offset - b.offset; return x >= -1e-6 && x < c.duration ? max(0, x) : nil
    }
    private func shots() -> [(from: Double, to: Double, cam: UUID)] {
        var m = Set(placed.flatMap { [$0.at, $0.end] }); for i in items where i.angle == true { m.insert(max(0, i.at)); m.insert(min(duration, i.end)) }
        let t = m.sorted(); var out: [(from: Double, to: Double, cam: UUID)] = []
        for (a, b) in zip(t, t.dropFirst()) where b - a > 1e-4 { if let c = camera(at: (a + b) / 2) { if let l = out.last, l.cam == c, abs(l.to - a) < 1e-4 { out[out.count - 1].to = b } else { out.append((a, b, c)) } } }
        return out
    }
    /// Shows a camera from a time until the next change of camera. The sound stays the main clip's. False when that camera wasn't filming then.
    @discardableResult
    public mutating func show(_ cam: UUID, at time: Double, project: Project) -> Bool {
        let rate = project.rate, t = rate.snap(max(0, time))
        guard moment(t + rate.frame / 2, on: cam, project: project) != nil, let i = placed.last(where: { t >= $0.at - 1e-6 && t < $0.end - 1e-6 }) else { return false }
        let set = Set(project.cameras(with: i.segment.source).map(\.clip))
        var s = shots(); guard let k = s.firstIndex(where: { t >= $0.from - 1e-4 && t < $0.to - 1e-4 }) else { return false }
        guard s[k].cam != cam else { return true }
        let old = s[k]
        if t - old.from > rate.frame / 2 { s[k].to = t; s.insert((t, old.to, cam), at: k + 1) } else { s[k].cam = cam }
        // Main clips cut from another scene keep what they had.
        let looks = Dictionary(items.filter { $0.angle == true }.compactMap { x in x.source.map { ($0, x.look) } }) { a, _ in a }
        let mine = placed.filter { set.contains($0.segment.source) }
        items.removeAll { x in x.angle == true && mine.contains { x.at < $0.end - 1e-4 && x.end > $0.at + 1e-4 } }
        var made: [Item] = []
        for x in s where set.contains(x.cam) { for p in mine where p.segment.steady && p.segment.source != x.cam && !p.segment.off {
            let c = project.clip(x.cam)!, all = project.cameras(with: x.cam), shift = all.first { $0.clip == p.segment.source }!.offset - all.first { $0.clip == x.cam }!.offset
            let v = p.segment.speed, zero = p.segment.start + shift   // its footage time where the main clip begins
            let a = max(x.from, p.at, p.at - zero / v), b = min(x.to, p.end, p.at + (c.duration - zero) / v)
            let from = rate.snap(a), to = rate.snap(b); guard to - from > rate.frame / 2 else { continue }
            let start = max(0, zero + (from - p.at) * v)
            if let l = made.last, l.source == x.cam, l.speed == v, abs(l.end - from) < 1e-4, abs(l.start + l.length * v - start) < rate.frame / 2 { made[made.count - 1].length = to - l.at; continue }
            var n = Item(kind: .video, source: x.cam, start: start, at: from, length: to - from); n.speed = v; n.volumeDB = -60; n.angle = true
            if let q = looks[x.cam] { n.look = q } else { n.look.fit = .fill }
            made.append(n)
        } }
        made.forEach { place($0) }
        return true
    }
    /// How many times the camera changes.
    public var switches: Int { max(0, shots().count - 1) }
}
