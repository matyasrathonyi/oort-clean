// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Duplicates as a state of the Files pane (docs/DESIGN.md sections 5 and 7): the figure, one sentence, the groups
// with "Keeps" on the copy that stays and a tick on each other copy, "Back" at the lower left and the one filled
// button at the lower right, which says what removing the ticked copies gives back.

import OortCleanCore
import SwiftUI

struct DuplicatesPane: View {
    var model: FilesModel
    var state: DupesState
    @Environment(\.live) private var live
    static let listHeight: CGFloat = 300 // off-scale: the groups' tallest; they scroll inside

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                    Text(state.report == nil ? "Duplicates" : Format.bytes(state.possibleFrees))
                        .font(Fonts.display(size: 28).monospacedDigit()) // off-scale: the page's headline figure
                        .foregroundStyle(Palette.text)
                    if state.report != nil {
                        Text("in copies of the same file").font(TypeStyle.sentence).foregroundStyle(Palette.secondaryText)
                    }
                }
                Text(sentence).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let r = state.report, !r.groups.isEmpty { list(r) }
            HStack(spacing: Space.xs) {
                QuietButton(title: "Back") { model.closeDuplicates() }.keyboardShortcut(.cancelAction)
                Spacer()
                if let r = state.report, !r.groups.isEmpty {
                    FilledButton(title: state.ticked.isEmpty ? "Remove" : "Remove \(Format.bytes(state.tickedFrees))",
                                 enabled: !state.ticked.isEmpty) { model.askToRemoveDuplicates() }
                }
            }
        }
    }

    private var sentence: String {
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
        if live { ScrollView { rows }.frame(maxHeight: Self.listHeight) } else { rows }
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
                ItemRow(title: Format.name(c.path), detail: Format.folder(c.path, home: model.home)) {
                    if kept {
                        Color.clear.frame(width: Size.icon, height: Size.icon)
                    } else {
                        CheckBox(state: state.ticked.contains(c.path) ? .on : .off) { model.toggleDuplicate(c.path) }
                    }
                } trailing: {
                    if kept {
                        Text("Keeps").font(TypeStyle.medium).foregroundStyle(Palette.secondaryText)
                    } else {
                        Text(c.sharesSpace ? (c.frees < 1 << 20 ? "Frees almost nothing" : "Frees \(Format.bytes(c.frees))") : Format.bytes(c.frees))
                            .font(TypeStyle.amount).foregroundStyle(c.sharesSpace ? Palette.secondaryText : Palette.text)
                    }
                }
                .contextMenu {
                    if !kept { Button("Keep this copy instead") { model.keepInstead(c.path) } }
                    Button("Show in Finder") { model.services.reveal(c.path) }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(kept ? "\(Format.name(c.path)), keeps" : "\(Format.name(c.path)), frees \(Format.bytes(c.frees))")
            }
        }
    }
}
