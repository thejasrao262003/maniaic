import ManiaicCore
import SwiftUI

/// One press lets another AI app edit MANIAIC projects.
struct ConnectSettings: View {
    @ViewState private var states: [ConnectApp: Connector.State] = [:]
    @ViewState private var busy: ConnectApp?
    @ViewState private var note: (app: ConnectApp, text: String, bad: Bool)?
    private var connector: Connector? { AppModel.toolServer.map { Connector(server: $0.path) } }

    var body: some View {
        Section {
            ForEach(ConnectApp.allCases) { a in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text(a.name); Spacer()
                        if busy == a { ProgressView().controlSize(.small) }
                        switch states[a] {
                        case .on: Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.system(size: 12)); Button("Disconnect") { press(a, off: true) }.accessibilityLabel("Disconnect \(a.name)")
                        case .old: Text("Points at another copy of MANIAIC").font(.system(size: 12)).foregroundStyle(.secondary); Button("Update") { press(a) }.accessibilityLabel("Update \(a.name)")
                        case .off: Button("Connect") { press(a) }.accessibilityLabel("Connect \(a.name)")
                        case .missing: Text("Not on this Mac").font(.system(size: 12)).foregroundStyle(.secondary)
                        case nil: EmptyView()
                        }
                    }.disabled(busy != nil)
                    if let note, note.app == a { Text(note.text).font(.system(size: 12)).foregroundStyle(note.bad ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
                }
            }
            if let u = AppModel.toolServer {
                HStack { Text("Another app that takes MCP servers? Give it this command.").foregroundStyle(.secondary); Spacer(); Button("Copy command") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(u.path, forType: .string) } }
            }
        } header: { Text("Edit from other AI apps") } footer: { Text("They can then open and edit your MANIAIC projects with the same tools as the chat here, and what they read goes to them. Only MANIAIC's own line in their settings is changed.").font(.system(size: 11)).foregroundStyle(.secondary) }
        .task { await look() }
    }
    private func look() async { guard let c = connector else { return }; states = await Task.detached { Dictionary(uniqueKeysWithValues: ConnectApp.allCases.map { ($0, c.state($0)) }) }.value }
    private func press(_ a: ConnectApp, off: Bool = false) {
        guard let c = connector, busy == nil else { return }; busy = a; note = nil
        Task {
            do { if off { try await c.disconnect(a) } else { try await c.connect(a) }; note = (a, off ? "Disconnected." : a.next, false) } catch { note = (a, error.localizedDescription, true) }
            await look(); busy = nil
        }
    }
}
