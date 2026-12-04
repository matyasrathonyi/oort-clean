// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation

/// Test hooks. Each one adds to the real check and can never turn a real check off.
public struct ScanHooks: Sendable {
    /// Called for each folder found. Returning true treats the folder as a mount point.
    public var isMountPoint: (@Sendable (String) -> Bool)?
    /// Called for each folder found. Returning true treats the folder as cloud-only.
    public var isCloudOnly: (@Sendable (String) -> Bool)?
    public init(isMountPoint: (@Sendable (String) -> Bool)? = nil, isCloudOnly: (@Sendable (String) -> Bool)? = nil) {
        self.isMountPoint = isMountPoint; self.isCloudOnly = isCloudOnly
    }
}

public struct ScanOptions: Sendable {
    /// Worker threads. The benchmark found 4 gives most of the speed for a quarter of the kernel time of 18.
    public var threads: Int = 4
    /// Keep the per-folder index. Without it only totals are returned.
    public var keepIndex: Bool = true
    /// Read the APFS private size of every file. Slow: use it only for items a person may remove.
    public var privateSizes: Bool = false
    /// Files at least this large that may share blocks get their private size read, so that a partial copy (for
    /// example a copied virtual machine disk) is not counted in full. Nil turns it off.
    public var sharedFileThreshold: Int64? = 16 << 20
    /// Folders not to enter, as absolute paths in the scan's own terms (see `ProtectedPlaces`). They are kept in
    /// the index as not read.
    public var avoid: [String] = []
    /// How many refused folder paths to return. The count is always complete.
    public var maxRefusedPaths: Int = 500
    public var hooks = ScanHooks()
    public init() {}
}

/// Set from any thread to stop a scan. Workers check it before each folder.
public final class ScanCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    public init() {}
    public func cancel() { lock.lock(); flag = true; lock.unlock() }
    public var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return flag }
}

/// Totals of one scan. Sizes count non-folder objects only.
public struct ScanTotals: Codable, Sendable, Equatable {
    public var files = 0, folders = 0, symlinks = 0, other = 0
    /// Allocated bytes with each hard-linked inode and each set of pure clones counted once.
    public var allocated: Int64 = 0
    /// Allocated bytes with hard links counted once and each clone counted on its own, as du counts.
    public var allocatedClonesSeparately: Int64 = 0
    /// Logical bytes with hard links counted once.
    public var logical: Int64 = 0
    /// Bytes a removal would free, read only when asked. Nil when not read.
    public var privateBytes: Int64?
    public var hardLinkEntries = 0, hardLinkInodes = 0
    public var cloneEntries = 0, cloneGroups = 0
    public var cloudOnlyFiles = 0
    public var cloudOnlyFoldersSkipped = 0
    public var mountPointsSkipped = 0
    public var firmlinksSkipped = 0
    /// Folders that could not be opened or read because permission was refused.
    public var refused = 0
    /// Other errors: entries with no attributes, folders that vanished or failed to read.
    public var errors = 0
    public var purgeableFiles = 0
    public var purgeableAllocated: Int64 = 0
    /// Large files that may share blocks with other files, whose private size was read to count shared blocks once.
    public var sharedLargeFiles = 0
    /// Bytes not counted again because large files share them. `allocated` is already reduced by this.
    public var sharedLargeBytesCountedOnce: Int64 = 0
    /// Folders not entered because they were in `ScanOptions.avoid`.
    public var avoidedFolders = 0

    public var entries: Int { files + folders + symlinks + other }
}

public struct ScanResult: Sendable {
    public var root: String
    public var totals: ScanTotals
    public var refusedPaths: [String]
    public var index: FolderIndex?
    public var cancelled: Bool
    public var seconds: Double
}

/// Walks a tree with getattrlistbulk(2) on a small pool of threads. Read-only. Never crosses a mount point,
/// never enters a firmlink or a cloud-only folder, never reads file contents.
public struct Scanner: Sendable {
    public var options: ScanOptions
    public init(options: ScanOptions = ScanOptions()) { self.options = options }

    public func scan(_ root: String, cancellation: ScanCancellation = ScanCancellation()) -> ScanResult {
        let t0 = monotonicSeconds()
        var totals = ScanTotals()
        if options.privateSizes { totals.privateBytes = 0 }
        guard let st = lstatItem(root) else {
            totals.errors += 1
            if errno == EACCES || errno == EPERM { totals.refused += 1; totals.errors -= 1 }
            return ScanResult(root: root, totals: totals, refusedPaths: [], index: nil, cancelled: false,
                              seconds: monotonicSeconds() - t0)
        }
        if st.st_mode & S_IFMT != S_IFDIR {
            countRootFile(root, st, &totals)
            return ScanResult(root: root, totals: totals, refusedPaths: [], index: nil, cancelled: false,
                              seconds: monotonicSeconds() - t0)
        }
        totals.folders = 1
        let queue = WalkQueue(rootName: root)
        if st.st_flags & sfDataless != 0 || options.hooks.isCloudOnly?(root) == true {
            totals.cloudOnlyFoldersSkipped = 1
            queue.markRoot(FolderFlags.cloudOnly)
            return ScanResult(root: root, totals: totals, refusedPaths: [], index: options.keepIndex ? queue.makeIndex(perDir: [], links: [:], clones: [:]) : nil,
                              cancelled: false, seconds: monotonicSeconds() - t0)
        }
        queue.pushRoot(path: root, dev: st.st_dev)

        let threads = max(1, options.threads)
        let collector = Collector()
        // The folders to avoid, by the folder that holds them, so a worker looks up one entry per folder it reads.
        var avoidByParent: [String: Set<[UInt8]>] = [:]
        for a in options.avoid {
            let parent = (a as NSString).deletingLastPathComponent
            avoidByParent[parent, default: []].insert(Array((a as NSString).lastPathComponent.utf8))
        }
        let avoidMap = avoidByParent
        let group = DispatchGroup()
        let opts = options
        for _ in 0..<threads {
            group.enter()
            let th = Thread {
                let w = Worker(options: opts, queue: queue, avoid: avoidMap)
                while let item = queue.pop() {
                    if cancellation.isCancelled { queue.cancelAll(); queue.finished(); break }
                    w.scan(item)
                    queue.finished()
                }
                collector.add(w)
                group.leave()
            }
            th.stackSize = 1 << 20
            th.start()
        }
        group.wait()

        let merged = collector.merge(into: &totals, maxRefused: options.maxRefusedPaths)
        let index = options.keepIndex ? queue.makeIndex(perDir: merged.perDir + merged.shared, links: merged.links, clones: merged.clones) : nil
        return ScanResult(root: root, totals: totals, refusedPaths: merged.refusedPaths, index: index,
                          cancelled: cancellation.isCancelled, seconds: monotonicSeconds() - t0)
    }

    private func countRootFile(_ path: String, _ st: stat, _ t: inout ScanTotals) {
        switch st.st_mode & S_IFMT {
        case S_IFREG: t.files = 1
        case S_IFLNK: t.symlinks = 1
        default: t.other = 1
        }
        let alloc = Int64(st.st_blocks) * 512
        t.allocated = alloc; t.allocatedClonesSeparately = alloc; t.logical = Int64(st.st_size)
        if st.st_flags & sfDataless != 0 { t.cloudOnlyFiles = 1 }
        if options.privateSizes { t.privateBytes = PrivateSize.read(path) ?? 0 }
    }
}

// MARK: internals

enum FolderFlags {
    static let refused: UInt8 = 1
    static let mountPoint: UInt8 = 2
    static let cloudOnly: UInt8 = 4
    static let firmlink: UInt8 = 8
    static let error: UInt8 = 16
    static let skipped: UInt8 = 32
    static let avoided: UInt8 = 64
    static let notEntered: UInt8 = mountPoint | cloudOnly | firmlink | skipped | avoided
}

struct QueueItem { var id: Int32; var path: String; var dev: Int32 }

/// The shared LIFO of folders to read, and the table of every folder found.
final class WalkQueue: @unchecked Sendable {
    private let cond = NSCondition()
    private var items: [QueueItem] = []
    private var pending = 0
    // Folder table. A child always gets a higher id than its parent.
    var parent: [Int32] = [-1]
    var nameStart: [UInt32] = [0]
    var nameLen: [UInt32]
    var flags: [UInt8] = [0]
    var arena: [UInt8]

    init(rootName: String) {
        arena = Array(rootName.utf8)
        nameLen = [UInt32(arena.count)]
    }

    func markRoot(_ f: UInt8) { flags[0] |= f }

    func pushRoot(path: String, dev: Int32) {
        cond.lock()
        items.append(QueueItem(id: 0, path: path, dev: dev))
        pending += 1
        cond.unlock()
    }

    /// Registers the subfolders of `parentId` and queues those to enter.
    func push(parentId: Int32, parentPath: String, dev: Int32, children: [ChildFolder]) {
        if children.isEmpty { return }
        cond.lock()
        var added = 0
        for c in children {
            let id = Int32(parent.count)
            parent.append(parentId)
            nameStart.append(UInt32(arena.count))
            nameLen.append(UInt32(c.name.count))
            arena.append(contentsOf: c.name)
            flags.append(c.flags)
            if c.flags & FolderFlags.notEntered == 0 {
                items.append(QueueItem(id: id, path: parentPath + "/" + String(decoding: c.name, as: UTF8.self), dev: dev))
                added += 1
            }
        }
        pending += added
        if added > 0 { cond.broadcast() }
        cond.unlock()
    }

    func pop() -> QueueItem? {
        cond.lock(); defer { cond.unlock() }
        while items.isEmpty && pending > 0 { cond.wait() }
        return items.popLast()
    }

    func finished() {
        cond.lock()
        pending -= 1
        if pending == 0 { cond.broadcast() }
        cond.unlock()
    }

    /// Drops every queued folder. Used on cancel.
    func cancelAll() {
        cond.lock()
        pending -= items.count
        items.removeAll()
        if pending <= 0 { cond.broadcast() }
        cond.unlock()
    }

    func setFlag(_ id: Int32, _ f: UInt8) {
        cond.lock(); flags[Int(id)] |= f; cond.unlock()
    }

    func makeIndex(perDir: [DirRecord], links: [UInt64: Shared], clones: [UInt64: Shared]) -> FolderIndex {
        let n = parent.count
        var own = [Int64](repeating: 0, count: n)
        var files = [Int32](repeating: 0, count: n)
        for r in perDir {
            own[Int(r.id)] += r.allocated
            files[Int(r.id)] += r.files
        }
        for s in links.values { own[Int(s.dir)] += s.allocated }
        for s in clones.values { own[Int(s.dir)] += s.allocated }
        var total = own
        var totalFiles = files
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
}

struct ChildFolder { var name: [UInt8]; var flags: UInt8 }

struct DirRecord { var id: Int32; var allocated: Int64; var files: Int32 }

/// A hard-linked inode or a set of pure clones: its size, and the lowest folder id that holds it.
struct Shared { var allocated: Int64; var logical: Int64; var privateBytes: Int64; var dir: Int32; var entries: Int }

final class Collector: @unchecked Sendable {
    private let lock = NSLock()
    private var workers: [Worker] = []
    func add(_ w: Worker) { lock.lock(); workers.append(w); lock.unlock() }

    struct Merged { var perDir: [DirRecord]; var links: [UInt64: Shared]; var clones: [UInt64: Shared]; var shared: [DirRecord]; var refusedPaths: [String] }

    func merge(into t: inout ScanTotals, maxRefused: Int) -> Merged {
        lock.lock(); defer { lock.unlock() }
        var perDir: [DirRecord] = []
        var links: [UInt64: Shared] = [:]
        var clones: [UInt64: Shared] = [:]
        var large: [UInt64: Shared] = [:]
        var refused: [String] = []
        for w in workers {
            let o = w.t
            t.files += o.files; t.folders += o.folders; t.symlinks += o.symlinks; t.other += o.other
            t.allocated += o.allocated; t.allocatedClonesSeparately += o.allocatedClonesSeparately
            t.logical += o.logical
            if let p = o.privateBytes { t.privateBytes = (t.privateBytes ?? 0) + p }
            t.hardLinkEntries += o.hardLinkEntries; t.cloneEntries += o.cloneEntries
            t.cloudOnlyFiles += o.cloudOnlyFiles; t.cloudOnlyFoldersSkipped += o.cloudOnlyFoldersSkipped
            t.mountPointsSkipped += o.mountPointsSkipped; t.firmlinksSkipped += o.firmlinksSkipped
            t.refused += o.refused; t.errors += o.errors
            t.purgeableFiles += o.purgeableFiles; t.purgeableAllocated += o.purgeableAllocated
            t.avoidedFolders += o.avoidedFolders
            perDir.append(contentsOf: w.perDir)
            for (k, v) in w.links { links[k] = combine(links[k], v) }
            for (k, v) in w.clones { clones[k] = combine(clones[k], v) }
            for (k, v) in w.large { large[k] = combine(large[k], v) }
            for p in w.refusedPaths where refused.count < maxRefused { refused.append(p) }
        }
        t.hardLinkInodes = links.count
        t.cloneGroups = clones.count
        for s in links.values {
            t.allocated += s.allocated; t.allocatedClonesSeparately += s.allocated; t.logical += s.logical
            if t.privateBytes != nil { t.privateBytes! += s.privateBytes }
        }
        for s in clones.values { t.allocated += s.allocated }
        let shared = Self.countShared(large)
        t.cloneGroups += large.count
        t.sharedLargeFiles = large.values.reduce(0) { $0 + $1.entries }
        let counted = shared.reduce(Int64(0)) { $0 + $1.allocated }
        t.allocated += counted
        t.sharedLargeBytesCountedOnce = large.values.reduce(Int64(0)) { $0 + $1.allocated } - counted
        return Merged(perDir: perDir, links: links, clones: clones, shared: shared, refusedPaths: refused.sorted())
    }

    /// Counts large files that may share blocks. Each data stream (clone id) is counted once. APFS does not say
    /// which files share blocks with which, so the private sizes add up and the shared part is counted once, as the
    /// largest shared part of any one file. With one family of copies this is exact. With several, the shared parts
    /// of the others are not named: the figure is a lower bound and never more than the disk holds, and what is not
    /// named stays in the remainder.
    /// Returns bytes per folder: each stream's private part in its own folder, the shared part in the folder of
    /// the file with the largest shared part.
    static func countShared(_ large: [UInt64: Shared]) -> [DirRecord] {
        var out: [DirRecord] = []
        var maxShared: Int64 = 0
        var sharedDir: Int32 = 0
        for m in large.values.sorted(by: { $0.dir < $1.dir }) {
            let priv = min(max(0, m.privateBytes), m.allocated)
            out.append(DirRecord(id: m.dir, allocated: priv, files: 0))
            let sh = m.allocated - priv
            if sh > maxShared { maxShared = sh; sharedDir = m.dir }
        }
        if maxShared > 0 { out.append(DirRecord(id: sharedDir, allocated: maxShared, files: 0)) }
        return out
    }

    private func combine(_ a: Shared?, _ b: Shared) -> Shared {
        guard var a = a else { return b }
        a.dir = min(a.dir, b.dir)
        a.entries += b.entries
        a.privateBytes = min(a.privateBytes, b.privateBytes)
        return a
    }
}

/// One thread's reader. Owns a buffer and its own partial totals.
final class Worker {
    let options: ScanOptions
    let queue: WalkQueue
    var attrs = attrlist()
    let bufSize = 128 * 1024
    let buf: UnsafeMutableRawPointer
    var t = ScanTotals()
    var perDir: [DirRecord] = []
    var links: [UInt64: Shared] = [:]
    var clones: [UInt64: Shared] = [:]
    /// Large files that may share blocks, by clone id, with their private size.
    var large: [UInt64: Shared] = [:]
    var refusedPaths: [String] = []
    private var children: [ChildFolder] = []

    let avoid: [String: Set<[UInt8]>]

    init(options: ScanOptions, queue: WalkQueue, avoid: [String: Set<[UInt8]>] = [:]) {
        self.options = options
        self.queue = queue
        self.avoid = avoid
        buf = UnsafeMutableRawPointer.allocate(byteCount: bufSize, alignment: 8)
        if options.privateSizes { t.privateBytes = 0 }
        // Order of fields in each record follows sys/attr.h and getattrlist(2): common, then folder, then file,
        // then the extended common group (asked for in forkattr with FSOPT_ATTR_CMN_EXTENDED).
        attrs.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attrs.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME)
            | attrgroup_t(ATTR_CMN_ERROR) | attrgroup_t(ATTR_CMN_DEVID) | attrgroup_t(ATTR_CMN_OBJTYPE)
            | attrgroup_t(ATTR_CMN_FLAGS) | attrgroup_t(ATTR_CMN_FILEID)
        attrs.dirattr = attrgroup_t(ATTR_DIR_MOUNTSTATUS)
        attrs.fileattr = attrgroup_t(ATTR_FILE_LINKCOUNT) | attrgroup_t(ATTR_FILE_ALLOCSIZE)
            | attrgroup_t(ATTR_FILE_DATALENGTH)
        attrs.forkattr = attrgroup_t(ATTR_CMNEXT_CLONEID) | attrgroup_t(ATTR_CMNEXT_EXT_FLAGS)
        if options.privateSizes { attrs.forkattr |= attrgroup_t(ATTR_CMNEXT_PRIVATESIZE) }
    }
    deinit { buf.deallocate() }

    func scan(_ item: QueueItem) {
        let dir = item.path, dev = item.dev, dirId = item.id
        children.removeAll(keepingCapacity: true)
        var rec = DirRecord(id: dirId, allocated: 0, files: 0)
        defer {
            perDir.append(rec)
            queue.push(parentId: dirId, parentPath: dir, dev: dev, children: children)
        }
        let fd = open(dir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 { noteFailure(errno, dir, dirId); return }
        defer { close(fd) }
        let options = UInt64(FSOPT_NOFOLLOW) | UInt64(FSOPT_ATTR_CMN_EXTENDED)
        let wantPrivate = self.options.privateSizes
        let sharedLimit = self.options.sharedFileThreshold
        let avoidHere = avoid.isEmpty ? nil : avoid[dir]
        let hooks = self.options.hooks
        while true {
            let n = getattrlistbulk(fd, &attrs, buf, bufSize, options)
            if n < 0 { noteFailure(errno, dir, dirId); return }
            if n == 0 { return }
            var p = UnsafeRawPointer(buf)
            for _ in 0..<n {
                let len = Int(p.load(as: UInt32.self))
                var q = p + 4
                let rCommon = q.loadUnaligned(as: UInt32.self)
                let rDir = q.loadUnaligned(fromByteOffset: 8, as: UInt32.self)
                let rFile = q.loadUnaligned(fromByteOffset: 12, as: UInt32.self)
                let rFork = q.loadUnaligned(fromByteOffset: 16, as: UInt32.self)
                q += 20
                var err: UInt32 = 0
                if rCommon & UInt32(ATTR_CMN_ERROR) != 0 { err = q.loadUnaligned(as: UInt32.self); q += 4 }
                let nameRef = q
                q += 8
                var devid: Int32 = dev
                if rCommon & UInt32(ATTR_CMN_DEVID) != 0 { devid = q.loadUnaligned(as: Int32.self); q += 4 }
                var objtype: UInt32 = 0
                if rCommon & UInt32(ATTR_CMN_OBJTYPE) != 0 { objtype = q.loadUnaligned(as: UInt32.self); q += 4 }
                var flags: UInt32 = 0
                if rCommon & UInt32(ATTR_CMN_FLAGS) != 0 { flags = q.loadUnaligned(as: UInt32.self); q += 4 }
                var fileid: UInt64 = 0
                if rCommon & UInt32(ATTR_CMN_FILEID) != 0 { fileid = q.loadUnaligned(as: UInt64.self); q += 8 }
                if err != 0 { t.errors += 1 }
                if objtype == VDIR.rawValue {
                    var mnt: UInt32 = 0
                    if rDir & UInt32(ATTR_DIR_MOUNTSTATUS) != 0 { mnt = q.loadUnaligned(as: UInt32.self); q += 4 }
                    t.folders += 1
                    let off = Int(nameRef.loadUnaligned(as: Int32.self))
                    let nlen = Int(nameRef.loadUnaligned(fromByteOffset: 4, as: UInt32.self))
                    let name = Array(UnsafeRawBufferPointer(start: nameRef + off, count: max(0, nlen - 1)))
                    var f: UInt8 = 0
                    var hookPath: String? = nil
                    if hooks.isMountPoint != nil || hooks.isCloudOnly != nil {
                        hookPath = dir + "/" + String(decoding: name, as: UTF8.self)
                    }
                    if mnt & UInt32(DIR_MNTSTATUS_MNTPOINT) != 0 || devid != dev
                        || (hookPath.map { hooks.isMountPoint?($0) ?? false } ?? false) {
                        t.mountPointsSkipped += 1; f = FolderFlags.mountPoint
                    } else if flags & sfDataless != 0 || (hookPath.map { hooks.isCloudOnly?($0) ?? false } ?? false) {
                        t.cloudOnlyFoldersSkipped += 1; f = FolderFlags.cloudOnly
                    } else if flags & sfFirmlink != 0 {
                        t.firmlinksSkipped += 1; f = FolderFlags.firmlink
                    } else if let a = avoidHere, a.contains(name) {
                        t.avoidedFolders += 1; f = FolderFlags.avoided
                    } else if err != 0 {
                        f = FolderFlags.error | FolderFlags.skipped  // not entered: its attributes cannot be trusted
                    }
                    children.append(ChildFolder(name: name, flags: f))
                } else if err == 0 || rFile != 0 {
                    var nlink: UInt32 = 1, alloc: Int64 = 0, logical: Int64 = 0
                    if rFile & UInt32(ATTR_FILE_LINKCOUNT) != 0 { nlink = q.loadUnaligned(as: UInt32.self); q += 4 }
                    if rFile & UInt32(ATTR_FILE_ALLOCSIZE) != 0 { alloc = q.loadUnaligned(as: Int64.self); q += 8 }
                    if rFile & UInt32(ATTR_FILE_DATALENGTH) != 0 { logical = q.loadUnaligned(as: Int64.self); q += 8 }
                    var priv: Int64 = 0, cloneid: UInt64 = 0, ext: UInt64 = 0
                    if rFork & UInt32(ATTR_CMNEXT_PRIVATESIZE) != 0 { priv = q.loadUnaligned(as: Int64.self); q += 8 }
                    if rFork & UInt32(ATTR_CMNEXT_CLONEID) != 0 { cloneid = q.loadUnaligned(as: UInt64.self); q += 8 }
                    if rFork & UInt32(ATTR_CMNEXT_EXT_FLAGS) != 0 { ext = q.loadUnaligned(as: UInt64.self); q += 8 }
                    if objtype == VREG.rawValue { t.files += 1 } else if objtype == VLNK.rawValue { t.symlinks += 1 } else { t.other += 1 }
                    rec.files += 1
                    if flags & sfDataless != 0 { t.cloudOnlyFiles += 1 }
                    if ext & UInt64(EF_IS_PURGEABLE) != 0 { t.purgeableFiles += 1; t.purgeableAllocated += alloc }
                    if nlink > 1 {
                        t.hardLinkEntries += 1
                        let s = Shared(allocated: alloc, logical: logical, privateBytes: priv, dir: dirId, entries: 1)
                        if let old = links[fileid] {
                            links[fileid] = Shared(allocated: old.allocated, logical: old.logical, privateBytes: old.privateBytes,
                                                   dir: min(old.dir, dirId), entries: old.entries + 1)
                        } else { links[fileid] = s }
                    } else if ext & UInt64(EF_MAY_SHARE_BLOCKS) != 0 && cloneid != 0 && objtype == VREG.rawValue {
                        // Pure clones share one clone id (getattrlist(2)). Count each data stream once.
                        t.cloneEntries += 1
                        t.allocatedClonesSeparately += alloc
                        t.logical += logical
                        if wantPrivate { t.privateBytes! += priv }
                        if let limit = sharedLimit, alloc >= limit {
                            // A partial copy has its own clone id and shares only some blocks. Its private size
                            // says how many are its own. If it cannot be read, the file counts in full.
                            let off = Int(nameRef.loadUnaligned(as: Int32.self))
                            let own = wantPrivate ? priv
                                : (PrivateSize.read(dirFd: fd, name: (nameRef + off).assumingMemoryBound(to: CChar.self)) ?? alloc)
                            if let old = large[cloneid] {
                                large[cloneid] = Shared(allocated: old.allocated, logical: old.logical, privateBytes: min(old.privateBytes, own),
                                                        dir: min(old.dir, dirId), entries: old.entries + 1)
                            } else {
                                large[cloneid] = Shared(allocated: alloc, logical: logical, privateBytes: own, dir: dirId, entries: 1)
                            }
                        } else if let old = clones[cloneid] {
                            clones[cloneid] = Shared(allocated: old.allocated, logical: old.logical, privateBytes: 0,
                                                     dir: min(old.dir, dirId), entries: old.entries + 1)
                        } else {
                            clones[cloneid] = Shared(allocated: alloc, logical: logical, privateBytes: 0, dir: dirId, entries: 1)
                        }
                    } else {
                        t.allocated += alloc
                        t.allocatedClonesSeparately += alloc
                        t.logical += logical
                        if wantPrivate { t.privateBytes! += priv }
                        rec.allocated += alloc
                    }
                }
                p += len
            }
        }
    }

    private func noteFailure(_ e: Int32, _ dir: String, _ id: Int32) {
        if e == EACCES || e == EPERM {
            t.refused += 1
            if refusedPaths.count < options.maxRefusedPaths { refusedPaths.append(dir) }
            queue.setFlag(id, FolderFlags.refused)
        } else {
            t.errors += 1
            queue.setFlag(id, FolderFlags.error)
        }
    }
}
