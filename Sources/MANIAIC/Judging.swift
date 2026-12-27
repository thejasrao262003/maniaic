import ManiaicCore
import SwiftUI

/// Where the app asks Jev, and what it does with the answers.
extension AppModel {
    /// Nil without a key, or when Jev can't be reached. Then the app says so and its own rules decide.
    func judged<T: Sendable>(_ ask: @Sendable (Jev) async throws -> T) async -> T? {
        guard let j = Jev.current() else { return nil }
        do { return try await ask(j) } catch {
            if !Task.isCancelled { banner = Banner(text: "\(error.localizedDescription) MANIAIC used its own rules instead.") }
            return nil
        }
    }

    /// Takes lines out of the open cut that weren't meant for the viewer, or are said better later on. The tight cut also loses tangents.
    func cleanUp() {
        guard let j = Jev.current() else { problem = "This needs a Jev key. Add yours in Settings, under Jev."; return }
        guard let cut, !busy else { return }
        let lines = sentences.filter { cut.covers($0.source, $0.span.mid) }, brief = project.brief, id = cut.id
        guard !lines.isEmpty else { banner = Banner(text: "There's no speech in this cut to read."); return }
        working = "Jev is reading the script"
        Task {
            defer { working = nil }
            do {
                let started = rev, r = try await j.read(lines, brief: brief)
                guard rev == started else { problem = "You edited the cut while Jev was reading, so nothing was changed. Try again."; return }
                var why: [Int: String] = [:]
                if cut.kind == .tight { for n in r.wander { why[n] = "Wanders off the subject" } }
                for n in r.again.keys { why[n] = "Said again in other words" }
                for n in r.asides { why[n] = "Not for the viewer" }
                let out = lines.filter { why[$0.id] != nil }, p = project
                guard !out.isEmpty else { banner = Banner(text: "Jev read \(lines.count) lines and found nothing to take out."); return }
                guard edit("Clean up with Jev", in: id, { c in for l in out.reversed() { c.cutWords(l.source, l.words, project: p, reason: why[l.id]!) } }) else { return }
                banner = Banner(text: "Took out \(out.count) line\(out.count == 1 ? "" : "s"). The script shows each one and why.", action: "Undo") { [weak self] in self?.undo() }
            } catch { problem = error.localizedDescription }
        }
    }
}

/// The key, and what it's for.
struct JevSettings: View {
    @ViewState private var setup = Jev.Setup.load()
    @ViewState private var typed = ""
    @ViewState private var said: String?
    @ViewState private var checking = false
    var body: some View {
        Section("Jev") {
            if let s = setup {
                Toggle("Use Jev for judgments about words", isOn: Binding(get: { s.on }, set: { v in store(Jev.Setup(key: s.key, on: v)) }))
                HStack { Text("Key ends in \(s.key.suffix(4))").foregroundStyle(.secondary); Spacer(); Button("Remove key") { Jev.Setup.remove(); setup = nil; said = nil } }
            } else {
                HStack {
                    SecureField("Key", text: $typed, prompt: Text("Paste your TypeSafe key")).onSubmit(add)
                    Button(checking ? "Checking" : "Add") { add() }.disabled(checking || typed.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Link("Get a key", destination: URL(string: "https://console.typesafe.ai/keys")!)
            }
            if let said { Text(said) }
            Text("Jev spots repeated takes, tangents and remarks to the crew, searches footage by meaning, picks shorts and places B-roll. While it's on, transcripts, file names and the names of things seen in your footage go to TypeSafe and count toward your usage. Video, pictures and sound stay on this Mac. The key is kept in a file only you can read.").foregroundStyle(.secondary)
        }
    }
    private func store(_ s: Jev.Setup) { do { try s.save(); setup = s } catch { said = error.localizedDescription } }
    private func add() {
        let s = Jev.Setup(key: typed); guard !s.key.isEmpty, !checking else { return }
        checking = true; said = nil
        Task { defer { checking = false }; do { try await Jev(key: s.key).check(); store(s); typed = "" } catch { said = error.localizedDescription } }
    }
}
