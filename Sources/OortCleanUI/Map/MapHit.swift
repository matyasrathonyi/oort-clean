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
    /// drawn with its own label.
    public static func target(_ blocks: [LiveBlock], at p: CGPoint, labelled: (MapID) -> Bool,
                              slop: CGFloat = slop) -> LiveBlock? {
        // Blocks are in drawing order, level by level, so a parent always comes before what is inside it.
        let live = blocks.filter { !$0.leaving && $0.block.level >= 1 && $0.opacity > 0.5 }
        guard !live.isEmpty else { return nil }
        var byID: [MapID: LiveBlock] = [:]
        for b in live { byID[b.block.id] = b }
        func ancestors(_ b: LiveBlock) -> [LiveBlock] {
            var out: [LiveBlock] = []
            var cur = b
            while let p = byID[cur.block.parent], p.block.id != cur.block.id, p.block.level >= 1 { out.append(p); cur = p }
            return out
        }
        func isInside(_ b: LiveBlock, _ a: LiveBlock) -> Bool { ancestors(b).contains { $0.block.id == a.block.id } }

        // The deepest block that holds the point, and the nearest of it and its ancestors with a label.
        let strict = live.last { $0.rect.contains(p) }
        var base: LiveBlock?
        if let s = strict {
            base = ([s] + ancestors(s)).first { labelled($0.block.id) } ?? ([s] + ancestors(s)).last
        }
        // A press in a gap, or on an unlabelled part of a block, near the edge of a labelled block inside it (or
        // near a top block, when the point is in no block at all) means that block.
        var best: (LiveBlock, CGFloat)?
        for b in live where labelled(b.block.id) && b.block.id != base?.block.id {
            if let base, !isInside(b, base) { continue }
            let d = distance(p, b.rect)
            guard d <= slop else { continue }
            // Nearest first; on a tie, the deeper block.
            if best == nil || d < best!.1 - 0.001 || (abs(d - best!.1) <= 0.001 && b.block.level > best!.0.block.level) {
                best = (b, d)
            }
        }
        // The point is on the base itself (its label strip, its padding, a gap between its children) or on an
        // unlabelled sliver inside it: a labelled block inside it within the slop wins.
        return best?.0 ?? base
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
