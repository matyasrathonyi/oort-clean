// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation

enum FolderFlags {
    static let refused: UInt8 = 1
    static let mountPoint: UInt8 = 2
    static let cloudOnly: UInt8 = 4
    static let firmlink: UInt8 = 8
    static let error: UInt8 = 16
    static let skipped: UInt8 = 32
    static let avoided: UInt8 = 64
    /// Gone since the scan. Dropped when the table is compacted.
    static let removed: UInt8 = 128
    static let notEntered: UInt8 = mountPoint | cloudOnly | firmlink | skipped | avoided
}

/// What one folder holds directly, besides hard links and clones, when it is rare. Most folders have none.
struct FolderExtra: Sendable, Equatable {
    var other: Int32 = 0
    var cloudOnlyFiles: Int32 = 0
    var purgeableFiles: Int32 = 0
    var entryErrors: Int32 = 0
    var purgeableAllocated: Int64 = 0
    var privateBytes: Int64 = 0
    /// Bytes local snapshots hold that removing the folder's files gives back once they go (`PrivateSize.heldBySnapshots`).
    var heldBySnapshots: Int64 = 0
    /// Bytes a snapshot another app made holds of the folder's files (`PrivateSize.held`).
    var heldByOtherSnapshots: Int64 = 0
    var isEmpty: Bool { self == FolderExtra() }
}

/// A file that is counted once across folders: a hard-linked inode or a pure clone. One record per entry, in the
/// folder where the entry is. 40 bytes; a home folder with a package store can hold hundreds of thousands.
struct SharedEntry: Sendable, Equatable {
    enum Kind: UInt8 { case link = 0, clone = 1, large = 2 }
    var dir: Int32
    var kind: Kind
    /// A hard link's link count as the scan read it (`st_nlink`), at most 65,535; 0 when not known (a clone, or
    /// an index saved before it was kept). It fits in the padding after `kind`, so the record stays 40 bytes.
    var links: UInt16 = 0
    var key: UInt64
    var allocated: Int64
    var logical: Int64
    var privateBytes: Int64

    init(dir: Int32, kind: Kind, links: UInt16 = 0, key: UInt64, allocated: Int64, logical: Int64, privateBytes: Int64) {
        self.dir = dir; self.kind = kind; self.links = links; self.key = key
        self.allocated = allocated; self.logical = logical; self.privateBytes = privateBytes
    }
}

/// A large file that may share blocks with other files (`ScanOptions.sharedFileThreshold`). Rare, so it keeps
/// what is needed to keep its private size from one scan to the next and to read it again by path.
struct LargeFile: Sendable, Equatable {
    var dir: Int32
    /// The clone id.
    var key: UInt64
    var allocated: Int64
    var logical: Int64
    var privateBytes: Int64
    var fileId: UInt64
    /// Modification time in nanoseconds, or -1 when unknown.
    var mtime: Int64
    var name: [UInt8]
    /// False when the private size came from an earlier scan.
    var fresh = true
}

/// An array kept in chunks of 1,024. Appending never copies what is already stored, so a long list grows without
/// the freed copies that doubling leaves in the process's memory (measured: 9 MB on a tree with 160,000 hard
/// links).
struct ChunkedArray<Element>: Sequence {
    private static var shift: Int { 10 }
    private static var size: Int { 1 << shift }
    private(set) var chunks: [[Element]] = []
    private(set) var count = 0

    init() {}
    init<S: Sequence>(_ s: S) where S.Element == Element { append(contentsOf: s) }

    var isEmpty: Bool { count == 0 }
    var indices: Range<Int> { 0..<count }

    subscript(i: Int) -> Element {
        get { chunks[i >> Self.shift][i & (Self.size - 1)] }
        set { chunks[i >> Self.shift][i & (Self.size - 1)] = newValue }
    }

    mutating func append(_ e: Element) {
        if count & (Self.size - 1) == 0 {
            var c: [Element] = []
            c.reserveCapacity(Self.size)
            chunks.append(c)
        }
        chunks[chunks.count - 1].append(e)
        count += 1
    }

    mutating func append<S: Sequence>(contentsOf s: S) where S.Element == Element { for e in s { append(e) } }

    /// In place: the kept elements move down, the chunks left empty are freed.
    mutating func removeAll(where drop: (Element) throws -> Bool) rethrows {
        var w = 0
        for r in 0..<count {
            let e = self[r]
            if try drop(e) { continue }
            if w != r { self[w] = e }
            w += 1
        }
        let keepChunks = (w + Self.size - 1) >> Self.shift
        chunks.removeLast(chunks.count - keepChunks)
        if keepChunks > 0 { chunks[keepChunks - 1].removeLast(chunks[keepChunks - 1].count - (w - (keepChunks - 1) * Self.size)) }
        count = w
    }

    func makeIterator() -> FlattenSequence<[[Element]]>.Iterator { chunks.joined().makeIterator() }
}

extension ChunkedArray: Sendable where Element: Sendable {}
extension ChunkedArray: Equatable where Element: Equatable {
    static func == (a: Self, b: Self) -> Bool { a.count == b.count && a.elementsEqual(b) }
}

/// Folders whose path is given in advance, as a tree of names from the scan root: the folders to avoid, and the
/// folders whose children a progress report names.
struct PathTrie: Sendable {
    var children: [[[UInt8]: Int32]] = [[:]]
    var avoid: [Bool] = [false]
    var watch: [Int32] = [-1]

    /// `paths` are absolute paths in the scan's own terms. Those not under `root` are ignored.
    init(root: String, avoid: [String], watch: [String]) {
        for a in avoid { if let n = node(for: a, root: root) { self.avoid[Int(n)] = true } }
        for (i, w) in watch.enumerated() { if let n = node(for: w, root: root) { self.watch[Int(n)] = Int32(i) } }
    }

    var isEmpty: Bool { children.count == 1 && watch[0] < 0 }

    private mutating func node(for path: String, root: String) -> Int32? {
        guard isSameOrUnder(path, root) else { return nil }
        let rest = path == root ? "" : String(path.dropFirst(root == "/" ? 1 : root.count + 1))
        var cur: Int32 = 0
        for part in rest.split(separator: "/") {
            let key = Array(part.utf8)
            if let n = children[Int(cur)][key] { cur = n; continue }
            let n = Int32(children.count)
            children.append([:]); avoid.append(false); watch.append(-1)
            children[Int(cur)][key] = n
            cur = n
        }
        return cur
    }

    func child(_ node: Int32, _ name: [UInt8]) -> Int32 {
        node < 0 ? -1 : children[Int(node)][name] ?? -1
    }
}

struct QueueItem {
    var id: Int32
    var dev: Int32
    var trie: Int32
    /// Read this folder's own entries only; its subfolders already in the table are kept as they are.
    var oneLevel: Bool
}

/// The full path of the folder a worker is about to read, as a C string. Filled by `FolderTable.pop` from the
/// table, so the queue holds no strings.
struct FolderPath {
    var bytes: [CChar] = []
    var string: String { bytes.withUnsafeBufferPointer { String(cString: $0.baseAddress!) } }
}

/// One folder as a worker read it, before it is put into the table.
struct FolderRead {
    var ownAllocated: Int64 = 0
    var ownLogical: Int64 = 0
    var files: Int32 = 0
    var symlinks: Int32 = 0
    var extra = FolderExtra()
    var shared: [SharedEntry] = []
    var large: [LargeFile] = []
    var childArena: [UInt8] = []
    var childEnds: [Int] = []
    var childFlags: [UInt8] = []
    var childTrie: [Int32] = []
    var failed: UInt8 = 0

    mutating func reset() {
        ownAllocated = 0; ownLogical = 0; files = 0; symlinks = 0; extra = FolderExtra(); failed = 0
        shared.removeAll(keepingCapacity: true)
        large.removeAll(keepingCapacity: true)
        childArena.removeAll(keepingCapacity: true); childEnds.removeAll(keepingCapacity: true)
        childFlags.removeAll(keepingCapacity: true); childTrie.removeAll(keepingCapacity: true)
    }

    func childName(_ i: Int) -> ArraySlice<UInt8> { childArena[(i == 0 ? 0 : childEnds[i - 1])..<childEnds[i]] }
}

/// The table of every folder found, and the queue of folders to read, under one lock. A child always has a
/// higher id than its parent.
final class FolderTable: @unchecked Sendable {
    private let cond = NSCondition()
    private var items: [QueueItem] = []
    private var pending = 0

    var state: ScanState
    let trie: PathTrie
    /// Private sizes of large files from an earlier scan, by inode.
    var priorLarge: [UInt64: (mtime: Int64, allocated: Int64, privateBytes: Int64)] = [:]
    /// For a one-level read: the subfolders a folder had, by name.
    var existingChildren: [Int32: [[UInt8]: Int32]] = [:]

    // Progress, kept only when someone listens.
    let progress: (@Sendable (ScanProgress) -> Void)?
    let progressInterval: Double
    private var running: [Int64] = []
    private var runningFiles: [Int32] = []
    private var watchIds: [Int32]
    private var watchChildren: [[Int32]]
    private var foldersRead = 0
    private var entries = 0
    private var nextReport: Double
    private let t0: Double

    init(state: ScanState, trie: PathTrie, watchCount: Int, progress: (@Sendable (ScanProgress) -> Void)?, interval: Double) {
        self.state = state
        self.trie = trie
        self.progress = progress
        self.progressInterval = interval
        watchIds = [Int32](repeating: -1, count: watchCount)
        watchChildren = [[Int32]](repeating: [], count: watchCount)
        t0 = monotonicSeconds()
        // The first report comes sooner, so something shows within a frame or two of the start.
        nextReport = t0 + interval / 4
        if progress != nil {
            // Running subtree sums of what the state already holds (nothing for a new scan).
            running = state.ownAllocated
            runningFiles = state.files.indices.map { state.files[$0] + state.symlinks[$0] }
            var i = state.parent.count - 1
            while i > 0 {
                let p = Int(state.parent[i])
                if state.flags[i] & FolderFlags.removed == 0 { running[p] += running[i]; runningFiles[p] += runningFiles[i] }
                i -= 1
            }
            if trie.watch[0] >= 0 { watchIds[Int(trie.watch[0])] = 0 }
        }
    }

    // MARK: queue

    func push(_ item: QueueItem) {
        cond.lock(); items.append(item); pending += 1; cond.unlock()
    }

    /// Takes the next folder to read and writes its full path into `out`.
    func pop(_ out: inout FolderPath) -> QueueItem? {
        cond.lock(); defer { cond.unlock() }
        while items.isEmpty && pending > 0 { cond.wait() }
        guard let item = items.popLast() else { return nil }
        out.bytes.removeAll(keepingCapacity: true)
        state.appendPath(Int(item.id), to: &out.bytes)
        out.bytes.append(0)
        return item
    }

    /// Marks a popped folder done without reading it. Used on cancel.
    func drop() {
        cond.lock(); pending -= 1; if pending <= 0 { cond.broadcast() }; cond.unlock()
    }

    /// Drops every queued folder. Used on cancel.
    func cancelAll() {
        cond.lock()
        pending -= items.count
        items.removeAll()
        if pending <= 0 { cond.broadcast() }
        cond.unlock()
    }

    // MARK: table

    /// Puts one folder's read into the table, registers its subfolders and queues those to enter.
    func commit(_ item: QueueItem, _ r: FolderRead) {
        var report: ScanProgress?
        cond.lock()
        let id = Int(item.id)
        state.ownAllocated[id] = r.ownAllocated
        state.ownLogical[id] = r.ownLogical
        state.files[id] = r.files
        state.symlinks[id] = r.symlinks
        if r.extra.isEmpty { state.extras[item.id] = nil } else { state.extras[item.id] = r.extra }
        state.shared.append(contentsOf: r.shared)
        if !r.large.isEmpty { state.large.append(contentsOf: r.large) }
        state.flags[id] |= r.failed
        let tracking = progress != nil
        if tracking {
            var i = id
            let add = r.ownAllocated, addFiles = r.files + r.symlinks
            while i >= 0 { running[i] += add; runningFiles[i] += addFiles; i = Int(state.parent[i]) }
            foldersRead += 1
            entries += Int(r.files + r.symlinks + r.extra.other) + r.childFlags.count
        }
        let watchHere = item.trie >= 0 ? trie.watch[Int(item.trie)] : -1
        var old = item.oneLevel ? existingChildren[item.id] ?? [:] : [:]
        var added = 0
        // Subfolders found before a read failed are kept, as a full scan would keep them.
        for i in 0..<r.childFlags.count {
            let name = r.childName(i)
            let f = r.childFlags[i]
            if !old.isEmpty, let was = old[Array(name)] {
                old[Array(name)] = nil
                if state.flags[Int(was)] & ~(FolderFlags.refused | FolderFlags.error) == f { continue }  // unchanged: keep its subtree
                markRemoved(was)
            }
            let cid = Int32(state.parent.count)
            state.parent.append(item.id)
            state.nameStart.append(UInt32(state.arena.count))
            state.nameLen.append(UInt32(name.count))
            state.arena.append(contentsOf: name)
            state.flags.append(f)
            state.ownAllocated.append(0); state.ownLogical.append(0); state.files.append(0); state.symlinks.append(0)
            if tracking {
                running.append(0); runningFiles.append(0)
                if watchHere >= 0 { watchChildren[Int(watchHere)].append(cid) }
                let ct = r.childTrie[i]
                if ct >= 0, trie.watch[Int(ct)] >= 0 { watchIds[Int(trie.watch[Int(ct)])] = cid }
            }
            if f & FolderFlags.notEntered == 0 {
                items.append(QueueItem(id: cid, dev: item.dev, trie: r.childTrie[i], oneLevel: false))
                added += 1
            }
        }
        // Subfolders that are gone, or that can no longer be read.
        for (_, was) in old { markRemoved(was) }
        pending += added - 1
        if added > 0 || pending == 0 { cond.broadcast() }
        if tracking {
            let now = monotonicSeconds()
            if now >= nextReport { nextReport = now + progressInterval; report = snapshot(now) }
        }
        cond.unlock()
        if let report { progress?(report) }
    }

    /// Marks a folder and everything under it as gone. Its records stay until the table is compacted.
    private func markRemoved(_ id: Int32) {
        state.flags[Int(id)] |= FolderFlags.removed
        state.removedCount += 1
    }

    /// Hands the state over and leaves an empty one, so the caller can change it without a copy.
    func takeState() -> ScanState {
        cond.lock(); defer { cond.unlock() }
        var empty = ScanState(root: state.root, device: state.device, options: ScanOptions())
        swap(&empty, &state)
        return empty
    }

    func setFlag(_ id: Int32, _ f: UInt8) { cond.lock(); state.flags[Int(id)] |= f; cond.unlock() }

    private func snapshot(_ now: Double) -> ScanProgress {
        var watched: [ScanProgress.Folder] = []
        for (w, id) in watchIds.enumerated() where id >= 0 {
            let kids = watchChildren[w].map { c -> ScanProgress.Child in
                ScanProgress.Child(name: state.name(Int(c)), allocated: running[Int(c)], files: Int(runningFiles[Int(c)]),
                                   notRead: state.flags[Int(c)] & (FolderFlags.notEntered | FolderFlags.refused) != 0)
            }
            watched.append(ScanProgress.Folder(watchIndex: w, allocated: running[Int(id)], children: kids))
        }
        return ScanProgress(seconds: now - t0, entries: entries, foldersRead: foldersRead,
                            allocatedSoFar: running.isEmpty ? 0 : running[0], watched: watched, finished: false)
    }

    func finalSnapshot() -> ScanProgress? {
        guard progress != nil else { return nil }
        cond.lock(); defer { cond.unlock() }
        var s = snapshot(monotonicSeconds())
        s.finished = true
        return s
    }
}
