// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The list of large and old files. It is an NSTableView: only the rows on screen exist, and they are reused as
// the list scrolls, so 100,000 files cost the same per frame as 20. Each cell draws its strings itself. Space shows
// Quick Look; the menu of a row shows the file in Finder.

import AppKit
import OortCleanCore
import OortCleanMenu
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
        // The header draws its titles and the sort mark on the box, with no bar of its own (a square band otherwise).
        table.headerView = FilesHeaderView()
        table.cornerView = nil
        for (id, title, width) in [("name", "Name", 300.0), ("used", "Last used", 120.0), ("size", "Size", 90.0)] {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            c.headerCell = FilesHeaderCell(textCell: title)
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
        menu.addItem(withTitle: "Copy Path", action: #selector(Coordinator.copyPath), keyEquivalent: "").target = coordinator
        menu.addItem(.separator())
        // Joins Settings' keep list: never offered and never removed (SPEC section 3, rule 11).
        menu.addItem(withTitle: "Never Touch This", action: #selector(Coordinator.neverTouch), keyEquivalent: "").target = coordinator
        table.menu = menu
        // A double click shows the file in the Finder: the one thing a double click does in every list of the app.
        table.target = coordinator
        table.doubleAction = #selector(Coordinator.showInFinder)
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

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let id = NSUserInterfaceItemIdentifier("row")
            if let v = tableView.makeView(withIdentifier: id, owner: nil) as? FilesRowView { return v }
            let v = FilesRowView(); v.identifier = id
            return v
        }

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

        @objc func copyPath() {
            guard !previewPaths.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(previewPaths.joined(separator: "\n"), forType: .string)
        }

        @objc func neverTouch() {
            for p in previewPaths { model.neverTouch?(p) }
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

/// The list's header: only its titles and the sort mark, on the box's own ground. Pressing a title still sorts, and
/// the header keeps the table's accessibility.
final class FilesHeaderView: NSTableHeaderView {
    override func draw(_ dirtyRect: NSRect) {
        guard let t = tableView else { return }
        for (i, c) in t.tableColumns.enumerated() {
            let r = headerRect(ofColumn: i)
            if r.intersects(dirtyRect) { c.headerCell.draw(withFrame: r, in: self) }
        }
    }
}

/// A column's title in the quiet label style, and the sort mark when the list is sorted by it.
final class FilesHeaderCell: NSTableHeaderCell {
    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) { drawInterior(withFrame: cellFrame, in: controlView) }

    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        let table = (controlView as? NSTableHeaderView)?.tableView
        let column = table?.tableColumns.first { $0.headerCell === self }
        let indicator = column.flatMap { table?.indicatorImage(in: $0) }
        var r = cellFrame.insetBy(dx: Space.xs, dy: 0)
        if let indicator {
            let s = indicator.size
            let at = alignment == .right ? r.minX : r.maxX - s.width
            indicator.draw(in: NSRect(x: at, y: r.midY - s.height / 2, width: s.width, height: s.height))
            if alignment == .right { r.origin.x += s.width + Space.xxs }
            r.size.width -= s.width + Space.xxs
        }
        let p = NSMutableParagraphStyle()
        p.alignment = alignment
        p.lineBreakMode = .byTruncatingTail
        let text = NSAttributedString(string: stringValue, attributes: [
            .font: NSFont.systemFont(ofSize: TypeStyle.bodySize, weight: .medium),
            .foregroundColor: Palette.secondaryText.nsColor, .paragraphStyle: p,
        ])
        let h = text.size().height
        text.draw(in: NSRect(x: r.minX, y: r.midY - h / 2, width: r.width, height: h))
    }
}

/// A row's selection, drawn by oort clean instead of the system's square band: an inset highlight with continuous
/// corners. Adjacent selected rows read as one group: the outer corners are rounded and the edges between them join.
/// The press colour while the table has focus, a quiet step of it when it does not. Selection by keyboard, shift and
/// command, and VoiceOver, stay the table's own.
final class FilesRowView: NSTableRowView {
    static let inset: CGFloat = Space.xxs

    enum Highlight: Equatable { case none, focused, quiet }

    var highlight: Highlight { isSelected ? (isEmphasized ? .focused : .quiet) : .none }

    /// The highlight's shape in `bounds`: rounded only where the group starts or ends.
    static func path(in bounds: NSRect, previousSelected: Bool, nextSelected: Bool) -> CGPath {
        let r = bounds.insetBy(dx: inset, dy: 0)
        let top = previousSelected ? 0 : Radius.small, bottom = nextSelected ? 0 : Radius.small
        // The row view is flipped: y grows downward, as in SwiftUI's shapes.
        let shape = UnevenRoundedRectangle(cornerRadii: .init(topLeading: top, bottomLeading: bottom, bottomTrailing: bottom, topTrailing: top), style: .continuous)
        return shape.path(in: r).cgPath
    }

    override func drawSelection(in dirtyRect: NSRect) {
        guard highlight != .none, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.addPath(Self.path(in: bounds, previousSelected: isPreviousRowSelected, nextSelected: isNextRowSelected))
        ctx.setFillColor((highlight == .focused ? Palette.press : Palette.selectionQuiet).nsColor.cgColor)
        ctx.fillPath()
    }

    /// The cells draw their text in the label colour of the highlight under them.
    override var interiorBackgroundStyle: NSView.BackgroundStyle { highlight == .focused ? .emphasized : .normal }

    override var isSelected: Bool { didSet { if isSelected != oldValue { updateCells() } } }
    override var isEmphasized: Bool { didSet { if isEmphasized != oldValue { updateCells() } } }
    override var isPreviousRowSelected: Bool { didSet { if isPreviousRowSelected != oldValue { needsDisplay = true } } }
    override var isNextRowSelected: Bool { didSet { if isNextRowSelected != oldValue { needsDisplay = true } } }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        (subview as? FilesCell)?.highlight = highlight
    }

    private func updateCells() {
        for case let c as FilesCell in subviews { c.highlight = highlight }
        needsDisplay = true
    }
}

/// One cell: an optional kind symbol, a title and a second line, drawn with no subviews but the symbol.
final class FilesCell: NSTableCellView {
    /// The highlight under the cell. On either highlight both lines take its label colour, so each keeps 4.5:1 or
    /// more in light and dark; the second line's quieter grey does not reach that on a highlight.
    var highlight: FilesRowView.Highlight = .none { didSet { if highlight != oldValue { applyColours() } } }

    private func applyColours() {
        switch highlight {
        case .focused:
            let c = Palette.pressLabel.nsColor
            titleField.textColor = c; detailField.textColor = c; symbolView.contentTintColor = c
        case .quiet:
            let c = Palette.text.nsColor
            titleField.textColor = c; detailField.textColor = c; symbolView.contentTintColor = c
        case .none:
            titleField.textColor = .labelColor; detailField.textColor = .secondaryLabelColor
            symbolView.contentTintColor = .secondaryLabelColor
        }
    }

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

    func set(title: String, detail: String?, symbol: OortIcon?, right: Bool) {
        titleField.stringValue = title
        detailField.stringValue = detail ?? ""
        detailField.isHidden = detail == nil
        symbolView.isHidden = symbol == nil
        if let symbol { symbolView.image = IconImages.image(symbol, size: TypeStyle.bodySize) }
        titleField.alignment = right ? .right : .left
        // A name or a folder cut short shows whole on hover.
        toolTip = detail.map { "\(title)\n\($0)" } ?? title
        // A cell serves one column, whose shape never changes, so its constraints are made once.
        guard installed.isEmpty else { return }
        let lead = symbol == nil ? leadingAnchor : symbolView.trailingAnchor
        var c: [NSLayoutConstraint] = [
            titleField.leadingAnchor.constraint(equalTo: lead, constant: Space.xs),
            titleField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Space.xs),
        ]
        // Marks beside text (docs/DESIGN.md section 11): one line has its capitals on the cell's middle and the
        // mark's ink there too; two lines have the mark on their ink, from the name's capitals to the folder's
        // baseline. The image centres the mark's ink (`OortIcon.image`).
        let capMiddle = MarkBesideText.capMiddle(systemSize: TypeStyle.bodySize)
        if symbol != nil {
            c += [symbolView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Space.xs),
                  symbolView.widthAnchor.constraint(equalToConstant: Size.icon)]
        }
        if detail == nil {
            c.append(titleField.firstBaselineAnchor.constraint(equalTo: centerYAnchor, constant: capMiddle))
            if symbol != nil { c.append(symbolView.centerYAnchor.constraint(equalTo: centerYAnchor)) }
        } else {
            c += [titleField.topAnchor.constraint(equalTo: topAnchor, constant: 2),
                  detailField.leadingAnchor.constraint(equalTo: titleField.leadingAnchor),
                  detailField.trailingAnchor.constraint(equalTo: titleField.trailingAnchor),
                  detailField.topAnchor.constraint(equalTo: titleField.bottomAnchor)]
            if symbol != nil {
                let block = NSLayoutGuide()
                addLayoutGuide(block)
                c += [block.topAnchor.constraint(equalTo: titleField.firstBaselineAnchor, constant: -2 * capMiddle),
                      block.bottomAnchor.constraint(equalTo: detailField.lastBaselineAnchor),
                      symbolView.centerYAnchor.constraint(equalTo: block.centerYAnchor)]
            }
        }
        NSLayoutConstraint.activate(c)
        installed = c
    }
}
