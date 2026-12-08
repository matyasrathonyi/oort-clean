// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The views of the Overview's Details (the owner, 2026-12-07: "Merge into Overview: one Map. Largest, Old and
// Duplicates become views on Overview that light the matching files, with their list beside the Map"). Everything is
// Details as it was. Largest, Old and Duplicates light their files on the one Map and show their list under it, as
// Junk's review does; the headline is the list's own total. A removal, its result and the offer of oort are states
// of the same stage, never an element on top of it (docs/DESIGN.md section 5).

import AppKit
import OortCleanCore
import SwiftUI

/// The row at the top of Details: Everything, Largest, Old and Duplicates, and for Old, since when.
struct LensBar: View {
    var app: AppModel

    var body: some View {
        let files = app.files
        let current = files.lens.map(LensChoice.init) ?? .everything
        let lenses = Segments(options: LensChoice.allCases.map { ($0, $0.title) }, selected: current) { c in
            app.openLens(c.lens)
        }
        .fixedSize()
        let since = Segments(options: FilesModel.OldAfter.allCases.map { ($0, $0.title) }, selected: files.oldAfter) { files.oldAfter = $0 }
            .fixedSize()
            .help("Old means not changed, and not opened in an app as far as Spotlight knows, for \(files.oldAfter.title). Reading a file does not count: macOS does not record it.")
        // The Old view's own segments sit beside the views when the row has the room, and under them when it has
        // not: never hidden.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.s) {
                lenses
                if current == .old { since }
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.s) { lenses; Spacer(minLength: 0) }
                if current == .old { HStack(spacing: Space.s) { since; Spacer(minLength: 0) } }
            }
        }
    }

    enum LensChoice: Hashable, CaseIterable {
        case everything, largest, old, duplicates
        init(_ l: FilesModel.Lens) {
            switch l {
            case .largest: self = .largest
            case .old: self = .old
            case .duplicates: self = .duplicates
            }
        }
        var lens: FilesModel.Lens? {
            switch self {
            case .everything: nil
            case .largest: .largest
            case .old: .old
            case .duplicates: .duplicates
            }
        }
        var title: String {
            switch self {
            case .everything: "Everything"
            case .largest: "Largest"
            case .old: "Old"
            case .duplicates: "Duplicates"
            }
        }
    }
}

/// What a view of Details says and shows: its figure, its list, its buttons.
@MainActor enum OverviewLens {
    /// The least the Map keeps under the views' segments at the smallest window, so a view's list shows at least two
    /// rows and Details keeps its detail line.
    static let mapLeast: CGFloat = 96 // off-scale

    /// The headline: the list's own total, and what it is.
    static func figure(_ lens: FilesModel.Lens, _ files: FilesModel) -> StageFigure {
        if lens == .duplicates, files.index != nil, let d = files.dupes { return DuplicatesPane.figure(d) }
        guard files.index != nil, lens != .duplicates else { return StageFigure(text: "Reading…", value: 0) }
        return StageFigure(text: Format.bytes(files.rowsBytes), value: Double(files.rowsBytes), qualifier: files.listQualifier)
    }

    /// A sentence only where the list cannot say it: the copies being compared. With a selection, the list shows the
    /// chosen rows and "Remove" says the amount.
    static func sentence(_ files: FilesModel) -> String? {
        if files.lens == .duplicates, files.index != nil, let d = files.dupes, d.report == nil { return DuplicatesPane.sentence(d) }
        return nil
    }

    /// The quiet line under the headline: the folders not looked at, or that the read shown is from earlier.
    static func note(_ files: FilesModel) -> String? {
        let names = files.notLooked.map(\.name)
        if !names.isEmpty { return "\(Format.list(names)) \(names.count == 1 ? "is" : "are") not looked at." }
        return files.savedAt.map { "From the read of \(Format.when($0, now: files.services.now())). Updating." }
    }

    /// The list under the Map, or the calm state in its place: outlines that fill while the folders are read or the
    /// copies compared, the mark and a line when there is nothing to list.
    @ViewBuilder static func list(_ lens: FilesModel.Lens, app: AppModel) -> some View {
        let files = app.files
        Group {
            if files.index == nil {
                if files.scanning || files.readPaths.isEmpty == false {
                    StageCalm(symbol: .file, line: "Reading your folders.", reading: true)
                } else {
                    StageCalm(symbol: .folder, line: "None of your folders could be looked at.", blocks: false)
                }
            } else if lens == .duplicates {
                if let d = files.dupes, let r = d.report, !r.groups.isEmpty {
                    DuplicatesPane(model: files, state: d)
                } else if files.dupes?.report == nil {
                    StageCalm(symbol: .file, line: "Comparing the same-sized files.", reading: true)
                } else {
                    StageCalm(symbol: .done, line: DuplicatesPane.sentence(files.dupes ?? DupesState()) ?? "", blocks: false)
                }
            } else if files.rows.isEmpty {
                StageCalm(symbol: .done, line: emptyLine(lens, files), blocks: false)
            } else {
                LensList(model: files)
            }
        }
        .frame(minHeight: LensList.least, maxHeight: .infinity, alignment: .top)
    }

    static func emptyLine(_ lens: FilesModel.Lens, _ files: FilesModel) -> String {
        lens == .old ? "Nothing in your folders has gone unopened for \(files.oldAfter.title)."
            : "No file of \(FilesModel.largeTitle(files.largeMin)) or more in your folders."
    }

    /// The quiet controls: "Hide details", and the offer next to the person's own files (SPEC section 7); with a
    /// selection, "Clear" and the offer for the selection.
    @ViewBuilder static func quiet(_ lens: FilesModel.Lens, app: AppModel) -> some View {
        let files = app.files
        if files.selection.isEmpty || lens == .duplicates {
            QuietButton(title: "Hide details") {
                withAnimation(Motion.curve(Motion.glide)) {
                    app.closeLens()
                    app.overview.detail = false
                }
            }
            if files.offerShows, let o = files.offerSubject {
                // The offer names the amount its pane then shows (`FilesModel.offerSubject`), the list's total. It is
                // the one quiet control that steps aside in a narrow window, so the others never truncate.
                ViewThatFits(in: .horizontal) {
                    QuietButton(title: OortOffer.title(o.bytes)) { files.showOffer(o) }
                        .fixedSize()
                        .onAppear { files.offerAppeared() }
                    Color.clear.frame(width: 0, height: 0)
                }
            }
        } else {
            QuietButton(title: "Clear") { files.selection = [] }
            if files.offerShows, let o = files.selectionOffer {
                ViewThatFits(in: .horizontal) {
                    QuietButton(title: OortOffer.title(o.bytes)) { files.showOffer(o) }
                        .fixedSize()
                        .onAppear { files.offerAppeared() }
                    Color.clear.frame(width: 0, height: 0)
                }
            }
        }
    }

    /// The one filled button: "Remove" with what the selection frees, through the exact list first.
    @ViewBuilder static func filled(_ lens: FilesModel.Lens, _ files: FilesModel) -> some View {
        if lens == .duplicates {
            if let d = files.dupes { DuplicatesPane.filled(files, d) }
        } else if files.selection.isEmpty {
            FilledButton(title: "Remove", enabled: false) {}
        } else {
            FilledButton(title: "Remove \(Format.bytes(files.selectedFrees))") { files.askToRemove() }
        }
    }
}

/// The list of Largest or Old: one shared one-line row per file (docs/DESIGN.md section 8, "One row for every
/// list"), its tick, its kind's mark, its name, its folder, for Old when it was last used, and its size. Ticking a
/// row selects the file, as pressing its block on the Map does. Every row is one row high, so only the rows in view
/// and a few around them are built, the rest is room, and a row scrolling in reuses the place of one that scrolled
/// out, as a table reuses its cells: 100,000 files cost what 20 do, also when the scroller is dragged to the end
/// (docs/PERFORMANCE.md, "The list of Largest and Old").
struct LensList: View {
    var model: FilesModel
    @Environment(\.live) private var live
    /// The first row in view, and the height of the view in points.
    @State private var first = 0
    @State private var height: CGFloat = 0
    @State private var scroller = ListScroller()
    /// The least the list keeps under the Map: two rows, in its box.
    static let least: CGFloat = 2 * Size.row + 2 * Space.xs
    /// Rows built above and under the ones in view, so a key or a fast scroll never meets an empty row.
    static let overscan = 8

    /// The rows to build for a view `height` high whose first row in view is `first`, of `count` rows.
    static func window(first: Int, height: CGFloat, count: Int) -> Range<Int> {
        let inView = Int((max(height, Size.row) / Size.row).rounded(.up))
        let lo = max(0, first - overscan)
        let hi = min(count, first + inView + 1 + overscan)
        return lo < hi ? lo..<hi : 0..<0
    }

    /// How many rows are built at most: each built row keeps one of this many places.
    static func places(height: CGFloat) -> Int {
        Int((max(height, Size.row) / Size.row).rounded(.up)) + 1 + 2 * overscan
    }

    var body: some View {
        let rows = model.rows
        // The box's look, with its padding inside the scroll, so the rows scroll to the box's own edge as Junk's
        // lists do.
        let shape = RoundedRectangle(cornerRadius: Radius.box, style: .continuous)
        Group {
            if live {
                let w = Self.window(first: first, height: height, count: rows.count)
                let places = Self.places(height: height)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Color.clear.frame(height: CGFloat(w.lowerBound) * Size.row)
                        ForEach(w.map { Slot(row: $0, id: $0 % places) }, id: \.id) { slot in row(rows[slot.row]).frame(height: Size.row) }
                        Color.clear.frame(height: CGFloat(rows.count - w.upperBound) * Size.row)
                    }
                    .background(ScrollTop(scroller: scroller) { y in
                        let f = max(0, Int((y - Space.s) / Size.row))
                        if f != first { first = f }
                    })
                    .padding(.horizontal, Space.m)
                    .padding(.vertical, Space.s)
                }
                .scrollIndicators(.automatic)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                .tickList(ids: { model.rows.map { model.path(row: $0) } },
                          isTicked: { p in model.selection.contains { model.path(row: $0) == p } },
                          canTick: { !model.isKept($0) },
                          toggle: { p in if let i = model.rows.first(where: { model.path(row: $0) == p }) { toggle(i) } },
                          follow: { p in
                              // The arrow keys: the row the focus moved to scrolls into view.
                              if let k = model.rows.firstIndex(where: { model.path(row: $0) == p }) {
                                  scroller.reveal(top: Space.s + CGFloat(k) * Size.row, height: Size.row)
                              }
                          })
            } else {
                // The renders: the first rows, as the window shows them at the top.
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(rows.prefix(30), id: \.self) { i in row(i).frame(height: Size.row) }
                }
                .padding(.horizontal, Space.m)
                .padding(.vertical, Space.s)
                .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
            }
        }
        // Never taller than its rows: a short list in a tall window is a short box, not an empty one.
        .frame(maxWidth: .infinity, maxHeight: CGFloat(rows.count) * Size.row + 2 * Space.s, alignment: .topLeading)
        .background(Palette.box, in: shape)
        .clipShape(shape)
        .environment(\.onBox, true)
    }

    private func toggle(_ i: Int32) { LensRow.toggle(model, i) }

    private func row(_ i: Int32) -> some View {
        LensRow(model: model, i: i, on: model.selection.contains(i), old: model.show == .old)
    }
}

/// One row of Largest or Old. Its inputs are plain values, so a row whose file and tick did not change is not drawn
/// again when the list scrolls or another row is ticked.
private struct LensRow: View {
    var model: FilesModel
    var i: Int32
    var on: Bool
    var old: Bool

    static func toggle(_ model: FilesModel, _ i: Int32) {
        if model.selection.contains(i) { model.selection.remove(i) } else { model.selection.insert(i) }
    }

    var body: some View {
        let f = model.index.map { $0.files[Int(i)] }
        let path = model.path(row: i)
        let folder = Format.folder(path, home: model.home)
        let used = old ? model.lastUsed(Int(i)).formatted(.dateTime.month(.abbreviated).year()) : nil
        return TickRow(id: path, state: on ? .on : .off,
                       label: "\(f?.name ?? ""), \(folder), \(Format.bytes(f?.allocated ?? 0))",
                       path: path, reveal: { [model] in model.services.reveal(path) },
                       toggle: { [model, i] in Self.toggle(model, i) }) {
            ItemRow(title: f?.name ?? "", detail: DuplicatesPane.readableFolder(folder), place: path) {
                RowMark(glyph: FilesMap.symbol(f?.kind ?? .other))
            } trailing: {
                if let used {
                    Text(used).font(TypeStyle.body).monospacedDigit().foregroundStyle(Palette.secondaryText).lineLimit(1).fixedSize()
                }
                Text(Format.bytes(f?.allocated ?? 0)).font(TypeStyle.amount).lineLimit(1).fixedSize()
            }
        }
    }
}

/// One built row: the row of the list it shows, and the slot it keeps while it is built.
private struct Slot { var row: Int; var id: Int }

/// The scroll view that holds a list, once it is there: scrolls a row into view for the arrow keys.
@MainActor final class ListScroller {
    weak var clip: NSClipView?

    func reveal(top: CGFloat, height: CGFloat) {
        guard let clip, let doc = clip.documentView else { return }
        let visible = clip.bounds
        var y = visible.minY
        if top < visible.minY { y = top } else if top + height > visible.maxY { y = top + height - visible.height }
        guard y != visible.minY, doc.isFlipped else { return }
        clip.scroll(to: CGPoint(x: visible.minX, y: y))
        clip.enclosingScrollView?.reflectScrolledClipView(clip)
    }
}

/// The top of the rows in view, read from the scroll view that holds the list, at once on every scroll: AppKit
/// says when the visible part moves (`NSView.boundsDidChangeNotification`).
private struct ScrollTop: NSViewRepresentable {
    var scroller: ListScroller
    var changed: (CGFloat) -> Void

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ v: Probe, context: Context) { v.changed = changed; v.scroller = scroller; scroller.clip = v.watched }

    final class Probe: NSView {
        var changed: (CGFloat) -> Void = { _ in }
        var scroller: ListScroller?
        private(set) var watched: NSClipView?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let clip = enclosingScrollView?.contentView, clip !== watched else { return }
            if let watched { NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: watched) }
            watched = clip
            scroller?.clip = clip
            clip.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: clip)
            report()
        }

        @objc private func moved(_ n: Notification) { report() }

        private func report() {
            guard let clip = watched, let doc = clip.documentView else { return }
            changed(doc.isFlipped ? clip.bounds.minY : doc.bounds.height - clip.bounds.maxY)
        }
    }
}

/// The row under a view's Map: the block under the pointer, or which of the person's folders macOS did not allow,
/// with the one existing way to allow more (the first-launch choice, `AccessModel.reopen`). One height whichever
/// shows, so nothing moves.
struct OverviewLensDetailLine: View {
    var app: AppModel

    /// Whether the row has something to say: a folder macOS did not allow, without Full Disk Access.
    static func shows(_ app: AppModel) -> Bool {
        !app.files.services.fullDiskAccess() && app.files.notLooked.contains { $0.status == .notAllowed }
    }

    var body: some View {
        let ownMap = app.files.showsMap
        let detail: ((MapHover) -> DetailInfo)? = ownMap ? nil : { [app] h in app.overviewDetail(h) }
        let refused: [String] = app.files.services.fullDiskAccess() ? [] : app.files.notLooked.filter { $0.status == .notAllowed }.map(\.name)
        MapDetailLine(map: app.shownMap, detail: detail) {
            if !refused.isEmpty { RefusedLine(names: refused, access: app.access) }
        }
    }
}

/// Which of the person's folders macOS did not allow, and "See more", which returns to the first-launch choice.
struct RefusedLine: View {
    var names: [String]
    var access: AccessModel

    var body: some View {
        HStack(spacing: Space.s) {
            Text("macOS did not allow \(Format.list(names)).")
                .font(TypeStyle.body).foregroundStyle(Palette.secondaryText).lineLimit(1)
            Spacer(minLength: Space.m)
            QuietButton(title: "See more") { access.reopen() }
        }
        .frame(height: Size.control)
    }
}

/// The offer of oort as a state of the Overview (SPEC section 7; the owner chose this design, "B, three marks", on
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

/// The mark of a usual folder of the home folder by its name, else the folder mark.
enum FolderMark {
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
}

/// What a removal of the person's own files holds, in the Overview's Details under the Map's legend, as Junk and
/// Apps show theirs in their own Details: when it is deleted for good, then each file where it was, its size and
/// "Put back". Shown only while something is held.
struct OwnFilesHeld: View {
    var model: FilesModel

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionHeading(title: "Recently removed", inset: 0) {
                // What can be put back, as "Held now" in Settings; a row that could not finish deleting shows its own size.
                let held = model.held.reduce(0) { $0 + $1.bytes }
                if held > 0 { Text(Format.bytes(held)).font(TypeStyle.amount).foregroundStyle(Palette.secondaryText) }
            }
            if let m = model.message {
                Text(m).font(TypeStyle.body).foregroundStyle(Palette.problem).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Space.m)
            }
            Box {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(model.held) { h in
                        if !h.entries.isEmpty {
                            HStack(spacing: Space.xs) {
                                ListGroupHeader(mark: .clock, title: "Kept until \(Format.day(h.keepUntil)), then deleted")
                                QuietButton(title: "Free \(Format.bytes(h.bytes)) now") { Task { await model.freeNow(h.folder) } }
                            }
                        }
                        ForEach(h.entries) { e in
                            ItemRow(title: Format.name(e.originalPath), detail: Format.folder(e.originalPath, home: model.home),
                                    place: Format.path(e.originalPath, home: model.home)) {
                                RowMark(glyph: .file)
                            } trailing: {
                                Text(Format.bytes(e.allocated)).font(TypeStyle.amount)
                                    .frame(minWidth: GroupBar.amountWidth, alignment: .trailing)
                                QuietButton(title: "Put back") { Task { await model.putBack(h, only: e) } }
                            }
                        }
                        ForEach(h.notDeleted) { e in
                            NotDeletedRow(entry: e, home: model.home, appURL: model.services.appURL, amountWidth: GroupBar.amountWidth,
                                          free: h.freeRow == e.id ? { Task { await model.freeNow(h.folder, onlyNotDeleted: true) } } : nil)
                        }
                    }
                }
            }
        }
    }
}
