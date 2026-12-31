import ManiaicCore
import SwiftUI

/// The finishing touches suggested for a cut.
struct IdeaList { var ideas: [Idea], fromClaude = false }

extension AppModel {
    /// Suggestions from the joins and words, worked out here. Ones already put in stay on the list so they can come out again.
    func lookForIdeas() {
        guard let cut else { return }; let id = cut.id, p = project, had = kept(cut)
        Task {
            let l = await Task.detached(priority: .userInitiated) { [cache] in await Ideas.placed(Ideas.rules(cut, p), cut, p, cache: cache) }.value
            guard project.cuts.contains(where: { $0.id == id }) else { return }
            touches[id] = IdeaList(ideas: had + l.filter { i in !had.contains { $0.id == i.id } })
        }
    }
    func askClaudeForIdeas() {
        guard Planner.claudePath() != nil else { problem = "This needs Claude Code on your Mac. Install it from claude.com/claude-code and sign in. Everything else works without it."; return }
        guard let cut, thinking == nil else { return }; let id = cut.id, p = project
        thinking = Task {
            defer { thinking = nil }
            do {
                let l = await Ideas.placed(try await Ideas.claude(cut, p), cut, p, cache: cache); guard !Task.isCancelled, let now = project.cuts.first(where: { $0.id == id }) else { return }
                let had = kept(now); touches[id] = IdeaList(ideas: had + l.filter { i in !had.contains { $0.id == i.id } }, fromClaude: true)
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }
    private func kept(_ c: Cut) -> [Idea] { touches[c.id]?.ideas.filter { $0.isIn(c) } ?? [] }

    /// Puts suggestions in as one step that can be undone, then goes to the first.
    func add(_ l: [Idea]) {
        guard let cut, adding == nil else { return }; let id = cut.id, todo = l.filter { !$0.isIn(cut) && $0.time(in: cut) != nil }; guard let first = todo.first else { return }
        if playing { togglePlay() }
        adding = "ideas"
        Task {
            defer { adding = nil }
            do {
                var clips: [Idea.ID: SourceClip] = [:]
                for i in todo { let p = project; if let c = try await i.clip(p, cut) { if let have = project.clips.first(where: { $0.path == c.path }) { clips[i.id] = have } else { project.clips.append(c); thumbs.load(c); clips[i.id] = c } } }
                var n = 0; let rate = project.rate
                edit(todo.count == 1 ? "Add \(first.kind == .title ? "“\(first.name)”" : first.name.lowercased())" : "Add \(todo.count) finishing touches", in: id) { c in for i in todo where i.add(to: &c, clip: clips[i.id], rate: rate) { n += 1 } }
                guard self.cut?.id == id, let now = self.cut else { return }
                if let t = first.time(in: now) { seek(first.item.map { t + min(1, $0.length / 2) } ?? t) }
                if todo.count > 1 { banner = Banner(text: "Added \(n) finishing touch\(n == 1 ? "" : "es").", action: "Undo") { [weak self] in self?.undo() } }
            } catch { problem = error.localizedDescription }
        }
    }
    func takeOut(_ i: Idea) { edit("Take out \(i.kind == .title ? "“\(i.name)”" : i.name.lowercased())") { i.takeOut(of: &$0) } }
    func dismiss(_ i: Idea) { guard let id = cutID else { return }; touches[id]?.ideas.removeAll { $0.id == i.id } }
}

struct IdeasPanel: View {
    @ObservedObject var model: AppModel
    var body: some View {
        if let cut = model.cut, !cut.segments.isEmpty {
            let list = model.touches[cut.id], here = (list?.ideas ?? []).filter { $0.time(in: cut) != nil }, left = here.filter { !$0.isIn(cut) }
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Finishing touches").font(.system(size: 13, weight: .semibold))
                        Text(list?.fromClaude == true ? "From Claude, for \(cut.title)" : "From the joins and words in \(cut.title)").font(.system(size: 11)).foregroundStyle(Theme.faint.ui).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if model.adding == "ideas" { ProgressView().controlSize(.small).accessibilityLabel("Adding") }
                    Button(model.adding == "ideas" ? "Adding" : "Add all") { model.add(left) }.buttonStyle(PillButton()).disabled(left.isEmpty || model.adding != nil).help("Add everything on the list as one step")
                }.padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10)
                ScrollView {
                    VStack(spacing: 8) {
                        if here.isEmpty, list != nil, model.thinking == nil { Text(list!.fromClaude ? "Claude thinks this cut is fine as it is." : "Nothing stands out. Claude reads what's said, so it may find more.").font(.system(size: 13)).foregroundStyle(Theme.second.ui).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8) }
                        ForEach(here) { i in IdeaCard(idea: i, on: i.isIn(cut), at: i.time(in: cut) ?? 0, model: model) }
                    }.padding(.horizontal, 12).padding(.bottom, 12)
                }
                Divider().overlay(Theme.hairline.ui)
                VStack(alignment: .leading, spacing: 8) {
                    if model.thinking != nil {
                        HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Claude is reading the cut").font(.system(size: 13)); Spacer(); Button("Stop") { model.thinking?.cancel(); model.thinking = nil }.buttonStyle(PillButton()) }
                    } else {
                        HStack(spacing: 8) {
                            Button(list?.fromClaude == true ? "Ask Claude again" : "Ask Claude") { model.askClaudeForIdeas() }.buttonStyle(PillButton(main: list?.fromClaude != true))
                            Button("Look again") { model.lookForIdeas() }.buttonStyle(PillButton()).help("Work out new suggestions on this Mac")
                        }
                        Text("Claude gets the words, times and file names, never the video.").font(.system(size: 11)).foregroundStyle(Theme.faint.ui).fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }.task(id: cut.id) { if model.touches[cut.id] == nil { model.lookForIdeas() } }
        } else { Text("Suggestions show up here once there's a cut.").font(.system(size: 13)).foregroundStyle(Theme.second.ui).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity) }
    }
}

private struct IdeaCard: View {
    let idea: Idea, on: Bool, at: Double
    @ObservedObject var model: AppModel
    @ViewState private var over = false
    private var icon: String { switch idea.kind { case .transition: "square.righthalf.filled"; case .title: idea.item?.graphic == nil ? "textformat" : "square.stack.3d.up"; case .sound: "waveform"; case .music: "music.note" } }
    private var kind: String {
        switch idea.kind {
        case .transition: "Transition" + (idea.transition?.sound.map { ", with \($0.lowercased())" } ?? "")
        case .title: (idea.item?.graphic.map { $0.design.title } ?? "Title") + (idea.item?.look.behind != nil ? ", behind the speaker" : "") + (idea.sound.map { ", with \($0.lowercased())" } ?? "")
        case .sound: "Sound"
        case .music: "Music"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: icon).font(.system(size: 12, weight: .medium)).foregroundStyle((on ? Theme.accent : Theme.second).ui).frame(width: 18, height: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(idea.kind == .title ? "“\(idea.name)”" : idea.name).font(.system(size: 13, weight: .semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Text(kind).font(.system(size: 11)).foregroundStyle(Theme.faint.ui).lineLimit(1)
                }
                Spacer(minLength: 4)
                Button { model.seek(at) } label: { Text(clock(at, tenths: true)).font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.accent.ui) }.buttonStyle(.plain).help("Go to this moment")
            }
            Text(idea.why).font(.system(size: 12)).foregroundStyle(Theme.second.ui).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                if on { Button("Take out") { model.takeOut(idea) }.buttonStyle(PillButton()); Label("Added", systemImage: "checkmark").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.accent.ui).padding(.leading, 4) }
                else { Button("Add") { model.add([idea]) }.buttonStyle(PillButton(main: true)).disabled(model.adding != nil) }
                Spacer()
                Button { if model.playing { model.togglePlay() }; model.seek(max(0, at - 1)); model.togglePlay() } label: { Image(systemName: "play.fill").font(.system(size: 11)) }.buttonStyle(IconButton()).help("Play this moment").accessibilityLabel("Play this moment")
                if !on { Button { model.dismiss(idea) } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .medium)) }.buttonStyle(IconButton()).help("Not this one").accessibilityLabel("Not this one") }
            }
        }.padding(12).background((over ? Theme.raised : Theme.base).ui.opacity(over ? 0.7 : 0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder((on ? Theme.accent.withAlphaComponent(0.35) : Theme.hairline).ui)).onHover { over = $0 }
    }
}
