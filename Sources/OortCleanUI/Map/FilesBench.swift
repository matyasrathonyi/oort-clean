// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Frame times of the Files tab with a synthetic read of 100,000 files: building the Map's tree, the Map's
// transitions, and the list scrolling. Reads nothing from the disk.

import AppKit
import OortCleanCore

@MainActor public enum FilesBench {
    /// A read of `files` files in `folders` folders under one chosen folder, sizes spread over four decades.
    public static func syntheticIndex(files: Int = 100_000, folders: Int = 600) -> FilesIndex {
        var idx = FilesIndex()
        idx.roots = ["/Users/sample/Documents"]
        idx.folders = [FilesIndex.Folder(name: "/Users/sample/Documents", parent: -1, looseBytes: 0, looseFiles: 0, notEntered: .entered)]
        for d in 0..<folders {
            let parent: Int32 = d < 30 ? 0 : Int32(1 + d % 30)
            idx.folders.append(FilesIndex.Folder(name: "Folder \(d)", parent: parent, looseBytes: Int64(d) << 16, looseFiles: 3, notEntered: .entered))
        }
        let kinds = FileKind.allCases
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        for i in 0..<files {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            // 1 MB to 10 GB, and every 500th file a large one (a disk image or a film master), 50 to 250 GB.
            let mb = i % 500 == 0 ? Double(50_000 + i % 200_000) : pow(10, Double(seed >> 40 & 0xFFFF) / 65536 * 4)
            idx.files.append(FileRecord(folder: Int32(1 + i % folders), name: "File \(i).bin", allocated: Int64(mb * 1_048_576), size: Int64(mb * 1_048_576),
                                        modified: Int64(1_500_000_000 + Int(seed >> 33 & 0xFFFFFFF)) * 1_000_000_000, device: 1, inode: UInt64(i),
                                        links: 1, kind: kinds[i % kinds.count]))
        }
        return idx
    }

    public static func run() -> String {
        var out = ""
        let idx = syntheticIndex()
        // The Map's tree, as the model builds it off the main thread.
        var t0 = monotonic()
        let full = FilesMap.tree(idx, selected: []) { idx.files[$0].modifiedDate }
        out += String(format: "Map tree from 100,000 files: %.1f ms, %d blocks.\n\n", (monotonic() - t0) * 1000, full.tree.count)
        // The 20 largest files the Map draws one by one.
        let picked = Set(full.files.values.sorted { idx.files[Int($0)].allocated > idx.files[Int($1)].allocated }.prefix(20))
        let selected = FilesMap.tree(idx, selected: picked) { idx.files[$0].modifiedDate }
        var kept = idx
        kept.files = idx.files.enumerated().filter { !picked.contains(Int32($0.offset)) }.map(\.element)
        let removed = FilesMap.tree(kept, selected: []) { kept.files[$0].modifiedDate }

        let bounds = CGRect(x: 0, y: 0, width: 880, height: 300)
        let a = MapAnimator(), layers = MapLayers(), r = MapRenderer(), ctx = MapBench.context(bounds.size)
        let m = MapMetrics.dense
        a.apply(MapLayoutEngine.layout(root: full.tree, focus: full.tree.id, bounds: bounds, metrics: m), snap: true)
        let into = full.tree.children.first?.children.max { $0.bytes < $1.bytes }?.id ?? full.tree.id
        var rows: [MapBench.Row] = []
        rows.append(MapBench.run("select 20 files", blocks: full.tree.count, animator: a, layers: layers, renderer: r, ctx: ctx, bounds: bounds,
                                 metrics: m, to: selected.tree, focus: full.tree.id, dark: false))
        rows.append(MapBench.run("remove them", blocks: full.tree.count, animator: a, layers: layers, renderer: r, ctx: ctx, bounds: bounds,
                                 metrics: m, to: removed.tree, focus: full.tree.id, dark: false))
        rows.append(MapBench.run("zoom into a folder", blocks: removed.tree.count, animator: a, layers: layers, renderer: r, ctx: ctx, bounds: bounds,
                                 metrics: m, to: removed.tree, focus: into, dark: false))
        rows.append(MapBench.run("zoom out", blocks: removed.tree.count, animator: a, layers: layers, renderer: r, ctx: ctx, bounds: bounds,
                                 metrics: m, to: removed.tree, focus: removed.tree.id, dark: false))
        out += MapBench.table(rows) + "\n"

        // The list: 100,000 rows, scrolled three rows a frame for 600 frames, each frame laid out and drawn.
        let services = Services(home: "/Users/sample", rules: try! RuleLoader.loadBundled(), overview: { throw CocoaError(.featureUnsupported) },
                                junkReport: { throw CocoaError(.featureUnsupported) }, privateSizes: { _ in [:] }, engine: { _ in nil },
                                openSettings: { _ in })
        let model = FilesModel(services: services)
        t0 = monotonic()
        model.show(idx)
        let installMs = (monotonic() - t0) * 1000
        let c = FilesTable.Coordinator(model: model)
        let scroll = FilesTable.make(c)
        scroll.frame = NSRect(x: 0, y: 0, width: 880, height: 330)
        t0 = monotonic()
        c.update(FilesTable.data(model), selection: [])
        scroll.layoutSubtreeIfNeeded()
        let loadMs = (monotonic() - t0) * 1000
        let table = scroll.documentView as! NSTableView
        let rep = scroll.bitmapImageRepForCachingDisplay(in: scroll.bounds)!
        var frames: [Double] = []
        var maxRowViews = 0
        for f in 0..<600 {
            let y = CGFloat(f * 3) * FilesCell.height
            let s0 = monotonic()
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
            scroll.layoutSubtreeIfNeeded()
            scroll.cacheDisplay(in: scroll.bounds, to: rep)
            frames.append((monotonic() - s0) * 1000)
            var n = 0
            table.enumerateAvailableRowViews { _, _ in n += 1 }
            maxRowViews = max(maxRowViews, n)
        }
        out += String(format: "List: %d rows. Sorting and installing the read: %.1f ms. First load: %.1f ms. Scrolling 600 frames: main thread per frame median %.2f ms, p99 %.2f ms, worst %.2f ms. Row views alive at most: %d.\n",
                      model.rows.count, installMs, loadMs, pct(frames, 0.5), pct(frames, 0.99), frames.max() ?? 0, maxRowViews)
        return out
    }

    /// The list as the app draws it, off screen, with rows `selected` (indexes into the list) highlighted; `focused`
    /// draws the highlight of a list that has focus. In a box of the stage's tone, as the Files page shows it.
    public static func selectionShot(_ model: FilesModel, selected: IndexSet, focused: Bool, dark: Bool,
                                     size: CGSize = CGSize(width: 560, height: 260), scale: CGFloat = 2) -> CGImage? {
        let c = FilesTable.Coordinator(model: model)
        let scroll = FilesTable.make(c)
        let box = NSView(frame: NSRect(origin: .zero, size: size))
        box.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        box.wantsLayer = true
        box.appearance?.performAsCurrentDrawingAppearance { box.layer?.backgroundColor = Palette.box.nsColor.cgColor }
        box.layer?.cornerRadius = Radius.box
        box.layer?.cornerCurve = .continuous
        // The box's own padding around the table, as Box gives it.
        scroll.frame = box.bounds.insetBy(dx: Space.m, dy: Space.s)
        box.addSubview(scroll)
        c.update(FilesTable.data(model), selection: [])
        let table = scroll.documentView as! NSTableView
        table.selectRowIndexes(selected, byExtendingSelection: false)
        box.layoutSubtreeIfNeeded()
        table.enumerateAvailableRowViews { v, _ in v.isEmphasized = focused }
        box.layoutSubtreeIfNeeded()
        guard let rep = box.bitmapImageRepForCachingDisplay(in: box.bounds) else { return nil }
        rep.size = size
        let big = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        big.size = size
        box.cacheDisplay(in: box.bounds, to: big)
        return big.cgImage
    }
}
