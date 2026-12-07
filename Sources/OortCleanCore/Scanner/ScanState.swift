// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation

/// Everything a scan learned, per folder: enough to work out every total again after some folders are read again.
/// Kept in memory by the app and saved by `IndexStore`. Never used to decide a removal: removal checks the real
/// file again (SPEC section 3, rule 7).
public struct ScanState: Sendable {
    public var root: String
    /// The device of the scan root. A saved state for another device is not used.
    public var device: Int32
    /// What the scan was asked: these decide whether a saved state answers a new request.
    public var avoid: [String]
    public var privateSizes: Bool
    public var sharedFileThreshold: Int64?
    /// The file-system event id taken just before the scan started, or 0 when unknown.
    public var eventId: UInt64 = 0
    /// When the scan started, in seconds since 1970.
    public var scannedAt: Double = 0
    /// The id of the volume's event history when the scan ran (`FileEvents.historyId`).
    public var historyId: String?

    // One entry per folder. Folder 0 is the root; its name is the root path.
    var parent: [Int32] = [-1]
    var nameStart: [UInt32] = [0]
    var nameLen: [UInt32]
    var arena: [UInt8]
    var flags: [UInt8] = [0]
    /// Allocated and logical bytes of the files directly in a folder, hard links and clones left out.
    var ownAllocated: [Int64] = [0]
    var ownLogical: [Int64] = [0]
    /// Regular files and symlinks directly in a folder, hard links and clones included.
    var files: [Int32] = [0]
    var symlinks: [Int32] = [0]
    var extras: [Int32: FolderExtra] = [:]
    var shared = ChunkedArray<SharedEntry>()
    var large: [LargeFile] = []
    /// Folders marked removed and not yet dropped.
    var removedCount = 0

    init(root: String, device: Int32, options: ScanOptions) {
        self.root = root
        self.device = device
        avoid = options.avoid
        privateSizes = options.privateSizes
        sharedFileThreshold = options.sharedFileThreshold
        arena = Array(root.utf8)
        nameLen = [UInt32(arena.count)]
    }

    public var folderCount: Int { parent.count }

    func name(_ id: Int) -> String {
        let s = Int(nameStart[id]), n = Int(nameLen[id])
        return String(decoding: arena[s..<s + n], as: UTF8.self)
    }

    func nameBytes(_ id: Int) -> [UInt8] {
        let s = Int(nameStart[id]), n = Int(nameLen[id])
        return Array(arena[s..<s + n])
    }

    func nameEquals(_ id: Int, _ key: [UInt8]) -> Bool {
        let s = Int(nameStart[id]), n = Int(nameLen[id])
        return n == key.count && arena[s..<s + n].elementsEqual(key)
    }

    private func appendName(_ id: Int, to out: inout [CChar]) {
        let s = Int(nameStart[id]), n = Int(nameLen[id])
        arena.withUnsafeBufferPointer { b in
            b.baseAddress!.advanced(by: s).withMemoryRebound(to: CChar.self, capacity: n) { out.append(contentsOf: UnsafeBufferPointer(start: $0, count: n)) }
        }
    }

    /// The path of a folder as bytes, the same as `path(_:)`.
    func appendPath(_ id: Int, to out: inout [CChar]) {
        var chain: [Int] = []
        var i = id
        while i >= 0 { chain.append(i); i = Int(parent[i]) }
        for (k, c) in chain.reversed().enumerated() {
            if k > 0 { out.append(0x2F) }
            appendName(c, to: &out)
        }
    }

    func path(_ id: Int) -> String {
        var parts: [String] = []
        var i = id
        while i >= 0 { parts.append(name(i)); i = Int(parent[i]) }
        return parts.reversed().joined(separator: "/")
    }

    /// True when this state answers a scan of `root` with `options`.
    public func matches(root: String, options: ScanOptions) -> Bool {
        self.root == root && avoid == options.avoid && privateSizes == options.privateSizes
            && sharedFileThreshold == options.sharedFileThreshold
    }

    /// Children of every folder that is not removed.
    func childLists() -> ChildTable {
        let f = flags
        return ChildTable(parent: parent) { f[$0] & FolderFlags.removed != 0 }
    }

    /// Finds a folder by its path, with child lists from `childLists()`.
    func id(of path: String, children: ChildTable) -> Int? {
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

    /// Drops removed folders and everything under them. Ids keep their order, so a child stays after its parent.
    mutating func compact() {
        guard removedCount > 0 else { return }
        let n = parent.count
        var newId = [Int32](repeating: -1, count: n)
        var keep = 0
        for i in 0..<n {
            let p = Int(parent[i])
            if flags[i] & FolderFlags.removed != 0 || (p >= 0 && newId[p] < 0) { continue }
            newId[i] = Int32(keep); keep += 1
        }
        var s = self
        s.parent = []; s.nameStart = []; s.nameLen = []; s.arena = []; s.flags = []
        s.ownAllocated = []; s.ownLogical = []; s.files = []; s.symlinks = []; s.extras = [:]
        s.parent.reserveCapacity(keep); s.arena.reserveCapacity(arena.count)
        for i in 0..<n where newId[i] >= 0 {
            let p = Int(parent[i])
            s.parent.append(p < 0 ? -1 : newId[p])
            s.nameStart.append(UInt32(s.arena.count)); s.nameLen.append(nameLen[i])
            let st = Int(nameStart[i]); s.arena.append(contentsOf: arena[st..<st + Int(nameLen[i])])
            s.flags.append(flags[i]); s.ownAllocated.append(ownAllocated[i]); s.ownLogical.append(ownLogical[i])
            s.files.append(files[i]); s.symlinks.append(symlinks[i])
            if let e = extras[Int32(i)] { s.extras[newId[i]] = e }
        }
        s.shared = ChunkedArray(shared.lazy.compactMap { e in
            let d = newId[Int(e.dir)]
            if d < 0 { return nil }
            var e = e; e.dir = d; return e
        })
        s.large = large.compactMap { e in
            let d = newId[Int(e.dir)]
            if d < 0 { return nil }
            var e = e; e.dir = d; return e
        }
        s.removedCount = 0
        self = s
    }

    /// Forgets what a folder held directly, before it is read again.
    mutating func clearOwn(_ ids: Set<Int32>) {
        for id in ids {
            let i = Int(id)
            ownAllocated[i] = 0; ownLogical[i] = 0; files[i] = 0; symlinks[i] = 0
            extras[id] = nil
            flags[i] &= ~(FolderFlags.refused | FolderFlags.error)
        }
        shared.removeAll { ids.contains($0.dir) }
        large.removeAll { ids.contains($0.dir) }
    }

    // MARK: totals and the index

    func totals() -> (ScanTotals, perDirShared: [Int64]) {
        var t = ScanTotals()
        if privateSizes { t.privateBytes = 0; t.privateHeldByOtherNames = 0; t.privateHeldBySnapshots = 0; t.privateHeldByOtherSnapshots = 0 }
        let n = parent.count
        t.folders = n
        var errorFolders = 0
        for i in 0..<n {
            t.allocated += ownAllocated[i]
            t.logical += ownLogical[i]
            t.files += Int(files[i]); t.symlinks += Int(symlinks[i])
            let f = flags[i]
            if f & FolderFlags.refused != 0 { t.refused += 1 }
            if f & FolderFlags.mountPoint != 0 { t.mountPointsSkipped += 1 }
            if f & FolderFlags.cloudOnly != 0 { t.cloudOnlyFoldersSkipped += 1 }
            if f & FolderFlags.firmlink != 0 { t.firmlinksSkipped += 1 }
            if f & FolderFlags.avoided != 0 { t.avoidedFolders += 1 }
            if f & FolderFlags.error != 0 && f & FolderFlags.skipped == 0 { errorFolders += 1 }
        }
        t.allocatedClonesSeparately = t.allocated
        for e in extras.values {
            t.other += Int(e.other); t.cloudOnlyFiles += Int(e.cloudOnlyFiles); t.errors += Int(e.entryErrors)
            t.purgeableFiles += Int(e.purgeableFiles); t.purgeableAllocated += e.purgeableAllocated
            if privateSizes {
                t.privateBytes! += e.privateBytes; t.privateHeldBySnapshots! += e.heldBySnapshots
                t.privateHeldByOtherSnapshots! += e.heldByOtherSnapshots
            }
        }
        t.errors += errorFolders
        // Hard links once per inode, pure clones once per clone id, large files that may share blocks by their
        // private size with the shared part once (see `countShared`).
        // Links and clones are grouped by sorting their positions (4 bytes each) instead of a dictionary of groups
        // (about 50 bytes a group), so the totals of a tree with many hard links take little memory.
        var perDir = [Int64](repeating: 0, count: n)
        var order = [Int32](0..<Int32(shared.count))
        order.sort { a, b in
            let x = shared[Int(a)], y = shared[Int(b)]
            if x.kind != y.kind { return x.kind.rawValue < y.kind.rawValue }
            if x.key != y.key { return x.key < y.key }
            return a < b
        }
        var g = 0
        while g < order.count {
            let first = shared[Int(order[g])]
            var s = Shared(allocated: first.allocated, logical: first.logical, privateBytes: first.privateBytes, dir: first.dir, entries: 0)
            var links = 0
            var e = g
            while e < order.count {
                let x = shared[Int(order[e])]
                if x.kind != first.kind || x.key != first.key { break }
                if x.dir != s.dir { s.dir = firstByPath(s.dir, x.dir) }; s.privateBytes = min(s.privateBytes, x.privateBytes); s.entries += 1
                links = max(links, Int(x.links))
                if x.kind == .clone {
                    t.allocatedClonesSeparately += x.allocated; t.logical += x.logical
                    if privateSizes { t.privateBytes! += x.privateBytes }
                }
                e += 1
            }
            if first.kind == .link {
                t.hardLinkEntries += s.entries; t.hardLinkInodes += 1
                if links == 0 || s.entries < links { t.hardLinkInodesNamedOutside += 1 }
                t.allocated += s.allocated; t.allocatedClonesSeparately += s.allocated; t.logical += s.logical
                // Removing what was scanned frees a hard-linked file only when every one of its names is in it:
                // as many entries as its link count. A name outside keeps the blocks, so it frees nothing. An
                // unknown count (0) frees nothing either: the figure stays a lower bound.
                if privateSizes {
                    if links > 0 && s.entries >= links { t.privateBytes! += s.privateBytes }
                    else { t.privateHeldByOtherNames! += s.allocated }
                }
            } else {
                t.cloneEntries += s.entries; t.cloneGroups += 1
                t.allocated += s.allocated
            }
            perDir[Int(s.dir)] += s.allocated
            g = e
        }
        order = []
        var large: [UInt64: Shared] = [:]
        for e in self.large {
            t.cloneEntries += 1
            t.allocatedClonesSeparately += e.allocated
            t.logical += e.logical
            if privateSizes { t.privateBytes! += e.privateBytes }
            large[e.key] = combine(large[e.key], Shared(allocated: e.allocated, logical: e.logical, privateBytes: e.privateBytes, dir: e.dir, entries: 1))
        }
        t.cloneGroups += large.count
        let sharedRecords = Self.countShared(large, precedes: pathPrecedes)
        for r in sharedRecords { perDir[Int(r.dir)] += r.allocated }
        let counted = sharedRecords.reduce(Int64(0)) { $0 + $1.allocated }
        t.allocated += counted
        t.sharedLargeFiles = large.values.reduce(0) { $0 + $1.entries }
        t.sharedLargeBytesCountedOnce = large.values.reduce(Int64(0)) { $0 + $1.allocated } - counted
        return (t, perDir)
    }

    private func combine(_ a: Shared?, _ b: Shared) -> Shared {
        guard var a = a else { return b }
        a.dir = firstByPath(a.dir, b.dir)
        a.entries += b.entries
        a.privateBytes = min(a.privateBytes, b.privateBytes)
        return a
    }

    /// Counts large files that may share blocks. Each data stream (clone id) is counted once. APFS does not say
    /// which files share blocks with which, so the private sizes add up and the shared part is counted once, as the
    /// largest shared part of any one file. With one family of copies this is exact. With several, the shared parts
    /// of the others are not named: the figure is a lower bound and never more than the disk holds, and what is not
    /// named stays in the remainder.
    /// Returns bytes per folder: each stream's private part in its own folder, the shared part in the folder of
    /// the file with the largest shared part, the first by path on a tie.
    /// `precedes` orders folders; the scan passes `pathPrecedes`, so the folder chosen does not depend on the order
    /// the threads found folders in.
    static func countShared(_ large: [UInt64: Shared], precedes: (Int32, Int32) -> Bool = { $0 < $1 }) -> [(dir: Int32, allocated: Int64)] {
        var out: [(dir: Int32, allocated: Int64)] = []
        var maxShared: Int64 = 0
        var sharedDir: Int32 = 0
        for m in large.values.sorted(by: { $0.dir != $1.dir ? precedes($0.dir, $1.dir) : ($0.allocated != $1.allocated ? $0.allocated < $1.allocated : $0.privateBytes < $1.privateBytes) }) {
            let priv = min(max(0, m.privateBytes), m.allocated)
            out.append((m.dir, priv))
            let sh = m.allocated - priv
            if sh > maxShared { maxShared = sh; sharedDir = m.dir }
        }
        if maxShared > 0 { out.append((sharedDir, maxShared)) }
        return out
    }

    func makeIndex(perDirShared: [Int64]) -> FolderIndex {
        let n = parent.count
        var own = ownAllocated
        var fileCount = [Int32](repeating: 0, count: n)
        for i in 0..<n { own[i] += perDirShared[i]; fileCount[i] = files[i] + symlinks[i] }
        for (id, e) in extras { fileCount[Int(id)] += e.other }
        var total = own
        var totalFiles = fileCount
        var i = n - 1
        while i > 0 {
            let p = Int(parent[i])
            total[p] += total[i]
            totalFiles[p] += totalFiles[i]
            i -= 1
        }
        return FolderIndex(parent: parent, nameStart: nameStart, nameLen: nameLen, arena: arena, flags: flags,
                           ownAllocated: own, totalAllocated: total, totalFiles: totalFiles)
    }

    /// Paths of refused folders, sorted, at most `limit`.
    func refusedPaths(limit: Int) -> [String] {
        var out: [String] = []
        for i in 0..<parent.count where flags[i] & FolderFlags.refused != 0 { out.append(path(i)) }
        return Array(out.sorted().prefix(limit))
    }
}

/// A hard-linked inode or a set of pure clones: its size, and the folder that shows it: of the folders that hold
/// it, the one whose path sorts first (`pathPrecedes`).
struct Shared { var allocated: Int64; var logical: Int64; var privateBytes: Int64; var dir: Int32; var entries: Int }
