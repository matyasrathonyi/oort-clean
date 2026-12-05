// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Duplicates as a state of the Files pane (docs/DESIGN.md sections 5 and 7): the figure, one sentence, the groups
// with "Keeps" on the copy that stays and a tick on each other copy. "Back" and the one filled button, which says what
// removing the ticked copies gives back, are in the stage's anchored row, so they never scroll away.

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

    static func sentence(_ state: DupesState) -> String {
        guard let r = state.report else { return "Comparing the files of 1 MB or more in the folders you chose." }
        if r.groups.isEmpty { return "No two files of 1 MB or more in the folders you chose are the same." }
        return "One copy of each stays, marked Keeps. Tick the copies to remove."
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
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.xs) {
                Text("\(g.copies.count) copies, \(Format.bytes(g.size)) each").font(TypeStyle.medium).foregroundStyle(Palette.text)
                if g.sharesSpace {
                    Text("Already shares its space").font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                }
                Spacer(minLength: 0)
            }
            .frame(height: Size.textRow)
            ForEach(g.copies, id: \.path) { c in
                let kept = c.path == keep
                let place = Format.folder(c.path, home: model.home)
                let frees = c.sharesSpace ? (c.frees < 1 << 20 ? "Frees almost nothing" : "Frees \(Format.bytes(c.frees))") : Format.bytes(c.upTo)
                // A copy a snapshot holds: its line says what it frees and which snapshot holds the rest, instead of its folder.
                let held = kept ? nil : JunkModel.heldLine(now: c.frees, later: c.heldBySnapshots ?? 0,
                                                           heldByOtherSnapshots: c.heldByOtherSnapshots ?? 0, past: false)
                TickRow(id: c.path, state: state.ticked.contains(c.path) ? .on : .off,
                        refusal: kept ? "This copy stays. To keep another, use Keep This Copy Instead on it." : nil,
                        mark: !kept,
                        label: kept ? "\(Format.name(c.path)), \(place), keeps" : "\(Format.name(c.path)), \(held ?? place), frees \(Format.bytes(c.upTo))",
                        path: c.path, reveal: { model.services.reveal(c.path) },
                        more: kept ? [] : [RowChoice(title: "Keep This Copy Instead") { model.keepInstead(c.path) }],
                        toggle: { model.toggleDuplicate(c.path) }) {
                    ItemRow(title: Format.name(c.path), detail: held ?? place, detailIsSentence: held != nil) { EmptyView() } trailing: {
                        if kept {
                            Text("Keeps").font(TypeStyle.medium).foregroundStyle(Palette.secondaryText)
                        } else {
                            Text(frees).font(TypeStyle.amount).foregroundStyle(c.sharesSpace ? Palette.secondaryText : Palette.text)
                        }
                    }
                }
            }
        }
    }
}
