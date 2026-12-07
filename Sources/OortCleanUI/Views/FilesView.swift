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
    static let mapHeight: CGFloat = 320 // off-scale: the Files Map's height in the simple state, so the page fits the window
    /// The least the list keeps under the Map in Details: its header and two rows, in its box.
    static let listLeast: CGFloat = Size.textRow + 2 * FilesCell.height + 2 * Space.s
    static let detailMapLeast: CGFloat = 96 // off-scale: the Map above Details' list at the smallest window

    private var anyChosen: Bool { model.folders.contains { $0.status != .notLooked } }
    private var paneActive: Bool { model.step != .none || model.offer != nil || model.dupes != nil }

    @Environment(\.stillProgress) private var still
    @State private var progress = 1.0
    @State private var showList = false
    /// What Details shows under the Map: the list (Largest or Old), the folders, or what was recently removed.
    @State private var page: DetailPage = .list
    enum DetailPage: Hashable { case largest, old, folders, removed, list }
    /// The volume's size, for the meter once space was freed.
    var capacity: Int64? = nil
    /// The Map's categories, for the disk's used part.
    var bands: [DiskBand] = []
    private var capacityForMeter: Int64? { capacity }

    // The Files stage (docs/DESIGN.md sections 7 and 8): the headline figure, the folder chips, the legend of kinds
    // that doubles as a filter, and the Map as the picture; "Details" and the offer at the lower left, "Review" or
    // "Remove" at the lower right. "Details" opens the list, the folders and Full Disk Access under a shorter Map.
    var body: some View {
        let active = model.step != .none
        let parts = CleanParts(flow: model, step: model.step, progress: still ?? progress)
        let dupes = active || model.offer != nil ? nil : model.dupes
        let offer = active ? nil : model.offer
        Stage(title: active ? parts.title : offer != nil ? "Keep in oort" : dupes != nil ? "Duplicates" : "Files",
              figure: active ? parts.figure : offer.map { OfferPane.figure($0, model) } ?? dupes.map(DuplicatesPane.figure) ?? (anyChosen ? figure : nil),
              sentence: active ? parts.sentence : offer != nil ? nil : dupes.map(DuplicatesPane.sentence) ?? sentence,
              note: active ? parts.note : offer != nil || dupes != nil ? nil : note,
              noteTone: parts.problem ? Palette.problem : Palette.secondaryText, settle: parts.settle) {
            if !anyChosen && offer == nil {
                chooser
            } else {
                VStack(alignment: .leading, spacing: Space.m) {
                    if !paneActive {
                        chips
                        KindLegend(model: model)
                    }
                    // A list under the Map (the offer, duplicates, the exact list, what went) takes room from it; a
                    // meter keeps its own band and the Map takes the rest.
                    // The offer: the Map is the picture, down to the marks over the button row.
                    mapBlock
                        .stageBand(paneActive ? (offer != nil ? nil : model.dupes != nil || parts.plan != nil ? MapSection.reviewHeight
                                                 : parts.listBelow(showList: showList, capacity: capacity) ? MapSection.compactHeight : nil)
                                   : model.detail ? MapSection.reviewHeight : nil,
                                   least: !paneActive && model.detail ? Self.detailMapLeast : MapSection.leastHeight)
                    // The detail line under the Map, always there while the Map is the whole picture. With Details
                    // open the list shares the middle and the line gives it the room.
                    if !paneActive && !model.detail { MapDetailLine(map: model.map) }
                    if offer != nil {
                        OfferPane.marks
                    } else if !active, let d = model.dupes {
                        // Duplicates: a state of the pane, with its own Back and Remove (FilesModel+Duplicates.swift).
                        DuplicatesPane(model: model, state: d)
                    } else if active {
                        if parts.plan != nil {
                            CleanReviewList(parts: parts)
                        } else {
                            if let m = parts.meter(capacity: capacity) {
                                DiskPicture(capacity: m.capacity, before: m.before, given: max(0, m.after - m.before), bands: bands, progress: parts.rolled, after: m.after,
                            fromHeld: !parts.flow.freesAtOnce)
                                .stageBand(DiskPicture.compactHeight, least: DiskPicture.leastHeight)
                            }
                            // Without the volume's figures there is no meter; the list of what went is the picture then.
                if (showList || (parts.isFreed && parts.meter(capacity: capacityForMeter) == nil)) && !parts.rows.isEmpty { CleanList(rows: parts.rows) }
                        }
                    } else if model.detail {
                        // Details: the Map above and the list below share the middle, as Junk's review does. The
                        // segments choose what the list shows; the folders and what was removed are two more.
                        detailBar
                        Group {
                            switch page {
                            case .folders: scroll { foldersBox }
                            case .removed where !model.held.isEmpty: scroll { heldBox }
                            default: list
                            }
                        }
                        .transition(.opacity)
                    }
                }
            }
        } quiet: {
            if active {
                CleanQuiet(parts: parts, showList: $showList)
            } else if model.offer != nil {
                OfferPane.quiet(model)
            } else if model.dupes != nil {
                DuplicatesPane.quiet(model)
            } else if anyChosen {
                quietActions
            }
        } filled: {
            if active {
                CleanFilled(parts: parts)
            } else if model.offer != nil {
                OfferPane.filled(model)
            } else if let d = model.dupes {
                DuplicatesPane.filled(model, d)
            } else if anyChosen {
                filledAction
            }
        }
        .task { await model.appear() }
        .cleanRoll(model.step, progress: $progress)
        .onChange(of: model.step) { showList = false }
        .animation(Motion.curve(Motion.glide), value: model.selection.isEmpty)
        .animation(Motion.curve(Motion.glide), value: paneActive)
        .animation(Motion.curve(Motion.glide), value: model.detail)
    }

    private func scroll<C: View>(@ViewBuilder _ c: () -> C) -> some View { StageScroll(content: c()) }

    // MARK: choosing

    private var chooser: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            folderGrid
            // The calm picture of a page with nothing chosen yet. Nothing is read here, so the box takes the height
            // of its words and is not held at the room a read would fill.
            StageCalm(symbol: .folder, line: "Nothing is read until you choose a folder.", hugs: true)
        }
    }

    private var folderGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: Space.s)], alignment: .leading, spacing: Space.s) {
            ForEach(model.folders) { f in FolderTile(folder: f, model: model) }
            PressButton(action: { Task { await model.chooseOther() } }) {
                MarkText(face: .medium, column: Size.icon) {
                    MarkGlyph(icon: .folderAdd, face: TextFace(size: TypeStyle.bodySize + 2), tone: Palette.press)
                } words: {
                    Text("Choose a folder").foregroundStyle(Palette.press)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Space.s)
                .capsCentred(.medium, height: Size.row + Space.s)
                .background(Palette.box, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                .contentShape(Rectangle())
            }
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

    /// The folders that need attention, as quiet labels: one being read, one macOS refused, one that waits for a
    /// press (the only chip that is a button). A folder read in full is named by the Map's own label, so it has no
    /// chip (docs/DESIGN.md section 8). Adding one is in Details, with the folders.
    @ViewBuilder private var chips: some View {
        let shown = model.folders.filter { f in
            if case .read = f.status { return false }
            return f.status != .notLooked
        }
        if !shown.isEmpty { chipRow(shown) }
    }

    private func chipRow(_ shown: [FilesModel.Folder]) -> some View {
        return HStack(spacing: Space.xs) {
            ForEach(shown) { f in
                if f.status == .askAgain {
                    Chip(title: f.name, detail: f.chipDetail) { Task { await model.press(f.path) } }
                } else {
                    Chip(title: f.name, detail: f.chipDetail)
                }
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: header and Map

    /// One headline figure, true and measured: what the files not opened in a year take, or all the folders hold.
    private var figure: StageFigure {
        // Details: the headline is the list's own total, so the page states one figure.
        if model.detail, model.index != nil {
            return StageFigure(text: Format.bytes(model.rowsBytes), value: Double(model.rowsBytes),
                               qualifier: model.show == .old ? "not opened in \(model.oldAfter.title)"
                                   : "in \(Format.count(model.rows.count, "file", "files")) of \(FilesModel.largeTitle(model.largeMin)) or more")
        }
        let old = model.oldBytes
        let total = model.index.map { idx in idx.folderTotals().prefix(idx.roots.count).reduce(0, +) } ?? model.map.tree?.bytes ?? 0
        let f = old > 0 ? old : total
        return StageFigure(text: Format.bytes(f), value: Double(f),
                           qualifier: old > 0 ? "not opened in \(model.oldAfter.title)" : model.index == nil && model.scanning ? "found so far" : "in the folders you chose")
    }

    private var sentence: String? {
        if !anyChosen { return nil }
        let n = model.selection.count
        // In Details the chosen rows show in the list and "Remove" says the amount: no sentence repeats them.
        if n > 0 { return model.detail ? nil : "\(Format.count(n, "file", "files")) chosen, \(Format.bytes(model.selectedBytes))." }
        if model.scanning && model.index == nil { return "Reading. The largest files come first." }
        return nil
    }

    private var note: String? {
        model.savedAt.map { "From the read of \(Format.when($0, now: model.services.now())). Updating." }
    }

    private var mapBlock: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if let disk = model.offerMap, model.offer != nil {
                // The offer from the Overview's line: the disk with the person's own files lit.
                MapCanvas(model: disk)
            } else {
                filesMap
            }
        }
    }

    @ViewBuilder private var filesMap: some View {
        // Zoomed in, the trail and its Back always show, also during a review or a result.
        if model.map.trail.count > 1 { FilesTrail(model: model) }
        ZStack(alignment: .topLeading) {
            if model.map.tree == nil {
                RoundedRectangle(cornerRadius: Radius.small, style: .continuous).fill(Palette.box)
                Text(model.scanning ? "Reading your folders" : "Nothing to draw")
                    .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            MapCanvas(model: model.map)
        }
    }

    // MARK: actions

    /// The quiet controls: "Details", and the offer next to the person's own files (SPEC section 7); with a
    /// selection, "Clear" and the offer for the selection.
    @ViewBuilder private var quietActions: some View {
        let n = model.selection.count
        if n == 0 {
            QuietButton(title: model.detail ? "Hide details" : "Details") {
                withAnimation(Motion.curve(Motion.glide)) {
                    // Details opens on the old files when there are some, as Review does: the headline stays the same.
                    if !model.detail && model.oldBytes > 0 { model.show = .old; page = .list }
                    model.detail.toggle()
                }
            }
            // Duplicates: a quiet control, a state of the pane (FilesModel+Duplicates.swift).
            if model.index != nil {
                QuietButton(title: "Duplicates") { Task { await model.showDuplicates() } }
            }
            if model.offerShows, let o = model.offerSubject {
                // The offer names the amount its pane then shows (`FilesModel.offerSubject`). It is the one quiet
                // control that steps aside in a narrow window, so the others never truncate; it shows again when
                // the window is wider.
                ViewThatFits(in: .horizontal) {
                    QuietButton(title: OortOffer.title(o.bytes)) { model.showOffer(o) }
                        .fixedSize()
                        .onAppear { model.offerAppeared() }
                    Color.clear.frame(width: 0, height: 0)
                }
            }
        } else {
            QuietButton(title: "Clear") { model.selection = [] }
            if model.offerShows, let o = model.selectionOffer {
                QuietButton(title: OortOffer.title(o.bytes)) { model.showOffer(o) }
                    .onAppear { model.offerAppeared() }
            }
        }
    }

    /// The one filled button: with nothing selected it opens the review of the old files; with a selection it
    /// removes them, through the exact list first.
    @ViewBuilder private var filledAction: some View {
        if model.selection.isEmpty && model.detail {
            // Details is the review: the button removes what is selected, so it waits for a selection.
            FilledButton(title: "Remove", enabled: false) {}
        } else if model.selection.isEmpty {
            FilledButton(title: model.oldBytes > 0 ? "Review \(Format.bytes(model.oldBytes))" : "Review files") {
                withAnimation(Motion.curve(Motion.glide)) {
                    model.show = model.oldBytes > 0 ? .old : .largest
                    page = .list
                    model.detail = true
                }
            }
        } else {
            FilledButton(title: "Remove \(Format.bytes(model.selectedFrees))") { model.askToRemove() }
        }
    }

    // MARK: the list

    /// The row above Details' list: what it shows (Largest, Old, the folders, what was recently removed) and, for
    /// Old, since when. The list's total is the headline, so the row carries no figure.
    private var detailBar: some View {
        let current: DetailPage = page == .list ? (model.show == .old ? .old : .largest) : page
        var options: [(DetailPage, String)] = [(.largest, "Largest"), (.old, "Old"), (.folders, "Folders")]
        if !model.held.isEmpty { options.append((.removed, "Recently removed")) }
        return HStack(spacing: Space.s) {
            Segments(options: options, selected: current) { p in
                switch p {
                case .largest: model.show = .largest; page = .list
                case .old: model.show = .old; page = .list
                default: page = p
                }
            }
            .fixedSize()
            if current == .old {
                Segments(options: FilesModel.OldAfter.allCases.map { ($0, $0.title) }, selected: model.oldAfter) { model.oldAfter = $0 }
                    .fixedSize()
                    // What "old" means, whole, on hover: the headline says "not opened in a year".
                    .help("Old means not changed, and not opened in an app as far as Spotlight knows, for \(model.oldAfter.title). Reading a file does not count: macOS does not record it.")
            }
            Spacer(minLength: 0)
        }
    }

    private var list: some View {
        Box(tone: Palette.box) {
            if let streamed = model.streamed, model.index == nil {
                // A first read: the largest files found so far, as they come in.
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(streamed.prefix(8).enumerated()), id: \.offset) { _, e in
                        ItemRow(title: e.record.name, detail: Format.folder(e.path, home: model.home)) {
                            RowMark(glyph: FilesMap.symbol(e.record.kind))
                        } trailing: { Text(Format.bytes(e.record.allocated)).font(TypeStyle.amount) }
                        .transition(.opacity)
                    }
                }
                .animation(Motion.curve(Motion.glide), value: streamed.count)
            } else if live {
                FilesTable(model: model).frame(minHeight: 0, maxHeight: .infinity)
            } else {
                StillRows(model: model).frame(minHeight: 0, maxHeight: .infinity, alignment: .top).clipped()
            }
        }
        // The list takes what the Map leaves, never less than its header and two rows; it scrolls inside.
        .frame(minHeight: Self.listLeast, maxHeight: .infinity, alignment: .top)
    }

    // MARK: folders and held files

    private var foldersBox: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionHeading(title: "Folders")
            folderGrid
            fullDiskLine
            if !model.selection.isEmpty {
                Text((model.selectedLater > 0
                      ? "Removing the selection frees \(Format.bytes(model.selectedNow)) on this disk now, up to \(Format.bytes(model.selectedFrees)) once macOS removes its snapshots. "
                      : "Removing the selection frees \(Format.bytes(model.selectedFrees)) on this disk, read as each file's private size. ") +
                     (model.services.keepsRemoved ? "Removed files are kept 7 days unless you free the space." : "Removed files are deleted for good."))
                    .font(TypeStyle.body).monospacedDigit().foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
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
                        ForEach(h.notDeleted) { e in
                            NotDeletedRow(entry: e, home: model.home, appURL: model.services.appURL) {
                                Task { await model.freeNow(h.folder, onlyNotDeleted: true) }
                            }
                        }
                        if !h.entries.isEmpty {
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
}

/// One folder to look at: its name, what is known of it, and the press that chooses it.
struct FolderTile: View {
    var folder: FilesModel.Folder
    var model: FilesModel

    var body: some View {
        PressButton(action: { if folder.status == .notLooked || folder.status == .askAgain { Task { await model.press(folder.path) } } }) {
            MarkBlock(face: .medium, spacing: Space.xs) {
                MarkGlyph(icon: symbol, face: TextFace(size: TypeStyle.bodySize + 2), tone: folder.status == .notLooked ? Palette.press : Palette.graphite)
                    .frame(width: Size.icon)
            } words: {
                VStack(alignment: .leading, spacing: 0) {
                    Text(folder.name).font(TypeStyle.medium).foregroundStyle(Palette.text).lineLimit(1)
                    // Not looked at: the name alone; the dotted outline says the rest.
                    if folder.status != .notLooked {
                        Text(statusText).font(TypeStyle.body).monospacedDigit().foregroundStyle(Palette.secondaryText).lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.s)
            .padding(.vertical, Space.xs)
            .frame(minHeight: Size.row + Space.s)
            .background {
                let shape = RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
                if folder.status == .notLooked {
                    // A place not looked at yet: a dotted outline, as the calm outlines of what is to come.
                    shape.strokeBorder(Palette.checkEdge, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                } else {
                    shape.fill(Palette.box)
                }
            }
            .contentShape(Rectangle())
        }
        .contextMenu {
            if folder.status != .notLooked { Button("Stop looking at \(folder.name)") { Task { await model.forget(folder.path) } } }
        }
        .accessibilityLabel("\(folder.name), \(statusText)")
    }

    private var symbol: OortIcon { Self.symbol(folder.name) }

    /// The mark of a usual folder by its name, else the folder mark.
    static func symbol(_ name: String) -> OortIcon {
        switch name {
        case "Desktop": .desktop
        case "Documents": .documents
        case "Downloads": .download
        case "Movies": .film
        case "Pictures": .image
        case "Music": .music
        default: .folder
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
        case .askAgain: "Press to look again"
        }
    }
}

extension FilesModel.Folder {
    /// What a chip says after the folder's name.
    var chipDetail: String? {
        switch status {
        case .read(let b): Format.bytes(b)
        case .reading: "Reading"
        case .notAllowed: "Not allowed"
        case .cloud: "In iCloud"
        case .refused: "Not looked at"
        case .askAgain: "Press to look again"
        case .notLooked: nil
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
    @Environment(\.onBox) private var onBox

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, o in segment(o.0, o.1) }
        }
        .padding(Radius.barInset)
        // On a box (Settings' plates) the track is a step darker than the box, so it still reads as a track.
        .background(Capsule().fill(onBox ? AnyShapeStyle(Palette.text.opacity(0.07)) : AnyShapeStyle(Palette.box)))
    }

    private func segment(_ value: T, _ title: String) -> some View {
        let on = value == selected
        return PressButton(action: { withAnimation(Motion.curve(Motion.glide)) { choose(value) } }) {
            Text(title).font(TypeStyle.medium).monospacedDigit()
                .foregroundStyle(Palette.text)
                .padding(.horizontal, Space.s)
                .frame(height: 24) // the least target for the pointer; the track grows to 30
                .background { if on { Capsule().fill(Palette.quietFillBox).matchedGeometryEffect(id: "on", in: ns) } }
                .contentShape(Capsule())
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The trail above the Files Map, as in the Overview.
struct FilesTrail: View {
    var model: FilesModel

    var body: some View {
        let t = model.map.trail
        TextLine(face: .medium, spacing: Space.xxs) {
            ForEach(Array(t.enumerated()), id: \.element.id) { i, step in
                if i > 0 {
                    MarkGlyph(icon: .chevron, face: TextFace.medium.chevron, tone: Palette.secondaryText).markBeside(.medium)
                }
                if i == t.count - 1 {
                    Text(step.name).font(TypeStyle.medium).foregroundStyle(Palette.text).lineLimit(1)
                } else {
                    TrailButton(title: step.name) { model.map.zoom(to: step.id) }
                }
            }
            Spacer(minLength: Space.m)
            // The way back, one level per press (Escape too); the trail's first step goes home.
            if t.count > 1 { TrailButton(title: "Back") { model.map.zoomOut() } }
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
                    // The kind's mark stands for the name and its folder: centred on the two lines; the date and the
                    // size on the name's line.
                    MarkBlock(face: .body, spacing: Space.xs) {
                        MarkGlyph(icon: FilesMap.symbol(f.kind), face: .body, tone: selected ? Palette.pressLabel : Palette.secondaryText)
                            .frame(width: Size.icon)
                    } words: {
                      TextLine(face: .body, spacing: Space.xs) {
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

/// The offer of oort as the pane's state (SPEC section 7; the owner chose this design, "B, three marks", on
/// 2026-12-07): the stage's title "Keep in oort", one figure, the Map lighting exactly the files of that amount, three
/// marks under it and one button. Back at the lower left; both in the stage's anchored row. No pop-up, badge,
/// notification or countdown.
@MainActor enum OfferPane {
    /// The pane's one figure: the amount the entry named and the Map lights.
    static func figure(_ bytes: Int64, _ model: FilesModel) -> StageFigure {
        StageFigure(text: Format.bytes(bytes), value: Double(bytes), qualifier: model.offerQualifier)
    }

    /// What oort does, as three marks with short labels on one line. In a narrow window they stack.
    static var marks: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.l) { markViews }
            HStack(spacing: Space.s) { markViews }
            VStack(alignment: .leading, spacing: Space.xxs) { markViews }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private static var markViews: some View {
        ForEach(OortOffer.marks, id: \.text) { m in
            MarkText(face: .medium) {
                MarkGlyph(icon: m.icon, face: TextFace(size: Size.icon), tone: Palette.press)
            } words: {
                Text(m.text).foregroundStyle(Palette.text).fixedSize()
            }
        }
    }

    /// "Back", in the stage's quiet place at the lower left.
    static func quiet(_ model: FilesModel) -> some View {
        QuietButton(title: "Back") { model.closeOffer() }
    }

    /// The offer's one button, at the lower right: oort's website in the default browser, or oort when it is on
    /// this Mac.
    static func filled(_ model: FilesModel) -> some View {
        FilledButton(title: model.oortInstalled ? OortOffer.openTitle : OortOffer.learnTitle) { model.openOort() }
    }
}

/// The legend of the kinds of files on the Map: a swatch of each kind's tint and its glyph. Pressing a kind is a
/// filter: its files stand out and the rest of each folder is set aside in one block; pressing it again shows every
/// kind. A pill (the pill exception of the corner rule).
struct KindLegend: View {
    var model: FilesModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let kinds = model.kindTotals.map(\.0).filter { $0 != .setAside && $0 != .folder }
        HStack(spacing: Space.xxs) {
            ForEach(kinds, id: \.self) { k in
                let on = model.kindFilter == k
                PressButton(action: {
                    withAnimation(Motion.curve(Motion.glide)) { model.kindFilter = on ? nil : k }
                }) {
                    HStack(spacing: Space.xxs) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 4, style: .continuous) // off-scale: the swatch's corner
                                .fill(Tone(Category.fileTint(k.rawValue, dark: false), Category.fileTint(k.rawValue, dark: true)))
                            Icon(Self.symbol(k), size: 9) // alone: a glyph in a swatch; off-scale
                                .foregroundStyle(Tone(Category.label(on: Category.fileTint(k.rawValue, dark: false)),
                                                      Category.label(on: Category.fileTint(k.rawValue, dark: true))))
                        }
                        .frame(width: Size.icon, height: Size.icon)
                        Text(Self.name(k)).font(TypeStyle.body).foregroundStyle(on || model.kindFilter == nil ? Palette.text : Palette.secondaryText)
                    }
                    .padding(.leading, Space.xxs + 1)
                    .padding(.trailing, Space.xs)
                    .frame(height: Size.control)
                    .background(Capsule().fill(Palette.sidebarSelected).opacity(on ? 1 : 0))
                    .contentShape(Capsule())
                }
                .accessibilityLabel(Self.name(k))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .fixedSize()
    }

    static func name(_ k: Category.FileTint) -> String {
        switch k {
        case .movie: "Movies"
        case .diskImage: "Disk images"
        case .picture: "Pictures"
        case .archive: "Archives"
        case .document: "Documents"
        case .other: "Other"
        case .setAside: "Other kinds"
        case .folder: "Folders"
        }
    }

    static func symbol(_ k: Category.FileTint) -> OortIcon {
        switch k {
        case .movie: .film
        case .diskImage: .drive
        case .picture: .image
        case .archive: .box
        case .document: .documents
        case .other, .setAside: .file
        case .folder: .folder
        }
    }
}
