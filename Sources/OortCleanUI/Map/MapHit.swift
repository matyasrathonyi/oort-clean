// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// What a press on the Map acts on (docs/DESIGN.md section 1, "The Map"): the block the person can read and aim at.
// That is the deepest block under the point that is drawn with its own label. A block too small for a label (a
// sliver) belongs to its nearest labelled ancestor. A point in the gap between blocks, within `slop` of a labelled
// block's edge, still means that block, so a finger that lands a little off still gets what it aimed at. Hover and a
// press use the same rule, so what lights up is what a press acts on.

import CoreGraphics

public enum MapHit {
    /// How far outside a labelled block's edge, in points, a press in the gap around it still means that block.
    public static let slop: CGFloat = 6

    /// The block a press or the pointer at `p` means, or nil outside every block. `labelled` says whether a block is
    /// drawn with its own label. The view keeps a `MapHitIndex` while the Map rests, so the pointer does not build
    /// one per move; this builds one for a single question.
    public static func target(_ blocks: [LiveBlock], at p: CGPoint, labelled: (MapID) -> Bool,
                              slop: CGFloat = slop) -> LiveBlock? {
        MapHitIndex(blocks, labelled: labelled, slop: slop).target(at: p)
    }

    /// The distance from a point to a rectangle, 0 inside it.
    static func distance(_ p: CGPoint, _ r: CGRect) -> CGFloat {
        let dx = max(r.minX - p.x, 0, p.x - r.maxX)
        let dy = max(r.minY - p.y, 0, p.y - r.maxY)
        return (dx * dx + dy * dy).squareRoot()
    }

    /// What a press on a block does.
    public enum Action: Equatable {
        /// The Map zooms so this block fills it.
        case zoom(MapID)
        /// The page took the block (Files picks a file; the Overview opens System Data for the remainder).
        case picked
        /// Nothing beyond the press: a block with nothing inside, already as large as the Map draws it.
        case nothing
    }

    /// A block with something inside becomes the Map's root. A block with nothing inside is offered to the page
    /// (`pick`); when the page does nothing with it, the Map zooms into the block that holds it, so it is drawn as
    /// large as it can be, unless that is where the Map already is.
    public static func action(for b: PlacedBlock, focus: MapID, pick: (MapID) -> Bool) -> Action {
        if b.hasChildren { return .zoom(b.id) }
        if pick(b.id) { return .picked }
        return b.parent != focus && b.level > 1 ? .zoom(b.parent) : .nothing
    }
}

/// The blocks a point can mean, found through a grid of cells, so a question about one point looks at the few blocks
/// near it instead of every block on the Map. Built once per layout at rest; the answers are `MapHit.target`'s.
public struct MapHitIndex {
    private struct Cell: Hashable { var x: Int32; var y: Int32 }
    /// Blocks that can be meant, in drawing order: not leaving, under the focus, at least half shown.
    private let live: [LiveBlock]
    private let labelled: [Bool]
    private let byID: [MapID: Int]
    private var cells: [Cell: [Int32]] = [:]
    private let slop: CGFloat
    static let cell: CGFloat = 32 // off-scale: the grid's cell

    public init(_ blocks: [LiveBlock], labelled isLabelled: (MapID) -> Bool, slop: CGFloat = MapHit.slop) {
        let live = blocks.filter { !$0.leaving && $0.block.level >= 1 && $0.opacity > 0.5 }
        self.live = live
        self.slop = slop
        labelled = live.map { isLabelled($0.block.id) }
        var byID: [MapID: Int] = [:]
        byID.reserveCapacity(live.count)
        for (i, b) in live.enumerated() { byID[b.block.id] = i }
        self.byID = byID
        // Every block goes in each cell its rectangle, grown by the slop, touches: a block holding the point, or
        // within the slop of it, is always in the point's cell.
        for (i, b) in live.enumerated() {
            let r = b.rect.insetBy(dx: -slop, dy: -slop)
            guard r.width.isFinite, r.height.isFinite else { continue }
            let x0 = Int32((r.minX / Self.cell).rounded(.down)), x1 = Int32((r.maxX / Self.cell).rounded(.down))
            let y0 = Int32((r.minY / Self.cell).rounded(.down)), y1 = Int32((r.maxY / Self.cell).rounded(.down))
            for x in x0...x1 { for y in y0...y1 { cells[Cell(x: x, y: y), default: []].append(Int32(i)) } }
        }
    }

    public var isEmpty: Bool { live.isEmpty }

    public func target(at p: CGPoint) -> LiveBlock? {
        guard p.x.isFinite, p.y.isFinite,
              let near = cells[Cell(x: Int32((p.x / Self.cell).rounded(.down)), y: Int32((p.y / Self.cell).rounded(.down)))]
        else { return nil }
        func ancestors(_ i: Int) -> [Int] {
            var out: [Int] = []
            var cur = i
            while let p = byID[live[cur].block.parent], p != cur, live[p].block.level >= 1 { out.append(p); cur = p }
            return out
        }
        // The deepest block that holds the point (blocks are in drawing order, a parent before what is inside it),
        // and the nearest of it and its ancestors with a label.
        var base: Int?
        if let s = near.last(where: { live[Int($0)].rect.contains(p) }).map(Int.init) {
            let chain = [s] + ancestors(s)
            base = chain.first { labelled[$0] } ?? chain.last
        }
        // A press in a gap, or on an unlabelled part of a block, near the edge of a labelled block inside it (or near
        // a top block, when the point is in no block at all) means that block.
        var best: (Int, CGFloat)?
        for j in near {
            let i = Int(j)
            guard labelled[i], i != base else { continue }
            if let base, !ancestors(i).contains(base) { continue }
            let d = MapHit.distance(p, live[i].rect)
            guard d <= slop else { continue }
            // Nearest first; on a tie, the deeper block.
            if best == nil || d < best!.1 - 0.001 || (abs(d - best!.1) <= 0.001 && live[i].block.level > live[best!.0].block.level) {
                best = (i, d)
            }
        }
        // The point is on the base itself (its label strip, its padding, a gap between its children) or on an
        // unlabelled sliver inside it: a labelled block inside it within the slop wins.
        return (best?.0 ?? base).map { live[$0] }
    }
}
