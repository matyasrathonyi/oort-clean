// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The views of the Overview's Details (the owner, 2026-12-07: "Merge into Overview: one Map. Largest, Old and
// Duplicates become views on Overview that light the matching files, with their list beside the Map"). Everything is
// Details as it was. Largest, Old and Duplicates light their files on the one Map and show their list under it, as
// Junk's review does; the headline is the list's own total. A removal, its result and the offer of oort are states
// of the same stage, never an element on top of it (docs/DESIGN.md section 5).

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
        // The Old view's own segments sit beside the views when the window has the room; Settings has the same
        // choice ("Old means") at every width.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.s) {
                lenses
                if current == .old {
                    Segments(options: FilesModel.OldAfter.allCases.map { ($0, $0.title) }, selected: files.oldAfter) { files.oldAfter = $0 }
                        .fixedSize()
                        .help("Old means not changed, and not opened in an app as far as Spotlight knows, for \(files.oldAfter.title). Reading a file does not count: macOS does not record it.")
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: Space.s) {
                lenses
                Spacer(minLength: 0)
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
/// row selects the file, as pressing its block on the Map does.
struct LensList: View {
    var model: FilesModel
    @Environment(\.live) private var live
    /// The least the list keeps under the Map: two rows, in its box.
    static let least: CGFloat = 2 * Size.row + 2 * Space.xs

    var body: some View {
        let rows = live ? model.rows : Array(model.rows.prefix(30))
        StageScroll(content: Box(tone: Palette.box) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows, id: \.self) { i in row(i) }
            }
            .padding(.vertical, Space.xxs)
        })
        .tickList(ids: { model.rows.map { model.path(row: $0) } },
                  isTicked: { p in model.selection.contains { model.path(row: $0) == p } },
                  canTick: { !model.isKept($0) },
                  toggle: { p in if let i = model.rows.first(where: { model.path(row: $0) == p }) { toggle(i) } })
    }

    private func toggle(_ i: Int32) {
        if model.selection.contains(i) { model.selection.remove(i) } else { model.selection.insert(i) }
    }

    private func row(_ i: Int32) -> some View {
        let idx = model.index
        let f = idx.map { $0.files[Int(i)] }
        let path = model.path(row: i)
        let folder = Format.folder(path, home: model.home)
        let used = model.show == .old ? model.lastUsed(Int(i)).formatted(.dateTime.month(.abbreviated).year()) : nil
        let on = model.selection.contains(i)
        return TickRow(id: path, state: on ? .on : .off,
                       label: "\(f?.name ?? ""), \(folder), \(Format.bytes(f?.allocated ?? 0))",
                       path: path, reveal: { model.services.reveal(path) },
                       toggle: { toggle(i) }) {
            ItemRow(title: f?.name ?? "", detail: DuplicatesPane.readableFolder(folder), place: path) {
                Icon(FilesMap.symbol(f?.kind ?? .other), size: TypeStyle.bodySize)
                    .foregroundStyle(Palette.secondaryText).frame(width: Size.icon)
            } trailing: {
                if let used {
                    Text(used).font(TypeStyle.body).monospacedDigit().foregroundStyle(Palette.secondaryText).lineLimit(1).fixedSize()
                }
                Text(Format.bytes(f?.allocated ?? 0)).font(TypeStyle.amount).lineLimit(1).fixedSize()
            }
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
            HStack(spacing: Space.xs) {
                Icon(m.icon, size: Size.icon).foregroundStyle(Palette.press)
                Text(m.text).font(TypeStyle.medium).foregroundStyle(Palette.text).fixedSize()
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
