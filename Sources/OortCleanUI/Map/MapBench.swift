// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Measures the Map's animations off screen and draws filmstrips of them. Each transition runs frame by frame at
// 120 Hz with the app's animator and the app's layer tree (`MapLayers`), and the main-thread time of each frame
// (spring step, layer update, transaction flush) is recorded. The layers are not on a screen here, so the render
// server's share is not in these numbers; the guest run's frame counter reads real pacing. The layout and label
// images of each transition, which the app makes off the main thread, are timed apart. The Core Graphics drawer used
// for the still images is timed too, for reference.

import AppKit
import CoreGraphics
import Foundation

public enum MapBench {
    public struct Row: Sendable {
        public var blocks: Int
        public var transition: String
        public var drawn: Int
        public var layoutMs: Double
        public var frames: Int
        public var applyMs: Double
        public var stepMedian, frameMedian, frameP99, frameWorst: Double
        public var cgMedian: Double
        public var settleMs: Double
    }

    /// One transition: lay out `to`, then run frames until everything rests.
    @MainActor static func run(_ name: String, blocks: Int, animator a: MapAnimator, layers: MapLayers, renderer: MapRenderer, ctx: CGContext,
                    bounds: CGRect, metrics: MapMetrics, to tree: MapNode, focus: MapID, dark: Bool) -> Row {
        let t0 = monotonic()
        let l = MapLayoutEngine.layout(root: tree, focus: focus, bounds: bounds, metrics: metrics, previousOrder: a.layout?.order ?? [:])
        let labels = MapLabels.images(for: l, dark: dark, scale: 2)
        let layoutMs = (monotonic() - t0) * 1000
        let a0 = monotonic()
        a.apply(l)
        layers.sync(a.blocks, labels: labels, dark: dark, scale: 2, hovered: nil, keyFocus: nil, reorder: true)
        CATransaction.flush()
        let applyMs = (monotonic() - a0) * 1000
        var steps: [Double] = [], frames: [Double] = [], cg: [Double] = []
        var drawn = 0
        let dt: CGFloat = 1.0 / 120
        var n = 0
        var count = a.blocks.count
        let state = MapDrawState(dark: dark, scale: 2)
        repeat {
            let s0 = monotonic()
            let moving = a.step(dt)
            let s1 = monotonic()
            layers.sync(a.blocks, labels: labels, dark: dark, scale: 2, hovered: nil, keyFocus: nil, reorder: a.blocks.count != count,
                        atRest: !moving)
            CATransaction.flush()
            count = a.blocks.count
            let s2 = monotonic()
            // Every fourth frame, the still drawer on the same state, for reference.
            if n % 4 == 0 {
                ctx.clear(bounds)
                renderer.draw(a.blocks, in: ctx, state: state)
                cg.append((monotonic() - s2) * 1000)
                drawn = max(drawn, renderer.lastDrawn)
            }
            steps.append((s1 - s0) * 1000); frames.append((s2 - s0) * 1000)
            n += 1
            if !moving { break }
        } while n < 240
        return Row(blocks: blocks, transition: name, drawn: drawn, layoutMs: layoutMs, frames: n, applyMs: applyMs,
                   stepMedian: pct(steps, 0.5), frameMedian: pct(frames, 0.5), frameP99: pct(frames, 0.99),
                   frameWorst: frames.max() ?? 0, cgMedian: pct(cg, 0.5), settleMs: Double(n) * 1000 / 120)
    }

    /// A bitmap context at 2x with the Map's coordinates: origin top left, y down.
    public static func context(_ size: CGSize, scale: CGFloat = 2) -> CGContext {
        let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: size.height * scale)
        ctx.scaleBy(x: scale, y: -scale)
        return ctx
    }

    /// Runs every transition for each size. The Map is 880 by 420 points, drawn at 2x.
    @MainActor public static func run(sizes: [Int] = [200, 2_000, 20_000]) -> [Row] {
        let bounds = CGRect(x: 0, y: 0, width: 880, height: 420)
        var rows: [Row] = []
        for n in sizes {
            let full = MapSamples.synthetic(blocks: n)
            let m = MapMetrics.dense
            let ctx = context(bounds.size)
            for reduce in [false, true] {
                let a = MapAnimator()
                a.reduceMotion = reduce
                let r = MapRenderer()
                let layers = MapLayers()
                let tag = reduce ? " (Reduce Motion)" : ""
                if !reduce {
                    // Scan: a third of the tree arrives, then all of it, sizes easing.
                    rows.append(run("scan, first results", blocks: n, animator: a, layers: layers, renderer: r, ctx: ctx, bounds: bounds, metrics: m,
                                    to: MapSamples.partial(full, fraction: 0.34), focus: full.id, dark: false))
                    rows.append(run("scan, the rest", blocks: n, animator: a, layers: layers, renderer: r, ctx: ctx, bounds: bounds, metrics: m,
                                    to: full, focus: full.id, dark: false))
                } else {
                    a.apply(MapLayoutEngine.layout(root: full, focus: full.id, bounds: bounds, metrics: m), snap: true)
                }
                let into = full.children.max { $0.bytes < $1.bytes }!.id
                rows.append(run("zoom in" + tag, blocks: n, animator: a, layers: layers, renderer: r, ctx: ctx, bounds: bounds, metrics: m,
                                to: full, focus: into, dark: false))
                rows.append(run("zoom out" + tag, blocks: n, animator: a, layers: layers, renderer: r, ctx: ctx, bounds: bounds, metrics: m,
                                to: full, focus: full.id, dark: false))
                if !reduce {
                    // A second press in the middle of a zoom: in, four frames, then out again.
                    let l = MapLayoutEngine.layout(root: full, focus: into, bounds: bounds, metrics: m, previousOrder: a.layout?.order ?? [:])
                    a.apply(l)
                    for _ in 0..<4 { a.step(1.0 / 120) }
                    rows.append(run("zoom out mid-zoom", blocks: n, animator: a, layers: layers, renderer: r, ctx: ctx, bounds: bounds, metrics: m,
                                    to: full, focus: full.id, dark: false))
                }
                let cleaned = MapSamples.without(.canGo, in: full)
                rows.append(run("clean" + tag, blocks: n, animator: a, layers: layers, renderer: r, ctx: ctx, bounds: bounds, metrics: m,
                                to: cleaned, focus: full.id, dark: false))
                rows.append(run("put back" + tag, blocks: n, animator: a, layers: layers, renderer: r, ctx: ctx, bounds: bounds, metrics: m,
                                to: full, focus: full.id, dark: false))
            }
        }
        return rows
    }

    public static func table(_ rows: [Row]) -> String {
        var s = "| Blocks | Transition | Drawn | Layout and labels, off main (ms) | Apply, once (ms) | Frames to rest | Main per frame median (ms) | p99 (ms) | Worst (ms) | Spring step median (ms) | Still drawer median (ms) |\n"
        s += "|---:|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|\n"
        for r in rows {
            s += String(format: "| %d | %@ | %d | %.1f | %.1f | %d | %.2f | %.2f | %.2f | %.3f | %.1f |\n", r.blocks, r.transition, r.drawn,
                        r.layoutMs, r.applyMs, r.frames, r.frameMedian, r.frameP99, r.frameWorst, r.stepMedian, r.cgMedian)
        }
        return s
    }
}

/// Filmstrips: several frames of one transition side by side, each with its time under it.
public enum MapFilm {
    /// Draws `frames` (times in ms) of the transition from `from` to `to` in a Map of `size`.
    public static func strip(from: (MapNode, MapID), to: (MapNode, MapID), times: [Int], size: CGSize, dark: Bool,
                             reduceMotion: Bool = false, scale: CGFloat = 1) -> CGImage {
        let a = MapAnimator()
        a.reduceMotion = reduceMotion
        let r = MapRenderer()
        let bounds = CGRect(origin: .zero, size: size)
        let first = MapLayoutEngine.layout(root: from.0, focus: from.1, bounds: bounds)
        a.apply(first, snap: true)
        a.finish()
        a.apply(MapLayoutEngine.layout(root: to.0, focus: to.1, bounds: bounds, previousOrder: first.order))
        let gap: CGFloat = 16, captionHeight: CGFloat = 28
        let total = CGSize(width: CGFloat(times.count) * size.width + CGFloat(times.count - 1) * gap, height: size.height + captionHeight)
        let ctx = MapBench.context(total, scale: scale)
        ctx.setFillColor(MapTones.color(dark ? 0x1E1E1E : 0xFFFFFF))
        ctx.fill(CGRect(origin: .zero, size: total))
        var now = 0
        for (i, t) in times.enumerated() {
            while now < t { a.step(1.0 / 120); now += 1000 / 120 }
            ctx.saveGState()
            ctx.translateBy(x: CGFloat(i) * (size.width + gap), y: 0)
            ctx.clip(to: bounds)
            r.draw(a.blocks, in: ctx, state: MapDrawState(dark: dark, scale: scale))
            ctx.restoreGState()
            caption(ctx, "\(t) ms", at: CGPoint(x: CGFloat(i) * (size.width + gap), y: size.height + 19), dark: dark)
        }
        return ctx.makeImage()!
    }

    public static func caption(_ ctx: CGContext, _ s: String, at p: CGPoint, dark: Bool) {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [
            .font: font, .foregroundColor: NSColor(cgColor: MapTones.color(dark ? 0xA1A1A6 : 0x636366))!,
        ]))
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = p
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }
}
