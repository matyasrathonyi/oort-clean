// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation

/// A compact record of every folder a scan found: parent, name, own and total allocated bytes, and why a folder
/// was not entered. About 30 bytes a folder plus its name. Files are not kept.
public struct FolderIndex: Sendable {
    let parent: [Int32]
    let nameStart: [UInt32]
    let nameLen: [UInt32]
    let arena: [UInt8]
    let flags: [UInt8]
    /// Allocated bytes of the files directly in each folder. Hard links and pure clones are counted once, in the
    /// folder with the lowest id that holds them.
    public let ownAllocated: [Int64]
    /// Allocated bytes of each folder's whole subtree.
    public let totalAllocated: [Int64]
    /// Files, symlinks and other non-folder entries in each folder's subtree.
    public let totalFiles: [Int32]

    public var count: Int { parent.count }

    /// Folder 0 is the root of the scan. Its name is the root path.
    public func name(_ id: Int) -> String {
        let s = Int(nameStart[id]), n = Int(nameLen[id])
        return String(decoding: arena[s..<s + n], as: UTF8.self)
    }

    public func parentOf(_ id: Int) -> Int? { parent[id] < 0 ? nil : Int(parent[id]) }

    public func path(_ id: Int) -> String {
        var parts: [String] = []
        var i = id
        while true {
            parts.append(name(i))
            guard let p = parentOf(i) else { break }
            i = p
        }
        return parts.reversed().joined(separator: "/")
    }

    public func isRefused(_ id: Int) -> Bool { flags[id] & FolderFlags.refused != 0 }
    public func isMountPoint(_ id: Int) -> Bool { flags[id] & FolderFlags.mountPoint != 0 }
    public func isCloudOnly(_ id: Int) -> Bool { flags[id] & FolderFlags.cloudOnly != 0 }
    public func isFirmlink(_ id: Int) -> Bool { flags[id] & FolderFlags.firmlink != 0 }
    /// True when the folder was not entered because the scan was told to avoid it.
    public func wasAvoided(_ id: Int) -> Bool { flags[id] & FolderFlags.avoided != 0 }
    /// True when the scan did not read inside this folder.
    public func wasNotRead(_ id: Int) -> Bool { flags[id] & (FolderFlags.notEntered | FolderFlags.refused) != 0 }

    /// Children of every folder, built on demand.
    public func childLists() -> [[Int32]] {
        var out = [[Int32]](repeating: [], count: count)
        for i in 1..<max(1, count) { out[Int(parent[i])].append(Int32(i)) }
        return out
    }

    /// Finds a folder by its path, using a child list from `childLists()`.
    public func id(of path: String, children: [[Int32]]) -> Int? {
        let root = name(0)
        guard isSameOrUnder(path, root) else { return nil }
        if path == root { return 0 }
        let rest = path.dropFirst(root == "/" ? 1 : root.count + 1)
        var cur = 0
        for part in rest.split(separator: "/") {
            guard let next = children[cur].first(where: { name(Int($0)) == part }) else { return nil }
            cur = Int(next)
        }
        return cur
    }

    /// The largest folders by total size, at most `limit`, ties broken by id.
    public func largest(_ limit: Int, minDepth: Int = 1) -> [Int] {
        var depth = [Int](repeating: 0, count: count)
        for i in 1..<max(1, count) { depth[i] = depth[Int(parent[i])] + 1 }
        let ids = (0..<count).filter { depth[$0] >= minDepth }
        return Array(ids.sorted { totalAllocated[$0] != totalAllocated[$1] ? totalAllocated[$0] > totalAllocated[$1] : $0 < $1 }
            .prefix(limit))
    }
}

/// Children of every folder in two flat arrays: a few bytes a folder, against about 50 for an array per folder.
struct ChildTable: Sendable {
    let offsets: [Int32]
    let ids: [Int32]

    /// `skip` says which folders to leave out.
    init(parent: [Int32], skip: (Int) -> Bool = { _ in false }) {
        let n = parent.count
        var counts = [Int32](repeating: 0, count: n + 1)
        for i in 1..<max(1, n) where !skip(i) { counts[Int(parent[i]) + 1] += 1 }
        for i in 0..<n { counts[i + 1] += counts[i] }
        var fill = counts
        var ids = [Int32](repeating: 0, count: Int(counts[n]))
        for i in 1..<max(1, n) where !skip(i) {
            let p = Int(parent[i])
            ids[Int(fill[p])] = Int32(i)
            fill[p] += 1
        }
        offsets = counts
        self.ids = ids
    }

    subscript(_ i: Int) -> ArraySlice<Int32> { ids[Int(offsets[i])..<Int(offsets[i + 1])] }
    var isEmpty: Bool { offsets.count <= 1 }
}

extension FolderIndex {
    func childTable() -> ChildTable { ChildTable(parent: parent) }

    /// Finds a folder by its path, using a table from `childTable()`.
    func id(of path: String, table children: ChildTable) -> Int? {
        let root = name(0)
        guard isSameOrUnder(path, root) else { return nil }
        if path == root { return 0 }
        let rest = path.dropFirst(root == "/" ? 1 : root.count + 1)
        var cur = 0
        for part in rest.split(separator: "/") {
            let key = Array(part.utf8)
            guard let next = children[cur].first(where: { nameEquals(Int($0), key) }) else { return nil }
            cur = Int(next)
        }
        return cur
    }

    func nameEquals(_ id: Int, _ key: [UInt8]) -> Bool {
        let s = Int(nameStart[id]), n = Int(nameLen[id])
        return n == key.count && arena[s..<s + n].elementsEqual(key)
    }
}
