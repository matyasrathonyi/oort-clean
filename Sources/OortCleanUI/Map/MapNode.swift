// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The seam between the core and the Map. The Map draws only these values: a tree of blocks with an id, a name, a
// size, a kind and children. It knows nothing about files, paths or the scanner. `MapAdapter` is the one place that
// turns the core's Overview and scan index into this tree.

import Foundation

/// A block's stable identity. The same folder has the same id in every scan, so a new layout moves blocks instead
/// of drawing new ones.
public typealias MapID = UInt64

/// What a block is, and so how it looks.
public enum MapKind: UInt8, Sendable, CaseIterable {
    /// Rebuilds by itself and can go. The one blue.
    case canGo
    /// Moved by a clean and held for undo. Pale blue: it can still go, or come back.
    case held
    case yourFiles
    case apps
    case developer
    case system
    /// Used space the scan could not read for want of Full Disk Access, "Needs Full Disk Access". Drawn with a hatch.
    /// With access, the same space is a plain part of `system` (`MapAdapter.remainderID`).
    case notVisible
}

/// One block. A view-ready value: `name` is data to show, never parsed.
public struct MapNode: Sendable, Identifiable, Equatable {
    public var id: MapID
    public var name: String
    /// Allocated bytes of the block and everything inside it.
    public var bytes: Int64
    public var kind: MapKind
    /// One short sentence about it: where the person can deal with it, or that they cannot. Shown in the detail line
    /// under the Map, empty when there is nothing useful to say.
    public var place: String
    public var children: [MapNode]
    /// A tint within the kind's colour, telling apart kinds of the person's own files (`Category.fileTint`). 0: none.
    public var tint: UInt8 = 0
    /// What kind of thing it is, when that is narrower than its colour's category (a file's kind on a view's Map).
    /// Empty: the category's name.
    public var label: String = ""
    /// A chain of folders drawn as one block named for all of them ("proj/website") stands for the folder its name
    /// ends with: the block's menu acts on that one. Nil: the block stands for itself.
    public var standsFor: MapID?
    /// While a first-ever walk of the disk runs: the used space it has not read yet, drawn as an outline with no fill
    /// (docs/DESIGN.md section 4, "A scan"). The blocks read so far take its room as they grow.
    public var unread = false

    public init(id: MapID, name: String, bytes: Int64, kind: MapKind, place: String = "", children: [MapNode] = [], tint: UInt8 = 0,
                label: String = "") {
        self.id = id; self.name = name; self.bytes = bytes; self.kind = kind; self.place = place; self.children = children
        self.tint = tint; self.label = label
    }

    /// The number of blocks in the tree, this one included.
    public var count: Int { 1 + children.reduce(0) { $0 + $1.count } }

    /// The node with this id, and the ids from this node down to it.
    public func find(_ target: MapID) -> (node: MapNode, path: [MapID])? {
        if id == target { return (self, [id]) }
        for c in children {
            if let (n, p) = c.find(target) { return (n, [id] + p) }
        }
        return nil
    }

    /// The bytes of every block of a kind, counted at the highest block of that kind.
    public func bytes(of k: MapKind) -> Int64 {
        if kind == k { return bytes }
        return children.reduce(0) { $0 + $1.bytes(of: k) }
    }
}

/// A stable id from a string: 64-bit FNV-1a. Used by the adapter and the sample trees.
public func mapID(_ s: String) -> MapID {
    var h: UInt64 = 0xcbf2_9ce4_8422_2325
    for b in s.utf8 {
        h ^= UInt64(b)
        h = h &* 0x100_0000_01b3
    }
    return h
}
