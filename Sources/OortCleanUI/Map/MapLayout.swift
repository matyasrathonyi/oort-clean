// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The Map's layout: a squarified treemap (Bruls, Huizing and van Wijk, 2000), nested. Pure and Sendable, so it runs
// off the main thread. Written for this project from the published algorithm.

import CoreGraphics
import Foundation

/// The sizes the layout uses. `standard` is the app's; the benchmark draws denser maps.
public struct MapMetrics: Sendable {
    /// The space between two blocks.
    public var gap: CGFloat = 3
    /// The space between a block's edge and the blocks inside it.
    public var pad: CGFloat = 4
    /// The label strip at the top of a block whose children are drawn.
    public var header: CGFloat = 34
    /// A block shows its children only when it is at least this big.
    public var nestWidth: CGFloat = 56
    public var nestHeight: CGFloat = 44
    /// A header is kept only when the block is at least this tall.
    public var headerMinHeight: CGFloat = 76
    /// Blocks thinner than this are not drawn; their parent's colour shows there.
    public var minSide: CGFloat = 3
    /// Levels drawn below the focus.
    public var depth: Int = 3
    /// Corner radius at the first, second and deeper levels. Each is the one before minus `pad`, so the corners of
    /// a block and the blocks inside it are concentric.
    public var radii: [CGFloat] = [10, 6, 2]
    /// A block draws its children only when its label fits above them, so a block is never left without a name.
    public var nestNeedsHeader = true

    public init() {}
    public static let standard = MapMetrics()
}

/// One block where the layout put it.
public struct PlacedBlock: Sendable {
    public var id: MapID
    public var parent: MapID
    /// The block's ancestor one level under the focus: what a press goes into.
    public var top: MapID
    public var rect: CGRect
    public var radius: CGFloat
    /// 0 is the focus itself, drawn behind everything and faded out; 1 is the focus's children.
    public var level: Int
    /// Depth from the whole disk. It sets the shade, so a block keeps its colour when the Map zooms.
    public var depth: Int
    public var kind: MapKind
    public var name: String
    public var sizeText: String
    public var place: String
    public var bytes: Int64
    public var hasChildren: Bool
    /// True when the block's children are drawn inside it, under its label.
    public var nested: Bool
    /// True when the block's children are drawn inside it, with or without room for its label.
    /// The node's tint within its kind's colour (`MapNode.tint`).
    public var tint: UInt8 = 0
    /// The node's kind as a person names it (`MapNode.label`). Empty: the category's name.
    public var label: String = ""
    public var drawsChildren: Bool = false
    /// Bytes that can go inside this block but are too small or too deep to draw as orange blocks here. When above
    /// zero the block carries the orange mark, so what can go stays visible at any scale. Not to scale; the block's
    /// label and the detail line give the true figure.
    public var mark: Int64 = 0
    /// The used space a running walk has not read yet (`MapNode.unread`): an outline, no fill.
    public var unread = false
}

public struct MapLayout: Sendable {
    public var blocks: [PlacedBlock]
    public var focus: MapID
    public var bounds: CGRect
    /// Child order by parent, kept so the next layout keeps blocks where they were.
    public var order: [MapID: [MapID]]

    public func index(of id: MapID) -> Int? { blocks.firstIndex { $0.id == id } }
    public func rect(of id: MapID) -> CGRect? { blocks.first { $0.id == id }?.rect }
}

public enum MapLayoutEngine {
    /// Lays out the focus node's subtree in `bounds`. `previousOrder` keeps sibling order stable across layouts.
    public static func layout(root: MapNode, focus: MapID, bounds: CGRect, metrics m: MapMetrics = .standard,
                              previousOrder: [MapID: [MapID]] = [:]) -> MapLayout {
        guard let (node, path) = root.find(focus) else {
            return layout(root: root, focus: root.id, bounds: bounds, metrics: m, previousOrder: previousOrder)
        }
        var out: [PlacedBlock] = []
        // Room for what can be drawn, not for every node under the focus: most are too small to place.
        out.reserveCapacity(min(node.count, 4_096))
        var order = previousOrder
        let depth0 = path.count - 1
        out.append(PlacedBlock(id: node.id, parent: path.count > 1 ? path[path.count - 2] : node.id, top: node.id, rect: bounds,
                               radius: m.radii[0], level: 0, depth: depth0, kind: node.kind, name: node.name,
                               sizeText: Format.bytes(node.bytes), place: node.place, bytes: node.bytes,
                               hasChildren: !node.children.isEmpty, nested: true))
        // Bytes that can go under each node of the focus's subtree, counted at the highest orange block.
        var canGo: [MapID: Int64] = [:]
        @discardableResult func countCanGo(_ n: MapNode) -> Int64 {
            let b = n.kind == .canGo ? n.bytes : n.children.reduce(0) { $0 + countCanGo($1) }
            if b > 0 { canGo[n.id] = b }
            return b
        }
        countCanGo(node)
        // Returns the can-go bytes among the children that no orange block or mark shows.
        @discardableResult func place(_ n: MapNode, in r: CGRect, level: Int, top: MapID?) -> Int64 {
            let kids = ordered(n, &order)
            let rects = squarify(kids.map { Double($0.bytes) }, in: r)
            var unshown: Int64 = 0
            for (k, kr) in zip(kids, rects) {
                let br = kr.insetBy(dx: m.gap / 2, dy: m.gap / 2)
                let inside = canGo[k.id] ?? 0
                if br.width < m.minSide || br.height < m.minSide { unshown += inside; continue }
                let roomForHeader = br.height >= m.headerMinHeight && br.width >= 72
                let canNest = !k.children.isEmpty && level < m.depth && br.width >= m.nestWidth && br.height >= m.nestHeight
                    && (roomForHeader || !m.nestNeedsHeader)
                let head = canNest && roomForHeader ? m.header : 0
                let radius = min(m.radii[min(level - 1, m.radii.count - 1)], min(br.width, br.height) / 3)
                out.append(PlacedBlock(id: k.id, parent: n.id, top: top ?? k.id, rect: br, radius: radius, level: level,
                                       depth: depth0 + level, kind: k.kind, name: k.name, sizeText: Format.bytes(k.bytes),
                                       place: k.place, bytes: k.bytes, hasChildren: !k.children.isEmpty, nested: canNest && head > 0,
                                       drawsChildren: canNest))
                let at = out.count - 1
                out[at].tint = k.tint
                out[at].unread = k.unread
                out[at].label = k.label
                var hidden = k.kind == .canGo ? 0 : inside
                if canNest {
                    let inner = CGRect(x: br.minX + m.pad, y: br.minY + m.pad + head,
                                       width: br.width - 2 * m.pad, height: br.height - 2 * m.pad - head)
                    if inner.width > m.minSide && inner.height > m.minSide && k.kind != .canGo {
                        hidden = place(k, in: inner, level: level + 1, top: top ?? k.id)
                    }
                }
                if hidden > 0 { out[at].mark = hidden }
            }
            return unshown
        }
        // The focus's children fill the map, inset by half a gap so outer edges line up with the bounds.
        place(node, in: bounds.insetBy(dx: -m.gap / 2, dy: -m.gap / 2), level: 1, top: nil)
        return MapLayout(blocks: out, focus: node.id, bounds: bounds, order: order)
    }

    /// Children in a stable order: the order of the last layout, unless sizes changed so much that a child is now
    /// more than twice the size of the one before it. New children join by size.
    /// The used space a walk has not read yet (`MapNode.unread`) always comes last, whatever its size: the blocks read
    /// so far keep their places at the start and grow into it, instead of trading places with it as it shrinks.
    static func ordered(_ n: MapNode, _ order: inout [MapID: [MapID]]) -> [MapNode] {
        let unread = n.children.filter { $0.unread && $0.bytes > 0 }
        guard unread.isEmpty else {
            var rest = n
            rest.children.removeAll(where: \.unread)
            return ordered(rest, &order) + unread
        }
        let kids = n.children.filter { $0.bytes > 0 }
        let bySize = kids.sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.id < $1.id }
        guard let prev = order[n.id] else {
            order[n.id] = bySize.map(\.id)
            return bySize
        }
        let rank = Dictionary(prev.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        var kept = kids.filter { rank[$0.id] != nil }.sorted { rank[$0.id]! < rank[$1.id]! }
        let stable = zip(kept, kept.dropFirst()).allSatisfy { a, b in b.bytes <= a.bytes * 2 }
        if !stable {
            order[n.id] = bySize.map(\.id)
            return bySize
        }
        for k in kids where rank[k.id] == nil {
            let at = kept.firstIndex { $0.bytes < k.bytes } ?? kept.count
            kept.insert(k, at: at)
        }
        order[n.id] = kept.map(\.id)
        return kept
    }

    /// The squarified treemap: rows that keep each block's sides as close to square as the order allows.
    public static func squarify(_ values: [Double], in r: CGRect) -> [CGRect] {
        var out = [CGRect](repeating: .zero, count: values.count)
        let total = values.reduce(0, +)
        guard total > 0, r.width > 0, r.height > 0 else { return out }
        let scale = Double(r.width * r.height) / total
        var x = Double(r.minX), y = Double(r.minY), w = Double(r.width), h = Double(r.height)
        var i = 0
        while i < values.count {
            if values[i] <= 0 { i += 1; continue }
            let side = min(w, h)
            // Grow the row while the worst aspect ratio improves.
            var sum = 0.0, minV = Double.infinity, maxV = 0.0
            var best = Double.infinity
            var j = i
            while j < values.count {
                let v = values[j] * scale
                if v <= 0 { j += 1; continue }
                let s = sum + v, lo = min(minV, v), hi = max(maxV, v)
                let worst = max(side * side * hi / (s * s), s * s / (side * side * lo))
                if worst > best { break }
                best = worst; sum = s; minV = lo; maxV = hi
                j += 1
            }
            let thick = sum / side
            var off = 0.0
            for k in i..<j where values[k] > 0 {
                let len = values[k] * scale / thick
                out[k] = w >= h
                    ? CGRect(x: x, y: y + off, width: thick, height: len)
                    : CGRect(x: x + off, y: y, width: len, height: thick)
                off += len
            }
            if w >= h { x += thick; w -= thick } else { y += thick; h -= thick }
            i = j
        }
        return out
    }
}
