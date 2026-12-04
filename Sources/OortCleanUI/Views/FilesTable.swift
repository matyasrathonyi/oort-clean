// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The list of large and old files. It is an NSTableView: only the rows on screen exist, and they are reused as
// the list scrolls, so 100,000 files cost the same per frame as 20. Each cell draws its strings itself. Space shows
// Quick Look; the menu of a row shows the file in Finder.

import AppKit
import OortCleanCore
import Quartz
import SwiftUI

/// What the table shows: a snapshot of the model, so AppKit never reads the model while it changes.
struct FilesTableData {
    var index: FilesIndex?
    var rows: [Int32] = []
    var version = -1
    var lastUsed: (Int) -> Date = { _ in .distantPast }
    var home = ""
}

struct FilesTable: NSViewRepresentable {
    var model: FilesModel
    @Environment(\.colorScheme) private var scheme

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSScrollView { Self.make(context.coordinator) }

    /// The table in its scroll view. Also used by the benchmark.
    static func make(_ coordinator: Coordinator) -> NSScrollView {
        let table = FilesTableView()
        table.coordinator = coordinator
        table.style = .plain
        table.rowHeight = FilesCell.height
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.allowsMultipleSelection = true
        table.usesAlternatingRowBackgroundColors = false
        table.backgroundColor = .clear
        table.gridStyleMask = []
        table.headerView = NSTableHeaderView()
        for (id, title, width) in [("name", "Name", 300.0), ("used", "Last used", 120.0), ("size", "Size", 90.0)] {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            c.title = title
            c.width = width
            c.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: id != "size")
            if id == "size" { c.headerCell.alignment = .right }
            table.addTableColumn(c)
        }
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.dataSource = coordinator
        table.delegate = coordinator
        let menu = NSMenu()
        menu.addItem(withTitle: "Quick Look", action: #selector(Coordinator.quickLook), keyEquivalent: " ").target = coordinator
        menu.addItem(withTitle: "Show in Finder", action: #selector(Coordinator.showInFinder), keyEquivalent: "").target = coordinator
        table.menu = menu
        coordinator.table = table
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        c.model = model
        c.update(Self.data(model), selection: model.selection)
    }

    @MainActor static func data(_ model: FilesModel) -> FilesTableData {
        let idx = model.index
        let opened = model.lastOpened
        return FilesTableData(index: idx, rows: model.rows, version: model.rowsVersion, lastUsed: { i in
            guard let idx else { return .distantPast }
            let m = idx.files[i].modifiedDate
            if let o = opened[idx.path(file: i)], o > m { return o }
            return m
        }, home: model.home)
    }

    @MainActor final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, QLPreviewPanelDataSource {
        var model: FilesModel
        weak var table: NSTableView?
        var data = FilesTableData()
        private var applying = false

        init(model: FilesModel) { self.model = model }

        func update(_ d: FilesTableData, selection: Set<Int32>) {
            guard let table else { return }
            applying = true
            defer { applying = false }
            if d.version != data.version {
                data = d
                table.reloadData()
            }
            // The table shows the model's selection; a selection made on the Map shows here too.
            var set = IndexSet()
            if !selection.isEmpty {
                for (r, i) in data.rows.enumerated() where selection.contains(i) { set.insert(r) }
            }
            if set != table.selectedRowIndexes { table.selectRowIndexes(set, byExtendingSelection: false) }
        }

        func numberOfRows(in tableView: NSTableView) -> Int { data.rows.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let col = tableColumn, let idx = data.index, row < data.rows.count else { return nil }
            let id = NSUserInterfaceItemIdentifier("cell-" + col.identifier.rawValue)
            let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? FilesCell) ?? {
                let c = FilesCell(); c.identifier = id; return c
            }()
            let i = Int(data.rows[row])
            let f = idx.files[i]
            switch col.identifier.rawValue {
            case "name":
                cell.set(title: f.name, detail: Format.folder(idx.path(file: i), home: data.home), symbol: FilesMap.symbol(f.kind), right: false)
            case "used":
                cell.set(title: data.lastUsed(i).formatted(.dateTime.day().month(.abbreviated).year()), detail: nil, symbol: nil, right: false)
            default:
                cell.set(title: Format.bytes(f.allocated), detail: nil, symbol: nil, right: true)
            }
            return cell
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !applying, let table else { return }
            let sel = Set(table.selectedRowIndexes.compactMap { $0 < data.rows.count ? data.rows[$0] : nil })
            if sel != model.selection { model.selection = sel }
            if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible { QLPreviewPanel.shared().reloadData() }
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard let d = tableView.sortDescriptors.first, let key = d.key else { return }
            let k: FilesModel.SortKey = key == "name" ? .name : key == "used" ? .lastUsed : .size
            // The model sorts sizes largest first, dates oldest first and names A to Z; the header's arrow turns it.
            model.sortKey = k
            model.ascending = k == .size ? d.ascending : !d.ascending
        }

        // MARK: Quick Look and Finder

        var previewPaths: [String] {
            guard let table, let idx = data.index else { return [] }
            var rows = table.selectedRowIndexes
            if table.clickedRow >= 0 && !rows.contains(table.clickedRow) { rows = IndexSet(integer: table.clickedRow) }
            return rows.compactMap { $0 < data.rows.count ? idx.path(file: Int(data.rows[$0])) : nil }
        }

        @objc func quickLook() {
            guard let p = QLPreviewPanel.shared() else { return }
            if p.isVisible { p.orderOut(nil) } else { p.makeKeyAndOrderFront(nil) }
        }

        @objc func showInFinder() {
            let urls = previewPaths.map { URL(fileURLWithPath: $0) }
            if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
        }

        nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
            MainActor.assumeIsolated { previewPaths.count }
        }

        nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
            MainActor.assumeIsolated { URL(fileURLWithPath: previewPaths[index]) as NSURL }
        }
    }
}

/// The table, with Space for Quick Look.
final class FilesTableView: NSTableView {
    weak var coordinator: FilesTable.Coordinator?

    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == " " { coordinator?.quickLook(); return }
        super.keyDown(with: event)
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = coordinator }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = nil }
}

/// One cell: an optional kind symbol, a title and a second line, drawn with no subviews but the symbol.
final class FilesCell: NSTableCellView {
    static let height: CGFloat = 36
    private let titleField = NSTextField(labelWithString: "")
    private let detailField = NSTextField(labelWithString: "")
    private let symbolView = NSImageView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        for f in [titleField, detailField] {
            f.lineBreakMode = .byTruncatingMiddle
            f.translatesAutoresizingMaskIntoConstraints = false
            f.font = .systemFont(ofSize: TypeStyle.bodySize)
            addSubview(f)
        }
        titleField.font = NSFont.monospacedDigitSystemFont(ofSize: TypeStyle.bodySize, weight: .regular)
        detailField.textColor = .secondaryLabelColor
        symbolView.translatesAutoresizingMaskIntoConstraints = false
        symbolView.contentTintColor = .secondaryLabelColor
        addSubview(symbolView)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private var installed: [NSLayoutConstraint] = []

    func set(title: String, detail: String?, symbol: String?, right: Bool) {
        titleField.stringValue = title
        detailField.stringValue = detail ?? ""
        detailField.isHidden = detail == nil
        symbolView.isHidden = symbol == nil
        if let symbol { symbolView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        titleField.alignment = right ? .right : .left
        // A cell serves one column, whose shape never changes, so its constraints are made once.
        guard installed.isEmpty else { return }
        let lead = symbol == nil ? leadingAnchor : symbolView.trailingAnchor
        var c: [NSLayoutConstraint] = [
            titleField.leadingAnchor.constraint(equalTo: lead, constant: Space.xs),
            titleField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Space.xs),
        ]
        if symbol != nil {
            c += [symbolView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Space.xs),
                  symbolView.centerYAnchor.constraint(equalTo: centerYAnchor),
                  symbolView.widthAnchor.constraint(equalToConstant: Size.icon)]
        }
        if detail == nil {
            c.append(titleField.centerYAnchor.constraint(equalTo: centerYAnchor))
        } else {
            c += [titleField.topAnchor.constraint(equalTo: topAnchor, constant: 2),
                  detailField.leadingAnchor.constraint(equalTo: titleField.leadingAnchor),
                  detailField.trailingAnchor.constraint(equalTo: titleField.trailingAnchor),
                  detailField.topAnchor.constraint(equalTo: titleField.bottomAnchor)]
        }
        NSLayoutConstraint.activate(c)
        installed = c
    }
}
