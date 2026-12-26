import AVFoundation
import CoreAudioKit
import SwiftUI
import DirectorCore

/// Audio Units on one mixer strip.
struct PlugInList: View {
    @ObservedObject var model: AppModel
    let channel: String, title: String, plugins: [PlugIn]
    @ViewState private var known: [PlugIn] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack { Text("Plug-ins").foregroundStyle((plugins.isEmpty ? Theme.second : Theme.text).ui); Spacer()
                Menu { ForEach(makers, id: \.0) { m, l in Menu(m) { ForEach(l) { p in Button(p.name) { model.add(p, to: channel) } } } } } label: { Image(systemName: "plus") }
                    .menuStyle(.button).buttonStyle(IconButton(size: 20)).menuIndicator(.hidden).fixedSize().help("Add an Audio Unit to \(title)").accessibilityLabel("Add a plug-in to \(title)")
            }.frame(height: 22)
            ForEach(plugins) { p in
                let here = known.isEmpty || known.contains { $0.type == p.type && $0.subtype == p.subtype && $0.manufacturer == p.manufacturer }
                HStack(spacing: 5) {
                    Button { model.plugIn("Plug-in on or off", p.id, channel) { $0.off.toggle() } } label: { Image(systemName: "power").font(.system(size: 9, weight: .bold)).foregroundStyle((p.off || !here ? Theme.faint : Theme.wave).ui) }.buttonStyle(IconButton(size: 18)).help(p.off ? "Turn on" : "Turn off").accessibilityLabel("\(p.off ? "Turn on" : "Turn off") \(p.name)")
                    Button { model.openPlugIn(p, channel) } label: { Text(p.name).lineLimit(1).truncationMode(.tail).foregroundStyle((p.off || !here ? Theme.faint : Theme.text).ui).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain).disabled(!here).help(here ? "Open \(p.name) by \(p.maker)" : "\(p.name) by \(p.maker) isn't on this Mac, so it's skipped")
                    Button { model.removePlugIn(p.id, channel) } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.faint.ui) }.buttonStyle(IconButton(size: 18)).help("Remove").accessibilityLabel("Remove \(p.name)")
                }.padding(.leading, 2).background(Theme.hover.ui.opacity(0.5), in: RoundedRectangle(cornerRadius: 5))
                if !here { Text("Not on this Mac").font(.system(size: 10)).foregroundStyle(Theme.accent.ui).padding(.leading, 24) }
            }
        }.font(.system(size: 11)).task { known = await Task.detached { PlugIns.all() }.value }
    }
    private var makers: [(String, [PlugIn])] { Dictionary(grouping: known) { $0.maker }.sorted { $0.key < $1.key }.map { ($0.key, $0.value) } }
}

extension AppModel {
    func plugIn(_ name: String, _ id: UUID, _ ch: String, live isLive: Bool = false, _ f: @escaping (inout PlugIn) -> Void) {
        let change: (inout Cut) -> Void = { c in if let i = c.mixer[ch]?.plugins?.firstIndex(where: { $0.id == id }) { f(&c.mixer[ch]!.plugins![i]) } }
        if isLive { live(name, change) } else { edit(name, change) }
    }
    func add(_ p: PlugIn, to ch: String) {
        var n = p; n.id = UUID()
        guard PlugIns.unit(n) != nil else { say("\(p.name) didn't start, so it wasn't added."); return }
        edit("Add \(p.name)") { c in var x = c.mixer[ch] ?? Channel(); x.plugins = (x.plugins ?? []) + [n]; c.mixer[ch] = x }
        openPlugIn(n, ch)
    }
    func removePlugIn(_ id: UUID, _ ch: String) {
        if plugWindow?.id == id { plugWindow?.close() }
        edit("Remove plug-in") { c in guard var x = c.mixer[ch] else { return }; x.plugins?.removeAll { $0.id == id }; if x.plugins?.isEmpty == true { x.plugins = nil }; c.mixer[ch] = x == Channel() ? nil : x }
    }
    func openPlugIn(_ p: PlugIn, _ ch: String) {
        plugWindow?.close()
        guard let u = PlugIns.shown(p) else { say("\(p.name) didn't open."); return }
        plugWindow = PlugInWindow(self, p, ch, u)
    }
}

/// A plug-in's own window, or plain sliders when it doesn't have one. Its settings go into the project as they change.
@MainActor final class PlugInWindow: NSObject, NSWindowDelegate {
    let id: UUID, channel: String
    private(set) var window: NSPanel?
    private let unit: PlugIns.Unit
    private weak var model: AppModel?
    private var timer: Timer?, kept: Data?, turned = Date.distantPast

    init(_ m: AppModel, _ p: PlugIn, _ ch: String, _ u: PlugIns.Unit) {
        id = p.id; channel = ch; unit = u; model = m; super.init(); kept = u.state()
        u.au.requestViewController { [weak self] v in DispatchQueue.main.async { MainActor.assumeIsolated { self?.show(p, v) } } }
    }
    private func show(_ p: PlugIn, _ own: NSViewController?) {
        guard model?.plugWindow === self else { return }
        let v = own ?? NSHostingController(rootView: PlugInSliders(unit: unit))
        let w = NSPanel(contentViewController: v); w.styleMask = [.titled, .closable, .utilityWindow, .resizable]; w.title = "\(p.name), \(channel)"; w.isFloatingPanel = true; w.hidesOnDeactivate = true; w.isReleasedWhenClosed = false; w.delegate = self
        if v.view.frame.width < 60 { w.setContentSize(NSSize(width: 380, height: 260)) }
        w.center(); w.orderFront(nil); window = w
        timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.keep() } }
    }
    /// Reads the settings back. Turning a knob undoes as one change.
    func keep() {
        guard let m = model, let now = m.cut?.mixer[channel]?.plugins?.first(where: { $0.id == id }) else { return }
        let was = kept, s = unit.state(); guard !PlugIns.same(s, was) else {
            // A busy Mac bunches these checks up, so it takes a real pause to end a change, not one quiet check.
            if Date().timeIntervalSince(turned) > 0.5 { m.endPlugIn() }; return
        }
        turned = Date(); kept = s; _ = now; m.plugIn("Plug-in settings", id, channel, live: true) { $0.state = s }
    }
    func close() { window?.close(); done(); if model?.plugWindow === self { model?.plugWindow = nil } }
    private func done() { guard timer != nil else { return }; keep(); timer?.invalidate(); timer = nil; model?.endPlugIn(); if model?.plugWindow === self { model?.plugWindow = nil } }
    func windowWillClose(_ n: Notification) { done() }
    /// After undo, what the plug-in has now is no longer news.
    func forget() { kept = unit.state() }
}

struct PlugInSliders: View {
    let unit: PlugIns.Unit
    @ViewState private var now = 0
    var body: some View {
        let s = unit.settings
        VStack(alignment: .leading, spacing: 4) {
            if s.isEmpty { Text("This plug-in has no settings to change.").foregroundStyle(Theme.faint.ui) }
            ScrollView { VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(s.enumerated()), id: \.0) { _, x in
                    HStack(spacing: 8) {
                        Text(x.name).lineLimit(1).frame(width: 120, alignment: .leading)
                        if x.most - x.least == 1, x.unit.isEmpty { Toggle("", isOn: Binding(get: { x.value > 0.5 }, set: { _ = unit.set(x.name, $0 ? 1 : 0); now += 1 })).labelsHidden(); Spacer() }
                        else { Slider(value: Binding(get: { x.value }, set: { _ = unit.set(x.name, $0); now += 1 }), in: x.least...max(x.least + 1e-6, x.most)).controlSize(.mini).accessibilityLabel(x.name) }
                        Text("\(x.value.formatted(.number.precision(.significantDigits(1...4)))) \(x.unit)").monospacedDigit().foregroundStyle(Theme.second.ui).frame(width: 84, alignment: .trailing)
                    }.frame(height: 24)
                }
            } }
        }.id(now).font(.system(size: 12)).padding(16).frame(minWidth: 380, minHeight: 120, maxHeight: 460).background(Theme.card.ui).foregroundStyle(Theme.text.ui)
    }
}
