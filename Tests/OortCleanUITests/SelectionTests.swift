// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The Files list draws its own selection (the owner, 2026-12-05: "we should keep the nice corners"): continuous
// corners, adjacent rows as one group, text at 4.5:1 or more on the highlight, a quieter fill without focus.

import AppKit
import OortCleanCore
@testable import OortCleanUI
import Testing

@MainActor @Suite struct SelectionTests {
    @Test func textOnTheHighlightReadsInLightAndDark() {
        for dark in [false, true] {
            let press = dark ? Palette.press.dark : Palette.press.light
            let label = dark ? Palette.pressLabel.dark : Palette.pressLabel.light
            let quiet = dark ? Palette.selectionQuiet.dark : Palette.selectionQuiet.light
            let text = dark ? Palette.text.dark : Palette.text.light
            let box = dark ? Palette.box.dark : Palette.box.light
            #expect(Category.contrast(label, press) >= 4.5, "focused, dark: \(dark)")
            #expect(Category.contrast(text, quiet) >= 4.5, "not focused, dark: \(dark)")
            // The quiet fill still stands apart from the box it sits on.
            #expect(Category.contrast(quiet, box) > 1.15, "quiet fill on the box, dark: \(dark)")
        }
    }

    /// A lone row is rounded at all four corners; in a group only the group's outer corners are.
    @Test func adjacentRowsJoin() {
        let b = NSRect(x: 0, y: 0, width: 300, height: 36)
        func corners(_ p: CGPath) -> Int {
            // A rounded corner leaves the rectangle's corner point outside the path.
            let r = b.insetBy(dx: FilesRowView.inset, dy: 0)
            return [CGPoint(x: r.minX + 0.5, y: r.minY + 0.5), CGPoint(x: r.maxX - 0.5, y: r.minY + 0.5),
                    CGPoint(x: r.minX + 0.5, y: r.maxY - 0.5), CGPoint(x: r.maxX - 0.5, y: r.maxY - 0.5)].filter { !p.contains($0) }.count
        }
        #expect(corners(FilesRowView.path(in: b, previousSelected: false, nextSelected: false)) == 4)
        #expect(corners(FilesRowView.path(in: b, previousSelected: false, nextSelected: true)) == 2)
        #expect(corners(FilesRowView.path(in: b, previousSelected: true, nextSelected: true)) == 0)
        #expect(corners(FilesRowView.path(in: b, previousSelected: true, nextSelected: false)) == 2)
    }

    /// The table uses its own row views and keeps multiple selection; focus decides the fill.
    @Test func theTableDrawsItsOwnRows() throws {
        let services = Services(home: "/Users/sample", rules: try RuleLoader.loadBundled(), overview: { throw CocoaError(.featureUnsupported) },
                                junkReport: { throw CocoaError(.featureUnsupported) }, privateSizes: { _ in [:] }, engine: { _ in nil },
                                openSettings: { _ in })
        let model = FilesModel(services: services)
        model.show(FilesBench.syntheticIndex(files: 40, folders: 4))
        let c = FilesTable.Coordinator(model: model)
        let scroll = FilesTable.make(c)
        scroll.frame = NSRect(x: 0, y: 0, width: 600, height: 300)
        c.update(FilesTable.data(model), selection: [])
        let table = try #require(scroll.documentView as? NSTableView)
        #expect(table.allowsMultipleSelection)
        #expect(table.headerView is FilesHeaderView)
        table.selectRowIndexes(IndexSet([0, 1, 2]), byExtendingSelection: false)
        scroll.layoutSubtreeIfNeeded()
        var rows: [FilesRowView] = []
        table.enumerateAvailableRowViews { v, _ in if let r = v as? FilesRowView { rows.append(r) } }
        #expect(!rows.isEmpty)
        let first = try #require(table.rowView(atRow: 0, makeIfNecessary: false) as? FilesRowView)
        first.isEmphasized = true
        #expect(first.highlight == .focused && first.interiorBackgroundStyle == .emphasized)
        first.isEmphasized = false
        #expect(first.highlight == .quiet && first.interiorBackgroundStyle == .normal)
        #expect(model.selection.count == 3)
    }
}
