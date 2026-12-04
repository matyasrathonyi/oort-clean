// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation

/// Which folder shows a file that is counted once across folders (a hard-linked inode, a set of clones, the shared
/// part of large copies). Folder ids follow the order the scan's threads found folders, so the lowest id changed
/// from run to run. The folder whose path sorts first does not: paths are compared part by part, each part as
/// bytes, and a folder sorts before what it holds. Worked out only between the folders of one group, after the
/// walk, so it costs nothing while scanning and no memory beyond the walk up two parent chains.
extension ScanState {
    /// True when folder `a`'s path sorts before folder `b`'s. Equal names (a folder marked removed and not yet
    /// dropped, next to its new self) fall back to the id, so the order is still total.
    func pathPrecedes(_ a: Int32, _ b: Int32) -> Bool {
        if a == b { return false }
        var x = Int(a), y = Int(b)
        let da = depth(x), db = depth(y)
        var dx = da, dy = db
        while dx > dy { x = Int(parent[x]); dx -= 1 }
        while dy > dx { y = Int(parent[y]); dy -= 1 }
        // One holds the other: the one higher up sorts first.
        if x == y { return da < db }
        while parent[x] != parent[y] { x = Int(parent[x]); y = Int(parent[y]) }
        let c = compareNames(x, y)
        return c != 0 ? c < 0 : a < b
    }

    /// The first of two folders by path.
    @inline(__always)
    func firstByPath(_ a: Int32, _ b: Int32) -> Int32 {
        a == b ? a : (pathPrecedes(b, a) ? b : a)
    }

    private func depth(_ id: Int) -> Int {
        var d = 0, i = id
        while parent[i] >= 0 { i = Int(parent[i]); d += 1 }
        return d
    }

    /// Byte order of two folders' own names; a name that is a prefix of the other sorts first.
    private func compareNames(_ a: Int, _ b: Int) -> Int {
        let sa = Int(nameStart[a]), na = Int(nameLen[a]), sb = Int(nameStart[b]), nb = Int(nameLen[b])
        return arena.withUnsafeBufferPointer { p -> Int in
            let r = memcmp(p.baseAddress! + sa, p.baseAddress! + sb, min(na, nb))
            if r != 0 { return Int(r) }
            return na - nb
        }
    }
}
