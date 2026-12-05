// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The hover sweep (docs/DESIGN.md section 4, "The frame budget"): a pointer path crossing a Map of a synthetic tree,
// one pointer position per frame at 120 Hz, through the app's own Map view and layers. Each frame counts the
// main-thread work the pointer causes: finding the block under it, moving the highlight, and, when the block changes,
// what SwiftUI draws for it, drawn off screen in full (an upper bound for the app's screen). Reads nothing from disk.

import AppKit
import SwiftUI

@MainActor public enum HoverBench {
    public struct Result: Sendable {
        public var treeBlocks: Int
        public var drawn: Int
        public var frames: Int
        public var changes: Int
        public var frameMedian, frameP99, frameWorst: Double
        /// The worst frame without the first SwiftUI draw of the run, which also warms fonts and caches once.
        public var frameWorstWarm: Double
        public var hitMedian, hitWorst: Double
        public var swiftUIMedian, swiftUIWorst: Double
    }

    public static func run(blocks n: Int = 2_000) -> Result {
        let bounds = CGRect(x: 0, y: 0, width: 880, height: 420)
        let tree = MapSamples.synthetic(blocks: n)
        let v = MapNSView(frame: bounds)
        // Packed like MapBench's Map, so most of the tree is on the Map (the app's own measures draw fewer blocks).
        v.metrics = .dense
        v.update(tree: tree, version: 1, arrival: .instant, focus: tree.id, dark: false, reduceMotion: false)
        var hover: MapHover?
        var changed = false
        v.onHover = { h in hover = h; changed = true }
        // The path: across the Map's diagonal, back along its middle, and down its left third, 2 s at 120 Hz.
        var path: [CGPoint] = []
        let legs: [(CGPoint, CGPoint)] = [
            (CGPoint(x: 4, y: 4), CGPoint(x: bounds.maxX - 4, y: bounds.maxY - 4)),
            (CGPoint(x: bounds.maxX - 4, y: bounds.midY), CGPoint(x: 4, y: bounds.midY)),
            (CGPoint(x: bounds.width / 3, y: 4), CGPoint(x: bounds.width / 3, y: bounds.maxY - 4)),
        ]
        for (a, b) in legs {
            for i in 0..<80 {
                let t = CGFloat(i) / 79
                path.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
        var frames: [Double] = [], hits: [Double] = [], swift: [Double] = []
        var changes = 0
        var firstDraw = -1
        for p in path {
            changed = false
            let t0 = monotonic()
            v.pointerMoved(to: p)
            let t1 = monotonic()
            hits.append((t1 - t0) * 1000)
            if changed {
                changes += 1
                if firstDraw < 0 { firstDraw = frames.count }
                let s0 = monotonic()
                drawSwiftUI(hover, size: bounds.size)
                swift.append((monotonic() - s0) * 1000)
            }
            CATransaction.flush()
            frames.append((monotonic() - t0) * 1000)
        }
        return Result(treeBlocks: n, drawn: v.animator.blocks.count, frames: frames.count, changes: changes,
                      frameMedian: pct(frames, 0.5), frameP99: pct(frames, 0.99), frameWorst: frames.max() ?? 0,
                      frameWorstWarm: frames.enumerated().filter { $0.offset != firstDraw }.map(\.element).max() ?? 0,
                      hitMedian: pct(hits, 0.5), hitWorst: hits.max() ?? 0,
                      swiftUIMedian: pct(swift, 0.5), swiftUIWorst: swift.max() ?? 0)
    }

    /// What SwiftUI draws for the hovered block, the whole of it, off screen.
    private static func drawSwiftUI(_ hover: MapHover?, size: CGSize) {
        guard let h = hover else { return }
        let r = ImageRenderer(content: DetailLine(info: h.detail, hint: nil)
            .frame(width: size.width, height: DetailLineMetrics.height, alignment: .leading)
            .environment(\.live, false))
        r.scale = 2
        _ = r.cgImage
    }

    public static func table(_ r: Result) -> String {
        """
        | Tree blocks | Blocks on the Map | Frames | Block changes | Main per frame median (ms) | p99 (ms) | Worst (ms) | Worst after the first draw (ms) | Hit and highlight median (ms) | worst (ms) | SwiftUI per change median (ms) | worst (ms) |
        |---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
        """ + "\n" + String(format: "| %d | %d | %d | %d | %.4f | %.3f | %.3f | %.3f | %.4f | %.3f | %.2f | %.2f |", r.treeBlocks, r.drawn, r.frames, r.changes,
                            r.frameMedian, r.frameP99, r.frameWorst, r.frameWorstWarm, r.hitMedian, r.hitWorst, r.swiftUIMedian, r.swiftUIWorst)
    }
}
