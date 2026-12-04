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
    /// Called on a worker thread at most every `progressInterval` seconds with the sizes found so far. Keep it
    /// short: hop to the main actor with the value and return.
    public var onProgress: (@Sendable (ScanProgress) -> Void)?
    public var progressInterval: Double = 0.1
    /// Folders whose subfolders each progress report names with their running size, as absolute paths.
    public var watch: [String] = []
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

/// Sizes found so far in a running scan. Hard links and clones are added only at the end, so these grow to the
/// final figures and never pass them by more than files changing during the scan.
public struct ScanProgress: Sendable {
    public struct Child: Sendable, Equatable {
        public var name: String
        public var allocated: Int64
        public var files: Int
        public var notRead: Bool
    }
    public struct Folder: Sendable {
        /// Index into `ScanOptions.watch`.
        public var watchIndex: Int
        public var allocated: Int64
        /// The subfolders found so far, in the order found.
        public var children: [Child]
    }
    public var seconds: Double
    public var entries: Int
    public var foldersRead: Int
    public var allocatedSoFar: Int64
    public var watched: [Folder]
    public var finished: Bool
}

public struct ScanResult: Sendable {
    public var root: String
    public var totals: ScanTotals
    public var refusedPaths: [String]
    public var index: FolderIndex?
    public var cancelled: Bool
    public var seconds: Double
    /// The per-folder state, for a later `Scanner.update` and for `IndexStore`. Nil when the index was not kept
    /// or the scan was cancelled.
    public var state: ScanState?
}

/// Walks a tree with getattrlistbulk(2) on a small pool of threads. Read-only. Never crosses a mount point,
/// never enters a firmlink or a cloud-only folder, never reads file contents.
public struct Scanner: Sendable {
    public var options: ScanOptions
    public init(options: ScanOptions = ScanOptions()) { self.options = options }

    public func scan(_ root: String, cancellation: ScanCancellation = ScanCancellation()) -> ScanResult {
        let t0 = monotonicSeconds()
        let eventId = currentEventId()
        let started = Date().timeIntervalSince1970
        var totals = ScanTotals()
        if options.privateSizes { totals.privateBytes = 0 }
        guard let st = lstatItem(root) else {
            totals.errors += 1
            if errno == EACCES || errno == EPERM { totals.refused += 1; totals.errors -= 1 }
            return ScanResult(root: root, totals: totals, refusedPaths: [], index: nil, cancelled: false,
                              seconds: monotonicSeconds() - t0, state: nil)
        }
        if st.st_mode & S_IFMT != S_IFDIR {
            countRootFile(root, st, &totals)
            return ScanResult(root: root, totals: totals, refusedPaths: [], index: nil, cancelled: false,
                              seconds: monotonicSeconds() - t0, state: nil)
        }
        var state = ScanState(root: root, device: st.st_dev, options: options)
        state.eventId = eventId
        state.scannedAt = started
        state.historyId = FileEvents.historyId(device: st.st_dev)
        if st.st_flags & sfDataless != 0 || options.hooks.isCloudOnly?(root) == true {
            state.flags[0] |= FolderFlags.cloudOnly
            return finish(state, cancelled: false, t0: t0)
        }
        let trie = PathTrie(root: root, avoid: options.avoid, watch: options.watch)
        let table = FolderTable(state: state, trie: trie, watchCount: options.watch.count, progress: options.onProgress,
                                interval: options.progressInterval)
        table.push(QueueItem(id: 0, path: root, dev: st.st_dev, trie: 0, oneLevel: false))
        run(table, cancellation)
        if let last = table.finalSnapshot() { options.onProgress?(last) }
        return finish(table.state, cancelled: cancellation.isCancelled, t0: t0)
    }

    /// Brings a state up to date after changes: each folder in `changed` is read again one level deep (its new
    /// subfolders are walked in full, the gone ones dropped), and each folder in `recursive` is walked again in
    /// full. A path not in the state is read through its nearest known parent. The result equals a full scan
    /// when the lists name every folder that changed.
    public func update(_ old: ScanState, changed: [String], recursive: [String] = [],
                       cancellation: ScanCancellation = ScanCancellation()) -> ScanResult {
        let t0 = monotonicSeconds()
        var state = old
        state.eventId = currentEventId()
        state.scannedAt = Date().timeIntervalSince1970
        let kids = state.childLists()
        var oneLevel = Set<Int32>(), full = Set<Int32>()
        // The nearest folder in the state that the scan entered. A change inside a folder the scan did not enter
        // (avoided, mount point, cloud-only, firmlink) is ignored: such a folder is never read here.
        func nearest(_ p: String) -> Int32? {
            var cur = p
            while true {
                if let id = state.id(of: cur, children: kids) {
                    var i = id
                    while i >= 0 { if state.flags[i] & FolderFlags.notEntered != 0 { return nil }; i = Int(state.parent[i]) }
                    return Int32(id)
                }
                if cur == state.root || !isSameOrUnder(cur, state.root) { return nil }
                cur = (cur as NSString).deletingLastPathComponent
            }
        }
        for p in recursive { if let id = nearest(p) { full.insert(id) } }
        for p in changed { if let id = nearest(p) { oneLevel.insert(id) } }
        // A folder walked in full makes the reads below it pointless.
        func underFull(_ id: Int32) -> Bool {
            var i = Int(state.parent[Int(id)])
            while i >= 0 { if full.contains(Int32(i)) { return true }; i = Int(state.parent[i]) }
            return false
        }
        full = full.filter { !underFull($0) }
        oneLevel = oneLevel.filter { !full.contains($0) && !underFull($0) }
        // A folder walked in full keeps its id; what was under it goes.
        for id in full {
            for c in kids[Int(id)] { state.flags[Int(c)] |= FolderFlags.removed; state.removedCount += 1 }
        }
        state.clearOwn(full.union(oneLevel))
        state.compact()
        // Ids changed: find the folders again.
        let fresh = state.childLists()
        let fullPaths = full.map { old.path(Int($0)) }, onePaths = oneLevel.map { old.path(Int($0)) }
        let fullIds = fullPaths.compactMap { state.id(of: $0, children: fresh).map(Int32.init) }
        let oneIds = onePaths.compactMap { state.id(of: $0, children: fresh).map(Int32.init) }

        let trie = PathTrie(root: state.root, avoid: options.avoid, watch: options.watch)
        let table = FolderTable(state: state, trie: trie, watchCount: options.watch.count, progress: options.onProgress,
                                interval: options.progressInterval)
        for id in oneIds {
            var m: [[UInt8]: Int32] = [:]
            for c in fresh[Int(id)] { m[state.nameBytes(Int(c))] = c }
            table.existingChildren[id] = m
        }
        for id in fullIds { table.push(QueueItem(id: id, path: state.path(Int(id)), dev: state.device,
                                                 trie: trieNode(trie, state, Int(id)), oneLevel: false)) }
        for id in oneIds { table.push(QueueItem(id: id, path: state.path(Int(id)), dev: state.device,
                                                trie: trieNode(trie, state, Int(id)), oneLevel: true)) }
        run(table, cancellation)
        var s = table.state
        s.compact()
        return finish(s, cancelled: cancellation.isCancelled, t0: t0)
    }

    private func trieNode(_ trie: PathTrie, _ state: ScanState, _ id: Int) -> Int32 {
        var chain: [Int] = []
        var i = id
        while i > 0 { chain.append(i); i = Int(state.parent[i]) }
        var node: Int32 = 0
        for c in chain.reversed() { node = trie.child(node, state.nameBytes(c)); if node < 0 { return -1 } }
        return node
    }

    private func run(_ table: FolderTable, _ cancellation: ScanCancellation) {
        let threads = max(1, options.threads)
        let group = DispatchGroup()
        let opts = options
        for _ in 0..<threads {
            group.enter()
            let th = Thread {
                let w = Worker(options: opts, table: table)
                while let item = table.pop() {
                    if cancellation.isCancelled { table.cancelAll(); table.drop(); break }
                    w.scan(item)
                }
                group.leave()
            }
            th.stackSize = 1 << 20
            // Measured: at utility QoS the walk took 1.9 times as long (docs/PERFORMANCE.md).
            th.qualityOfService = .userInitiated
            th.start()
        }
        group.wait()
    }

    private func finish(_ state: ScanState, cancelled: Bool, t0: Double) -> ScanResult {
        let (totals, perDir) = state.totals()
        let index = options.keepIndex ? state.makeIndex(perDirShared: perDir) : nil
        return ScanResult(root: state.root, totals: totals, refusedPaths: state.refusedPaths(limit: options.maxRefusedPaths),
                          index: index, cancelled: cancelled, seconds: monotonicSeconds() - t0,
                          state: options.keepIndex && !cancelled ? state : nil)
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

/// The file-system event id now. Taken before a scan, so changes during the scan are replayed later.
func currentEventId() -> UInt64 { FSEventsGetCurrentEventId() }

// MARK: internals

/// One thread's reader. Owns a buffer and reads one folder at a time into a `FolderRead`.
final class Worker {
    let options: ScanOptions
    let table: FolderTable
    var attrs = attrlist()
    let bufSize = 128 * 1024
    let buf: UnsafeMutableRawPointer
    private var r = FolderRead()

    init(options: ScanOptions, table: FolderTable) {
        self.options = options
        self.table = table
        buf = UnsafeMutableRawPointer.allocate(byteCount: bufSize, alignment: 8)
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
        r.reset()
        read(item)
        table.commit(item, r)
    }

    private func read(_ item: QueueItem) {
        let dir = item.path, dev = item.dev, dirId = item.id
        let fd = open(dir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 { noteFailure(errno); return }
        defer { close(fd) }
        let options = UInt64(FSOPT_NOFOLLOW) | UInt64(FSOPT_ATTR_CMN_EXTENDED)
        let wantPrivate = self.options.privateSizes
        let sharedLimit = self.options.sharedFileThreshold
        let trie = table.trie
        let trieHere = item.trie
        let hasTrieChildren = trieHere >= 0 && !trie.children[Int(trieHere)].isEmpty
        let hooks = self.options.hooks
        while true {
            let n = getattrlistbulk(fd, &attrs, buf, bufSize, options)
            if n < 0 { noteFailure(errno); return }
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
                if err != 0 { r.extra.entryErrors += 1 }
                if objtype == VDIR.rawValue {
                    var mnt: UInt32 = 0
                    if rDir & UInt32(ATTR_DIR_MOUNTSTATUS) != 0 { mnt = q.loadUnaligned(as: UInt32.self); q += 4 }
                    let off = Int(nameRef.loadUnaligned(as: Int32.self))
                    let nlen = max(0, Int(nameRef.loadUnaligned(fromByteOffset: 4, as: UInt32.self)) - 1)
                    let name = UnsafeRawBufferPointer(start: nameRef + off, count: nlen)
                    var childTrie: Int32 = -1
                    if hasTrieChildren { childTrie = trie.child(trieHere, Array(name)) }
                    var f: UInt8 = 0
                    var hookPath: String? = nil
                    if hooks.isMountPoint != nil || hooks.isCloudOnly != nil {
                        hookPath = dir + "/" + String(decoding: name, as: UTF8.self)
                    }
                    if mnt & UInt32(DIR_MNTSTATUS_MNTPOINT) != 0 || devid != dev
                        || (hookPath.map { hooks.isMountPoint?($0) ?? false } ?? false) {
                        f = FolderFlags.mountPoint
                    } else if flags & sfDataless != 0 || (hookPath.map { hooks.isCloudOnly?($0) ?? false } ?? false) {
                        f = FolderFlags.cloudOnly
                    } else if flags & sfFirmlink != 0 {
                        f = FolderFlags.firmlink
                    } else if childTrie >= 0 && trie.avoid[Int(childTrie)] {
                        f = FolderFlags.avoided
                    } else if err != 0 {
                        f = FolderFlags.error | FolderFlags.skipped  // not entered: its attributes cannot be trusted
                    }
                    r.childArena.append(contentsOf: name)
                    r.childEnds.append(r.childArena.count)
                    r.childFlags.append(f)
                    r.childTrie.append(childTrie)
                } else if err == 0 || rFile != 0 {
                    var nlink: UInt32 = 1, alloc: Int64 = 0, logical: Int64 = 0
                    if rFile & UInt32(ATTR_FILE_LINKCOUNT) != 0 { nlink = q.loadUnaligned(as: UInt32.self); q += 4 }
                    if rFile & UInt32(ATTR_FILE_ALLOCSIZE) != 0 { alloc = q.loadUnaligned(as: Int64.self); q += 8 }
                    if rFile & UInt32(ATTR_FILE_DATALENGTH) != 0 { logical = q.loadUnaligned(as: Int64.self); q += 8 }
                    var priv: Int64 = 0, cloneid: UInt64 = 0, ext: UInt64 = 0
                    if rFork & UInt32(ATTR_CMNEXT_PRIVATESIZE) != 0 { priv = q.loadUnaligned(as: Int64.self); q += 8 }
                    if rFork & UInt32(ATTR_CMNEXT_CLONEID) != 0 { cloneid = q.loadUnaligned(as: UInt64.self); q += 8 }
                    if rFork & UInt32(ATTR_CMNEXT_EXT_FLAGS) != 0 { ext = q.loadUnaligned(as: UInt64.self); q += 8 }
                    if objtype == VREG.rawValue { r.files += 1 } else if objtype == VLNK.rawValue { r.symlinks += 1 } else { r.extra.other += 1 }
                    if flags & sfDataless != 0 { r.extra.cloudOnlyFiles += 1 }
                    if ext & UInt64(EF_IS_PURGEABLE) != 0 { r.extra.purgeableFiles += 1; r.extra.purgeableAllocated += alloc }
                    if nlink > 1 {
                        r.shared.append(SharedEntry(dir: dirId, kind: .link, key: fileid, allocated: alloc, logical: logical, privateBytes: priv))
                    } else if ext & UInt64(EF_MAY_SHARE_BLOCKS) != 0 && cloneid != 0 && objtype == VREG.rawValue {
                        // Pure clones share one clone id (getattrlist(2)). Count each data stream once.
                        if let limit = sharedLimit, alloc >= limit {
                            // A partial copy has its own clone id and shares only some blocks. Its private size
                            // says how many are its own. If it cannot be read, the file counts in full.
                            let off = Int(nameRef.loadUnaligned(as: Int32.self))
                            let own = wantPrivate ? priv
                                : (PrivateSize.read(dirFd: fd, name: (nameRef + off).assumingMemoryBound(to: CChar.self)) ?? alloc)
                            r.shared.append(SharedEntry(dir: dirId, kind: .large, key: cloneid, allocated: alloc, logical: logical, privateBytes: own))
                        } else {
                            r.shared.append(SharedEntry(dir: dirId, kind: .clone, key: cloneid, allocated: alloc, logical: logical, privateBytes: priv))
                        }
                    } else {
                        r.ownAllocated += alloc
                        r.ownLogical += logical
                        if wantPrivate { r.extra.privateBytes += priv }
                    }
                }
                p += len
            }
        }
    }

    private func noteFailure(_ e: Int32) {
        r.failed = e == EACCES || e == EPERM ? FolderFlags.refused : FolderFlags.error
    }
}
