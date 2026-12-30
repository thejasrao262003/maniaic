import Foundation

/// A sound effect MANIAIC makes itself.
public struct SoundEffect: Identifiable, Sendable {
    public enum Group: String, CaseIterable, Sendable { case whoosh = "Whooshes", impact = "Impacts", riser = "Risers and drops", click = "Clicks and alerts", fun = "Pops and fun", writing = "Typing and paper", camera = "Camera and tape", glitch = "Glitch and sci-fi", bell = "Bells and chimes", place = "Places" }
    public let id: String, title: String, group: Group, words: String
    let make: @Sendable (inout Dice) -> Stereo
    /// Where the sound hits, for lining it up with a cut: 0 for most, later for sounds that build up.
    public var lead: Double

    init(_ g: Group, _ title: String, _ words: String = "", lead: Double = 0, _ make: @escaping @Sendable (inout Dice) -> Stereo) {
        self.title = title; group = g; self.words = words; self.lead = lead; self.make = make
        id = title.lowercased().replacingOccurrences(of: "'", with: "").components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
    }
    func sound() -> Stereo { var d = Dice(id); return group == .place ? make(&d).finished(peak: 0.6, loud: 0.12, trim: false) : make(&d).finished() }

    public static var folder: URL { Library.support.appendingPathComponent("Sound library", isDirectory: true) }
    /// The sound as a file, made the first time it's asked for.
    public func file() throws -> URL {
        let u = Self.folder.appendingPathComponent("Effects 1/\(title).wav"); if FileManager.default.fileExists(atPath: u.path) { return u }
        try sound().write(to: u); return u
    }
    public static func named(_ s: String) -> SoundEffect? {
        let k = s.lowercased().trimmingCharacters(in: .whitespaces); return all.first { $0.id == k || $0.title.lowercased() == k }
    }
    public static let all: [SoundEffect] = whooshes + impacts + risers + clicks + fun + writing + camera + glitch + bells + places
}

private typealias S = Synth
private typealias FX = SoundEffect

/// Air rushing past: filtered noise that swells and moves.
private func rush(_ d: inout Dice, _ s: Double, peak: Double, _ f: (Double, Double, Double), q: Double = 1.6, sharp: Double = 2.2, pan: (Double, Double) = (0, 0), low: Double = 0.3) -> Stereo {
    let at = peak * s, c: Curve = { t in t < at ? f.0 * pow(f.1 / f.0, t / at) : f.1 * pow(f.2 / f.1, (t - at) / (s - at)) }; var o = Stereo(s)
    for side in [-0.5, 0.5] { o.add(S.shape(S.filter(S.noise(s, &d), .band, c, q: q), S.swell(at, s, sharp)), 1, pan: side) }
    if low > 0 { o.add(S.shape(S.filter(S.pink(s, &d), .low, { c($0) * 0.35 }), S.swell(at, s, sharp)), low * 3) }
    return pan == (0, 0) ? o : o.pan { t in pan.0 + (pan.1 - pan.0) * min(1, t / s) }
}
/// A low body that drops in pitch, like a drum or a heavy landing.
private func boom(_ s: Double, _ from: Double, _ to: Double, _ drop: Double, _ ring: Double) -> Wave { S.sine(s, { to + (from - to) * exp(-$0 / drop) }, S.fade(ring)) }
private func snap(_ d: inout Dice, _ s: Double, _ f: Double, _ ring: Double, q: Double = 0.8, _ p: S.Pass = .band) -> Wave { S.shape(S.filter(S.noise(s, &d), p, f, q: q), S.fade(ring, attack: 0.0006)) }
private func tone(_ hz: Double, _ s: Double, _ a: @escaping Curve, _ over: Double = 0.25) -> Wave { S.mix(S.sine(s, { _ in hz }, a), S.gain(S.sine(s, { _ in hz * 2 }, a), over)) }
private func bell(_ hz: Double, _ s: Double, _ ring: Double) -> Wave { S.struck(s, hz, [(1, 0.6, ring), (2.76, 0.35, ring * 0.55), (5.4, 0.22, ring * 0.3), (8.93, 0.1, ring * 0.16)]) }
private let metal: [(Double, Double, Double)] = [(1, 0.5, 0.9), (1.47, 0.42, 0.7), (2.09, 0.4, 0.62), (2.56, 0.35, 0.5), (3.39, 0.28, 0.42), (4.08, 0.25, 0.3), (5.21, 0.2, 0.22), (6.87, 0.16, 0.16)]

private let whooshes: [FX] = [
    FX(.whoosh, "Soft whoosh", "swoosh gentle move", lead: 0.28) { d in rush(&d, 0.6, peak: 0.47, (300, 1500, 500), sharp: 1.8) },
    FX(.whoosh, "Fast whoosh", "swoosh quick cut", lead: 0.15) { d in rush(&d, 0.32, peak: 0.47, (700, 3800, 1200), sharp: 2.4) },
    FX(.whoosh, "Deep whoosh", "swoosh big heavy", lead: 0.45) { d in var o = rush(&d, 1.0, peak: 0.45, (90, 650, 140), q: 1.1, low: 0.9); o.add(S.sine(1, S.slide(90, 42, 1), S.swell(0.45, 1)), 0.5); return o },
    FX(.whoosh, "Airy swish", "swoosh light thin", lead: 0.13) { d in rush(&d, 0.3, peak: 0.43, (3000, 8500, 5000), q: 1.2, low: 0) },
    FX(.whoosh, "Double swish", "swoosh two", lead: 0.13) { d in var o = rush(&d, 0.26, peak: 0.45, (1500, 6000, 2500), pan: (-0.7, 0.3), low: 0.1); o.add(rush(&d, 0.28, peak: 0.45, (1200, 4600, 1800), pan: (0.7, -0.3), low: 0.1), at: 0.19, 1.1); return o },
    FX(.whoosh, "Whip", "crack pan snap", lead: 0.22) { d in var o = rush(&d, 0.26, peak: 0.86, (500, 5200, 6000), sharp: 3, low: 0.1); o.add(snap(&d, 0.12, 4200, 0.012, q: 0.6), at: 0.22, 2.2); return o.room(0.5, 0.35) },
    FX(.whoosh, "Pass by", "swoosh left right car", lead: 0.4) { d in var o = rush(&d, 0.85, peak: 0.47, (260, 1700, 300), sharp: 2.6, low: 0.6); o.add(S.shape(S.filter(S.wave(.saw, 0.85, { 150 - 45 / (1 + exp(-($0 - 0.4) * 26)) }), .low, 900), S.swell(0.4, 0.85, 3)), 0.35); return o.pan { -0.9 + 1.8 / (1 + exp(-($0 - 0.4) * 14)) } },
    FX(.whoosh, "Long sweep", "swoosh slow transition", lead: 0.95) { d in rush(&d, 1.9, peak: 0.5, (150, 3200, 300), q: 1.4, sharp: 1.7, pan: (-0.6, 0.6)) },
    FX(.whoosh, "Suck in", "reverse whoosh pull", lead: 0.62) { d in var o = rush(&d, 0.65, peak: 0.96, (240, 4200, 5000), sharp: 2.8); o.add(S.sine(0.65, S.slide(60, 240, 0.65), S.swell(0.62, 0.65, 3)), 0.4); return o },
    FX(.whoosh, "Swipe", "page finger ui phone", lead: 0.08) { d in rush(&d, 0.17, peak: 0.45, (1800, 4200, 2400), q: 0.9, sharp: 1.5, low: 0.05) },
    FX(.whoosh, "Fire whoosh", "flame burst", lead: 0.25) { d in var o = Stereo(1.1); let flutter = S.filter(S.pink(1.1, &d), .low, 28); o.add(S.shape(S.filter(S.pink(1.1, &d), .low, S.slide(2600, 300, 1.1)), { t in S.swell(0.25, 1.1, 1.4)(t) * (1 + 3 * Double(flutter[min(flutter.count - 1, Int(t * S.rate))])) }), 2.4); return o.room(0.5, 0.2) },
    FX(.whoosh, "Sci-fi whoosh", "space laser future", lead: 0.35) { d in var o = rush(&d, 0.8, peak: 0.44, (400, 2600, 300), q: 3); for k in [1.0, 1.007, 1.5] { o.add(S.shape(S.filter(S.wave(.saw, 0.8, S.slide(520 * k, 90 * k, 0.8, 0.7)), .low, S.slide(3000, 400, 0.8)), S.swell(0.3, 0.8)), 0.18, pan: (k - 1.1) * 2) }; return o.room(1, 0.4) },
]

private let impacts: [FX] = [
    FX(.impact, "Deep boom", "hit bass cinematic") { d in var o = Stereo(boom(2.2, 110, 38, 0.06, 0.6)); o.add(snap(&d, 0.4, 260, 0.07, .low), 1.2); return o.room(2.4, 0.35, dark: 0.7) },
    FX(.impact, "Sub drop", "bass fall low") { d in Stereo(S.drive(S.sine(1.6, S.slide(120, 26, 1.5, 0.6), S.fade(0.8, attack: 0.01)), 1.6)) },
    FX(.impact, "Cinematic hit", "trailer impact epic") { d in var o = Stereo(S.drive(boom(2.5, 160, 44, 0.05, 0.5), 2.2)); o.add(S.struck(2.5, 180, metal), 0.18); o.add(snap(&d, 0.5, 1800, 0.05, q: 0.5), 0.7); return o.room(3, 0.5, dark: 0.5) },
    FX(.impact, "Punch", "hit fight smack") { d in var o = Stereo(S.drive(boom(0.3, 210, 62, 0.018, 0.06), 3)); o.add(snap(&d, 0.15, 1300, 0.022, q: 0.6), 1.5); return o.room(0.25, 0.2) },
    FX(.impact, "Metal hit", "clang pipe steel") { d in var o = Stereo(S.struck(2, 340, metal)); o.add(snap(&d, 0.06, 5000, 0.006), 0.8); return o.room(1.2, 0.35, dark: 0.2) },
    FX(.impact, "Door slam", "close bang") { d in var o = Stereo(boom(0.8, 130, 70, 0.03, 0.12)); o.add(S.struck(0.6, 140, [(1, 0.7, 0.09), (2.3, 0.5, 0.06), (3.9, 0.35, 0.04)]), 1); o.add(snap(&d, 0.2, 900, 0.03, q: 0.5), 1.3); o.add(snap(&d, 0.1, 2600, 0.01), at: 0.045, 0.7); return o.room(0.9, 0.5, dark: 0.6) },
    FX(.impact, "Thud", "drop soft floor") { d in var o = Stereo(boom(0.4, 120, 55, 0.02, 0.08)); o.add(snap(&d, 0.15, 420, 0.03, .low), 1.1); return o },
    FX(.impact, "Glass break", "smash window shatter") { d in
        var o = Stereo(1.6); o.add(snap(&d, 0.2, 5200, 0.025, q: 0.4), 1.8)
        for _ in 0..<46 { let t = pow(d.unit(), 2.2) * 1.1, f = d.within(2400...9500); o.add(S.struck(0.4, f, [(1, 1, d.within(0.02...0.14)), (1.58, 0.6, 0.04), (2.31, 0.4, 0.03)]), at: t, d.within(0.08...0.4) * exp(-t), pan: d.within(-0.8...0.8)) }
        return o.room(0.6, 0.25, dark: 0.1) },
    FX(.impact, "Stomp", "foot step heavy") { d in var o = Stereo(boom(0.5, 95, 46, 0.025, 0.1)); o.add(snap(&d, 0.2, 700, 0.025, q: 0.5), 0.8); for _ in 0..<14 { o.add(snap(&d, 0.04, d.within(1800...5000), 0.005), at: d.within(0.02...0.16), 0.25) }; return o.room(0.5, 0.25) },
    FX(.impact, "Trailer braam", "horn inception brass") { d in
        var o = Stereo(3); for k in [0.5, 1, 1.004, 1.5, 2, 2.01] { o.add(S.shape(S.filter(S.wave(.saw, 3, { _ in 55 * k }, phase: d.unit()), .low, { 260 + 2600 * exp(-pow(($0 - 0.18) / 0.55, 2)) }, q: 1.2), { min(1, $0 / 0.06) * exp(-$0 / 1.1) }), 0.4, pan: (d.unit() - 0.5)) }
        o.add(boom(1.5, 120, 38, 0.05, 0.6), 1.4); return o.each { S.drive($0, 1.8) }.room(3.2, 0.5, dark: 0.5) },
    FX(.impact, "Big drum", "taiko hit war") { d in var o = Stereo(boom(1.6, 125, 64, 0.03, 0.4)); o.add(S.struck(1, 66, [(1.59, 0.5, 0.25), (2.14, 0.35, 0.18), (2.65, 0.25, 0.12)]), 0.7); o.add(snap(&d, 0.1, 1500, 0.012, q: 0.5), 0.9); return o.room(1.6, 0.45, dark: 0.5) },
    FX(.impact, "Explosion", "blast bomb") { d in var o = Stereo(2.8); for p in [-0.6, 0.6] { o.add(S.shape(S.filter(S.pink(2.8, &d), .low, S.slide(3800, 90, 2.4, 0.45)), S.fade(0.75, attack: 0.006)), 3, pan: p) }; o.add(boom(2, 90, 30, 0.12, 0.7), 1.2); return o.each { S.drive($0, 2.4) }.room(2.2, 0.35, dark: 0.6) },
]

private let risers: [FX] = [
    FX(.riser, "Short riser", "build up tension", lead: 1) { d in var o = rush(&d, 1.05, peak: 0.95, (300, 6500, 7000), sharp: 1.8); o.add(S.shape(S.wave(.saw, 1.05, S.slide(180, 720, 1)), S.swell(1, 1.05, 2)), 0.12); return o },
    FX(.riser, "Long riser", "build up tension", lead: 3) { d in var o = rush(&d, 3.1, peak: 0.97, (180, 7500, 8000), sharp: 2.6); for k in [1.0, 1.006, 1.5] { o.add(S.shape(S.filter(S.wave(.saw, 3.1, S.slide(110 * k, 880 * k, 3), phase: d.unit()), .low, S.slide(500, 7000, 3)), S.swell(3, 3.1, 2.4)), 0.14, pan: (k - 1.2) * 2) }; return o.room(1.4, 0.3) },
    FX(.riser, "Heartbeat riser", "tension pulse", lead: 3) { d in var o = Stereo(3.3), t = 0.0, gap = 0.62; while t < 3 { let g = 0.35 + 0.65 * t / 3; o.add(boom(0.3, 85, 44, 0.03, 0.08), at: t, g); o.add(boom(0.3, 72, 40, 0.03, 0.06), at: t + 0.16 * gap / 0.6, g * 0.7); t += gap; gap *= 0.86 }; return o.room(0.8, 0.3, dark: 0.7) },
    FX(.riser, "Strings riser", "violin horror tension", lead: 2.6) { d in var o = Stereo(2.7); for k in 0..<10 { let f = 260 * pow(2, Double(k) * 0.21), v = d.within(4.5...6.5), p = d.unit() * 6; o.add(S.shape(S.filter(S.wave(.saw, 2.7, { t in f * pow(2, t / 2.6) * (1 + 0.006 * sin(v * 6.28 * t + p)) }, phase: d.unit()), .low, S.slide(900, 6500, 2.6)), S.swell(2.6, 2.7, 1.6)), 0.12, pan: d.within(-0.8...0.8)) }; return o.room(1.6, 0.5) },
    FX(.riser, "Reverse cymbal", "swell crash", lead: 1.75) { d in var o = Stereo(1.8); for p in [-0.6, 0.6] { o.add(S.shape(S.filter(S.noise(1.8, &d), .high, 3800), S.fade(0.55, attack: 0.001)), 0.7, pan: p) }; o.add(S.struck(1.8, 2100, metal), 0.2); return o.backwards },
    FX(.riser, "Snare roll", "drum build", lead: 2) { d in var o = Stereo(2.2), t = 0.0, gap = 0.125; while t < 1.98 { let g = 0.25 + 0.75 * pow(t / 2, 1.5); o.add(snap(&d, 0.16, 2600, 0.045, q: 0.4), at: t, g); o.add(boom(0.12, 240, 180, 0.02, 0.04), at: t, g * 0.7); t += gap; if t > 1 { gap = 0.0625 }; if t > 1.6 { gap = 0.036 } }; return o.room(0.5, 0.2) },
    FX(.riser, "Down sweep", "fall drop") { d in var o = rush(&d, 1.6, peak: 0.02, (7000, 7500, 160), sharp: 1.2); o.add(S.shape(S.wave(.saw, 1.6, S.slide(900, 60, 1.6)), S.fade(0.6)), 0.14); return o.room(1.2, 0.35) },
    FX(.riser, "Power up", "charge start machine") { d in var o = Stereo(1.4); for k in [1.0, 1.5, 2.01] { o.add(S.shape(S.filter(S.wave(.saw, 1.4, S.slide(70 * k, 420 * k, 1.1, 0.7)), .low, S.slide(300, 5000, 1.1)), { min(1, $0 / 0.2) * ($0 > 1.1 ? max(0, 1 - ($0 - 1.1) / 0.3) : 1) }), 0.25) }; o.add(tone(840, 0.3, S.fade(0.12)), at: 1.05, 0.5); return o.room(0.8, 0.25) },
    FX(.riser, "Power down", "stop off machine") { d in var o = Stereo(1.5); for k in [1.0, 1.5, 2.01] { o.add(S.shape(S.filter(S.wave(.saw, 1.5, S.slide(420 * k, 34 * k, 1.4, 0.8)), .low, S.slide(5000, 200, 1.4)), S.hold(1.5, release: 0.5)), 0.25) }; return o.room(0.8, 0.25) },
    FX(.riser, "Ticking build", "clock tension", lead: 3) { d in var o = Stereo(3.1), t = 0.0, gap = 0.4, k = 0; while t < 2.98 { o.add(S.struck(0.08, k % 2 == 0 ? 2300 : 1900, [(1, 1, 0.012), (2.4, 0.5, 0.006)]), at: t, 0.4 + 0.6 * t / 3); t += gap; gap = max(0.06, gap * 0.88); k += 1 }; o.add(S.shape(S.filter(S.pink(3, &d), .low, S.slide(120, 900, 3)), S.swell(2.95, 3, 2)), 0.9); return o.room(0.7, 0.3) },
]

private let clicks: [FX] = [
    FX(.click, "Click", "button tap ui") { d in Stereo(S.mix(S.struck(0.06, 2100, [(1, 1, 0.005), (2.7, 0.6, 0.003)]), snap(&d, 0.03, 5200, 0.0016))) },
    FX(.click, "Soft click", "button tap ui") { d in Stereo(S.mix(S.struck(0.07, 900, [(1, 1, 0.008), (2.1, 0.3, 0.004)]), S.gain(snap(&d, 0.02, 2400, 0.002), 0.4))) },
    FX(.click, "Mouse click", "computer press") { d in var o = Stereo(0.14); for (t, g, f) in [(0.0, 1.0, 3100.0), (0.075, 0.6, 3700.0)] { o.add(S.struck(0.04, f, [(1, 0.7, 0.0025), (1.9, 0.5, 0.0016)]), at: t, g); o.add(snap(&d, 0.02, 6200, 0.0012), at: t, g) }; return o },
    FX(.click, "Switch", "light flick lever") { d in var o = Stereo(S.struck(0.1, 1300, [(1, 1, 0.008), (1.83, 0.7, 0.005), (3.7, 0.4, 0.003)])); o.add(snap(&d, 0.03, 3400, 0.003), 1.2); o.add(S.struck(0.05, 520, [(1, 0.8, 0.012)]), 0.8); return o },
    FX(.click, "Toggle on", "switch enable") { d in var o = Stereo(tone(660, 0.08, S.fade(0.025))); o.add(tone(990, 0.16, S.fade(0.045)), at: 0.06); return o },
    FX(.click, "Toggle off", "switch disable") { d in var o = Stereo(tone(880, 0.08, S.fade(0.025))); o.add(tone(587, 0.16, S.fade(0.045)), at: 0.06); return o },
    FX(.click, "Tick", "clock small") { d in Stereo(S.struck(0.05, 3300, [(1, 1, 0.006), (1.6, 0.4, 0.003)])) },
    FX(.click, "Beep", "tone electronic") { d in Stereo(tone(1000, 0.18, S.hold(0.18, attack: 0.004, release: 0.02), 0.08)) },
    FX(.click, "Confirm", "success done correct ui") { d in var o = Stereo(tone(784, 0.2, S.fade(0.07))); o.add(tone(1175, 0.45, S.fade(0.14)), at: 0.1); return o.room(0.7, 0.2) },
    FX(.click, "Success", "win done complete achievement") { d in var o = Stereo(1); for (i, n) in [72.0, 76, 79, 84].enumerated() { o.add(tone(S.note(n), 0.8, S.fade(i == 3 ? 0.3 : 0.12), 0.35), at: Double(i) * 0.085, 0.7) }; return o.room(1, 0.25) },
    FX(.click, "Error", "wrong fail no") { d in var o = Stereo(0.5); for t in [0.0, 0.17] { o.add(S.shape(S.filter(S.mix(S.wave(.square, 0.14, { _ in 196 }), S.wave(.square, 0.14, { _ in 185 })), .low, 1800), S.hold(0.14, attack: 0.003, release: 0.03)), at: t, 0.5) }; return o },
    FX(.click, "Wrong buzzer", "quiz fail no game show") { d in Stereo(S.shape(S.filter(S.mix(S.wave(.saw, 0.8, { _ in 98 }), S.wave(.square, 0.8, { _ in 103.5 })), .low, 2400), S.hold(0.8, attack: 0.005, release: 0.06))) },
    FX(.click, "Notification", "alert phone message") { d in var o = Stereo(bell(1318, 0.9, 0.22)); o.add(bell(1760, 1.1, 0.32), at: 0.12); return o.room(0.9, 0.25) },
    FX(.click, "Message sent", "send chat phone") { d in var o = Stereo(S.sine(0.2, S.slide(420, 1250, 0.13, 0.7), S.swell(0.07, 0.17, 1))); o.add(rush(&d, 0.25, peak: 0.4, (1200, 4200, 5200), low: 0), 0.35); return o },
    FX(.click, "Message received", "chat phone pop") { d in var o = Stereo(S.sine(0.12, S.slide(520, 760, 0.05), S.fade(0.03))); o.add(S.sine(0.25, S.slide(820, 1050, 0.06), S.fade(0.07)), at: 0.085); return o.room(0.4, 0.15) },
    FX(.click, "Countdown beep", "timer 3 2 1") { d in var o = Stereo(4); for k in 0..<3 { o.add(tone(880, 0.12, S.hold(0.12, attack: 0.003, release: 0.02), 0.1), at: Double(k)) }; o.add(tone(1760, 0.6, S.hold(0.6, attack: 0.003, release: 0.08), 0.1), at: 3); return o },
]

private let fun: [FX] = [
    FX(.fun, "Pop", "bubble appear title") { d in Stereo(S.sine(0.12, S.slide(340, 980, 0.045), S.fade(0.022))) },
    FX(.fun, "Small pop", "bubble appear") { d in Stereo(S.sine(0.08, S.slide(700, 1700, 0.03), S.fade(0.012))) },
    FX(.fun, "Bubbles", "water underwater") { d in var o = Stereo(1.2); for _ in 0..<13 { let f = d.within(350...1100), l = d.within(0.04...0.09); o.add(S.sine(0.14, S.slide(f, f * 2, l), S.fade(l * 0.6)), at: d.within(0...1), d.within(0.3...1), pan: d.within(-0.5...0.5)) }; return o.room(0.5, 0.2) },
    FX(.fun, "Cork pop", "champagne bottle open") { d in var o = Stereo(S.sine(0.15, S.slide(240, 620, 0.03), S.fade(0.03))); o.add(snap(&d, 0.08, 1900, 0.008, q: 0.6), 1.2); o.add(S.shape(S.filter(S.noise(0.9, &d), .high, 5000), { $0 < 0.05 ? 0 : 0.1 * exp(-$0 / 0.3) }), 1); return o.room(0.5, 0.25) },
    FX(.fun, "Boing", "spring bounce cartoon") { d in Stereo(S.filter(S.shape(S.wave(.triangle, 0.9, { t in 150 * (1 + 0.45 * exp(-t / 0.35) * sin(2 * .pi * (9 + 16 * t) * t)) }), S.fade(0.3)), .low, 2800)) },
    FX(.fun, "Slide up", "whistle cartoon rise") { d in Stereo(S.sine(0.7, { t in S.slide(420, 1900, 0.65)(t) * (1 + 0.012 * sin(38 * t)) }, S.hold(0.68, attack: 0.03, release: 0.06))).room(0.4, 0.15) },
    FX(.fun, "Slide down", "whistle cartoon fall") { d in Stereo(S.sine(0.9, { t in S.slide(1900, 320, 0.85)(t) * (1 + 0.012 * sin(38 * t)) }, S.hold(0.88, attack: 0.03, release: 0.1))).room(0.4, 0.15) },
    FX(.fun, "Squeak", "toy rubber duck") { d in Stereo(S.shape(S.filter(S.wave(.square, 0.32, { t in 900 + 700 * sin(.pi * min(1, t / 0.3)) + 25 * sin(260 * t) }, width: 0.3), .band, 2100, q: 1.6), S.swell(0.08, 0.3, 0.7))) },
    FX(.fun, "Coin", "game money collect") { d in var o = Stereo(S.shape(S.wave(.square, 0.08, { _ in 988 }), S.hold(0.08, attack: 0.002, release: 0.01))); o.add(S.shape(S.wave(.square, 0.5, { _ in 1319 }), S.fade(0.16)), at: 0.075); return o.each { S.filter($0, .low, 6500) } },
    FX(.fun, "Level up", "game win retro") { d in var o = Stereo(1); for (i, n) in [67.0, 71, 74, 79, 83, 86].enumerated() { o.add(S.shape(S.wave(.square, 0.4, { _ in S.note(n) }, width: 0.25), S.fade(i == 5 ? 0.18 : 0.06)), at: Double(i) * 0.065, 0.6) }; return o.each { S.filter($0, .low, 6500) } },
    FX(.fun, "Game over", "lose fail retro") { d in var o = Stereo(1.4); for (i, n) in [72.0, 67, 64, 60].enumerated() { o.add(S.shape(S.wave(.square, 0.5, { t in S.note(n) * (i == 3 ? 1 - 0.1 * t : 1) }, width: 0.25), S.fade(i == 3 ? 0.35 : 0.12)), at: Double(i) * 0.22, 0.6) }; return o.each { S.filter($0, .low, 5000) } },
    FX(.fun, "Sad trombone", "fail wah wah lose") { d in
        var o = Stereo(3); for (i, n) in [58.0, 57, 56, 55].enumerated() { let last = i == 3, s = last ? 1.4 : 0.42; let w = S.wave(.saw, s, { t in S.note(n) * (1 + (last ? 0.02 : 0.006) * sin(2 * .pi * 5.5 * t)) * (last ? 1 - 0.03 * t : 1) }); o.add(S.shape(S.filter(w, .low, { t in 420 + 1500 * abs(sin(.pi * min(1, t / s))) }, q: 1.8), S.hold(s, attack: 0.04, release: last ? 0.5 : 0.08)), at: Double(i) * 0.46, 0.7) }
        return o.room(0.8, 0.25) },
    FX(.fun, "Ta-da", "reveal fanfare win") { d in
        var o = Stereo(2); for (t, s) in [(0.0, 0.14), (0.2, 1.5)] { for n in [60.0, 64, 67, 72, 76] { for k in [0.997, 1.003] { o.add(S.shape(S.filter(S.wave(.saw, s, { _ in S.note(n) * k }, phase: d.unit()), .low, { 700 + 3800 * exp(-$0 / 0.4) }), { min(1, $0 / 0.015) * exp(-$0 / 0.7) * min(1, max(0, (s - $0) / 0.05)) }), at: t, 0.17, pan: (n - 67) / 14) } } }
        o.add(S.shape(S.filter(S.noise(1.4, &d), .high, 5500), S.fade(0.4)), at: 0.2, 0.28); return o.room(1.4, 0.35) },
    FX(.fun, "Record scratch", "stop dj vinyl freeze") { d in
        let s = 0.62, f: Curve = { t in 200 + 1500 * abs(sin(2 * .pi * 2.6 * t)) * (1 - t * 0.7) }; var o = Stereo(S.shape(S.filter(S.noise(s, &d), .band, { f($0) * 1.6 }, q: 3), S.hold(s, attack: 0.004, release: 0.06))); o.add(S.shape(S.filter(S.wave(.saw, s, f), .band, { f($0) * 2 }, q: 2), S.hold(s, attack: 0.004, release: 0.06)), 0.7); return o },
    FX(.fun, "Ba dum tss", "joke drum rimshot") { d in
        var o = Stereo(1.8); o.add(boom(0.3, 190, 120, 0.03, 0.09), at: 0); o.add(snap(&d, 0.15, 2400, 0.035, q: 0.5), at: 0, 0.7); o.add(boom(0.3, 150, 88, 0.03, 0.11), at: 0.17); o.add(boom(0.3, 120, 50, 0.03, 0.1), at: 0.42)
        for p in [-0.5, 0.5] { o.add(S.shape(S.filter(S.noise(1.3, &d), .high, 5200), S.fade(0.32)), at: 0.42, 0.55, pan: p) }; o.add(S.struck(1.2, 3100, metal), at: 0.42, 0.12); return o.room(0.6, 0.25) },
    FX(.fun, "Cash register", "money sale ka-ching") { d in var o = Stereo(1.4); o.add(snap(&d, 0.06, 2600, 0.008), 1.2); o.add(S.struck(0.2, 640, [(1, 0.7, 0.03), (2.4, 0.5, 0.02)]), at: 0.06, 0.8); for t in [0.14, 0.2] { o.add(bell(2350, 1.1, 0.4), at: t, 0.7) }; for _ in 0..<9 { o.add(S.struck(0.1, d.within(3000...6500), [(1, 1, 0.02), (1.7, 0.6, 0.012)]), at: d.within(0.2...0.5), 0.2) }; return o.room(0.5, 0.2) },
]

private func key(_ d: inout Dice, _ low: Double = 1) -> Wave { S.mix(S.mix(snap(&d, 0.05, d.within(2300...3400) * low, 0.005, q: 1), S.gain(S.struck(0.06, d.within(300...390) * low, [(1, 0.8, 0.012), (2.6, 0.4, 0.006)]), 0.7)), S.gain(snap(&d, 0.02, 6000, 0.001), 0.6)) }

private let writing: [FX] = [
    FX(.writing, "Key press", "keyboard type") { d in var o = Stereo(key(&d)); o.add(key(&d, 1.2), at: 0.08, 0.35); return o },
    FX(.writing, "Typing", "keyboard fast text", lead: 0) { d in var o = Stereo(2.2), t = 0.0; while t < 2.05 { o.add(key(&d, d.chance(0.15) ? 0.75 : 1), at: t, d.within(0.55...1), pan: d.within(-0.3...0.3)); t += d.chance(0.12) ? d.within(0.18...0.28) : d.within(0.065...0.13) }; return o.room(0.25, 0.12) },
    FX(.writing, "Typewriter key", "old retro letter") { d in var o = Stereo(S.struck(0.2, 780, [(1, 0.7, 0.02), (2.3, 0.6, 0.014), (4.1, 0.5, 0.01), (6.3, 0.3, 0.007)])); o.add(snap(&d, 0.05, 3200, 0.005, q: 0.6), 1.5); return o.room(0.3, 0.15) },
    FX(.writing, "Typewriter", "old retro text") { d in var o = Stereo(2.4), t = 0.0; while t < 1.8 { o.add(S.struck(0.12, d.within(700...860), [(1, 0.7, 0.018), (2.3, 0.6, 0.012), (4.1, 0.5, 0.009)]), at: t, d.within(0.6...1)); o.add(snap(&d, 0.04, 3200, 0.004, q: 0.6), at: t, 1.2); t += d.within(0.09...0.19) }; o.add(bell(2100, 0.8, 0.25), at: 1.85, 0.5); return o.room(0.3, 0.15) },
    FX(.writing, "Pencil", "write draw sketch") { d in var o = Stereo(1.4), t = 0.0; while t < 1.25 { let l = d.within(0.06...0.16), f = d.within(3200...5200); o.add(S.shape(S.filter(S.noise(l, &d), .band, { f * (1 + 0.3 * sin($0 * 40)) }, q: 1.4), S.swell(l * 0.4, l, 0.8)), at: t, d.within(0.4...1)); t += l + d.within(0.01...0.07) }; return o },
    FX(.writing, "Marker", "highlight underline draw") { d in var o = Stereo(S.shape(S.filter(S.noise(0.42, &d), .band, S.slide(1700, 2700, 0.4), q: 2.2), S.swell(0.14, 0.42, 0.7))); o.add(S.sine(0.42, { 1500 + 240 * sin($0 * 14) + 60 * sin($0 * 170) }, S.swell(0.2, 0.42, 1.5)), 0.09); return o },
    FX(.writing, "Page turn", "book paper flip", lead: 0.18) { d in var o = rush(&d, 0.5, peak: 0.4, (900, 3600, 2200), q: 0.7, sharp: 1.3, pan: (0.5, -0.5), low: 0.1); for _ in 0..<12 { o.add(snap(&d, 0.03, d.within(2000...6000), 0.004), at: d.within(0.05...0.42), d.within(0.1...0.35)) }; return o },
    FX(.writing, "Paper crumple", "ball trash") { d in var o = Stereo(1.1); for _ in 0..<130 { let t = d.within(0...1); o.add(snap(&d, 0.04, d.within(1400...7000), d.within(0.002...0.009)), at: t, d.within(0.1...0.8) * sin(.pi * min(1, t + 0.1)), pan: d.within(-0.4...0.4)) }; return o },
]

private let camera: [FX] = [
    FX(.camera, "Camera shutter", "photo snap picture") { d in var o = Stereo(0.3); for (t, g, f) in [(0.0, 1.0, 2400.0), (0.012, 0.6, 1300.0), (0.085, 0.9, 1900.0), (0.1, 0.5, 3000.0)] { o.add(snap(&d, 0.05, f, 0.007, q: 0.8), at: t, g); o.add(S.struck(0.05, f * 0.6, [(1, 0.5, 0.007), (2.7, 0.3, 0.004)]), at: t, g * 0.6) }; return o.room(0.2, 0.12) },
    FX(.camera, "Burst of photos", "shutter paparazzi fast") { d in var o = Stereo(1.1), t = 0.0; while t < 0.95 { o.add(snap(&d, 0.04, 2300, 0.006, q: 0.8), at: t, 1); o.add(snap(&d, 0.03, 3300, 0.004, q: 0.8), at: t + 0.045, 0.7); t += 0.11 }; return o.room(0.25, 0.15) },
    FX(.camera, "Flash", "photo light pop", lead: 0) { d in var o = Stereo(snap(&d, 0.08, 1800, 0.01, q: 0.5)); o.add(S.sine(1.3, S.slide(5200, 9800, 1.3, 0.6), { 0.12 * min(1, $0 / 0.05) * exp(-$0 / 0.7) }), 1); return o },
    FX(.camera, "Focus beep", "autofocus camera") { d in var o = Stereo(0.25); for t in [0.0, 0.1] { o.add(tone(2850, 0.055, S.hold(0.055, attack: 0.002, release: 0.008), 0), at: t, 0.6) }; return o },
    FX(.camera, "Film projector", "old movie reel cinema") { d in var o = Stereo(3), t = 0.0; while t < 2.95 { o.add(snap(&d, 0.03, 1500 + d.within(-150...150), 0.006), at: t, d.within(0.7...1)); o.add(snap(&d, 0.02, 3800, 0.002), at: t + 0.02, 0.4); t += 1 / 18.0 }; o.add(S.filter(S.pink(3, &d), .low, 500), 0.5); return o },
    FX(.camera, "Tape stop", "slow down vinyl end") { d in var o = Stereo(1.1); for n in [48.0, 55, 60, 64, 67] { o.add(S.shape(S.filter(S.wave(.saw, 1.1, { t in S.note(n) * max(0.02, pow(1 - min(1, t / 1.05), 1.6)) }), .low, S.slide(3800, 160, 1)), S.hold(1.08, release: 0.2)), 0.18, pan: (n - 58) / 20) }; return o },
    FX(.camera, "Tape rewind", "vhs back fast") { d in var o = Stereo(1.3); let f: Curve = { t in 700 + 1700 * min(1, t / 0.9) + 90 * sin(t * 130) }; o.add(S.shape(S.wave(.saw, 1.3, { t in f(t) * (1 + 0.5 * (sin(t * 83) > 0.2 ? 1 : 0)) }), S.hold(1.28, attack: 0.05)), 0.12); o.add(S.shape(S.filter(S.noise(1.3, &d), .band, { f($0) * 1.6 }, q: 1.5), S.hold(1.28, attack: 0.05)), 0.8); o.add(snap(&d, 0.05, 1500, 0.008), at: 1.26, 1.4); return o },
    FX(.camera, "Cassette in", "tape insert click") { d in var o = Stereo(0.55); o.add(S.shape(S.filter(S.noise(0.2, &d), .band, 1300, q: 1), S.swell(0.12, 0.2, 1)), 0.5); for (t, g, f) in [(0.2, 1.0, 520.0), (0.235, 0.7, 950.0), (0.38, 0.9, 700.0)] { o.add(S.struck(0.12, f, [(1, 1, 0.018), (2.2, 0.6, 0.012), (3.9, 0.4, 0.007)]), at: t, g); o.add(snap(&d, 0.04, f * 3.4, 0.005), at: t, g) }; return o.room(0.25, 0.15) },
]

private let glitch: [FX] = [
    FX(.glitch, "Glitch", "digital error broken") { d in var o = Stereo(0.45), t = 0.0; while t < 0.42 { let l = d.within(0.012...0.05), f = d.pick([110.0, 220, 440, 1760, 3520]) * d.within(0.9...1.1); let w = d.chance(0.45) ? S.noise(l, &d) : S.wave(.square, l, { _ in f }); o.add(S.crush(w, bits: d.within(2...5), every: d.pick([2, 6, 14])), at: t, d.within(0.3...1), pan: d.within(-0.9...0.9)); t += l + (d.chance(0.3) ? d.within(0.01...0.05) : 0) }; return o },
    FX(.glitch, "Stutter", "digital repeat broken") { d in var o = Stereo(0.6); var g = S.crush(S.shape(S.wave(.saw, 0.05, { 420 - 3000 * $0 }), S.hold(0.05, attack: 0.001, release: 0.004)), bits: 5, every: 4); for k in 0..<10 { o.add(g, at: Double(k) * 0.055, 1 - Double(k) * 0.05, pan: k % 2 == 0 ? -0.6 : 0.6); if k == 5 { g = S.crush(g, bits: 3, every: 12) } }; return o },
    FX(.glitch, "Static", "tv noise signal lost") { d in var o = Stereo(0.8); for p in [-0.7, 0.7] { o.add(S.shape(S.crush(S.noise(0.8, &d), bits: 4, every: 3), { t in S.hold(0.79, attack: 0.002)(t) * (0.7 + 0.3 * sin(t * 377)) }), 0.6, pan: p) }; return o },
    FX(.glitch, "Radio tuning", "signal search old") { d in var o = Stereo(1.8); o.add(S.shape(S.filter(S.noise(1.8, &d), .band, { 1700 + 900 * sin($0 * 5) }, q: 1.2), S.hold(1.78, attack: 0.04)), 0.7); o.add(S.sine(1.8, { t in 500 + 1900 * abs(sin(t * 3.1)) }, { t in 0.35 * pow(abs(sin(t * 4.4)), 6) }), 1); return o },
    FX(.glitch, "Digital blip", "computer data ui") { d in var o = Stereo(0.2); for (i, f) in [1568.0, 2093, 3136].enumerated() { o.add(S.shape(S.wave(.square, 0.03, { _ in f }), S.hold(0.03, attack: 0.001, release: 0.004)), at: Double(i) * 0.036, 0.4) }; return o },
    FX(.glitch, "Data stream", "computer loading hacker") { d in var o = Stereo(1.6), t = 0.0; while t < 1.55 { let f = d.pick([1047.0, 1319, 1568, 2093, 2637, 3136]); o.add(S.shape(S.wave(.square, 0.026, { _ in f }), S.hold(0.026, attack: 0.001, release: 0.004)), at: t, d.within(0.2...0.5), pan: d.within(-0.7...0.7)); t += d.pick([0.03, 0.03, 0.045, 0.06]) }; return o.room(0.4, 0.15) },
    FX(.glitch, "Laser", "shoot zap sci-fi") { d in Stereo(S.drive(S.shape(S.wave(.saw, 0.35, S.slide(3800, 130, 0.3, 0.6)), S.fade(0.1)), 1.5)).room(0.6, 0.25) },
    FX(.glitch, "Scanner", "computer search sci-fi") { d in var o = Stereo(1.4); o.add(S.shape(S.filter(S.wave(.saw, 1.4, { 110 + 6 * sin($0 * 40) }), .band, { 500 + 2600 * abs(sin(.pi * $0 / 1.4)) }, q: 5), S.hold(1.38, attack: 0.08, release: 0.2)), 0.8); for k in 0..<7 { o.add(tone(2400, 0.03, S.fade(0.01), 0), at: Double(k) * 0.2, 0.2) }; return o.pan { sin($0 * 4.5) * 0.7 }.room(0.8, 0.3) },
    FX(.glitch, "Hologram", "future open interface", lead: 0) { d in var o = Stereo(1.1); for (i, n) in [81.0, 88, 93, 100].enumerated() { o.add(S.shape(S.sine(0.9, { t in S.note(n) * (1 + 0.01 * sin(t * 90)) }), S.fade(0.25, attack: 0.03)), at: Double(i) * 0.05, 0.3, pan: Double(i) * 0.4 - 0.6) }; o.add(rush(&d, 0.6, peak: 0.3, (2000, 6500, 3000), q: 4, low: 0), 0.4); return o.room(1.3, 0.45) },
    FX(.glitch, "Electric spark", "shock zap electricity") { d in var o = Stereo(0.7), t = 0.0; while t < 0.6 { o.add(snap(&d, 0.03, d.within(2500...8000), d.within(0.002...0.008), q: 0.5), at: t, d.within(0.3...1.2), pan: d.within(-0.4...0.4)); t += d.within(0.008...0.05) }; o.add(S.shape(S.filter(S.wave(.square, 0.65, { _ in 100 }), .high, 1800), { 0.4 * (sin($0 * 70) > 0 ? 1 : 0.3) * S.hold(0.62)($0) }), 1); return o },
]

private let bells: [FX] = [
    FX(.bell, "Ding", "idea bell correct") { d in Stereo(bell(1760, 1.6, 0.5)).room(0.9, 0.2) },
    FX(.bell, "Desk bell", "service hotel reception") { d in var o = Stereo(S.struck(2.2, 2490, [(1, 0.8, 0.8), (1.003, 0.5, 0.9), (2.62, 0.3, 0.3), (4.9, 0.15, 0.12)])); o.add(snap(&d, 0.02, 5000, 0.002), 0.6); return o.room(0.6, 0.15) },
    FX(.bell, "Chime up", "notify magic positive") { d in var o = Stereo(1.8); for (i, n) in [72.0, 76, 79, 84, 88].enumerated() { o.add(bell(S.note(n), 1.4, 0.45), at: Double(i) * 0.075, 0.6, pan: Double(i) * 0.25 - 0.5) }; return o.room(1.6, 0.35) },
    FX(.bell, "Chime down", "notify close negative") { d in var o = Stereo(1.8); for (i, n) in [88.0, 84, 79, 76, 72].enumerated() { o.add(bell(S.note(n), 1.4, 0.45), at: Double(i) * 0.075, 0.6, pan: 0.5 - Double(i) * 0.25) }; return o.room(1.6, 0.35) },
    FX(.bell, "Sparkle", "magic shine glitter star") { d in var o = Stereo(1.4); for _ in 0..<26 { let t = d.within(0...0.9); o.add(S.struck(0.5, S.note(d.pick([96.0, 98, 100, 103, 105, 108, 110])), [(1, 1, 0.12), (2.7, 0.3, 0.04)]), at: t, d.within(0.1...0.5), pan: d.within(-0.9...0.9)) }; return o.room(1.6, 0.45, dark: 0.1) },
    FX(.bell, "Magic wand", "fairy spell reveal") { d in var o = Stereo(1.6); for k in 0..<28 { o.add(S.struck(0.6, S.note(72 + Double([0, 2, 4, 7, 9][k % 5] + 12 * (k / 5)) * 0.75), [(1, 1, 0.16), (2.7, 0.25, 0.05)]), at: Double(k) * 0.028, 0.4, pan: Double(k) / 14 - 1) }; o.add(rush(&d, 0.9, peak: 0.7, (2500, 9000, 9500), low: 0), 0.25); return o.room(1.8, 0.4, dark: 0.1) },
    FX(.bell, "Wind chimes", "garden calm breeze") { d in var o = Stereo(3.4); for _ in 0..<17 { o.add(S.struck(1.8, S.note(d.pick([84.0, 86, 88, 91, 93, 96])), [(1, 0.8, 0.6), (2.76, 0.4, 0.25), (5.4, 0.15, 0.1)]), at: d.within(0...1.7), d.within(0.15...0.6), pan: d.within(-0.9...0.9)) }; return o.room(1.8, 0.35, dark: 0.2) },
    FX(.bell, "Gong", "china big metal") { d in var o = Stereo(4.5); o.add(S.struck(4.5, 92, [(1, 0.7, 2), (1.52, 0.6, 1.8), (2.05, 0.5, 1.5), (2.71, 0.5, 1.2), (3.3, 0.4, 1), (4.17, 0.35, 0.8), (5.43, 0.3, 0.6), (6.8, 0.25, 0.45), (8.9, 0.2, 0.3)]), 1); o.add(S.shape(S.filter(S.noise(3, &d), .band, 1900, q: 0.6), S.swell(0.3, 3, 1.6)), 0.25); return o.room(2.5, 0.35) },
    FX(.bell, "Triangle", "small bright orchestra") { d in Stereo(S.struck(2.4, 2850, [(1, 0.5, 0.8), (1.62, 0.5, 0.7), (2.42, 0.4, 0.5), (3.3, 0.3, 0.35), (4.4, 0.2, 0.2)])).room(1, 0.25, dark: 0.1) },
    FX(.bell, "Harp run", "dream flashback glissando") { d in var o = Stereo(2.6); for (k, n) in [48.0, 52, 55, 59, 60, 64, 67, 71, 72, 76, 79, 83, 84, 88, 91].enumerated() { o.add(S.pluck(1.6, S.note(n), bright: 0.4, hold: 0.995, &d), at: Double(k) * 0.055, 0.6, pan: Double(k) / 8 - 0.9) }; return o.room(2, 0.4) },
    FX(.bell, "Church bell", "tower big old") { d in Stereo(S.struck(5, 220, [(0.5, 0.5, 2.6), (1, 0.7, 1.8), (1.19, 0.5, 1.4), (1.5, 0.35, 1.1), (2, 0.5, 0.9), (2.52, 0.25, 0.6), (3.01, 0.25, 0.45), (4.1, 0.15, 0.25)])).room(3, 0.4) },
    FX(.bell, "Alarm bell", "ring clock school wake") { d in var o = Stereo(1.6), t = 0.0; while t < 1.35 { o.add(bell(t.truncatingRemainder(dividingBy: 0.1) < 0.05 ? 1980 : 2120, 0.3, 0.09), at: t, 0.6); t += 0.05 }; return o.room(0.4, 0.15) },
]

/// Slow, uneven rise and fall, so places don't sound like a machine.
private func drift(_ d: inout Dice, _ low: Double, _ pace: Double) -> Curve { let a = d.unit() * 6, b = d.unit() * 6, c = d.unit() * 6; return { t in low + (1 - low) * (0.5 + 0.22 * sin(t * pace + a) + 0.17 * sin(t * pace * 1.73 + b) + 0.11 * sin(t * pace * 3.1 + c)) } }
private let bedLength = 12.0
/// Joins the end to the start so the place can be repeated without a seam.
private func bed(_ o: Stereo) -> Stereo {
    var s = o; let n = S.count(bedLength), x = min(S.count(1.5), max(0, o.count - n)); guard x > 0 else { return s }
    for i in 0..<x { let k = Float(i) / Float(x), a = sinf(k * .pi / 2), b = cosf(k * .pi / 2); s.l[i] = o.l[i] * a + o.l[n + i] * b; s.r[i] = o.r[i] * a + o.r[n + i] * b }
    s.l.removeLast(s.l.count - n); s.r.removeLast(s.r.count - n); return s
}

private let places: [FX] = [
    FX(.place, "Rain", "weather storm calm") { d in var o = Stereo(13.5); for p in [-0.8, 0.8] { o.add(S.filter(S.filter(S.noise(13.5, &d), .high, 900), .low, 7500), 0.28, pan: p) }; for _ in 0..<900 { o.add(snap(&d, 0.02, d.within(1800...6500), d.within(0.001...0.005), q: 2), at: d.within(0...13.4), pow(d.unit(), 3) * 1.6, pan: d.within(-1...1), grow: false) }; return bed(o) },
    FX(.place, "Wind", "weather desert cold") { d in var o = Stereo(13.5); for p in [-0.7, 0.7] { let g = drift(&d, 0.15, 0.7); o.add(S.shape(S.filter(S.pink(13.5, &d), .band, { 220 + 620 * g($0) }, q: 1.8), g), 2, pan: p) }; return bed(o) },
    FX(.place, "Ocean waves", "sea beach water calm") { d in var o = Stereo(13.5); for (at, p) in [(-1.0, -0.4), (2.6, 0.4), (6.1, -0.2), (9.4, 0.5), (12.0, -0.3)] { let e = S.swell(1.9, 5.6, 1.5); var w = S.shape(S.filter(S.pink(5.6, &d), .low, { 500 + 4200 * e($0) }), e); if at < 0 { w.removeFirst(S.count(-at)) }; o.add(w, at: max(0, at), 2, pan: p, grow: false) }; o.add(S.filter(S.pink(13.5, &d), .low, 500), 0.7); return bed(o) },
    FX(.place, "Campfire", "fire crackle wood night") { d in var o = Stereo(13.5); o.add(S.filter(S.pink(13.5, &d), .low, 380), 1.1); for _ in 0..<210 { o.add(snap(&d, 0.05, d.within(900...5500), d.within(0.001...0.008), q: 0.8), at: d.within(0...13.4), pow(d.unit(), 3) * 3.4, pan: d.within(-0.6...0.6), grow: false) }; return bed(o) },
    FX(.place, "Thunder", "storm weather lightning") { d in var o = Stereo(5); o.add(snap(&d, 0.4, 2200, 0.05, q: 0.4), 1.4); for _ in 0..<9 { let t = pow(d.unit(), 1.5) * 2.6, l = d.within(0.8...2); o.add(S.shape(S.filter(S.pink(l, &d), .low, S.slide(d.within(300...900), 70, l)), S.swell(l * 0.15, l, 1.6)), at: t, d.within(1...3) * exp(-t / 2.4), pan: d.within(-0.7...0.7)) }; return o.room(3, 0.5, dark: 0.7) },
    FX(.place, "Crickets", "night summer insects") { d in var o = Stereo(13.5); for (f, p, gap) in [(4300.0, -0.7, 0.62), (4750.0, 0.6, 0.81), (3950.0, 0.1, 1.13)] { var t = d.within(0...0.4); while t < 13.2 { for k in 0..<4 { o.add(S.sine(0.035, { _ in f }, S.swell(0.012, 0.034, 1)), at: t + Double(k) * 0.045, 0.3, pan: p, grow: false) }; t += gap * d.within(0.9...1.12) } }; o.add(S.filter(S.pink(13.5, &d), .band, 700), 0.12); return bed(o) },
    FX(.place, "Birds", "morning forest nature") { d in
        var o = Stereo(13.5), t = 0.2; while t < 12.9 { let f = d.within(2300...4600), p = d.within(-0.9...0.9), g = d.within(0.15...0.6), up = d.within(0.7...1.5), n = Int(d.within(2...7)), l = d.within(0.05...0.13), v = d.within(20...60); for k in 0..<n { o.add(S.sine(l, { x in f * pow(up, x / l) * (1 + 0.04 * sin(v * 6.28 * x)) }, S.swell(l * 0.4, l, 1)), at: t + Double(k) * l * 1.35, g, pan: p, grow: false) }; t += d.within(0.25...1.1) }
        o.add(S.filter(S.pink(13.5, &d), .band, 900, q: 0.4), 0.1); return bed(o.room(1.2, 0.3, tail: false)) },
    FX(.place, "Stream", "river water flowing") { d in var o = Stereo(13.5); o.add(S.filter(S.pink(13.5, &d), .band, 900, q: 0.4), 0.7); for _ in 0..<900 { let f = d.within(400...1700), l = d.within(0.02...0.08); o.add(S.sine(0.09, S.slide(f, f * d.within(1.2...1.9), l), S.fade(l * 0.5, attack: 0.004)), at: d.within(0...13.3), pow(d.unit(), 2) * 0.35, pan: d.within(-0.9...0.9), grow: false) }; return bed(o) },
    FX(.place, "City hum", "traffic street outside") { d in var o = Stereo(13.5); for p in [-0.8, 0.8] { o.add(S.filter(S.pink(13.5, &d), .low, 320), 1.4, pan: p) }; for _ in 0..<5 { let l = d.within(3...5.5), side = d.chance(0.5) ? 1.0 : -1.0, w = S.shape(S.filter(S.pink(l, &d), .band, 620, q: 0.7), S.swell(l / 2, l, 2)); o.add(Stereo(w).pan { side * (2 * $0 / l - 1) }, at: d.within(0...9.5), 0.9, grow: false) }; return bed(o) },
    FX(.place, "Room tone", "silence quiet inside") { d in var o = Stereo(13.5); for p in [-0.7, 0.7] { o.add(S.filter(S.pink(13.5, &d), .low, 240), 0.8, pan: p) }; o.add(S.sine(13.5, { _ in 60 }, { _ in 0.02 })); return bed(o) },
    FX(.place, "Clock ticking", "time wait seconds") { d in var o = Stereo(12); for k in 0..<12 { let f = k % 2 == 0 ? 2100.0 : 1700; o.add(S.struck(0.1, f, [(1, 1, 0.012), (2.4, 0.5, 0.007), (0.31, 0.7, 0.02)]), at: Double(k), 0.8, grow: false); o.add(snap(&d, 0.02, 4200, 0.002), at: Double(k), 0.6, grow: false) }; return o.room(0.5, 0.2, tail: false) },
    FX(.place, "Applause", "clap crowd audience cheer") { d in var o = Stereo(5); for _ in 0..<70 { let rate = d.within(3.4...5.2), f = d.within(900...2200), p = d.within(-1...1), g = d.within(0.15...0.55), end = d.within(3...4.9); var t = d.within(0...0.7); while t < end { o.add(snap(&d, 0.03, f, 0.006, q: 0.9), at: t, g * min(1, (end - t) / 1.5), pan: p, grow: false); t += d.within(0.92...1.08) / rate } }; return o.room(0.9, 0.35) },
]
