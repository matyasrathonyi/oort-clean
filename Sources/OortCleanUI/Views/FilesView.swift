// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The Files tab: the person chooses which of their folders to look at, then sees them as a Map and as a list of
// the largest and oldest files. Nothing is selected by default. A removal, its result and the offer of oort are
// states of this pane, never an element on top of it (docs/DESIGN.md, section 5).

import OortCleanCore
import SwiftUI

struct FilesView: View {
    var model: FilesModel
    @Environment(\.live) private var live
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static let mapHeight: CGFloat = 300 // off-scale: the Files Map's height
    static let listHeight: CGFloat = 330 // off-scale: the list's height; it scrolls inside

    private var anyChosen: Bool { model.folders.contains { $0.status != .notLooked } }
    private var paneActive: Bool { model.step != .none || model.offer != nil }

    var body: some View {
        Page(title: "Files") {
            if anyChosen && !paneActive {
                QuietButton(title: "Read again", enabled: !model.scanning) { Task { await model.scan() } }
            }
        } content: {
            if !anyChosen {
                chooser
            } else {
                header
                mapBlock
                switch (model.offer, CleanPaneState(model.step)) {
                case (let b?, _): OfferPane(model: model, bytes: b)
                case (nil, .review(let plan)): CleanReview(model: model, plan: plan)
                case (nil, .result(let step)): CleanResult(model: model, step: step, capacity: nil)
                case (nil, .none):
                    selectionBar
                    list
                    foldersBox
                    if !model.held.isEmpty { heldBox }
                }
            }
        }
        .task { await model.appear() }
        .animation(Motion.curve(Motion.glide), value: model.selection.isEmpty)
        .animation(Motion.curve(Motion.glide), value: paneActive)
    }

    // MARK: choosing

    private var chooser: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("Your own files live in folders macOS protects. Choose what oort clean looks at. It reads nothing else, and for Desktop, Documents and Downloads macOS asks you first.")
                .font(TypeStyle.sentence).foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
            folderGrid
            fullDiskLine
        }
    }

    private var folderGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: Space.s)], alignment: .leading, spacing: Space.s) {
            ForEach(model.folders) { f in FolderTile(folder: f, model: model) }
            Button { Task { await model.chooseOther() } } label: {
                HStack(spacing: Space.xs) {
                    Image(systemName: "folder.badge.plus").font(.system(size: TypeStyle.bodySize + 2))
                        .foregroundStyle(Palette.press).frame(width: Size.icon)
                    Text("Choose a folder").font(TypeStyle.medium).foregroundStyle(Palette.press)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Space.s)
                .frame(height: Size.row + Space.s)
                .background(Palette.box, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
        }
    }

    private var fullDiskLine: some View {
        HStack(spacing: Space.s) {
            Text("Full Disk Access shows everything at once, with no question per folder.")
                .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
            QuietButton(title: "Open Full Disk Access settings") { model.services.openSettings(Services.fullDiskAccessURL) }
            Spacer(minLength: 0)
        }
    }

    // MARK: header and Map

    private var header: some View {
        let total = model.index.map { idx in idx.folderTotals().prefix(idx.roots.count).reduce(0, +) } ?? model.map.tree?.bytes ?? 0
        let looked = model.folders.filter { f in
            switch f.status { case .read, .reading: return true; default: return false }
        }.count
        return VStack(alignment: .leading, spacing: Space.xxs) {
            HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                Text(Format.bytes(total)).font(TypeStyle.figure)
                    .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(total)))
                    .animation(Motion.curve(Motion.roll), value: total)
                Text("\(model.index == nil && model.scanning ? "so far, " : "")in \(Format.count(looked, "folder", "folders")) you chose").font(TypeStyle.amount).foregroundStyle(Palette.secondaryText)
            }
            if let at = model.savedAt {
                Text("From the read of \(Format.when(at, now: model.services.now())). Updating.")
                    .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
            } else if model.scanning {
                Text(model.streamed != nil ? "Reading. The largest files come first." : "Reading again.")
                    .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
            }
        }
    }

    private var mapBlock: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if !paneActive { FilesTrail(model: model) }
            ZStack(alignment: .topLeading) {
                if model.map.tree == nil {
                    RoundedRectangle(cornerRadius: Radius.small, style: .continuous).fill(Palette.box)
                    Text(model.scanning ? "Reading your folders" : "Nothing to draw")
                        .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                MapCanvas(model: model.map)
                if let h = model.map.hover, !paneActive { HoverCard(hover: h) }
            }
            .frame(height: paneActive ? MapSection.compactHeight : Self.mapHeight)
            .animation(Motion.curve(Motion.hover), value: model.map.hover)
        }
    }

    // MARK: selection

    @ViewBuilder private var selectionBar: some View {
        let n = model.selection.count
        HStack(spacing: Space.s) {
            if n == 0 {
                Text("Select files in the list or on the Map. Nothing is selected by default.")
                    .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                Spacer(minLength: Space.m)
                if let f = model.map.focusNode, f.id != FilesMap.rootID, model.offerEnabled, !f.children.isEmpty {
                    // The offer on a Map block: the folder the Map is inside.
                    QuietButton(title: OortOffer.title(f.bytes)) { model.showOffer(f.bytes) }
                        .onAppear { model.offerAppeared() }
                }
            } else {
                VStack(alignment: .leading, spacing: Space.s) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(Format.count(n, "file", "files")) selected, \(Format.bytes(model.selectedBytes))")
                            .font(TypeStyle.emphasis).monospacedDigit()
                        Text("Removing \(n == 1 ? "it" : "them") frees \(Format.bytes(model.selectedFrees)) on this disk. \(n == 1 ? "It is" : "They are") kept 7 days unless you free the space.")
                            .font(TypeStyle.body).monospacedDigit().foregroundStyle(Palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: Space.xs) {
                        QuietButton(title: "Clear") { model.selection = [] }
                        Spacer(minLength: Space.m)
                        if model.offerEnabled {
                            QuietButton(title: OortOffer.title(model.selectedBytes)) { model.showOffer(model.selectedBytes) }
                                .onAppear { model.offerAppeared() }
                        }
                        FilledButton(title: "Remove \(Format.bytes(model.selectedFrees))") { model.askToRemove() }
                    }
                }
            }
        }
        .frame(minHeight: Size.row)
    }

    // MARK: the list

    private var list: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Segments(options: [(FilesModel.Show.largest, "Largest"), (.old, "Old")], selected: model.show) { model.show = $0 }
                if model.show == .old {
                    Text("Not used for").font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                    Segments(options: FilesModel.OldAfter.allCases.map { ($0, $0.title) }, selected: model.oldAfter) { model.oldAfter = $0 }
                }
                Spacer(minLength: Space.m)
                Text(model.index == nil && model.scanning ? "Largest first, while reading" : "\(Format.count(model.rows.count, "file", "files")) of 1 MB or more")
                    .font(TypeStyle.body).monospacedDigit().foregroundStyle(Palette.secondaryText)
            }
            if model.show == .old {
                Text("Old means not changed, and not opened in an app as far as Spotlight knows, for \(model.oldAfter.title). Reading a file does not count: macOS does not record it.")
                    .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Box(tone: Palette.box) {
                if let streamed = model.streamed, model.index == nil {
                    // A first read: the largest files found so far, as they come in.
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(streamed.prefix(8).enumerated()), id: \.offset) { _, e in
                            ItemRow(title: e.record.name, detail: Format.folder(e.path, home: model.home)) {
                                Image(systemName: FilesMap.symbol(e.record.kind)).foregroundStyle(Palette.secondaryText).frame(width: Size.icon)
                            } trailing: { Text(Format.bytes(e.record.allocated)).font(TypeStyle.amount) }
                            .transition(.opacity)
                        }
                    }
                    .animation(Motion.curve(Motion.glide), value: streamed.count)
                } else if live {
                    FilesTable(model: model).frame(height: Self.listHeight)
                } else {
                    StillRows(model: model)
                }
            }
        }
    }

    // MARK: folders and held files

    private var foldersBox: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionHeading(title: "Folders")
            folderGrid
            fullDiskLine
        }
    }

    private var heldBox: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionHeading(title: "Recently removed from Files")
            Box {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text("Kept 7 days from their removal, then deleted for good. Put one back to its exact place, or free the space now.")
                        .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    if let m = model.message {
                        Text(m).font(TypeStyle.body).foregroundStyle(Palette.problem)
                    }
                    ForEach(model.held) { h in
                        ForEach(h.entries) { e in
                            ItemRow(title: Format.name(e.originalPath), detail: "Kept until \(Format.day(h.keepUntil))") {
                                Swatch(kind: .held)
                            } trailing: {
                                Text(Format.bytes(e.allocated)).font(TypeStyle.amount)
                                QuietButton(title: "Put back") { Task { await model.putBack(h, only: e) } }
                            }
                        }
                        HStack {
                            Spacer()
                            QuietButton(title: "Free \(Format.bytes(h.bytes)) now") { Task { await model.freeNow(h.folder) } }
                        }
                    }
                }
            }
        }
    }
}

/// One folder to look at: its name, what is known of it, and the press that chooses it.
struct FolderTile: View {
    var folder: FilesModel.Folder
    var model: FilesModel

    var body: some View {
        Button { if folder.status == .notLooked { Task { await model.choose(folder.path) } } } label: {
            HStack(spacing: Space.xs) {
                Image(systemName: symbol).font(.system(size: TypeStyle.bodySize + 2))
                    .foregroundStyle(folder.status == .notLooked ? Palette.press : Palette.graphite).frame(width: Size.icon)
                VStack(alignment: .leading, spacing: 0) {
                    Text(folder.name).font(TypeStyle.medium).foregroundStyle(Palette.text).lineLimit(1)
                    Text(statusText).font(TypeStyle.body).monospacedDigit().foregroundStyle(Palette.secondaryText).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.s)
            .padding(.vertical, Space.xs)
            .frame(minHeight: Size.row + Space.s)
            .background(Palette.box, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .contextMenu {
            if folder.status != .notLooked { Button("Stop looking at \(folder.name)") { Task { await model.forget(folder.path) } } }
        }
        .accessibilityLabel("\(folder.name), \(statusText)")
    }

    private var symbol: String {
        switch folder.name {
        case "Desktop": "menubar.dock.rectangle"
        case "Documents": "doc"
        case "Downloads": "arrow.down.circle"
        case "Movies": "film"
        case "Pictures": "photo"
        case "Music": "music.note"
        default: "folder"
        }
    }

    private var statusText: String {
        switch folder.status {
        case .notLooked: "Not looked at"
        case .reading: "Reading"
        case .read(let b): Format.bytes(b)
        case .notAllowed: "macOS did not allow it. Change it in Privacy and Security."
        case .cloud: "Kept by iCloud, not touched here."
        case .refused(let why): why
        }
    }
}

/// A row of choices, one pressed. Drawn by SwiftUI, so it shows in the offscreen renders too. The track is a pill
/// and each segment a pill inside it, concentric (the pill exception of the corner rule).
struct Segments<T: Hashable>: View {
    var options: [(T, String)]
    var selected: T
    var choose: (T) -> Void
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, o in segment(o.0, o.1) }
        }
        .padding(Radius.barInset)
        .background(Capsule().fill(Palette.box))
    }

    private func segment(_ value: T, _ title: String) -> some View {
        let on = value == selected
        return Button { withAnimation(Motion.curve(Motion.glide)) { choose(value) } } label: {
            Text(title).font(TypeStyle.medium).monospacedDigit()
                .foregroundStyle(Palette.text)
                .padding(.horizontal, Space.s)
                .frame(height: Size.control - 2 * Radius.barInset)
                .background { if on { Capsule().fill(Palette.quietFillBox).matchedGeometryEffect(id: "on", in: ns) } }
                .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The trail above the Files Map, as in the Overview.
struct FilesTrail: View {
    var model: FilesModel

    var body: some View {
        let t = model.map.trail
        HStack(spacing: Space.xxs) {
            ForEach(Array(t.enumerated()), id: \.element.id) { i, step in
                if i > 0 {
                    Image(systemName: "chevron.right").font(.system(size: TypeStyle.bodySize - 3, weight: .semibold))
                        .foregroundStyle(Palette.secondaryText)
                }
                if i == t.count - 1 {
                    Text(step.name).font(TypeStyle.medium).foregroundStyle(Palette.text).lineLimit(1)
                } else {
                    TrailButton(title: step.name) { model.map.zoom(to: step.id) }
                }
            }
            Spacer(minLength: Space.m)
            Button("Back") { model.map.zoomOut() }
                .keyboardShortcut(.escape, modifiers: [])
                .disabled(t.count < 2)
                .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
            Text(t.count > 1 ? "Esc goes back. Press a file to select it." : "Press a folder to go inside, a file to select it")
                .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
        }
        .frame(height: Size.textRow)
        .animation(Motion.curve(Motion.fade), value: t.map(\.id))
    }
}

/// The list drawn off screen: the first rows, as the table draws them.
struct StillRows: View {
    var model: FilesModel
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Name").frame(maxWidth: .infinity, alignment: .leading)
                Text("Last used").frame(width: 120, alignment: .leading)
                Text("Size").frame(width: 80, alignment: .trailing)
            }
            .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
            .frame(height: Size.textRow)
            if let idx = model.index {
                ForEach(Array(model.rows.prefix(8)), id: \.self) { i in
                    let f = idx.files[Int(i)]
                    let selected = model.selection.contains(i)
                    HStack(spacing: Space.xs) {
                        Image(systemName: FilesMap.symbol(f.kind)).foregroundStyle(selected ? Palette.pressLabel : Palette.secondaryText)
                            .frame(width: Size.icon)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(f.name).font(TypeStyle.body).lineLimit(1)
                            Text(Format.folder(idx.path(file: Int(i)), home: model.home)).font(TypeStyle.body).lineLimit(1)
                                .foregroundStyle(selected ? Palette.pressLabel : Palette.secondaryText)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(model.lastUsed(Int(i)).formatted(.dateTime.day().month(.abbreviated).year()))
                            .font(TypeStyle.body).frame(width: 120, alignment: .leading)
                        Text(Format.bytes(f.allocated)).font(TypeStyle.amount).frame(width: 80, alignment: .trailing)
                    }
                    .foregroundStyle(selected ? Palette.pressLabel : Palette.text)
                    .padding(.horizontal, Space.xxs)
                    .frame(height: FilesCell.height)
                    .background {
                        if selected { RoundedRectangle(cornerRadius: Radius.small / 2, style: .continuous).fill(Palette.press) }
                    }
                }
            }
        }
    }
}

/// The offer of oort as the pane's state: what oort does in three plain sentences and one button. Back at the
/// lower left. No pop-up, badge, notification or countdown.
struct OfferPane: View {
    var model: FilesModel
    var bytes: Int64

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text(OortOffer.title(bytes)).font(Fonts.display(size: 28).monospacedDigit()).foregroundStyle(Palette.text) // off-scale: the offer's title
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: Space.xs) {
                ForEach(OortOffer.sentences, id: \.self) { s in
                    Text(s).font(TypeStyle.sentence).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(model.oortInstalled ? "oort is on this Mac." : "Opens oortdrive.com in your browser.")
                .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
            HStack(spacing: Space.xs) {
                QuietButton(title: "Back") { model.closeOffer() }.keyboardShortcut(.cancelAction)
                Spacer()
                FilledButton(title: model.oortInstalled ? "Open oort" : "Learn about oort") { model.openOort() }
            }
        }
    }
}
