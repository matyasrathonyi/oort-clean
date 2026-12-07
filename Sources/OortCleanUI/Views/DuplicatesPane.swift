// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Duplicates as a state of the Files pane (docs/DESIGN.md sections 5 and 7): the figure, the Map with every copy lit
// and the rest set aside (`FilesModel.dupesLit`), and one group per file: its kind's mark, its name and its size,
// then one row per copy named by its folder. The copy that stays carries the lock where the others have their tick.
// "Back" and the one filled button, which says what removing the ticked copies gives back, are in the stage's
// anchored row, so they never scroll away.

import OortCleanCore
import SwiftUI

struct DuplicatesPane: View {
    var model: FilesModel
    var state: DupesState
    @Environment(\.live) private var live

    var body: some View {
        if let r = state.report, !r.groups.isEmpty { list(r) }
    }

    /// The stage's headline while duplicates are open: one headline, so the page has one order (figure and
    /// sentence, the copies, the buttons).
    static func figure(_ state: DupesState) -> StageFigure {
        guard state.report != nil else { return StageFigure(text: " ", value: 0) }
        return StageFigure(text: Format.bytes(state.possibleFrees), value: Double(state.possibleFrees), qualifier: "in copies of the same file")
    }

    /// "Back", in the stage's quiet place at the lower left.
    static func quiet(_ model: FilesModel) -> some View {
        QuietButton(title: "Back") { model.closeDuplicates() }
    }

    /// The one filled button, at the lower right: what removing the ticked copies gives back.
    @ViewBuilder static func filled(_ model: FilesModel, _ state: DupesState) -> some View {
        if let r = state.report, !r.groups.isEmpty {
            FilledButton(title: state.ticked.isEmpty ? "Remove" : "Remove \(Format.bytes(state.tickedFrees))",
                         enabled: !state.ticked.isEmpty) { model.askToRemoveDuplicates() }
        }
    }

    /// A sentence only while there are no groups to show: the comparison running, or no copies found. With groups,
    /// the lit Map, the lock and the ticks say it.
    static func sentence(_ state: DupesState) -> String? {
        guard let r = state.report else { return "Comparing the files of 1 MB or more in the folders you chose." }
        if r.groups.isEmpty { return "No two files of 1 MB or more in the folders you chose are the same." }
        return nil
    }

    @ViewBuilder private func list(_ r: DuplicateReport) -> some View {
        let rows = Box(tone: Palette.box) {
            VStack(alignment: .leading, spacing: Space.s) {
                ForEach(r.groups) { g in group(g) }
            }
            .padding(.vertical, Space.xs)
        }
        // The groups take the room the stage leaves and scroll inside it.
        StageScroll(content: rows)
            .tickList(ids: { r.groups.flatMap { g in g.copies.map(\.path).filter { $0 != state.keeps(g) } } },
                      isTicked: { state.ticked.contains($0) }, canTick: { _ in true },
                      toggle: { model.toggleDuplicate($0) })
    }

    private func group(_ g: DuplicateGroup) -> some View {
        let keep = state.keeps(g)
        let name = Format.name(keep)
        return VStack(alignment: .leading, spacing: 0) {
            // The file once, for every copy under it: its kind's mark, its name, and what one copy takes.
            ListGroupHeader(mark: FilesMap.symbol(FileKind.of(name: name)), title: name,
                            place: g.sharesSpace ? "\(Format.bytes(g.size)) each, already shares its space" : "\(Format.bytes(g.size)) each")
            ForEach(g.copies, id: \.path) { c in copy(c, kept: c.path == keep, groupName: name) }
        }
    }

    /// One copy: its folder as a readable name with the folder's mark, its own name only when it differs from the
    /// group's, and what removing it frees. The copy that stays has the lock in the tick's place and no figure.
    private func copy(_ c: DuplicateCopy, kept: Bool, groupName: String) -> some View {
        let place = Format.folder(c.path, home: model.home)
        let folder = Self.readableFolder(place)
        let own = Format.name(c.path) == groupName ? nil : Format.name(c.path)
        let frees = c.sharesSpace ? (c.frees < 1 << 20 ? "Frees almost nothing" : "Frees \(Format.bytes(c.frees))") : Format.bytes(c.upTo)
        // A copy a snapshot holds: its line says what it frees and which snapshot holds the rest.
        let held = kept ? nil : JunkModel.heldLine(now: c.frees, later: c.heldBySnapshots ?? 0,
                                                   heldByOtherSnapshots: c.heldByOtherSnapshots ?? 0, past: false)
        return TickRow(id: c.path, state: state.ticked.contains(c.path) ? .on : .off,
                       refusal: kept ? "This copy stays. To keep another, use Keep This Copy Instead on it." : nil,
                       mark: !kept,
                       label: kept ? "\(Format.name(c.path)), \(place), keeps" : "\(Format.name(c.path)), \(held ?? place), frees \(Format.bytes(c.upTo))",
                       path: c.path, reveal: { model.services.reveal(c.path) },
                       more: kept ? [] : [RowChoice(title: "Keep This Copy Instead") { model.keepInstead(c.path) }],
                       toggle: { model.toggleDuplicate(c.path) }) {
            ItemRow(title: folder, detail: held ?? own, detailIsSentence: held != nil, place: c.path) {
                HStack(spacing: Space.xs) {
                    if kept {
                        // The copy that stays: a filled lock in the empty place of the tick, so the column of ticks
                        // and the lock read as one column.
                        Icon(.encrypted, size: TypeStyle.bodySize).foregroundStyle(Palette.text).frame(width: Size.icon)
                    }
                    Icon(FolderTile.symbol(Self.firstFolder(folder)), size: TypeStyle.bodySize)
                        .foregroundStyle(Palette.secondaryText).frame(width: Size.icon)
                }
                .padding(.leading, kept ? -(Size.icon + Space.xs) : 0)
            } trailing: {
                if !kept {
                    Text(frees).font(TypeStyle.amount).foregroundStyle(c.sharesSpace ? Palette.secondaryText : Palette.text)
                }
            }
        }
    }

    /// A folder as a person reads it: "Movies" for ~/Movies, "Downloads/Old" for ~/Downloads/Old.
    static func readableFolder(_ place: String) -> String {
        place.hasPrefix("~/") ? String(place.dropFirst(2)) : place
    }

    static func firstFolder(_ folder: String) -> String {
        String(folder.split(separator: "/").first ?? Substring(folder))
    }
}
