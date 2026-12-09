// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The Apps grid with 36 apps of mixed names (`AppsStillStates.mixed`), hosted in a window at the window pass's sizes.
// The owner, 2026-12-08: "why do only some apps have names" (whole rows a few points lower than the next showed sizes
// and no names, and long names dropped out of named rows), and "looks weird that the scrollbar is covering it".

import AppKit
import OortCleanCore
@testable import OortCleanDev
@testable import OortCleanUI
import SwiftUI
import Testing

@MainActor @Suite struct AppTileNames {
    static let sizes: [CGSize] = [Size.windowMin, Size.window, CGSize(width: 1600, height: 1000), CGSize(width: 1400, height: 560)]

    /// The mixed grid in a window that is never shown, laid out, with its probe.
    func hosted(_ size: CGSize) async -> (window: NSWindow, host: NSView, probe: StageProbe, still: AppsStillState) {
        let still = await AppsStillStates.mixed()
        let probe = StageProbe()
        let w = NSWindow(contentRect: NSRect(origin: CGPoint(x: -10000, y: -10000), size: size), styleMask: [.borderless],
                         backing: .buffered, defer: true)
        let host = WindowShell.host(AppRoot(model: still.model).environment(\.appIcons, SampleAppIcons.source).environment(\.stageProbe, probe))
        host.frame = NSRect(origin: .zero, size: size)
        w.contentView = host
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(50))
        host.layoutSubtreeIfNeeded()
        return (w, host, probe, still)
    }

    /// The rule of 2026-12-08: every tile shows its name and its size, the name set whole on one or two lines of its
    /// room, broken between words. The one fallback is a name that cannot be set so (a word wider than the room, or
    /// more than two lines): its line stays blank, its size stays in its place. No drawn line is cut or wider than its
    /// room, and tiles of one row say the same.
    @Test func everyTileThatShowsASizeCarriesItsName() async {
        for size in Self.sizes {
            let h = await hosted(size)
            defer { h.still.release() }
            let tiles = Array(h.probe.appTiles.values)
            #expect(tiles.count == AppsBench.mixedNames.count, "\(size): \(tiles.count) tiles drawn")
            for t in tiles {
                let at = "\(t.name) at \(size), \(Int(t.frame.width))x\(Int(t.frame.height))"
                #expect(t.showsSize, "\(at): a tile without its name and size")
                let set = AppTile.nameLines(t.name, room: t.room)
                if let set {
                    #expect(t.lines == set, "\(at): drew \(t.lines)")
                    #expect(t.lines.joined(separator: " ") == t.name, "\(at): the lines are not the whole name")
                } else {
                    #expect(t.lines.isEmpty, "\(at): drew \(t.lines) though the name cannot be set whole")
                }
                for l in t.lines { #expect(AppTile.nameWidth(l) <= t.room, "\(at): \"\(l)\" is wider than its room") }
                #expect(t.lines.count <= 2)
            }
            // Tiles of one row say the same: every one has its words, so none is a row lower than its neighbours'.
            let rows = Dictionary(grouping: tiles) { Int($0.frame.minY.rounded()) }
            for (y, row) in rows {
                #expect(Set(row.map { AppTile.words(width: $0.frame.width, height: $0.frame.height) }).count == 1, "\(size): row at \(y)")
            }
            // The fallback is rare: in these windows only the name of one word wider than a narrow tile's room.
            #expect(tiles.filter { $0.lines.isEmpty }.count <= 2, "\(size): \(tiles.filter { $0.lines.isEmpty }.map(\.name))")
        }
    }

    /// The grid's scroller runs in the stage's margin, beside the tiles and never over them, while the tiles keep the
    /// width of the header and the button row.
    @Test func theScrollerNeverCoversTheTiles() async throws {
        for size in Self.sizes {
            let h = await hosted(size)
            defer { h.still.release() }
            let tiles = Array(h.probe.appTiles.values)
            let right = try #require(tiles.map(\.frame.maxX).max())
            let buttons = try #require(h.probe.frames[.buttons])
            #expect(abs(right - buttons.maxX) <= 1, "\(size): the tiles end at \(right), the button row at \(buttons.maxX)")
            // The top left tile, which is in view whatever scrolls.
            let first = try #require(tiles.min { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) })
            let mid = CGPoint(x: first.frame.midX, y: first.frame.midY)
            let sv = try #require(Self.scrollViews(in: h.host).first { Self.windowRect($0, in: h.host).contains(mid) },
                                  "\(size): no scroll view holds the tiles")
            for style in [NSScroller.Style.overlay, .legacy] {
                sv.scrollerStyle = style
                sv.tile()
                let scroller = try #require(sv.verticalScroller)
                let f = Self.windowRect(scroller, in: h.host)
                #expect(f.minX >= right - 0.5, "\(size), \(style == .overlay ? "overlay" : "legacy"): the scroller \(f) covers the tiles ending at \(right)")
            }
        }
    }

    static func scrollViews(in v: NSView) -> [NSScrollView] {
        ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap { scrollViews(in: $0) }
    }

    /// A view's frame in the hosting view, top-left origin, as SwiftUI's global frames are.
    static func windowRect(_ v: NSView, in host: NSView) -> CGRect {
        let r = v.convert(v.bounds, to: host)
        return host.isFlipped ? r : CGRect(x: r.minX, y: host.bounds.height - r.maxY, width: r.width, height: r.height)
    }
}
