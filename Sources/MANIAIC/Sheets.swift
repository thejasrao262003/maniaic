import SwiftUI
import UniformTypeIdentifiers
import ManiaicCore

/// What goes with the video when it's posted.
struct PostSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @ViewState private var copied = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack { Text("Ready to post").slate(18); Spacer(); if model.kit != nil { Button("Write it again") { model.kit = nil; model.writePost() }.disabled(model.busy) } }
            if let k = model.kit {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        part("Titles", k.titles.joined(separator: "\n")) { VStack(alignment: .leading, spacing: 4) { ForEach(k.titles, id: \.self) { t in Button { copy(t, t) } label: { HStack { Text(t).font(.system(size: 14, weight: .medium)).multilineTextAlignment(.leading); Spacer(); Text(copied == t ? "Copied" : "").foregroundStyle(Theme.wave.ui) }.padding(.vertical, 5).contentShape(Rectangle()) }.buttonStyle(.plain).help("Copy this title") } } }
                        part("Description", k.description) { Text(k.description).textSelection(.enabled).lineSpacing(3) }
                        if !k.chapters.isEmpty {
                            part("Chapters", k.chapterText) {
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(k.chapters, id: \.self) { c in HStack(alignment: .firstTextBaseline, spacing: 10) { Text(clock(c.time)).monospacedDigit().foregroundStyle(Theme.wave.ui).frame(width: 44, alignment: .leading); Text(c.title) } }
                                    Button("Put them on the timeline as markers") { model.markChapters(); dismiss() }.padding(.top, 4)
                                }
                            }
                        }
                        if !k.tags.isEmpty { part("Tags", k.tags.joined(separator: ", ")) { Text(k.tags.joined(separator: ", ")).foregroundStyle(Theme.second.ui) } }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VStack(spacing: 12) { if model.busy { ProgressView(); Text("Claude is reading the transcript") } else { Text("Claude writes titles, a description and chapters from the words in this cut.").foregroundStyle(Theme.second.ui); Button("Write them") { model.writePost() } } }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack { Text("Written by Claude. Read it before you post it.").font(.system(size: 12)).foregroundStyle(.secondary); Spacer(); if let k = model.kit { Button(copied == "all" ? "Copied" : "Copy everything") { copy(k.text, "all") } }; Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }.font(.system(size: 13)).padding(24).frame(width: 580, height: 620)
    }
    private func copy(_ s: String, _ k: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string); copied = k }
    private func part<C: View>(_ t: String, _ text: String, @ViewBuilder _ c: () -> C) -> some View { VStack(alignment: .leading, spacing: 8) { HStack { Text(t).font(.system(size: 13, weight: .semibold)); Spacer(); Button(copied == t ? "Copied" : "Copy") { copy(text, t) }.controlSize(.small) }; c() } }
}

struct BrandSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @ViewState private var b = Brand()
    private static let fonts = NSFontManager.shared.availableFontFamilies
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Brand kit").slate(18)
            // How titles will look.
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: [Theme.clipTop.ui, Theme.clip.ui], startPoint: .top, endPoint: .bottom)
                Text("Your headline").font(.custom(b.headline, size: 30)).foregroundStyle(Color(rgba: b.text)).shadow(radius: 4).frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack(spacing: 0) { Rectangle().fill(Color(rgba: b.main)).frame(width: 4); VStack(alignment: .leading, spacing: 1) { Text(b.name.isEmpty ? "Your name" : b.name); Text("What you do").opacity(0.75) }.font(.custom(b.body, size: 11)).foregroundStyle(Color(rgba: b.text)).padding(.horizontal, 9).padding(.vertical, 5).background(Color(rgba: b.back).opacity(0.9)) }.fixedSize().padding(14)
                if let l = b.logo, let i = NSImage(contentsOfFile: l) { Image(nsImage: i).resizable().scaledToFit().frame(width: 54, height: 40).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(14) }
            }.frame(height: 190).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            Form {
                TextField("Name", text: $b.name)
                HStack(spacing: 18) { Text("Colours"); Spacer(); Swatches(title: "Main", hex: b.main) { b.main = $0 }; Swatches(title: "Words", hex: b.text) { b.text = $0 }; Swatches(title: "Behind words", hex: b.back) { b.back = $0 } }
                Picker("Headlines", selection: $b.headline) { fonts(b.headline) }
                Picker("Everything else", selection: $b.body) { fonts(b.body) }
                HStack { Text("Logo"); Spacer(); if b.logo != nil { Button("Remove") { b.logo = nil } }; Button(b.logo == nil ? "Choose…" : "Replace…") { logo() } }
            }.formStyle(.grouped).scrollContentBackground(.hidden).scrollDisabled(true).padding(.horizontal, -20)
            HStack { if model.brand != nil, model.cut != nil { Button("Apply to this cut") { save(); model.applyBrand() } }; Spacer(); Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction); Button("Save") { save() }.keyboardShortcut(.defaultAction) }
        }.padding(24).frame(width: 540).onAppear { if let x = model.brand { b = x } }
    }
    @ViewBuilder private func fonts(_ now: String) -> some View { ForEach(Self.fonts.contains(now) ? Self.fonts : [now] + Self.fonts, id: \.self) { Text($0).tag($0) } }
    private func logo() { let p = NSOpenPanel(); p.allowedContentTypes = [.image]; p.message = "Choose a logo, ideally a PNG with a clear background"; if p.runModal() == .OK, let u = p.url { do { try b.setLogo(u) } catch { model.problem = error.localizedDescription } } }
    private func save() { do { try b.save(); model.brand = b; dismiss() } catch { model.problem = error.localizedDescription } }
}

/// Every change so far, and versions worth keeping.
struct HistoryPopover: View {
    @ObservedObject var model: AppModel
    @ViewState private var name = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                TextField("Name this version", text: $name).textFieldStyle(.roundedBorder).onSubmit(save)
                Button("Save", action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }.padding(14)
            if !model.project.versions.isEmpty {
                VStack(spacing: 0) { ForEach(model.project.versions.reversed().prefix(6)) { v in HStack { VStack(alignment: .leading, spacing: 1) { Text(v.name).lineLimit(1); Text(v.date.formatted(.relative(presentation: .named))).font(.system(size: 11)).foregroundStyle(Theme.faint.ui) }; Spacer(); Button("Go back to this") { model.restore(v) }.controlSize(.small) }.padding(.horizontal, 14).padding(.vertical, 6).contextMenu { Button("Delete this version") { model.delete(v) } } } }.padding(.bottom, 8)
            }
            Divider()
            let done = model.undoStack.map(\.0), names = ["Opened"] + done + model.redoStack.reversed().map(\.0)
            ScrollViewReader { p in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(names.enumerated()), id: \.0) { i, n in
                            Button { model.jump(to: i) } label: { HStack { Circle().fill(i == done.count ? Theme.accent.ui : .clear).frame(width: 6, height: 6); 
                                let who = n.hasPrefix(AppModel.byClaude) ? AppModel.byClaude : n.hasPrefix(AppModel.byOthers) ? AppModel.byOthers : nil
                                Text(who.map { String(n.dropFirst($0.count)) } ?? n).foregroundStyle((i > done.count ? Theme.faint : Theme.text).ui).lineLimit(1).truncationMode(.tail).help(n); Spacer(minLength: 8)
                                if i > 0 { if let who { Label(who == AppModel.byClaude ? "Claude" : "AI app", systemImage: "sparkles").labelStyle(.titleAndIcon).foregroundStyle(Theme.accent.ui).font(.system(size: 11)) } else { Text("You").foregroundStyle(Theme.faint.ui).font(.system(size: 11)) } } }.padding(.horizontal, 14).frame(height: 26).contentShape(Rectangle()) }.buttonStyle(.plain).id(i).accessibilityAddTraits(i == done.count ? .isSelected : [])
                        }
                    }.padding(.vertical, 6)
                }.onAppear { p.scrollTo(done.count, anchor: .center) }
            }.frame(height: min(300, Double(names.count) * 26 + 12))
        }.font(.system(size: 13)).frame(width: 320)
    }
    private func save() { let n = name.trimmingCharacters(in: .whitespaces); if !n.isEmpty { model.saveVersion(n); name = "" } }
}
