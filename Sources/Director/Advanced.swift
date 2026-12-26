import AVFoundation
import SwiftUI
import DirectorCore

/// Nested clips, switching cameras and HDR.
extension AppModel {
    // MARK: Nested clips

    /// The cut with its nested clips laid open, for the script.
    var openCut: Cut? { cut.map(project.opened) }
    /// Puts the selected clips inside one clip.
    func nest() {
        guard let cut else { return }; endLive()
        let ids = selection.isEmpty ? targets : selection; var p = project
        do {
            let was = snap, new = try p.nest(ids, in: cut.id)
            push("Nest clips", was); project = p; selection = [new]; changed()
            say("Those clips are one clip now. Double-click it to work inside it.")
        } catch { say(error.localizedDescription) }
    }
    var nestedTarget: SourceClip? {
        let t = targets; guard t.count == 1, let id = t.first, let s = cut?.segments.first(where: { $0.id == id })?.source ?? cut?.items.first(where: { $0.id == id })?.source, let c = project.clip(s), c.nest != nil else { return nil }
        return c
    }
    func takeApart() {
        guard let cut, let id = targets.first, nestedTarget != nil else { return }; endLive(); var p = project
        do { let was = snap, lost = try p.unnest(id, in: cut.id); push("Take apart", was); project = p; trimSelection(); changed(); if let lost { say(lost) } } catch { say(error.localizedDescription) }
    }
    func openNest(_ c: SourceClip) {
        guard let n = c.nest, project.cuts.contains(where: { $0.id == n }), n != cutID else { return }
        var back = trail; if let now = cutID, !back.contains(n) { back.append(now) }
        choose(n); trail = back; clock.time = 0; if !playing { seek(0) }
    }
    func closeNest() { guard let b = trail.last else { return }; var rest = trail; rest.removeLast(); choose(b); trail = rest }
    /// Says why a change was refused when it would put a nested clip inside itself.
    func mayHold(_ c: Cut) -> Bool {
        let used = Set(c.segments.map(\.source) + c.items.compactMap(\.source))
        guard project.clips.contains(where: { $0.nest != nil && used.contains($0.id) && !project.mayUse($0, in: c.id) }) else { return true }
        say("A nested clip can't go inside itself."); return false
    }
    func sayInside(_ clip: UUID, _ words: Range<Int>) {
        guard let c = project.clip(clip), let o = openCut, words.contains(where: { o.covers(clip, c.words[$0].span.mid) }) else { return }
        say("Those words are inside a nested clip. Double-click it on the timeline to change them.")
    }
    /// Notes where a nested clip's film is once it's made, for its little pictures and for measuring it.
    func fileNests(_ c: Cut) async {
        guard project.clips.contains(where: { $0.nest != nil }), let p = try? await Nests.ready(project, for: c, cache: cache), !Task.isCancelled else { return }
        for n in p.clips where n.nest != nil && !n.path.isEmpty { if let i = project.clips.firstIndex(where: { $0.id == n.id }), project.clips[i].path != n.path { project.clips[i].path = n.path; thumbs.load(project.clips[i]) } }
    }

    // MARK: Cameras

    /// The cameras that filmed what's under the playhead.
    var cameras: [Camera] { guard let cut, let (i, _) = cut.locate(min(clock.time, max(0, cut.duration - 0.001))) else { return [] }; return project.cameras(with: cut.segments[i].source) }
    func toggleCameras() {
        if showCameras { showCameras = false; return }
        guard cut != nil else { return }
        if cameras.isEmpty { lineUpCameras() } else { showCameras = true }
    }
    /// Finds the recordings that sound like the clip under the playhead.
    func lineUpCameras() {
        guard let cut, !busy, let (i, _) = cut.locate(min(clock.time, max(0, cut.duration - 0.001))), let main = project.clip(cut.segments[i].source) else { return }
        let all = project.clips.filter { $0.id != main.id && $0.hasVideo && $0.hasAudio && !$0.isImage && !$0.isSolid && $0.nest == nil }, p = project
        guard main.hasVideo, !all.isEmpty else { say("Add the other cameras' recordings first. Director lines them up by their sound."); return }
        Task {
            working = "Lining up the cameras by sound"; defer { working = nil }
            let r = await Task.detached { () -> Result<Project, Error> in
                let match = all.filter { Sync.offset(main, $0) != nil }.prefix(8).map(\.id); var q = p
                return Result { if match.isEmpty { throw DirectorError("None of the other recordings sound like \(main.name), so there's nothing to switch to.") }; try q.lineUp([main.id] + match); return q }
            }.value
            switch r { case .success(let q): project.cameras = q.cameras; changed(); showCameras = true; case .failure(let e): say(e.localizedDescription) }
        }
    }
    /// Shows a camera from the playhead on. While playing, switches are kept aside so the sound never stops, and go in as one change at the end.
    func show(camera id: UUID) {
        guard let cut, let c = project.clip(id) else { return }
        var n = pass ?? cut
        guard n.show(id, at: clock.time, project: project) else { say("\(c.name) wasn't filming at this moment."); return }
        if playing { pass = n } else { edit("Switch camera") { $0 = n } }
    }
    func show(camera n: Int) { let c = cameras; if c.indices.contains(n) { show(camera: c[n].clip) } }
    func endPass() { guard let p = pass else { return }; pass = nil; edit("Switch cameras", in: p.id) { $0 = p } }
    /// The camera to show large during a live pass.
    var onAir: UUID? { (pass ?? cut)?.camera(at: clock.time) }
}

extension Cut {
    /// Plays the same footage, whatever its pieces are called.
    func plays(like o: Cut) -> Bool { segments.count == o.segments.count && zip(segments, o.segments).allSatisfy { a, b in var b = b; b.id = a.id; return a == b } }
}

/// Plays every camera at once, silently, in step with the cut.
@MainActor final class CameraWall {
    private final class Cam { let player: AVPlayer, output: AVPlayerItemVideoOutput; var seeking = false, settled = 0.0, last: CVPixelBuffer?; init(_ u: URL) {
        let i = AVPlayerItem(url: u); output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any], kCVPixelBufferMetalCompatibilityKey as String: true])
        i.add(output); player = AVPlayer(playerItem: i); player.isMuted = true; player.automaticallyWaitsToMinimizeStalling = false; player.actionAtItemEnd = .pause } }
    private var cams: [UUID: Cam] = [:], layers: [ObjectIdentifier: (cam: UUID?, layer: CALayer)] = [:], timer: Timer?, paths: [UUID: String] = [:]
    weak var model: AppModel?
    /// How far each camera last was from where it should be, in seconds.
    private(set) var drift: [UUID: Double] = [:]

    func start(_ m: AppModel) {
        model = m; guard timer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(t, forMode: .common); timer = t
    }
    func stop() { timer?.invalidate(); timer = nil; cams.values.forEach { $0.player.pause() }; cams = [:]; paths = [:]; drift = [:] }
    /// A layer that follows one camera, or whichever is on air.
    func add(_ l: CALayer, _ cam: UUID?) { layers[ObjectIdentifier(l)] = (cam, l) }
    func remove(_ l: CALayer) { layers[ObjectIdentifier(l)] = nil }
    func has(_ id: UUID) -> Bool { cams[id]?.last != nil }

    private func tick() {
        guard let m = model, let cut = m.cut, m.showCameras else { stop(); return }
        let set = m.cameras, going = m.playing && m.player.rate > 0, t = going ? m.player.currentTime().seconds : m.clock.time
        for (id, c) in cams where !set.contains(where: { $0.clip == id }) { c.player.pause(); cams[id] = nil }
        for c in set {
            guard let clip = m.project.clip(c.clip), !m.isMissing(clip) else { continue }
            let path = (m.proxies ? Proxy.small(clip) : nil)?.path ?? clip.path
            if paths[c.clip] != path || cams[c.clip] == nil { paths[c.clip] = path; cams[c.clip] = Cam(URL(fileURLWithPath: path)) }
            let k = cams[c.clip]!; guard let item = k.player.currentItem, item.status == .readyToPlay else { continue }
            for x in item.tracks where x.isEnabled && x.assetTrack?.mediaType == .audio { x.isEnabled = false }
            guard let want = cut.moment(t, on: c.clip, project: m.project) else { k.player.pause(); k.last = nil; drift[c.clip] = nil; continue }
            let now = k.player.currentTime().seconds, off = now - want; drift[c.clip] = off
            let speed = Float(cut.locate(t).map { cut.segments[$0.index].speed } ?? 1) * (going ? m.player.rate : 0)
            if going {
                // Set off at an exact moment on the Mac's clock, then left alone: every change of speed costs a pause.
                let now = CACurrentMediaTime()
                if now > k.settled, k.player.rate != speed || abs(off) > 0.05 {
                    let lead = 0.15; k.settled = now + 0.7
                    if let there = cut.moment(t + lead * Double(m.player.rate), on: c.clip, project: m.project) {
                        k.player.setRate(speed, time: CMTime(seconds: there, preferredTimescale: 60000), atHostTime: CMTime(seconds: now + lead, preferredTimescale: 1_000_000_000))
                    }
                }
            } else {
                k.settled = 0; if k.player.rate != 0 { k.player.pause() }
                if !k.seeking, abs(off) > m.project.rate.frame / 2 {
                    k.seeking = true
                    k.player.seek(to: CMTime(seconds: want, preferredTimescale: 60000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak k] _ in DispatchQueue.main.async { k?.seeking = false } }
                }
            }
            let at = k.player.currentTime(); if let b = k.output.copyPixelBuffer(forItemTime: at, itemTimeForDisplay: nil) { k.last = b }
        }
        let air = m.onAir
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (cam, l) in layers.values { l.contents = (cam ?? air).flatMap { cams[$0]?.last } }
        CATransaction.commit()
    }
}

private struct CameraPicture: NSViewRepresentable {
    let wall: CameraWall, cam: UUID?
    final class V: NSView { let pic = CALayer(); weak var wall: CameraWall?
        override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; layer = CALayer(); layer?.backgroundColor = NSColor.black.cgColor; pic.contentsGravity = .resizeAspect; layer?.addSublayer(pic) }
        required init?(coder: NSCoder) { fatalError() }
        override func layout() { super.layout(); CATransaction.begin(); CATransaction.setDisableActions(true); pic.frame = bounds; CATransaction.commit() }
    }
    func makeNSView(context: Context) -> V { let v = V(frame: .zero); v.wall = wall; wall.add(v.pic, cam); return v }
    func updateNSView(_ v: V, context: Context) { wall.add(v.pic, cam) }
    static func dismantleNSView(_ v: V, coordinator: ()) { v.wall?.remove(v.pic) }
}

/// The live picture of each camera. Click one, or press its number, to switch to it.
struct CameraStrip: View {
    @ObservedObject var model: AppModel
    @ObservedObject var clock: PlayClock
    var body: some View {
        let set = model.cameras, air = model.onAir
        HStack(spacing: 8) {
            if set.isEmpty { Text("Only one camera filmed this part.").font(.system(size: 12)).foregroundStyle(Theme.faint.ui).frame(maxWidth: .infinity) }
            ForEach(Array(set.enumerated()), id: \.1.clip) { n, c in
                let on = c.clip == air, name = model.project.clip(c.clip)?.name ?? "Camera", films = model.cut?.moment(clock.time, on: c.clip, project: model.project) != nil
                Button { model.show(camera: c.clip) } label: {
                    CameraPicture(wall: model.wall, cam: c.clip).aspectRatio(16 / 9, contentMode: .fit)
                        .overlay { if !films { ZStack { Color.black; Text("Not filming").font(.system(size: 11)).foregroundStyle(Theme.faint.ui) } } }
                        .overlay(alignment: .bottomLeading) { HStack(spacing: 5) { Text("\(n + 1)").fontWeight(.bold).foregroundStyle((on ? Theme.base : Theme.text).ui).frame(width: 16, height: 16).background((on ? Theme.hot : Theme.hover).ui, in: RoundedRectangle(cornerRadius: 4)); Text(name).lineLimit(1).truncationMode(.middle).shadow(radius: 2) }.font(.system(size: 11)).padding(5) }
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(on ? Theme.hot.ui : .clear, lineWidth: 2) }
                }.buttonStyle(.plain).disabled(!films).help("Switch to \(name) (\(n + 1))").accessibilityLabel("Camera \(n + 1), \(name)").accessibilityAddTraits(on ? .isSelected : [])
            }
            Button { model.showCameras = false } label: { Image(systemName: "xmark") }.buttonStyle(IconButton(size: 22)).font(.system(size: 11)).help("Close the cameras").accessibilityLabel("Close the cameras")
        }.frame(height: 88).padding(.horizontal, 12).padding(.top, 8).onAppear { model.wall.start(model) }
    }
}

/// Covers the picture during a live pass, so a switch shows at once.
struct PassPicture: View {
    @ObservedObject var model: AppModel
    var body: some View {
        if model.pass != nil {
            CameraPicture(wall: model.wall, cam: nil).overlay(alignment: .topTrailing) { HStack(spacing: 6) { Circle().fill(Theme.hot.ui).frame(width: 7, height: 7); Text("Switching live") }.font(.system(size: 12, weight: .medium)).padding(.horizontal, 11).padding(.vertical, 6).background(.black.opacity(0.7), in: Capsule()).padding(12) }.allowsHitTesting(false)
        }
    }
}
