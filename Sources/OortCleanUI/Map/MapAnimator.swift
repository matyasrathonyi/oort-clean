// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The Map's motion. Every block keeps its identity across layouts and moves on critically damped springs: one for
// each edge, one for the corner radius and one for the opacity. Nothing else animates. A new layout only sets new
// targets, so a second press in the middle of a zoom continues from where each block is, at the speed it has.

import CoreGraphics
import Foundation

/// A critically damped spring: no overshoot, eases out, and keeps its speed when the target changes.
public struct Spring: Sendable {
    public var value: CGFloat
    public var velocity: CGFloat = 0
    public var target: CGFloat

    public init(_ v: CGFloat) { value = v; target = v }

    /// Advances by `dt` given `e = exp(-omega * dt)`. Exact, so a long frame does not overshoot.
    @inline(__always) mutating func step(_ dt: CGFloat, _ omega: CGFloat, _ e: CGFloat) {
        let d = value - target
        let c = velocity + omega * d
        value = target + (d + c * dt) * e
        velocity = (velocity - omega * c * dt) * e
    }

    @inline(__always) func settled(_ eps: CGFloat) -> Bool { abs(value - target) < eps && abs(velocity) < eps * 10 }
    @inline(__always) mutating func snap() { value = target; velocity = 0 }
}

/// A block on screen: where it is now, where it is going, and how it looks.
public struct LiveBlock: Sendable {
    public var block: PlacedBlock
    public var x, y, w, h, r, a: Spring
    /// True when the block is no longer in the layout and is on its way out.
    public var leaving = false
    /// Unique to this block on screen. Under Reduce Motion the old and the new picture of one block are two.
    public var key: UInt64 = 0
    /// Seconds before this block starts to move. Blocks of a first scan arrive biggest first.
    public var delay: CGFloat = 0

    init(_ b: PlacedBlock, from rect: CGRect, opacity: CGFloat, key: UInt64) {
        self.key = key
        block = b
        x = Spring(rect.minX); y = Spring(rect.minY); w = Spring(rect.width); h = Spring(rect.height)
        r = Spring(b.radius); a = Spring(opacity)
    }

    public var rect: CGRect { CGRect(x: x.value, y: y.value, width: max(0, w.value), height: max(0, h.value)) }
    public var opacity: CGFloat { min(1, max(0, a.value)) }

    mutating func aim(_ rect: CGRect, radius: CGFloat, opacity: CGFloat) {
        x.target = rect.minX; y.target = rect.minY; w.target = rect.width; h.target = rect.height
        r.target = radius; a.target = opacity
    }

    mutating func place(_ rect: CGRect, opacity: CGFloat) {
        x = Spring(rect.minX); y = Spring(rect.minY); w = Spring(rect.width); h = Spring(rect.height)
        a = Spring(opacity)
    }

    mutating func snapAll() { x.snap(); y.snap(); w.snap(); h.snap(); r.snap(); a.snap(); delay = 0 }
}

/// Runs the springs of every block. Not tied to a view: the app's display link, the benchmark and the renders all
/// drive it with their own clock.
public final class MapAnimator {
    /// Critically damped at 38 rad/s: 95 % of the way in 125 ms, and within half a point of rest by 300 ms on a move
    /// of up to about 3,000 points (a zoom pushes blocks that far). See docs/DESIGN.md, Motion.
    public static let omega: CGFloat = 38
    /// The fade when Reduce Motion is on: opacity only, 200 ms to settle.
    public static let fadeOmega: CGFloat = 40

    /// Drawn in this order: level by level, blocks on their way out first within a level.
    public private(set) var blocks: [LiveBlock] = []
    public private(set) var layout: MapLayout?
    public var reduceMotion = false
    private var nextKey: UInt64 = 1
    private func newKey() -> UInt64 { nextKey += 1; return nextKey }
    public init() {}

    public var isMoving: Bool { !blocks.isEmpty && !settled }
    private var settled = true

    /// How blocks that are new to the Map come in.
    public enum Arrival: Sendable {
        /// Out of their own centre, all at once: a zoom, a rescan, a live change.
        case together
        /// Biggest first, each top block a little after the one before: a first-ever scan.
        case biggestFirst
    }

    /// Where the held block goes when its space is freed. See docs/DESIGN.md, the freeing moment.
    public enum FreeingExit: Sendable {
        /// Shrinks to its own centre while the rest grows into the room.
        case centre
        /// Shrinks toward the Map's top left corner, under the free-space figure.
        case towardFigure
        /// Empties in place first (it fades while it keeps its size), then the rest closes over the room.
        case emptyThenClose
    }

    /// The step between two top blocks of a first scan, and the most any block waits.
    static let arrivalStep: CGFloat = 0.018
    static let arrivalMax: CGFloat = 0.14
    /// For `emptyThenClose`: how long the emptied room stays before the rest closes over it.
    public static let emptyHold: CGFloat = 0.12

    public var freeingExit: FreeingExit = .emptyThenClose

    /// Moves to a new layout. With `snap` (a resize, the saved Map at launch, or the first layout under Reduce
    /// Motion), blocks jump there.
    public func apply(_ new: MapLayout, snap: Bool = false, arrival: Arrival = .together) {
        let old = layout
        layout = new
        var current: [MapID: LiveBlock] = [:]
        current.reserveCapacity(blocks.count)
        for b in blocks where !b.leaving || b.opacity > 0.02 { current[b.block.id] = b }

        if reduceMotion && !snap {
            applyFade(new)
            return
        }

        let zoom = old.map { zoomTransforms(old: $0, new: new, current: current) } ?? Zoom()
        var next: [LiveBlock] = []
        next.reserveCapacity(new.blocks.count + current.count / 4)
        var present = Set<MapID>()
        present.reserveCapacity(new.blocks.count)
        for b in new.blocks { present.insert(b.id) }

        // A clean folds what goes into the held block, and a put-back unfolds it from there: the same path both ways.
        let heldNow = new.blocks.first { $0.kind == .held && $0.level >= 1 }?.rect
        let heldBefore = blocks.first { $0.block.kind == .held && !$0.leaving && $0.block.level >= 1 }?.rect
        let sameFocus = old?.focus == new.focus
        var freeing = false

        // On the way out: shrink to their centre for a change of data, or follow the zoom off the map.
        for var lb in blocks where !present.contains(lb.block.id) {
            if lb.opacity <= 0.02 && lb.leaving { continue }
            let cur = lb.rect
            var to: CGRect
            var opacity: CGFloat = 0
            if let t = zoom.out { to = cur.applying(t) }
            else if let t = zoom.into { to = cur.applying(t) }
            else if sameFocus, lb.block.kind == .canGo, let h = heldNow { to = scaled(h, 0.5) }
            else if sameFocus, lb.block.kind == .held, lb.block.level == 1, !lb.leaving {
                freeing = true
                switch freeingExit {
                case .centre: to = CGRect(x: cur.midX, y: cur.midY, width: 0, height: 0)
                case .towardFigure: to = CGRect(x: new.bounds.minX, y: new.bounds.minY, width: 0, height: 0)
                case .emptyThenClose:
                    // It keeps its room and fades; the rest is held back for a moment, then closes over it.
                    to = cur
                }
                if freeingExit == .emptyThenClose { opacity = 0 }
            }
            else { to = CGRect(x: cur.midX, y: cur.midY, width: 0, height: 0) }
            lb.leaving = true
            lb.aim(to, radius: lb.r.target, opacity: opacity)
            if snap { lb.snapAll() }
            next.append(lb)
        }
        let hold = freeing && freeingExit == .emptyThenClose && !snap ? Self.emptyHold : 0
        var topRank: [MapID: Int] = [:]
        if arrival == .biggestFirst {
            for (i, b) in new.blocks.filter({ $0.level == 1 }).sorted(by: { $0.bytes > $1.bytes }).enumerated() { topRank[b.id] = i }
        }
        for b in new.blocks {
            let opacity: CGFloat = b.level == 0 ? 0 : 1
            if var lb = current[b.id] {
                lb.block = b
                lb.leaving = false
                lb.aim(b.rect, radius: b.radius, opacity: opacity)
                lb.delay = hold
                if snap { lb.snapAll(); lb.delay = 0 }
                next.append(lb)
            } else {
                // Arriving: grow out of where the zoom comes from, out of the held block on a put-back, or out of its
                // own centre.
                let from: CGRect
                if let t = zoom.out { from = b.rect.applying(t.inverted()) }
                else if let t = zoom.into { from = b.rect.applying(t.inverted()) }
                else if sameFocus, b.kind == .canGo, let h = heldBefore { from = scaled(h, 0.5) }
                else if old == nil || b.level <= 1 { from = scaled(b.rect, 0.6) }
                else if let p = current[b.parent], !p.leaving { from = sub(b.rect, of: new.rect(of: b.parent) ?? b.rect, in: p.rect) }
                else { from = scaled(b.rect, 0.6) }
                var lb = LiveBlock(b, from: snap ? b.rect : from, opacity: snap ? opacity : 0, key: newKey())
                lb.aim(b.rect, radius: b.radius, opacity: opacity)
                if !snap {
                    lb.delay = hold
                    if arrival == .biggestFirst, let r = topRank[b.top] {
                        lb.delay = min(Self.arrivalMax, Self.arrivalStep * CGFloat(r) + 0.03 * CGFloat(max(0, b.level - 1)))
                    }
                }
                next.append(lb)
            }
        }
        blocks = Self.drawingOrder(next)
        settled = false
        // A jump leaves nothing to move: the picture is at rest in this very frame.
        if snap { blocks.removeAll { $0.leaving }; settled = true }
    }

    /// Level by level, and within a level the blocks on their way out first, so a block leaving from inside its
    /// parent is drawn over the parent, under the blocks that stay.
    static func drawingOrder(_ b: [LiveBlock]) -> [LiveBlock] {
        b.enumerated().sorted { x, y in
            let (l1, l2) = (x.element.block.level, y.element.block.level)
            if l1 != l2 { return l1 < l2 }
            if x.element.leaving != y.element.leaving { return x.element.leaving }
            return x.offset < y.offset
        }.map(\.element)
    }

    /// Reduce Motion: every block stays where the new layout puts it, and the old picture fades out over the new.
    private func applyFade(_ new: MapLayout) {
        var next: [LiveBlock] = []
        for var lb in blocks where !lb.leaving {
            lb.leaving = true
            lb.snapAll()
            lb.a.target = 0
            next.append(lb)
        }
        for b in new.blocks {
            let opacity: CGFloat = b.level == 0 ? 0 : 1
            var lb = LiveBlock(b, from: b.rect, opacity: 0, key: newKey())
            lb.a.target = opacity
            next.append(lb)
        }
        blocks = Self.drawingOrder(next)
        settled = false
    }

    struct Zoom {
        /// Zooming in: maps the old picture so the new focus's old rect fills the map.
        var out: CGAffineTransform?
        /// Zooming out: maps the whole map into the old focus's new rect.
        var into: CGAffineTransform?
    }

    private func zoomTransforms(old: MapLayout, new: MapLayout, current: [MapID: LiveBlock]) -> Zoom {
        guard old.focus != new.focus else { return Zoom() }
        var z = Zoom()
        if let r = current[new.focus].map(\.rect) ?? old.rect(of: new.focus), r.width > 1, r.height > 1 {
            z.out = map(r, to: new.bounds)
        } else if let r = new.rect(of: old.focus), r.width > 1, r.height > 1 {
            z.into = map(new.bounds, to: r)
        }
        return z
    }

    /// Advances every spring by `dt` seconds. Returns true while anything still moves.
    @discardableResult
    public func step(_ dt: CGFloat) -> Bool {
        guard !settled else { return false }
        let dt = min(max(dt, 0), 1.0 / 20)
        let om = reduceMotion ? Self.fadeOmega : Self.omega
        let e = exp(-om * dt)
        var moving = false
        var drop = false
        for i in blocks.indices {
            if blocks[i].delay > 0 {
                // Waiting its turn. A leaving block that empties in place fades meanwhile.
                blocks[i].delay -= dt
                if blocks[i].leaving { blocks[i].a.step(dt, om, e) }
                moving = true
                continue
            }
            blocks[i].x.step(dt, om, e); blocks[i].y.step(dt, om, e)
            blocks[i].w.step(dt, om, e); blocks[i].h.step(dt, om, e)
            blocks[i].r.step(dt, om, e); blocks[i].a.step(dt, om, e)
            let b = blocks[i]
            if b.x.settled(0.1) && b.y.settled(0.1) && b.w.settled(0.1) && b.h.settled(0.1) && b.a.settled(0.002) && b.r.settled(0.1) {
                blocks[i].snapAll()
                if b.leaving { drop = true }
            } else {
                moving = true
            }
        }
        if drop { blocks.removeAll { $0.leaving && $0.a.value <= 0.002 && $0.a.target == 0 && $0.a.settled(0.002) } }
        settled = !moving
        return moving
    }

    /// Ends every motion now.
    public func finish() {
        for i in blocks.indices { blocks[i].snapAll() }
        blocks.removeAll { $0.leaving }
        settled = true
    }

    /// The block under a point: the deepest one of the layout, not one on its way out.
    public func hit(_ p: CGPoint) -> LiveBlock? {
        for b in blocks.reversed() where !b.leaving && b.block.level >= 1 && b.opacity > 0.5 && b.rect.contains(p) { return b }
        return nil
    }
}

func map(_ from: CGRect, to: CGRect) -> CGAffineTransform {
    let sx = to.width / max(from.width, 0.001), sy = to.height / max(from.height, 0.001)
    return CGAffineTransform(a: sx, b: 0, c: 0, d: sy, tx: to.minX - from.minX * sx, ty: to.minY - from.minY * sy)
}

func scaled(_ r: CGRect, _ s: CGFloat) -> CGRect {
    CGRect(x: r.midX - r.width * s / 2, y: r.midY - r.height * s / 2, width: r.width * s, height: r.height * s)
}

/// Where `r` (inside `parent`) sits when `parent` is at `now`.
func sub(_ r: CGRect, of parent: CGRect, in now: CGRect) -> CGRect { r.applying(map(parent, to: now)) }
