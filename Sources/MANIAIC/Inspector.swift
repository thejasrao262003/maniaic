import SwiftUI
import ManiaicCore

/// A labelled slider. Double-click the name to reset.
struct SliderRow: View {
    let title: String, value: Double, range: ClosedRange<Double>
    var neutral = 0.0
    var text: (Double) -> String = { String(format: "%.2f", $0) }
    let set: (Double) -> Void
    var done: () -> Void = {}
    /// Nil when it can't be animated; otherwise whether there's a keyframe here and what the diamond does.
    var key: (on: Bool, any: Bool, toggle: () -> Void)?
    var body: some View {
        HStack(spacing: 8) {
            Text(title).foregroundStyle((value == neutral ? Theme.second : Theme.text).ui).frame(width: 82, alignment: .leading).lineLimit(1).contentShape(Rectangle()).onTapGesture(count: 2) { set(neutral); done() }.help("Double-click to reset")
            Slider(value: Binding(get: { value }, set: { v in
                // A gentle notch at the resting value.
                set(abs(v - neutral) < (range.upperBound - range.lowerBound) * 0.012 ? neutral : v)
            }), in: range, onEditingChanged: { if !$0 { done() } }).controlSize(.mini).tint(Theme.second.ui).accessibilityLabel(title)
            Text(text(value)).monospacedDigit().foregroundStyle(Theme.second.ui).frame(width: 46, alignment: .trailing).lineLimit(1)
            if let key { Button(action: key.toggle) { Image(systemName: key.on ? "diamond.fill" : "diamond").font(.system(size: 9)).foregroundStyle((key.any ? Theme.accent : Theme.faint).ui).frame(width: 16, height: 18).contentShape(Rectangle()) }.buttonStyle(.plain).help(key.on ? "Remove this keyframe" : "Add a keyframe here to animate \(title.lowercased())").accessibilityLabel("Keyframe for \(title)") }
        }.font(.system(size: 12)).frame(height: 22)
    }
}

struct Inspector: View {
    @ObservedObject var model: AppModel
    @ObservedObject var clock: PlayClock

    var body: some View {
        ScrollViewReader { reader in
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let cut = model.cut {
                    let t = model.targets
                    if let p = cut.placed.first(where: { t.contains($0.segment.id) }) { main(p, t.count) }
                    else if let i = cut.items.first(where: { t.contains($0.id) }) { item(i) }
                    else { VStack(alignment: .leading, spacing: 6) { Text("Nothing selected").font(.system(size: 13, weight: .semibold)); Text("Click a clip, title or sound on the timeline to change it here.").foregroundStyle(Theme.second.ui).fixedSize(horizontal: false, vertical: true) }.padding(.horizontal, 16).padding(.bottom, 16) }
                    canvas(cut)
                }
            }.font(.system(size: 12)).padding(.top, 2).padding(.bottom, 14)
        }.scrollIndicators(.never)
        .onChange(of: model.showPart) {
            guard let p = model.showPart else { return }; model.showPart = nil
            UserDefaults.standard.set(1, forKey: "fold.\(p)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { withAnimation(.easeOut(duration: 0.25)) { reader.scrollTo(p, anchor: .top) } }
        }
        }
    }
    /// What is being changed.
    private func name(_ icon: String, _ t: String) -> some View { HStack(spacing: 8) { Image(systemName: icon).font(.system(size: 12)).foregroundStyle(Theme.second.ui); Text(t).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle) }.padding(.horizontal, 16).padding(.bottom, 10) }

    // MARK: Main track clips

    @ViewBuilder private func main(_ p: Cut.Placed, _ n: Int) -> some View {
        let s = p.segment
        let clip = model.project.clip(s.source)
        name(n > 1 ? "square.stack" : clip?.isModel == true ? "cube" : clip?.isImage == true ? "photo" : clip?.hasVideo == true ? "film" : "waveform", n > 1 ? "\(n) clips" : clip?.name ?? "Clip")
        if let t = s.transition, p.index > 0 { TransitionFold(model: model, a: t) }
        Fold(title: "Speed and sound", open: true, changed: s.speed != 1 || s.rampTo != nil || s.reversed || s.muted || s.off || s.volumeDB != 0 || s.lead != 0) {
            HStack(spacing: 8) {
                Menu(s.rampTo.map { "Speed \(speed(s.speed)) to \(speed($0))" } ?? "Speed \(speed(s.speed))") { ForEach([0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 4, 8], id: \.self) { v in Button(speed(v)) { model.setSpeed(v) } }
                    Divider()
                    Button("Speed up to 2×") { ramp(1, 2) }; Button("Slow down to 0.5×") { ramp(1, 0.5) }; Button("Start slow, speed up") { ramp(0.5, 1.5) }
                    Button("Slow in the middle") { middle(0.4) }; Button("Fast in the middle") { middle(3) }
                }.menuStyle(.button).fixedSize().disabled(s.freeze > 0)
                Toggle("Reverse", isOn: Binding(get: { s.reversed }, set: { v in model.segments("Reverse") { if !v || $0.span.length <= Segment.longestReverse { $0.reversed = v } } })).toggleStyle(.button).disabled(s.freeze > 0 || !s.reversed && s.span.length > Segment.longestReverse).help("Play backwards. For clips up to two minutes.")
                Toggle("Mute", isOn: Binding(get: { s.muted }, set: { v in model.segments("Mute") { $0.muted = v } })).toggleStyle(.button)
                offToggle(s.off)
            }.controlSize(.small)
            if s.freeze == 0, model.project.clip(s.source)?.hasVideo == true, model.project.clip(s.source)?.isImage != true {
                Within(title: "Speed curves", changed: false) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) { ForEach(SpeedCurve.allCases, id: \.self) { k in SpeedTile(c: k) { curve(k) } } }
                    Text("Splits the clip into parts that flow into each other. Each part can be changed on its own.").foregroundStyle(Theme.faint.ui).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let to = s.rampTo {
                SliderRow(title: "Speed from", value: log2(s.speed), range: -3...4, text: { speed(pow(2, $0)) }, set: { v in liveRamp(pow(2, v), to) }, done: model.endLive)
                SliderRow(title: "Speed to", value: log2(to), range: -3...4, text: { speed(pow(2, $0)) }, set: { v in liveRamp(s.speed, pow(2, v)) }, done: model.endLive)
            }
            if min(s.speed, s.rampTo ?? s.speed) < 1, s.freeze == 0, model.project.clip(s.source)?.hasVideo == true { Toggle("Draw the frames in between", isOn: Binding(get: { s.smooth }, set: { v in model.segments("Smooth slow motion") { if !v || $0.span.length <= Segment.longestSmooth { $0.smooth = v } } })).toggleStyle(.checkbox).disabled(!s.smooth && s.span.length > Segment.longestSmooth).help("Makes slow motion smooth instead of repeating frames. Takes a moment to prepare. For clips up to a minute.") }
            volume(s.volumeDB, s.look, clock.time - p.at) { v in let ids = model.targets; model.live("Volume") { c in ids.forEach { c.setVolume($0, db: v) } } }
            if model.project.clip(s.source)?.hasAudio == true { Button(n > 1 ? "Even out these clips" : "Even out level") { model.evenOut() }.controlSize(.small).help("Sets the volume so speech is as loud as in other evened-out clips") }
            if p.index > 0, model.project.clip(s.source)?.hasAudio == true { SliderRow(title: "Sound starts", value: -s.lead, range: -2...2, text: { abs($0) < 0.02 ? "On cut" : String(format: "%+.2f s", $0) }, set: { v in model.live("Sound start") { c in if let i = c.segments.firstIndex(where: { $0.id == s.id }) { c.segments[i].lead = -v } } }, done: model.endLive) }
        }
        if model.project.clip(s.source)?.hasVideo == true { looks(s.look, clock.time - p.at, of: model.project.clip(s.source)) }
    }
    private func offToggle(_ off: Bool) -> some View { Toggle("Off", isOn: Binding(get: { off }, set: { _ in model.toggleOff() })).toggleStyle(.button).help("Leave it on the timeline, but don't show or play it (\(Shortcut.name(Shortcut.off.key)))") }
    private func speed(_ v: Double) -> String { v == v.rounded() ? "\(Int(v))×" : String(format: "%.2g×", v) }

    private func ramp(_ a: Double, _ b: Double) { let ids = model.targets, r = model.project.rate; model.edit("Speed ramp") { c in ids.forEach { c.setRamp($0, from: a, to: b, rate: r) } } }
    private func liveRamp(_ a: Double, _ b: Double) { let ids = model.targets, r = model.project.rate; model.live("Speed ramp") { c in ids.forEach { c.setRamp($0, from: a, to: b, rate: r) } } }
    private func curve(_ k: SpeedCurve) {
        let ids = model.targets, r = model.project.rate; var parts: [UUID] = []
        guard var c = model.cut else { return }; for s in c.segments where ids.contains(s.id) { parts += c.setSpeedCurve(s.id, k, rate: r) }
        guard !parts.isEmpty else { model.say("That clip is too short for this curve."); return }
        let done = c; model.edit("\(k.title) speed") { $0 = done }; model.selection = Set(parts)
    }
    private func middle(_ v: Double) { let ids = model.targets, r = model.project.rate; model.edit("Speed ramp") { c in ids.forEach { c.rampMiddle($0, to: v, rate: r) } } }

    // MARK: Overlays, titles and sound

    @ViewBuilder private func item(_ i: Item) -> some View {
        if let t = i.title { TitleEditor(model: model, id: i.id, title: t) }; if let g = i.graphic { GraphicEditor(model: model, id: i.id, g: g) }
        let clip = i.source.flatMap(model.project.clip)
        if i.title == nil, i.graphic == nil { name(i.kind == .adjust ? "circle.lefthalf.filled" : i.isSound ? "waveform" : clip?.isModel == true ? "cube" : clip?.isImage == true ? "photo" : "film", i.kind == .adjust ? "Adjustment layer" : clip?.name ?? "Clip") }
        Fold(title: i.isSound ? "Sound" : "Timing", open: true, changed: i.fadeIn != 0 || i.fadeOut != 0 || i.volumeDB != 0 || i.speed != 1 || i.off == true) {
            if i.source.flatMap(model.project.clip)?.hasAudio == true {
                volume(i.volumeDB, i.look, clock.time - i.at) { v in model.items("Volume", live: true) { $0.volumeDB = v } }
                if i.isSound { Toggle("Quieter when someone speaks", isOn: Binding(get: { i.duck }, set: { v in model.items("Ducking") { $0.duck = v } })).toggleStyle(.checkbox) }
            }
            if i.kind == .adjust { Text("Changes everything underneath it, for as long as it lasts. Add a mask to change only part of the picture.").foregroundStyle(Theme.faint.ui).fixedSize(horizontal: false, vertical: true) }
            SliderRow(title: "Fade in", value: i.fadeIn, range: 0...5, text: secs, set: { v in model.items("Fade in", live: true) { $0.fadeIn = v } }, done: model.endLive)
            SliderRow(title: "Fade out", value: i.fadeOut, range: 0...5, text: secs, set: { v in model.items("Fade out", live: true) { $0.fadeOut = v } }, done: model.endLive)
            HStack { offToggle(i.off == true); if i.source.flatMap(model.project.clip)?.hasAudio == true { Button("Even out level") { model.evenOut() } }; if i.isSound, (clip?.duration ?? 0) > 20 { Button("End with the video") { model.refitMusic(i.id) }.disabled(model.adding != nil).help("Shortens or extends the music where it won't be noticed, so its own ending lands on the end of the video") } }.controlSize(.small)
            if i.kind == .video || i.kind == .audio { Menu("Speed \(speed(i.speed))") { ForEach([0.5, 0.75, 1, 1.25, 1.5, 2, 4], id: \.self) { v in Button(speed(v)) { model.setSpeed(v) } } }.menuStyle(.button).controlSize(.small).fixedSize() }
            Toggle("Stay at this time when the cut changes", isOn: Binding(get: { i.pinned }, set: { v in model.items("Pin") { $0.pinned = v } })).toggleStyle(.checkbox)
        }
        if !i.isSound {
            if i.kind != .adjust, i.look.model?.worn == nil { behindRow(i.look) }
            followRow(i)
            if i.title == nil, i.graphic == nil, i.kind != .adjust { Fold(title: "Layout", open: false) { LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 6)], alignment: .leading, spacing: 6) { ForEach(Placement.allCases, id: \.self) { p in Button { model.items("Layout") { $0.apply(p) } } label: { Text(p.title).frame(maxWidth: .infinity) }.controlSize(.small) } } } }
            looks(i.look, clock.time - i.at, title: i.title != nil, over: true, adjust: i.kind == .adjust, of: i.source.flatMap(model.project.clip))
        }
    }
    @ViewBuilder private func followRow(_ i: Item) -> some View {
        Fold(title: "Follow something", open: model.trackBox != nil) {
            if model.trackBox == nil {
                HStack { Text("Moves with a face, a hand, a car…").foregroundStyle(Theme.faint.ui); Spacer(); Button("Choose what") { if model.playing { model.togglePlay() }; model.trackBox = CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.25) }.controlSize(.small).disabled(model.busy) }
            } else {
                Text("Put the dashed box over it in the picture. Following starts at the playhead.").foregroundStyle(Theme.second.ui).fixedSize(horizontal: false, vertical: true)
                HStack { Button("Follow this") { model.follow() }.buttonStyle(PillButton(main: true)); Button("Cancel") { model.trackBox = nil }.buttonStyle(PillButton()) }
            }
        }
    }
    private func secs(_ v: Double) -> String { String(format: "%.1f s", v) }

    private func volume(_ db: Double, _ l: Look, _ at: Double, _ set: @escaping (Double) -> Void) -> some View {
        SliderRow(title: "Volume", value: db, range: -60...24, text: { $0 <= -59.5 ? "Off" : String(format: abs($0) < 9.95 ? "%+.1f dB" : "%+.0f dB", $0) }, set: set, done: model.endLive)
    }

    // MARK: Looks

    private func looks(_ l: Look, _ at: Double, title: Bool = false, over: Bool = false, adjust: Bool = false, of clip: SourceClip? = nil) -> some View {
        let solid = clip?.isModel == true
        return Group {
            if !l.keyTimes.isEmpty { keyframes(l, at) }
            if solid, let clip { shape(l.model ?? ModelLook(), l, at, clip) }
            Fold(title: "Position", open: true, changed: Look.Part.position.uses(l), reset: { model.look("Reset position") { $0.take([.position], from: clip?.firstLook ?? Look()) } }) {
                ForEach([Param.scale, .x, .y, .rotation, .opacity], id: \.self) { row($0, l, at) }
                if !adjust, !solid { ForEach([Param.tiltX, .tiltY], id: \.self) { row($0, l, at) } }
                if !title, !adjust {
                    if !solid { SliderRow(title: "Stabilise", value: l.steady ?? 0, range: 0...1, text: { $0 == 0 ? "Off" : percent($0) }, set: { v in if l.steady != nil { model.look("Stabilise", live: true) { $0.steady = v == 0 ? nil : v } } else if v > 0.05, !model.busy { model.setSteady(0.6) } }, done: model.endLive) }
                    Toggle("Mirror", isOn: Binding(get: { l.mirrored }, set: { v in model.look("Mirror") { $0.mirrored = v } })).toggleStyle(.checkbox) }
            }
            if !title {
                part(.colour, "Colour", l, open: true) {
                    if !adjust { HStack(spacing: 6) { Button("Auto colour") { model.autoColour() }.help("Balances light, contrast and colour"); matchMenu; Spacer(minLength: 0) }.controlSize(.small).disabled(model.busy) }
                    ForEach([Param.exposure, .contrast, .saturation, .warmth, .tint, .highlights, .shadows], id: \.self) { row($0, l, at) }
                    HStack { Text("Filter").foregroundStyle((l.filter == .none ? Theme.second : Theme.text).ui).frame(width: 82, alignment: .leading); Menu(l.filter.name) { Button("None") { model.look("Filter") { $0.filter = .none; $0.filterAmount = nil } }; Divider(); ForEach(Filter.Group.allCases, id: \.self) { g in Menu(g.rawValue) { ForEach(Filter.allCases.filter { $0.group == g && $0 != .none }, id: \.self) { f in Button(f.name) { model.look("Filter") { $0.filter = f } } } } } }.menuStyle(.button).controlSize(.small).fixedSize(); Spacer() }
                    if l.filter != .none { SliderRow(title: "Strength", value: l.filterAmount ?? 1, range: 0...1, neutral: 1, text: percent, set: { v in model.look("Filter strength", live: true) { $0.filterAmount = v > 0.995 ? nil : v } }, done: model.endLive) }
                    Within(title: "One colour", changed: l.pick != nil) { oneColour(l) }
                    Within(title: "Colour look (LUT)", changed: l.lut != nil) { lut(l) }
                    Within(title: "Colour wheels", changed: l.grade.map { $0.shadows != .init() || $0.mids != .init() || $0.highlights != .init() } ?? false) { WheelsEditor(grade: l.grade ?? Grade(), set: setGrade, done: model.endLive) }
                    Within(title: "Curves", changed: l.grade?.curves.isEmpty == false) { CurvesEditor(grade: l.grade ?? Grade(), set: setGrade, done: model.endLive) }
                    Within(title: "Scopes", changed: false) { Scopes(model: model) }
                }
            }
            part(.effects, "Effects", l, open: !l.effects.isEmpty) {
                ForEach(l.effects.keys.sorted { $0.rawValue < $1.rawValue }, id: \.self) { e in
                    HStack(spacing: 6) {
                        SliderRow(title: e.title, value: l[e], range: 0...1, text: percent, set: { v in model.look(e.title, live: true) { $0[e] = max(0.01, v) } }, done: model.endLive)
                        Button { model.look("Remove \(e.title.lowercased())") { $0[e] = 0 } } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.faint.ui).frame(width: 16, height: 18).contentShape(Rectangle()) }.buttonStyle(.plain).help("Remove \(e.title.lowercased())").accessibilityLabel("Remove \(e.title)")
                    }
                }
                Button(l.effects.isEmpty ? "Choose an effect" : "Add another") { model.browser = .effects }.buttonStyle(PillButton())
            }
            if !title {
                if !adjust, !solid { part(.background, "Background", l, open: l.backdrop != nil) { background(l) } }
                let crops: [Param] = [.cropLeft, .cropRight, .cropTop, .cropBottom]
                Fold(title: "Crop", open: false, changed: uses(crops, l), reset: { model.look("Reset crop") { k in crops.forEach { k[$0] = 0; k.clearKeys($0) } } }) { ForEach(crops, id: \.self) { row($0, l, at) } }
            }
            part(.mask, "Mask", l, open: l.mask != nil) { mask(l) }
            if over { Fold(title: "Blend", open: l.blend != nil, changed: l.blend != nil, reset: { model.look("Blend") { $0.blend = nil } }) { Menu(l.blend?.title ?? "Normal") { Button("Normal") { model.look("Blend") { $0.blend = nil } }; ForEach(Blend.allCases, id: \.self) { b in Button(b.title) { model.look("Blend") { $0.blend = b } } } }.menuStyle(.button).controlSize(.small).fixedSize() } }
            Fold(title: "Detail", open: false, changed: uses([.sharpness, .blur], l) || l.clean != nil || l.denoise != nil, reset: { model.look("Reset detail") { k in for p in [Param.sharpness, .blur] { k[p] = 0; k.clearKeys(p) }; k.clean = nil; k.denoise = nil } }) {
            row(.sharpness, l, at); row(.blur, l, at)
            if !title, !adjust, !solid {
                HStack(spacing: 8) {
                    Text("Clean noise").foregroundStyle((l.clean == nil ? Theme.second : Theme.text).ui).frame(width: 82, alignment: .leading)
                    Menu(Self.cleans.last { ($0.1 ?? 0) <= (l.clean ?? 0) + 0.01 }?.0 ?? "Off") { ForEach(Self.cleans, id: \.0) { n, v in Button(n) { model.look("Clean noise") { $0.clean = v } } } }.menuStyle(.button).controlSize(.small).fixedSize()
                    Spacer()
                }.help("Compares each frame with the ones around it, so grain goes and detail stays. Takes a moment to prepare.")
                SliderRow(title: "Noise", value: l.denoise ?? 0, range: 0...1, text: { $0 == 0 ? "Off" : percent($0) }, set: { v in model.look("Noise reduction", live: true) { $0.denoise = v == 0 ? nil : v } }, done: model.endLive)
            }
            }
            if solid ? l != clip?.firstLook : !l.isPlain { Button("Reset look") { model.look("Reset look") { $0 = clip?.firstLook ?? Look() } }.buttonStyle(PillButton()).padding(16) }
        }
    }
    private func uses(_ p: [Param], _ l: Look) -> Bool { p.contains { l[$0] != $0.neutral || l.keys[$0] != nil } }
    /// A section that can rest: switched off, it keeps its settings but isn't drawn.
    private func part<C: View>(_ k: Look.Rest, _ t: String, _ l: Look, open: Bool, @ViewBuilder _ c: @escaping () -> C) -> some View {
        let used = l.uses(k)
        return Fold(title: t, open: open, changed: used, reset: { model.look("Reset \(t.lowercased())") { $0.clear(k) } }, on: used ? l.isOn(k) : nil, turn: { v in model.look("\(t) \(v ? "on" : "off")") { $0.turn(k, on: v) } }, content: c)
    }
    // MARK: 3D models

    private func shape(_ m: ModelLook, _ l: Look, _ at: Double, _ c: SourceClip) -> some View {
        let motions = c.motions ?? []
        func set(_ n: String, live: Bool = false, _ f: @escaping (inout ModelLook) -> Void) { model.look(n, live: live) { var k = $0.model ?? ModelLook(); f(&k); $0.model = k } }
        func slide(_ t: String, _ v: Double, _ r: ClosedRange<Double>, _ rest: Double, _ text: @escaping (Double) -> String, _ f: @escaping (inout ModelLook, Double) -> Void) -> some View { SliderRow(title: t, value: min(max(v, r.lowerBound), r.upperBound), range: r, neutral: rest, text: text, set: { x in set(t, live: true) { f(&$0, x) } }, done: model.endLive) }
        let worn = m.worn, over = model.cut?.items.contains { model.targets.contains($0.id) } == true
        return Fold(title: "3D model", open: true) {
            if over {
                Text("Worn by someone").foregroundStyle(Theme.second.ui)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    pick("No one", worn == nil) { model.wear(nil) }
                    ForEach([Worn.Spot.top, .eyes, .face, .head, .whole], id: \.self) { k in pick(k.title, worn?.spot == k) { model.wear(k) } }
                }.disabled(model.busy)
                if let worn {
                    slide("Further out", worn.out, -5...5, 0, { String(format: "%.1f cm", $0) }) { $0.worn?.out = $1 }
                    if worn.spot == .whole { Toggle("Talks and blinks like them", isOn: Binding(get: { worn.still != true }, set: { v in set("Acting") { $0.worn?.still = v ? nil : true } })).toggleStyle(.checkbox).help("For characters with shape keys named like the iPhone's, such as jawOpen and eyeBlinkLeft") }
                } else { Text(HeadModel.ready ? "It follows the head of whoever is in the footage under it." : "It follows the head of whoever is in the footage under it. The first time, this downloads Google's face model (\(HeadModel.size) MB). Your video stays on this Mac.").foregroundStyle(Theme.faint.ui).fixedSize(horizontal: false, vertical: true) }
            }
            row(.turn, l, at); row(.tip, l, at)
            if worn == nil {
                slide("Keeps turning", m.spin, -180...180, 0, { abs($0) < 0.5 ? "Off" : "\(Int($0.rounded()))°/s" }) { $0.spin = $1 }
                Text("Or hold Option and drag it in the preview.").foregroundStyle(Theme.faint.ui)
            }
            Text("Light").foregroundStyle(Theme.second.ui)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) { ForEach(worn == nil ? ModelLook.Light.floating : [.shot] + ModelLook.Light.floating, id: \.self) { k in pick(k.title, m.light == k) { set("Light") { $0.light = k } } } }
            slide("Brightness", m.brightness, 0...3, 1, percent) { $0.brightness = $1 }
            slide("Light from", m.lightTurn, -180...180, 0, { "\(Int($0.rounded()))°" }) { $0.lightTurn = $1 }
            Text("Made of").foregroundStyle(Theme.second.ui)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) { ForEach(ModelLook.Finish.allCases, id: \.self) { k in pick(k.title, m.finish == k) { set("Material") { $0.finish = k } } } }
            if worn == nil { slide("Perspective", m.lens, 10...90, 32, { "\(Int($0.rounded()))°" }) { $0.lens = $1 } }
            Toggle(worn == nil ? "Shadow on the ground" : "Shadow on their face", isOn: Binding(get: { m.shadow }, set: { v in set("Shadow") { $0.shadow = v } })).toggleStyle(.checkbox)
            if !motions.isEmpty {
                Toggle("Play its animation", isOn: Binding(get: { m.plays }, set: { v in set("Model animation") { $0.plays = v } })).toggleStyle(.checkbox)
                if m.plays {
                    if motions.count > 1 { Menu(m.animation ?? "All that belong together") { Button("All that belong together") { set("Model animation") { $0.animation = nil } }; ForEach(motions, id: \.self) { n in Button(n) { set("Model animation") { $0.animation = n } } } }.menuStyle(.button).controlSize(.small) }
                    slide("Its speed", m.pace, 0.1...4, 1, { String(format: "%.1f×", $0) }) { $0.pace = $1 }
                }
            }
        }
    }
    private static let cleans: [(String, Double?)] = [("Off", nil), ("Light", 0.3), ("Medium", 0.8), ("Strong", 1)]
    // MARK: Keyframes

    private func keyframes(_ l: Look, _ at: Double) -> some View {
        let half = model.project.rate.frame / 2, here = l.keys.values.flatMap { $0 }.first { abs($0.time - at) < 0.05 }
        return Fold(title: "Keyframes", open: true) {
            HStack(spacing: 6) {
                Button { model.jumpKey(forward: false) } label: { Image(systemName: "chevron.left") }.disabled(!l.keyTimes.contains { $0 < at - half }).help("Previous keyframe (\(Shortcut.name(Shortcut.previousKey.key)))").accessibilityLabel("Previous keyframe")
                Button { model.jumpKey(forward: true) } label: { Image(systemName: "chevron.right") }.disabled(!l.keyTimes.contains { $0 > at + half }).help("Next keyframe (\(Shortcut.name(Shortcut.nextKey.key)))").accessibilityLabel("Next keyframe")
                if let here {
                    Text("Then").foregroundStyle(Theme.second.ui)
                    Menu((here.ease ?? .smooth).title) { ForEach(Ease.allCases, id: \.self) { e in Button(e.title) { model.look("Keyframe movement") { $0.setEase(e, near: at) } } } }.menuStyle(.button).fixedSize().help("How it moves from here to the next keyframe")
                } else { Text("\(l.keyTimes.count) in this clip").foregroundStyle(Theme.faint.ui) }
                Spacer()
            }.controlSize(.small)
        }
    }

    // MARK: Colour tools

    private var matchMenu: some View {
        let on = model.targets, placed = model.cut?.placed ?? [], here = placed.first { on.contains($0.segment.id) }?.index
        var seen: Set<UUID> = [], picks: [(String, UUID)] = []
        if let here { if here > 0 { picks.append(("The clip before", placed[here - 1].segment.id)) }; if here + 1 < placed.count { picks.append(("The clip after", placed[here + 1].segment.id)) } }
        for p in placed where !on.contains(p.segment.id) && model.project.clip(p.segment.source)?.hasVideo == true && model.project.clip(p.segment.source)?.isSolid == false && seen.insert(p.segment.source).inserted { picks.append(("\(model.project.clip(p.segment.source)?.name ?? "Clip") at \(MANIAIC.clock(p.at))", p.segment.id)) }
        return Menu("Match to") { ForEach(picks, id: \.0) { x in Button(x.0) { model.autoColour(matching: x.1) } } }.menuStyle(.button).fixedSize().disabled(picks.isEmpty).help("Makes this clip's colour look like another's")
    }
    @ViewBuilder private func oneColour(_ l: Look) -> some View {
        HStack(spacing: 7) {
            ForEach([("Red", 0.0), ("Orange", 30), ("Yellow", 55), ("Green", 120), ("Cyan", 185), ("Blue", 220), ("Pink", 315)], id: \.0) { n, h in
                Button { model.look("One colour") { if $0.pick == nil { $0.pick = ColourPick(hue: h) } else { $0.pick!.hue = h } } } label: { Circle().fill(Color(hue: h / 360, saturation: 0.8, brightness: 0.9)).frame(width: 16, height: 16).overlay(Circle().strokeBorder(.white, lineWidth: l.pick.map { abs($0.hue - h) < 8 } == true ? 2 : 0)) }.buttonStyle(.plain).help(n).accessibilityLabel(n)
            }
            Spacer(minLength: 0)
            Button { if model.playing { model.togglePlay() }; model.pickingColour.toggle() } label: { Image(systemName: "eyedropper") }.controlSize(.small).help("Pick it from the picture").accessibilityLabel("Pick from the picture")
            if l.pick != nil { Button("Off") { model.look("One colour off") { $0.pick = nil } }.controlSize(.small) }
        }
        if let p = l.pick {
            pickRow("Which colour", p.hue, 0...360, -1, { "\(Int($0))°" }) { $0.hue = $1 }; pickRow("How close", p.width, 5...90, 25, { "\(Int($0))°" }) { $0.width = $1 }
            pickRow("Change to", p.turn, -180...180, 0, { "\(Int($0))°" }) { $0.turn = $1 }; pickRow("Strength", p.saturation, 0...2, 1, percent) { $0.saturation = $1 }; pickRow("Brightness", p.brightness, -1...1, 0, percent) { $0.brightness = $1 }
            pickRow("Everything else", p.rest, 0...1, 1, percent) { $0.rest = $1 }
            Text("Greys and dull colours are left alone. Set “Everything else” to 0% to keep only this colour.").foregroundStyle(Theme.faint.ui).fixedSize(horizontal: false, vertical: true)
        } else { Text("Change one colour and leave the rest.").foregroundStyle(Theme.faint.ui) }
    }
    private func pickRow(_ t: String, _ v: Double, _ r: ClosedRange<Double>, _ n: Double, _ f: @escaping (Double) -> String, _ set: @escaping (inout ColourPick, Double) -> Void) -> some View {
        SliderRow(title: t, value: v, range: r, neutral: n, text: f, set: { x in model.look("One colour", live: true) { if var p = $0.pick { set(&p, x); $0.pick = p } } }, done: model.endLive)
    }
    private func setGrade(_ n: String, _ g: Grade) { model.look(n, live: true) { $0.grade = g.isPlain ? nil : g } }

    @ViewBuilder private func lut(_ l: Look) -> some View {
        HStack {
            Menu(l.lut?.name ?? "None") { Button("None") { model.look("Colour look") { $0.lut = nil } }; ForEach(model.luts, id: \.path) { x in Button(x.name) { model.look("Colour look") { $0.lut = x } } } }.menuStyle(.button).controlSize(.small)
            Button("Add .cube…") { model.importLUT() }.controlSize(.small)
        }
        if let x = l.lut { SliderRow(title: "Strength", value: x.strength, range: 0...1, neutral: 1, text: percent, set: { v in model.look("Look strength", live: true) { $0.lut?.strength = v } }, done: model.endLive) }
    }
    @ViewBuilder private func background(_ l: Look) -> some View {
        HStack(spacing: 6) {
            pick("Keep", l.backdrop == nil) { model.look("Background") { $0.backdrop = nil } }
            ForEach(Backdrop.Kind.allCases, id: \.self) { k in pick(k.title, l.backdrop?.kind == k) { model.look("Background") { let c = $0.backdrop?.cut; $0.backdrop = Backdrop(k); $0.backdrop!.cut = c } } }
        }
        if let b = l.backdrop {
            if b.kind == .blur { SliderRow(title: "Blur", value: b.amount, range: 0...1, neutral: 0.5, text: percent, set: { v in model.look("Background blur", live: true) { $0.backdrop?.amount = v } }, done: model.endLive) }
            if b.kind == .color { Swatches(title: "Colour", hex: b.color) { h in model.look("Background colour") { $0.backdrop?.color = h } } }
            cutout(b.cut) { c in { $0.backdrop?.cut = c } }
            Text("Finds people in the picture, on this Mac. Works best with one person and good light.").foregroundStyle(Theme.faint.ui).fixedSize(horizontal: false, vertical: true)
        }
    }
    /// The edge between a person and what's behind them.
    @ViewBuilder private func cutout(_ c: Cutout?, _ put: @escaping (Cutout?) -> (inout Look) -> Void) -> some View {
        let c = c ?? Cutout(), keep: (Cutout) -> Cutout? = { $0 == Cutout() ? nil : $0 }
        SliderRow(title: "Edge", value: c.edge, range: -1...1, text: { abs($0) < 0.02 ? "As found" : $0 < 0 ? "\(Int(($0 * 100).rounded()))%" : "+\(Int(($0 * 100).rounded()))%" }, set: { v in var n = c; n.edge = abs(v) < 0.02 ? 0 : v; model.look("Cutout edge", live: true, put(keep(n))) }, done: model.endLive)
        SliderRow(title: "Softness", value: c.soft, range: 0...1, text: percent, set: { v in var n = c; n.soft = v; model.look("Cutout edge", live: true, put(keep(n))) }, done: model.endLive)
        Toggle("Careful with hair and fingers", isOn: Binding(get: { c.fine }, set: { v in var n = c; n.fine = v; model.look("Cutout quality", put(keep(n))) })).toggleStyle(.checkbox).help("Finer edges. Playback and exports get slower.")
    }
    @ViewBuilder private func behindRow(_ l: Look) -> some View {
        Fold(title: "Behind the person", open: l.behind != nil, changed: l.behind != nil, on: l.behind != nil, turn: { v in model.look(v ? "Put behind the person" : "Bring in front") { $0.behind = v ? Cutout() : nil } }) {
            if let c = l.behind { cutout(c) { n in { $0.behind = n ?? Cutout() } } }
            Text("Whoever is in the picture stays in front of this. Big words behind the head and shoulders work best.").foregroundStyle(Theme.faint.ui).fixedSize(horizontal: false, vertical: true)
        }
    }
    @ViewBuilder private func mask(_ l: Look) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
            shape("nosign", "No mask", l.mask == nil) { model.stopMask(); model.look("Mask") { $0.mask = nil } }
            ForEach(Mask.Shape.allCases, id: \.self) { k in shape(k.symbol, k == .drawn ? "Draw your own" : k.title, l.mask?.shape == k) { if k == .drawn { model.drawMask() } else { model.stopMask(); model.look("Mask") { if $0.mask == nil { $0.mask = Mask(k); $0.mask!.w = k == .split || k == .oval || k == .box ? 0.5 : 0.4 } else { $0.mask!.shape = k } } } } }
        }
        if l.mask?.shape == .drawn { HStack { Button("Draw again") { model.drawMask() }; Button(model.maskWork == .points ? "Done" : "Move the points") { model.maskWork = model.maskWork == .points ? nil : .points } }.controlSize(.small) }
        if let m = l.mask {
            maskRow("Across", m.x, -0.5...0.5) { $0.x = $1 }; maskRow("Up", m.y, -0.5...0.5) { $0.y = $1 }
            if m.shape != .split { maskRow("Width", m.w, 0.02...1.5) { $0.w = $1 }; maskRow("Height", m.h, 0.02...1.5) { $0.h = $1 } }
            maskRow("Soft edge", m.feather, 0...1) { $0.feather = $1 }
            SliderRow(title: "Turn", value: m.rotation, range: -180...180, text: { "\(Int($0))°" }, set: { v in model.look("Mask", live: true) { $0.mask?.rotation = v } }, done: model.endLive)
            Toggle("Keep the outside instead", isOn: Binding(get: { m.inverted }, set: { v in model.look("Invert mask") { $0.mask?.inverted = v } })).toggleStyle(.checkbox)
        }
    }
    private func maskRow(_ t: String, _ v: Double, _ r: ClosedRange<Double>, _ f: @escaping (inout Mask, Double) -> Void) -> some View { SliderRow(title: t, value: v, range: r, neutral: r.lowerBound < 0 ? 0 : -9, text: percent, set: { x in model.look("Mask", live: true) { if var m = $0.mask { f(&m, x); $0.mask = m } } }, done: model.endLive) }
    private func shape(_ s: String, _ t: String, _ on: Bool, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Image(systemName: s).font(.system(size: 15)).foregroundStyle((on ? Theme.accent : Theme.second).ui).frame(maxWidth: .infinity).frame(height: 32).background((on ? Theme.hover : Theme.raised).ui, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle()) }.buttonStyle(.plain).help(t).accessibilityLabel(t).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func pick(_ t: String, _ on: Bool, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Text(t).foregroundStyle((on ? Theme.text : Theme.second).ui).frame(maxWidth: .infinity).frame(height: 24).background((on ? Theme.hover : Theme.raised).ui, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

    private func row(_ p: Param, _ l: Look, _ at: Double) -> some View {
        let keys = l.keys[p] ?? [], here = keys.contains { abs($0.time - at) < 0.05 }, v = l.value(p, at: at)
        // Most sliders cover the useful middle of the range. Bigger values still work through the preview handles and Claude.
        let r: ClosedRange<Double> = p == .scale ? 0.1...3 : p == .x || p == .y ? -1...1 : p == .turn ? -180...180 : p.range
        return SliderRow(title: p.title, value: min(max(v, r.lowerBound), r.upperBound), range: r, neutral: p.neutral, text: { x in
            switch p { case .scale, .opacity, .saturation, .contrast, .cropLeft, .cropRight, .cropTop, .cropBottom, .sharpness, .blur: percent(x); case .rotation, .tiltX, .tiltY, .tip, .turn: "\(Int(x.rounded()))°"; case .exposure: String(format: "%+.1f", x); default: String(format: "%+d", Int((x * 100).rounded())) }
        }, set: { x in model.look(p.title, live: true) { if keys.isEmpty { $0[p] = x } else { $0.setKey(p, at: at, x) } } }, done: model.endLive,
        key: (here, !keys.isEmpty, { model.look(here ? "Remove keyframe" : "Keyframe") { if here { $0.removeKey(p, near: at); if $0.keys[p] == nil { $0[p] = v } } else { $0.setKey(p, at: at, v) } } }))
    }

    // MARK: The frame

    private func canvas(_ cut: Cut) -> some View {
        Fold(title: "Frame", open: false) {
            HStack(spacing: 6) {
                ForEach(Frame.Shape.allCases, id: \.self) { s in
                    let on = cut.canvas.shape == s, r = s.ratio ?? 16.0 / 9
                    Button { let p = model.project; model.edit("Frame shape") { $0.reshape(s, p) } } label: {
                        VStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 2.5).strokeBorder((on ? Theme.accent : Theme.second).ui, lineWidth: 1.5).frame(width: r >= 1 ? 26 : 26 * r, height: r >= 1 ? 26 / r : 26).frame(width: 28, height: 28)
                            Text(s == .source ? "Original" : s.rawValue).font(.system(size: 11)).foregroundStyle((on ? Theme.text : Theme.second).ui)
                        }.frame(maxWidth: .infinity).padding(.vertical, 7).background((on ? Theme.raised : Theme.card).ui, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(s.title).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            if cut.canvas.shape != .source { Toggle("Follow the speaker's face", isOn: Binding(get: { cut.canvas.followFace }, set: { v in model.edit("Follow face") { $0.canvas.followFace = v } })).toggleStyle(.checkbox) }
            Toggle("HDR", isOn: Binding(get: { cut.canvas.hdr == true }, set: { v in model.edit("HDR") { $0.canvas.hdr = v ? true : nil } })).toggleStyle(.checkbox).help("Keeps the bright highlights of footage filmed in HDR. Exports are 10-bit HEVC or ProRes.")
        }
    }
}

extension Look.Part {
    /// Anything moved, sized or turned.
    func uses(_ l: Look) -> Bool { let p: [Param] = [.scale, .x, .y, .rotation, .tiltX, .tiltY, .tip, .turn, .opacity]; return self == .position && (l.mirrored || l.fit != .auto || p.contains { l[$0] != $0.neutral || l.keys[$0] != nil }) }
}

/// How the clip arrives.
struct TransitionFold: View {
    @ObservedObject var model: AppModel
    let a: Transition
    private func live(_ name: String, _ change: @escaping (inout Transition) -> Void) { let ids = model.targets; model.live(name) { c in for i in c.segments.indices where ids.contains(c.segments[i].id) { if var t = c.segments[i].transition { change(&t); c.segments[i].transition = t } } } }
    private func set(_ name: String, _ change: @escaping (inout Transition) -> Void) { live(name, change); model.endLive() }
    var body: some View {
        Fold(title: "Transition", open: true, changed: a.duration != a.kind.length || a.way != nil || a.soundDB != nil, reset: { set("Reset transition") { $0 = Transition($0.kind, $0.kind.length, sound: $0.sound) } }) {
            HStack { Text(a.kind.title).font(.system(size: 12)); Spacer(); Button("Choose another") { model.browser = .transitions }.controlSize(.small) }
            SliderRow(title: "Length", value: a.duration, range: 0.1...2, neutral: a.kind.length, text: { String(format: "%.1f s", $0) }, set: { v in live("Transition length") { $0.duration = v } }, done: model.endLive)
            if a.kind.turns {
                HStack(spacing: 4) {
                    Text("Comes from").font(.system(size: 12)).foregroundStyle(Theme.second.ui); Spacer()
                    ForEach([(Transition.Way.left, "arrow.right"), (.right, "arrow.left"), (.top, "arrow.down"), (.bottom, "arrow.up")], id: \.0) { w, icon in
                        let on = (a.way ?? a.kind.usual) == w
                        Button { set("Transition direction") { $0.way = w } } label: { Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle((on ? Theme.text : Theme.second).ui).frame(width: 28, height: 24).background((on ? Theme.hover : Theme.raised).ui, in: RoundedRectangle(cornerRadius: 6)) }.buttonStyle(.plain).help(w.title).accessibilityLabel(w.title).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            HStack {
                Text("Sound").font(.system(size: 12)).foregroundStyle(Theme.second.ui); Spacer()
                Menu(a.sound ?? "None") {
                    Button("None") { set("Transition sound") { $0.sound = nil } }
                    if let n = a.kind.sound { Button("\(n), suits this one") { set("Transition sound") { $0.sound = n } } }
                    Divider()
                    ForEach(SoundEffect.Group.allCases, id: \.self) { g in Menu(g.rawValue) { ForEach(SoundEffect.all.filter { $0.group == g }, id: \.id) { e in Button(e.title) { set("Transition sound") { $0.sound = e.title } } } } }
                }.menuStyle(.button).controlSize(.small).fixedSize()
            }
            if a.sound != nil { SliderRow(title: "Loudness", value: a.soundDB ?? -6, range: -30...6, neutral: -6, text: { String(format: "%.0f dB", $0) }, set: { v in live("Transition loudness") { $0.soundDB = v } }, done: model.endLive) }
            HStack { Button("Use on every join") { model.transition(a, everywhere: true) }.buttonStyle(PillButton()); Button("Remove") { model.transition(nil as Transition?) }.buttonStyle(PillButton()) }
        }
    }
}

/// One section of the panel. A dot says something in it was changed, an arrow puts it back, and a switch rests it.
struct Fold<C: View>: View {
    let title: String, changed: Bool, reset: (() -> Void)?, on: Bool?, turn: (Bool) -> Void, content: () -> C
    @AppStorage private var stored: Int
    private let first: Bool
    init(title: String, open: Bool, changed: Bool = false, reset: (() -> Void)? = nil, on: Bool? = nil, turn: @escaping (Bool) -> Void = { _ in }, @ViewBuilder content: @escaping () -> C) {
        self.title = title; first = open; self.changed = changed; self.reset = reset; self.on = on; self.turn = turn; self.content = content
        _stored = AppStorage(wrappedValue: 0, "fold.\(title)")
    }
    private var open: Bool { stored == 0 ? first : stored > 0 }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button { stored = open ? -1 : 1 } label: { HStack(spacing: 7) { Text(title).font(.system(size: 13, weight: .semibold)); if changed { Circle().fill(Theme.accent.ui).frame(width: 6, height: 6).accessibilityLabel("Changed") }; Spacer(minLength: 0) }.contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("\(title)\(changed ? ", changed" : "")")
                if changed, let reset { Button(action: reset) { Image(systemName: "arrow.counterclockwise").font(.system(size: 11)).foregroundStyle(Theme.second.ui) }.buttonStyle(IconButton(size: 22)).help("Put \(title.lowercased()) back to how it was").accessibilityLabel("Reset \(title.lowercased())") }
                if let on { Toggle("", isOn: Binding(get: { on }, set: turn)).toggleStyle(.switch).controlSize(.mini).labelsHidden().help(on ? "Switch off for now. The settings stay." : "Switch back on").accessibilityLabel("\(title) on") }
                Button { stored = open ? -1 : 1 } label: { Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.faint.ui).rotationEffect(.degrees(open ? 0 : -90)).frame(width: 14, height: 22).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityHidden(true)
            }.frame(height: 24)
            if open { VStack(alignment: .leading, spacing: 8, content: content).opacity(on == false ? 0.45 : 1).padding(.bottom, 4) }
        }.padding(.horizontal, 16).padding(.vertical, 8).overlay(alignment: .top) { Rectangle().fill(Theme.hairline.ui).frame(height: 1) }.id(title)
    }
}

/// A smaller fold inside a section.
struct Within<C: View>: View {
    let title: String, changed: Bool
    @ViewBuilder var content: C
    @ViewState private var open: Bool?
    var body: some View {
        let is_ = open ?? changed
        VStack(alignment: .leading, spacing: 8) {
            Button { open = !is_ } label: { HStack(spacing: 7) { Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.faint.ui).rotationEffect(.degrees(is_ ? 90 : 0)).frame(width: 9); Text(title).foregroundStyle((changed ? Theme.text : Theme.second).ui); if changed { Circle().fill(Theme.accent.ui).frame(width: 5, height: 5) }; Spacer(minLength: 0) }.frame(height: 20).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(title)
            if is_ { content }
        }
    }
}

private struct TitleEditor: View {
    @ObservedObject var model: AppModel
    let id: UUID, title: TitleText
    private func set(_ n: String, live: Bool = false, _ f: @escaping (inout TitleText) -> Void) {
        let change: (inout Cut) -> Void = { c in if let i = c.items.firstIndex(where: { $0.id == id }), var t = c.items[i].title { f(&t); c.items[i].title = t } }
        if live { model.live(n, change) } else { model.edit(n, change) }
    }
    var body: some View {
        Fold(title: "Title", open: true) {
            TextEditor(text: Binding(get: { title.text }, set: { v in if v != title.text { set("Title text", live: true) { $0.text = String(v.prefix(500)) } } })).font(.system(size: 14)).scrollContentBackground(.hidden).padding(6).frame(height: 66).background(Theme.raised.ui, in: RoundedRectangle(cornerRadius: 8)).accessibilityLabel("Title text")
                .task(id: title.text) { try? await Task.sleep(for: .seconds(1)); if !Task.isCancelled { model.endTyping() } }
            HStack(spacing: 6) {
                Menu(title.font) { ForEach(TitleText.fonts, id: \.self) { f in Button(f) { set("Font") { $0.font = f } } } }.menuStyle(.button).controlSize(.small)
                Spacer(minLength: 0)
                ForEach(TitleText.Align.allCases, id: \.self) { a in Button { set("Align") { $0.align = a } } label: { Image(systemName: "text.align\(a.rawValue)").foregroundStyle((title.align == a ? Theme.accent : Theme.second).ui) }.buttonStyle(IconButton(size: 22)).accessibilityLabel("Align \(a.rawValue)") }
            }
            HStack {
                Menu("Letters: \(title.finish?.title ?? "Plain")") { Button("Plain") { set("Letters") { $0.finish = nil } }; Divider(); ForEach(LetterStyle.allCases, id: \.self) { f in Button(f.title) { set("Letters") { $0.finish = f; if f.tinted, $0.color == "#FFFFFF" { $0.color = f.colour } } } } }.menuStyle(.button).controlSize(.small).fixedSize()
                Spacer(minLength: 0)
            }
            SliderRow(title: "Text size", value: title.size, range: 0.02...0.35, neutral: 0.08, text: { "\(Int(($0 * 1000).rounded()))" }, set: { v in set("Text size", live: true) { $0.size = v } }, done: model.endLive)
            SliderRow(title: "Thickness", value: title.depth ?? 0, range: 0...1, text: { "\(Int(($0 * 100).rounded()))%" }, set: { v in set("Thickness", live: true) { $0.depth = v == 0 ? nil : v } }, done: model.endLive).help("Gives the letters depth. Lean or turn them in Position to see it.")
            if title.finish == nil { SliderRow(title: "Outline", value: title.outline, range: 0...1, text: { "\(Int(($0 * 100).rounded()))%" }, set: { v in set("Outline", live: true) { $0.outline = v } }, done: model.endLive) }
            HStack {
                Menu("Movement: \(title.motion?.title ?? "None")") { Button("None") { set("Title movement") { $0.motion = nil } }; ForEach(TextMotion.allCases, id: \.self) { m in Button(m.title) { set("Title movement") { $0.motion = m } } } }.menuStyle(.button).controlSize(.small).fixedSize()
                Spacer()
                Toggle("Side bar", isOn: Binding(get: { title.bar != nil }, set: { v in let c = model.brand?.main ?? "#FFB454"; set("Side bar") { $0.bar = v ? c : nil } })).toggleStyle(.checkbox)
                if let b = title.bar { Swatches(title: "", hex: b) { h in set("Bar colour") { $0.bar = h } } }
            }
            HStack(spacing: 16) {
                if title.finish?.tinted ?? true { Swatches(title: "Letters", hex: title.color) { h in set("Colour") { $0.color = h } } }
                Toggle("Shadow", isOn: Binding(get: { title.shadow }, set: { v in set("Shadow") { $0.shadow = v } })).toggleStyle(.checkbox)
                Toggle("Box", isOn: Binding(get: { title.box != nil }, set: { v in set("Box") { $0.box = v ? "#111113CC" : nil } })).toggleStyle(.checkbox)
                if let b = title.box { Swatches(title: "", hex: b) { h in set("Box colour") { $0.box = h } } }
            }
        }
    }
}
