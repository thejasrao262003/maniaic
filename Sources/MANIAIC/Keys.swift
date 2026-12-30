import SwiftUI
import ManiaicCore

extension Shortcut {
    /// Where it's listed.
    enum Group: String, CaseIterable { case play = "Playing", cut = "Cutting", marks = "Marks and ranges", add = "Adding", see = "Looking around" }
    var group: Group {
        switch self {
        case .play, .back, .pause, .forward, .start, .end, .previous, .next, .previousKey, .nextKey, .loop: .play
        case .split, .delete, .trimStart, .trimEnd, .joinHere, .joinEarlier, .joinLater, .lift, .off, .mute, .snap: .cut
        case .marker, .markIn, .markOut, .clearMarks: .marks
        case .title, .still, .adjustment, .insert, .overwrite, .onTop, .append: .add
        case .big: .see
        }
    }
    /// Keys that don't change.
    static let fixed: [(Group, String, String)] = [
        (.play, "Back or forward one frame", "← →"), (.cut, "Undo, redo", "⌘Z  ⇧⌘Z"), (.cut, "Copy, paste, duplicate", "⌘C  ⌘V  ⌘D"), (.cut, "Paste colour, position, effects and volume", "⌥⌘V"),
        (.cut, "Slip: show another part of the footage", "⌥ drag"), (.cut, "Slide between its neighbours", "⌥⌘ drag"), (.cut, "Pick several clips", "⇧ click"),
        (.add, "Add recordings", "⌘I"), (.add, "Add pictures, music, 3D or B-roll", "⇧⌘I"), (.add, "Record yourself or the screen", "⇧⌘R"),
        (.see, "Script", "⌘J"), (.see, "Chat about what's selected", "⌘K"), (.see, "Send Claude a snapshot", "⇧⌘K"), (.see, "Tight, Story, Natural", "⌘1  ⌘2  ⌘3"), (.see, "Timeline, mixer", "⌥⌘1  ⌥⌘2"),
        (.see, "Zoom the timeline or preview", "⌘ scroll"), (.see, "Export", "⌘E"), (.see, "This list", "⌘/"),
    ]
}

/// Every key, to look up and to change.
struct KeysSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @ViewState private var query = ""
    @ViewState private var change = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack { Text("Keyboard shortcuts").font(.system(size: 17, weight: .semibold)); Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }.padding(.bottom, 12)
            SearchField(text: $query, prompt: "Find a shortcut").padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Shortcut.Group.allCases, id: \.self) { g in
                        let own = Shortcut.allCases.filter { $0.group == g && finds(query, $0.title, g.rawValue) }, set = Shortcut.fixed.filter { $0.0 == g && finds(query, $0.1, g.rawValue) }
                        if !own.isEmpty || !set.isEmpty {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(g.rawValue).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.second.ui).padding(.bottom, 4)
                                ForEach(own) { s in KeyRow(s: s, change: $change).frame(height: 30); line }
                                ForEach(set, id: \.1) { s in HStack { Text(s.1); Spacer(); Text(s.2).foregroundStyle(Theme.second.ui) }.frame(height: 30); line }
                            }
                        }
                    }
                }.padding(.vertical, 8)
            }
            HStack { Text("Click a key to change it.").foregroundStyle(Theme.faint.ui); Spacer(); if change >= 0, !Shortcut.custom.isEmpty { Button("Put them all back") { Shortcut.custom = [:]; change += 1 } } }.font(.system(size: 12)).padding(.top, 10)
        }.font(.system(size: 13)).padding(22).frame(width: 520, height: 600)
    }
    private var line: some View { Rectangle().fill(Theme.hairline.ui).frame(height: 1) }
}

/// Shown once, with the first project.
struct MovesCard: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("A few moves to start").font(.system(size: 15, weight: .semibold)).padding(.bottom, 10)
            if !model.sentences.isEmpty { move("Select words in the script and press Delete to cut them from the video", "⌫") }
            move("Play or pause", Shortcut.name(Shortcut.play.key)); move("Split the clip at the playhead", Shortcut.name(Shortcut.split.key)); move("Tell Claude what to change", "⌘K"); move("Undo anything, by you or by Claude", "⌘Z")
            HStack { Button("All shortcuts") { close(); model.sheet = .keys }.buttonStyle(PillButton()); Spacer(); Button("Got it") { close() }.buttonStyle(PillButton(main: true)) }.padding(.top, 12)
        }.padding(18).frame(width: 340).background(Theme.raised.ui, in: RoundedRectangle(cornerRadius: 14, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline.ui)).shadow(color: .black.opacity(0.5), radius: 24, y: 8)
    }
    private func close() { model.showMoves = false; UserDefaults.standard.set(true, forKey: "sawMoves") }
    private func move(_ t: String, _ k: String) -> some View {
        HStack(spacing: 12) { Text(t).fixedSize(horizontal: false, vertical: true); Spacer(minLength: 0); Text(k).font(.system(size: 12, weight: .medium)).padding(.horizontal, 8).frame(height: 22).background(Theme.hover.ui, in: RoundedRectangle(cornerRadius: 5)) }.font(.system(size: 13)).padding(.vertical, 5)
    }
}
