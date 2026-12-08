// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The Apps grid with 36 apps of mixed names (`AppsStillStates.mixed`), dark, at 2x, at the least, the default and a
// wide window (`oortclean-shots <folder> --app-tiles-only`). Dummy Macs only: nothing on this Mac is read.
//   tiles-<size>.png  the offscreen render, as the other passes draw the stage;
//   live-<size>.png   the same window hosted in a window that is never shown, its grid scrolled a little and its
//                     scroller shown, so where the scroller falls on the tiles reads;
// and per size one line: the tiles, how many show a size, and which of those show no name.

import AppKit
import OortCleanCore
import OortCleanDev
import OortCleanUI
import SwiftUI

@MainActor func appTilesPass(write writePNG: (CGImage, String) -> Void) async {
    let sizes: [(CGSize, String)] = [(Size.windowMin, "min"), (Size.window, "default"), (CGSize(width: 1600, height: 1000), "wide")]
    for (size, tag) in sizes {
        let still = await AppsStillStates.mixed()
        let view = AppRoot(model: still.model).drawnOffscreen().environment(\.appIcons, SampleAppIcons.source)
            .environment(\.colorScheme, .dark).frame(width: size.width, height: size.height)
        let r = ImageRenderer(content: view)
        r.scale = 2
        r.proposedSize = ProposedViewSize(size)
        if let cg = r.cgImage { writePNG(cg, "tiles-\(tag)") } else { print("could not draw tiles-\(tag)") }
        still.release()

        let live = await AppsStillStates.mixed()
        let probe = StageProbe()
        let w = NSWindow(contentRect: NSRect(origin: CGPoint(x: -10000, y: -10000), size: size), styleMask: [.borderless],
                         backing: .buffered, defer: true)
        w.appearance = NSAppearance(named: .darkAqua)
        let host = WindowShell.host(AppRoot(model: live.model).environment(\.appIcons, SampleAppIcons.source).environment(\.stageProbe, probe))
        host.frame = NSRect(origin: .zero, size: size)
        w.contentView = host
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(300))
        host.layoutSubtreeIfNeeded()

        let tiles = probe.appTiles.values.sorted { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
        let sized = tiles.filter(\.showsSize)
        let unnamed = sized.filter { $0.lines.isEmpty }
        print("\(tag): \(tiles.count) tiles, \(sized.count) show a size, \(unnamed.count) of those no name: "
              + unnamed.map { "\($0.name) (\(Int($0.frame.width))x\(Int($0.frame.height)))" }.joined(separator: ", "))
        let rows = Dictionary(grouping: tiles) { Int($0.frame.minY.rounded()) }.sorted { $0.key < $1.key }
        for (y, row) in rows {
            print("  row at \(y): " + row.map { "\($0.lines.isEmpty ? ($0.showsSize ? "[size]" : "[icon]") : $0.lines.joined(separator: "/")) \(Int($0.frame.width))x\(Int($0.frame.height))" }.joined(separator: " | "))
        }

        // The grid's scroll view: the one holding the tiles. Scrolled a little, its scrollers flashed, so the overlay
        // scroller is drawn where it falls.
        let grid = tiles.first.map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) }
        if let sv = scrollViews(in: host).first(where: { sv in
            let f = windowRect(sv, in: host)
            return grid.map { f.contains($0) } ?? false
        }) {
            sv.contentView.scroll(to: NSPoint(x: 0, y: 60))
            sv.reflectScrolledClipView(sv.contentView)
            sv.flashScrollers()
            sv.verticalScroller?.alphaValue = 1
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(120))
            let scroller = sv.verticalScroller.map { windowRect($0, in: host) } ?? .zero
            let right = tiles.map(\.frame.maxX).max() ?? 0
            print("  scroller \(scroller.integral), style \(sv.scrollerStyle == .overlay ? "overlay" : "legacy"); tiles' right edge \(right)")
        } else {
            print("  no scroll view holds the grid")
        }
        // At 2x whatever the screen: a window never shown takes no screen's scale.
        if let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
            rep.size = size
            host.cacheDisplay(in: host.bounds, to: rep)
            if let cg = rep.cgImage { writePNG(cg, "live-\(tag)") }
        }
        live.release()
    }
}

/// Every scroll view under `v`.
@MainActor func scrollViews(in v: NSView) -> [NSScrollView] {
    ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap { scrollViews(in: $0) }
}

/// A view's frame in its window's content, top-left origin, as SwiftUI's global frames are.
@MainActor func windowRect(_ v: NSView, in host: NSView) -> CGRect {
    let r = v.convert(v.bounds, to: host)
    return host.isFlipped ? r : CGRect(x: r.minX, y: host.bounds.height - r.maxY, width: r.width, height: r.height)
}
