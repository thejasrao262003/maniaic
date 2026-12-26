import SwiftUI
import DirectorCore

/// One strip per track, plus the whole mix. Meters move while the cut plays.
struct MixerView: View {
    @ObservedObject var model: AppModel
    @StateObject private var levels = Levels()
    var body: some View {
        if let cut = model.cut {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(cut.channels(model.project), id: \.self) { ch in Strip(model: model, levels: levels, name: ch, c: cut.mixer[ch] ?? Channel()) }
                    Master(model: model, levels: levels, gain: cut.gainDB)
                }.padding(.horizontal, 12).padding(.bottom, 12)
            }.scrollIndicators(.never)
            .onAppear { levels.start(model) }.onDisappear { levels.stop() }
        }
    }

    @MainActor final class Levels: ObservableObject {
        @Published var db: [String: Double] = [:]
        private var timer: Timer?
        func start(_ m: AppModel) {
            timer = Timer.scheduledTimer(withTimeInterval: 1 / 20, repeats: true) { [weak self, weak m] _ in MainActor.assumeIsolated {
                guard let self, let m else { return }
                let now = m.playing ? m.meters.take() : [:]
                var next: [String: Double] = [:]
                // Fall smoothly, jump up at once.
                for k in Set(now.keys).union(self.db.keys) { let v = max(now[k] ?? -90, (self.db[k] ?? -90) - 3); if v > -70 { next[k] = v } }
                if next != self.db { self.db = next }
            } }
        }
        func stop() { timer?.invalidate(); timer = nil }
    }

    /// Meters read each track after its fader, fades and ducking.
    static func height(_ db: Double) -> Double { max(0, min(1, (db + 54) / 60)) }

    private struct Meter: View {
        let db: Double
        var body: some View {
            Canvas { c, size in
                let whole = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.width / 2), h = size.height * MixerView.height(db)
                c.fill(whole, with: .color(Theme.base.ui))
                c.clip(to: whole)
                c.fill(Path(CGRect(x: 0, y: size.height - h, width: size.width, height: h)), with: .linearGradient(Gradient(stops: [.init(color: Theme.wave.ui, location: 0), .init(color: Theme.wave.ui, location: 0.68), .init(color: Theme.accent.ui, location: 0.8), .init(color: Theme.hot.ui, location: 0.92)]), startPoint: CGPoint(x: 0, y: size.height), endPoint: .zero))
            }.frame(width: 7).accessibilityHidden(true)
        }
    }

    /// A vertical fader, drawn by hand because macOS sliders only lie flat.
    private struct Fader: View {
        let value: Double, range: ClosedRange<Double>, label: String, set: (Double) -> Void, done: () -> Void
        @ViewState private var from: Double?
        var body: some View {
            GeometryReader { g in
                let h = g.size.height - 22, span = range.upperBound - range.lowerBound, y = (1 - (value - range.lowerBound) / span) * h
                ZStack(alignment: .top) {
                    Capsule().fill(Theme.base.ui).frame(width: 4).frame(maxWidth: .infinity)
                    Rectangle().fill(Theme.faint.ui).frame(width: 16, height: 1).offset(y: (1 - (0 - range.lowerBound) / span) * h + 11)
                    RoundedRectangle(cornerRadius: 4).fill(Theme.hover.ui).overlay(Rectangle().fill(Theme.text.ui).frame(height: 1.5).padding(.horizontal, 4)).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.hairline.ui)).frame(width: 30, height: 22).shadow(color: .black.opacity(0.35), radius: 3, y: 1).offset(y: y)
                }.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 1).onChanged { d in
                        let start = from ?? value; from = start
                        let v = start - d.translation.height / h * span
                        set(abs(v) < 0.6 ? 0 : min(max(v, range.lowerBound), range.upperBound))
                    }.onEnded { _ in from = nil; done() })
                    .onTapGesture(count: 2) { set(0); done() }
            }.frame(width: 34).accessibilityElement().accessibilityLabel(label).accessibilityValue(String(format: "%.1f decibels", value))
                .accessibilityAdjustableAction { set(min(max(value + ($0 == .increment ? 1 : -1), range.lowerBound), range.upperBound)); done() }
        }
    }

    private struct Strip: View {
        @ObservedObject var model: AppModel
        @ObservedObject var levels: Levels
        let name: String, c: Channel
        private var title: String { name == "voice" ? "Voice" : name.prefix(1).uppercased() + name.dropFirst() }
        private func set(_ f: @escaping (inout Channel) -> Void) { model.live("Mixer") { cut in var x = cut.mixer[name] ?? Channel(); f(&x); cut.mixer[name] = x == Channel() ? nil : x } }
        private func press(_ f: @escaping (inout Channel) -> Void) { set(f); model.endLive() }
        var body: some View {
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 6) {
                    HStack(spacing: 6) { Fader(value: c.gainDB, range: -48...12, label: "\(title) fader", set: { v in set { $0.gainDB = v } }, done: model.endLive); Meter(db: levels.db[name] ?? -90) }
                    Text(String(format: "%+.1f", c.gainDB)).font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.second.ui)
                }
                ScrollView { VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Text(title).font(.system(size: 12, weight: .semibold)); Spacer(minLength: 4)
                        toggle("M", c.mute, Theme.hot, "Mute \(title)") { press { $0.mute.toggle() } }
                        toggle("S", c.solo, Theme.accent, "Solo \(title)") { press { $0.solo.toggle() } }
                    }.padding(.bottom, 2)
                    knob("Treble", c.high, -12...12) { v in set { $0.high = v } }
                    knob("Mids", c.mid, -12...12) { v in set { $0.mid = v } }
                    knob("Bass", c.low, -12...12) { v in set { $0.low = v } }
                    knob("Compress", c.compress, 0...1, pct: true) { v in set { $0.compress = v } }
                    knob("Gate", c.gate ?? 0, 0...1, pct: true) { v in set { $0.gate = v == 0 ? nil : v } }.help("Quietens the room between words")
                    knob("De-ess", c.deess ?? 0, 0...1, pct: true) { v in set { $0.deess = v == 0 ? nil : v } }.help("Softens sharp S sounds")
                    knob("Pan", c.pan, -1...1, pan: true) { v in set { $0.pan = v } }
                }.frame(width: 178) }.scrollIndicators(.never).scrollBounceBehavior(.basedOnSize).frame(width: 178)
                ScrollView { PlugInList(model: model, channel: name, title: title, plugins: c.plugins ?? []) }.scrollIndicators(.never).scrollBounceBehavior(.basedOnSize).frame(width: c.plugins == nil ? 80 : 168)
            }.padding(12).frame(maxHeight: .infinity).background(Theme.raised.ui.opacity(0.55), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        private func toggle(_ t: String, _ on: Bool, _ col: NSColor, _ label: String, _ go: @escaping () -> Void) -> some View {
            Button(action: go) { Text(t).font(.system(size: 10, weight: .bold)).foregroundStyle((on ? Theme.base : Theme.second).ui).frame(width: 20, height: 18).background((on ? col : Theme.hover).ui, in: RoundedRectangle(cornerRadius: 4)) }.buttonStyle(.plain).help(label).accessibilityLabel(label).accessibilityAddTraits(on ? .isSelected : [])
        }
        private func knob(_ t: String, _ v: Double, _ r: ClosedRange<Double>, pct: Bool = false, pan: Bool = false, _ set: @escaping (Double) -> Void) -> some View {
            HStack(spacing: 6) {
                Text(t).foregroundStyle((v == 0 ? Theme.second : Theme.text).ui).frame(width: 56, alignment: .leading).onTapGesture(count: 2) { set(0); model.endLive() }
                Slider(value: Binding(get: { v }, set: { x in set(abs(x) < (r.upperBound - r.lowerBound) * 0.03 ? 0 : x) }), in: r, onEditingChanged: { if !$0 { model.endLive() } }).controlSize(.mini).tint(Theme.second.ui).accessibilityLabel("\(title) \(t)")
                Text(pct ? "\(Int(v * 100))%" : pan ? (v == 0 ? "C" : "\(v < 0 ? "L" : "R")\(Int(abs(v) * 100))") : String(format: "%+.0f", v)).monospacedDigit().foregroundStyle(Theme.second.ui).frame(width: 32, alignment: .trailing)
            }.font(.system(size: 11)).frame(height: 21)
        }
    }

    private struct Master: View {
        @ObservedObject var model: AppModel
        @ObservedObject var levels: Levels
        let gain: Double
        var body: some View {
            // The loudest strip. Close to the mix, without another tap.
            let top = levels.db.values.max() ?? -90
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 6) {
                    HStack(spacing: 6) { Fader(value: gain, range: -48...24, label: "Whole mix fader", set: { v in model.live("Mix level") { $0.gainDB = v } }, done: model.endLive); Meter(db: top) }
                    Text(String(format: "%+.1f", gain)).font(.system(size: 11).monospacedDigit()).foregroundStyle((top > -0.5 ? Theme.hot : Theme.second).ui)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Whole mix").font(.system(size: 12, weight: .semibold))
                    Menu("Match loudness") { ForEach(Loudness.Target.allCases, id: \.self) { t in Button(t.title) { model.matchLoudness(t) } } }.menuStyle(.button).controlSize(.small).fixedSize().disabled(model.busy)
                    Text(top > -0.5 ? "Too loud: this will distort." : "Matching measures the finished mix, then sets this fader.").font(.system(size: 11)).foregroundStyle((top > -0.5 ? Theme.hot : Theme.faint).ui).fixedSize(horizontal: false, vertical: true)
                }.frame(width: 140, alignment: .leading)
            }.padding(12).frame(maxHeight: .infinity).background(Theme.raised.ui, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
    }
}
