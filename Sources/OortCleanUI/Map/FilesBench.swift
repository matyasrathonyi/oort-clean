// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Frame times of the lists of the person's own files (the Overview's Largest, Old and Duplicates) with a synthetic
// read of 100,000 files: building the Map's tree, the Map's transitions, and installing the read. Reads nothing from
// the disk.

import AppKit
import Foundation
import OortCleanCore
import SwiftUI

@MainActor public enum FilesBench {
    /// A read of `files` files in `folders` folders under one folder, sizes spread over four decades.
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

        // The list: sorting and installing a read of 100,000 files, as opening Largest does.
        let services = Services(home: "/Users/sample", rules: try! RuleLoader.loadBundled(), overview: { throw CocoaError(.featureUnsupported) },
                                junkReport: { throw CocoaError(.featureUnsupported) }, privateSizes: { _ in [:] }, engine: { _ in nil },
                                openSettings: { _ in })
        let model = FilesModel(services: services)
        t0 = monotonic()
        model.show(idx)
        let installMs = (monotonic() - t0) * 1000
        out += String(format: "List: %d rows. Sorting and installing the read: %.1f ms.\n", model.rows.count, installMs)
        return out
    }

    /// The list of Largest as the window draws it, with `files` rows: the first display, and scrolling it 40 points
    /// at a time. Drawn in a window that is never shown (no focus, nothing on screen); reads nothing from the disk.
    public static func list(files: Int, picture: String? = nil) -> String {
        let services = Services(home: "/Users/sample", rules: try! RuleLoader.loadBundled(), overview: { throw CocoaError(.featureUnsupported) },
                                junkReport: { throw CocoaError(.featureUnsupported) }, privateSizes: { _ in [:] }, engine: { _ in nil },
                                openSettings: { _ in })
        let model = FilesModel(services: services)
        model.show(syntheticIndex(files: files, folders: max(30, files / 160)))
        let size = CGSize(width: 520, height: 300)
        let host = NSHostingView(rootView: LensList(model: model).environment(\.live, true).frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -10_000, y: -10_000), size: size), styleMask: [.borderless],
                              backing: .buffered, defer: true)
        window.contentView = host
        // Layout and drawing, then what the scroll position changed (the rows in view) laid out and drawn too.
        func settle() {
            RunLoop.main.run(mode: .default, before: Date())
            host.layoutSubtreeIfNeeded()
            host.display()
        }
        var t0 = monotonic()
        settle()
        let first = (monotonic() - t0) * 1000
        func shot(_ name: String) {
            guard let picture, let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: picture + name))
        }
        shot("-first.png")
        func scrollView(_ v: NSView) -> NSScrollView? { (v as? NSScrollView) ?? v.subviews.lazy.compactMap(scrollView).first }
        guard let scroll = scrollView(host) else { return "No scroll view found." }
        let docHeight = scroll.documentView?.frame.height ?? 0
        var steps: [Double] = []
        var y: CGFloat = 0
        for k in 0..<600 {
            if k == 300 { shot("-mid.png") }
            y += 40
            t0 = monotonic()
            scroll.contentView.scroll(to: CGPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
            settle()
            steps.append((monotonic() - t0) * 1000)
        }
        // A jump to the end, as dragging the scroller does.
        t0 = monotonic()
        scroll.contentView.scroll(to: CGPoint(x: 0, y: max(0, docHeight - size.height)))
        scroll.reflectScrolledClipView(scroll.contentView)
        settle()
        let jump = (monotonic() - t0) * 1000
        shot("-end.png")
        let s = steps.sorted()
        func q(_ f: Double) -> Double { s[min(s.count - 1, Int(Double(s.count - 1) * f))] }
        window.contentView = nil
        return String(format: "| %d | %.1f | %.2f | %.2f | %.2f | %.1f |", model.rows.count, first, q(0.5), q(0.99), s.last ?? 0, jump)
    }
}
