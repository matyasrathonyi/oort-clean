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
    /// Worker threads: `defaultThreads` unless set.
    public var threads: Int = ScanOptions.defaultThreads
    /// One thread per core of the fastest kind (`hw.perflevel0.physicalcpu`), at least 4 and at most 8.
    /// Measured on an M5 Pro (6 fastest cores, 12 more of the next kind), docs/PERFORMANCE.md: 6 threads walked
    /// 6 to 17 % faster than 4, while 7 or 8 were slower than 6 and 8 slower than 4. The walk is bound by locks in
    /// the kernel, and a thread on a slower core holds them longer. The bounds are not measured: 4 is what this
    /// scanner used before, 8 is dua's choice for macOS.
    public static let defaultThreads: Int = {
        var v: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let n = sysctlbyname("hw.perflevel0.physicalcpu", &v, &size, nil, 0) == 0 ? Int(v) : 0
        return min(8, max(4, n))
    }()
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
    /// Enter the packages Photos, Music and TV keep their libraries in (`ProtectedPlaces.libraryExtensions`). Off
    /// unless the app has Full Disk Access: macOS asks before an app reads the photo library.
    public var enterLibraries = false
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
    /// Read with `privateBytes`: allocated bytes of hard-linked files that keep a name outside what was scanned
    /// (fewer of their links were seen than their link count). Removing what was scanned frees none of them, so
    /// `privateBytes` counts them as 0. Nil when not read.
    public var privateHeldByOtherNames: Int64?
    /// Read with `privateBytes`: bytes local snapshots hold that removing what was scanned gives back once macOS
    /// removes those snapshots (`PrivateSize.heldBySnapshots`). Not in `privateBytes`. Nil when not read.
    public var privateHeldBySnapshots: Int64?
    /// Read with `privateBytes`: bytes a snapshot another app made holds, which removing what was scanned does not give
    /// back until that snapshot is removed (`PrivateSize.held`). Nil when not read.
    public var privateHeldByOtherSnapshots: Int64?
    public var hardLinkEntries = 0, hardLinkInodes = 0
    /// Hard-linked files with a name outside what was scanned (fewer of their names seen than their link count, or
    /// an unknown count). A write through that name changes the size here without a change inside.
    public var hardLinkInodesNamedOutside = 0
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

    /// `prior` is an earlier state of the same root; the private sizes of its large files are kept when the
    /// files did not change.
    public func scan(_ root: String, prior: ScanState? = nil, cancellation: ScanCancellation = ScanCancellation()) -> ScanResult {
        let t0 = monotonicSeconds()
        // The event id and the history id only matter for a state that is kept: two calls to the file events service
        // each, which a removal's check of every folder it moves would pay for nothing (2026-12-07).
        let eventId = options.keepIndex ? currentEventId() : 0
        let started = Date().timeIntervalSince1970
        var totals = ScanTotals()
        if options.privateSizes { totals.privateBytes = 0 }
        // A root inside an avoided place is not looked up at all: even a lookup inside it can make macOS ask.
        if options.avoid.contains(where: { isSameOrUnder(root, $0) })
            || (!options.enterLibraries && root.split(separator: "/").contains { ProtectedPlaces.isLibrary(name: $0) }) {
            totals.avoidedFolders = 1
            return ScanResult(root: root, totals: totals, refusedPaths: [], index: nil, cancelled: false,
                              seconds: monotonicSeconds() - t0, state: nil)
        }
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
        state.historyId = options.keepIndex ? FileEvents.historyId(device: st.st_dev) : nil
        if st.st_flags & sfDataless != 0 || options.hooks.isCloudOnly?(root) == true {
            state.flags[0] |= FolderFlags.cloudOnly
            return finish(state, cancelled: false, t0: t0)
        }
        let trie = PathTrie(root: root, avoid: options.avoid, watch: options.watch)
        let table = FolderTable(state: state, trie: trie, watchCount: options.watch.count, progress: options.onProgress,
                                interval: options.progressInterval)
        if let prior, prior.root == root { table.priorLarge = Self.largeCache(prior) }
        table.push(QueueItem(id: 0, dev: st.st_dev, trie: 0, oneLevel: false))
        run(table, cancellation)
        let last = table.finalSnapshot()
        var s = table.takeState()
        if let prior, prior.root == root { refreshLarge(&s, before: Self.largeKeys(prior)) }
        if let last { options.onProgress?(last) }
        return finish(s, cancelled: cancellation.isCancelled, t0: t0)
    }

    /// Brings a state up to date after changes: each folder in `changed` is read again one level deep (its new
    /// subfolders are walked in full, the gone ones dropped), and each folder in `recursive` is walked again in
    /// full. A path not in the state is read through its nearest known parent. The result equals a full scan
    /// when the lists name every folder that changed.
    /// `old` is taken over, not copied: pass a value nothing else holds (for example `saved.take()!`) and the
    /// update needs no second copy of the state in memory.
    public func update(_ old: consuming ScanState, changed: [String], recursive: [String] = [],
                       cancellation: ScanCancellation = ScanCancellation()) -> ScanResult {
        let t0 = monotonicSeconds()
        let priorCache = Self.largeCache(old), priorKeys = Self.largeKeys(old)
        var state = consume old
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
        let fullPaths = full.map { state.path(Int($0)) }, onePaths = oneLevel.map { state.path(Int($0)) }
        // A folder walked in full keeps its id; what was under it goes.
        for id in full {
            for c in kids[Int(id)] { state.flags[Int(c)] |= FolderFlags.removed; state.removedCount += 1 }
        }
        state.clearOwn(full.union(oneLevel))
        state.compact()
        // Sizes kept from before count as old, so `refreshLarge` reads them again if anything changed.
        for i in state.large.indices { state.large[i].fresh = false }
        // Ids changed: find the folders again.
        let fresh = state.childLists()
        let fullIds = fullPaths.compactMap { state.id(of: $0, children: fresh).map(Int32.init) }
        let oneIds = onePaths.compactMap { state.id(of: $0, children: fresh).map(Int32.init) }

        let trie = PathTrie(root: state.root, avoid: options.avoid, watch: options.watch)
        var existing: [Int32: [[UInt8]: Int32]] = [:]
        for id in oneIds {
            var m: [[UInt8]: Int32] = [:]
            for c in fresh[Int(id)] { m[state.nameBytes(Int(c))] = c }
            existing[id] = m
        }
        let items = fullIds.map { QueueItem(id: $0, dev: state.device, trie: trieNode(trie, state, Int($0)), oneLevel: false) }
            + oneIds.map { QueueItem(id: $0, dev: state.device, trie: trieNode(trie, state, Int($0)), oneLevel: true) }
        // The table takes the state over; nothing else holds it, so it is changed in place.
        var handed = ScanState(root: state.root, device: state.device, options: ScanOptions())
        swap(&handed, &state)
        let table = FolderTable(state: consume handed, trie: trie, watchCount: options.watch.count, progress: options.onProgress,
                                interval: options.progressInterval)
        table.existingChildren = existing
        table.priorLarge = priorCache
        for item in items { table.push(item) }
        run(table, cancellation)
        var s = table.takeState()
        s.compact()
        refreshLarge(&s, before: priorKeys)
        return finish(s, cancelled: cancellation.isCancelled, t0: t0)
    }

    static func largeCache(_ s: ScanState) -> [UInt64: (mtime: Int64, allocated: Int64, privateBytes: Int64)] {
        var out: [UInt64: (mtime: Int64, allocated: Int64, privateBytes: Int64)] = [:]
        for e in s.large where e.mtime >= 0 { out[e.fileId] = (e.mtime, e.allocated, e.privateBytes) }
        return out
    }

    struct LargeKey: Hashable { var id: UInt64; var mtime: Int64; var allocated: Int64 }

    static func largeKeys(_ s: ScanState) -> Set<LargeKey> {
        Set(s.large.map { LargeKey(id: $0.fileId, mtime: $0.mtime, allocated: $0.allocated) })
    }

    /// A large file's private size depends on the files it shares blocks with, which APFS does not name. When
    /// any large file appeared, went or changed since the earlier scan (`before`), the kept sizes are read again.
    private func refreshLarge(_ s: inout ScanState, before: Set<LargeKey>) {
        guard !options.privateSizes else { return }
        let now = Self.largeKeys(s)
        if before == now { return }
        let stale = s.large.indices.filter { !s.large[$0].fresh }
        if stale.isEmpty { return }
        let paths = stale.map { s.path(Int(s.large[$0].dir)) + "/" + String(decoding: s.large[$0].name, as: UTF8.self) }
        final class Out: @unchecked Sendable { var v: [Int64?] = [] }
        let out = Out(); out.v = [Int64?](repeating: nil, count: paths.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: paths.count) { i in
            let v = PrivateSize.read(paths[i])
            lock.lock(); out.v[i] = v; lock.unlock()
        }
        for (k, i) in stale.enumerated() {
            s.large[i].privateBytes = out.v[k] ?? s.large[i].allocated
            s.large[i].fresh = true
        }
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
                while let item = table.pop(&w.folder) {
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
        if options.privateSizes {
            let r = PrivateSize.reading(path)
            t.privateBytes = r?.frees ?? 0
            t.privateHeldBySnapshots = r?.heldBySnapshots ?? 0
            t.privateHeldByOtherSnapshots = r?.heldByOtherSnapshots ?? 0
            t.privateHeldByOtherNames = st.st_nlink > 1 && st.st_mode & S_IFMT == S_IFREG ? alloc : 0
        }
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
    /// The path of the folder being read. Filled by `FolderTable.pop`.
    var folder = FolderPath()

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

    /// The snapshots of the volume being read, listed once per worker and volume, in private-size mode only.
    private var snapshotStates: [Int32: SnapshotState] = [:]
    private func snapshots(_ dev: Int32) -> SnapshotState {
        if let s = snapshotStates[dev] { return s }
        let s = VolumeSnapshots.state(forPath: folder.string)
        snapshotStates[dev] = s
        return s
    }

    static func birthTime(_ fd: Int32, _ name: UnsafePointer<CChar>) -> Double? {
        var sb = stat()
        guard fstatat(fd, name, &sb, AT_SYMLINK_NOFOLLOW) == 0 else { return nil }
        return Double(sb.st_birthtimespec.tv_sec) + Double(sb.st_birthtimespec.tv_nsec) / 1e9
    }

    func scan(_ item: QueueItem) {
        r.reset()
        read(item)
        table.commit(item, r)
    }

    private func read(_ item: QueueItem) {
        let dev = item.dev, dirId = item.id
        if FolderOpens.isListening { FolderOpens.willOpen(folder.string) }
        let fd = folder.bytes.withUnsafeBufferPointer { open($0.baseAddress!, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) }
        if fd < 0 { noteFailure(errno); return }
        defer { close(fd) }
        let options = UInt64(FSOPT_NOFOLLOW) | UInt64(FSOPT_ATTR_CMN_EXTENDED)
        let wantPrivate = self.options.privateSizes
        let sharedLimit = self.options.sharedFileThreshold
        let trie = table.trie
        let trieHere = item.trie
        let hasTrieChildren = trieHere >= 0 && !trie.children[Int(trieHere)].isEmpty
        let hooks = self.options.hooks
        let dir = hooks.isMountPoint != nil || hooks.isCloudOnly != nil ? folder.string : ""
        let skipLibraries = !self.options.enterLibraries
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
                    } else if skipLibraries && Worker.isLibrary(name) {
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
                        r.shared.append(SharedEntry(dir: dirId, kind: .link, links: UInt16(clamping: nlink), key: fileid, allocated: alloc, logical: logical, privateBytes: priv))
                    } else if ext & UInt64(EF_MAY_SHARE_BLOCKS) != 0 && cloneid != 0 && objtype == VREG.rawValue {
                        // Pure clones share one clone id (getattrlist(2)). Count each data stream once.
                        if let limit = sharedLimit, alloc >= limit {
                            // A partial copy has its own clone id and shares only some blocks. Its private size
                            // says how many are its own. If it cannot be read, the file counts in full.
                            // Reading it is slow for a big sparse file (0.6 to 1.7 s for a 90 GB virtual machine
                            // disk, measured), so an unchanged file keeps the size an earlier scan read.
                            let off = Int(nameRef.loadUnaligned(as: Int32.self))
                            let cname = (nameRef + off).assumingMemoryBound(to: CChar.self)
                            var sb = stat()
                            let mt: Int64 = fstatat(fd, cname, &sb, AT_SYMLINK_NOFOLLOW) == 0
                                ? Int64(sb.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(sb.st_mtimespec.tv_nsec) : -1
                            var own = priv, fresh = true
                            if !wantPrivate {
                                if mt >= 0, let c = table.priorLarge[fileid], c.mtime == mt, c.allocated == alloc {
                                    own = c.privateBytes; fresh = false
                                } else {
                                    own = PrivateSize.read(dirFd: fd, name: cname) ?? alloc
                                }
                            }
                            let nlen = max(0, Int(nameRef.loadUnaligned(fromByteOffset: 4, as: UInt32.self)) - 1)
                            r.large.append(LargeFile(dir: dirId, key: cloneid, allocated: alloc, logical: logical,
                                                     privateBytes: own, fileId: fileid, mtime: mt,
                                                     name: Array(UnsafeRawBufferPointer(start: nameRef + off, count: nlen)), fresh: fresh))
                        } else {
                            r.shared.append(SharedEntry(dir: dirId, kind: .clone, key: cloneid, allocated: alloc, logical: logical, privateBytes: priv))
                        }
                    } else {
                        r.ownAllocated += alloc
                        r.ownLogical += logical
                        if wantPrivate {
                            if alloc > priv {
                                // A resource fork or compressed storage, which the private size leaves out.
                                let off = Int(nameRef.loadUnaligned(as: Int32.self))
                                let cname = (nameRef + off).assumingMemoryBound(to: CChar.self)
                                // The birth time is read once, and only for a file that frees less than it takes.
                                let born = Worker.birthTime(fd, cname), snaps = snapshots(dev)
                                let mayShare = ext & UInt64(EF_MAY_SHARE_BLOCKS) != 0
                                let f = PrivateSize.frees(privateBytes: priv, allocated: alloc, links: nlink,
                                                          mayShare: mayShare, born: born, snapshots: snaps)
                                r.extra.privateBytes += f
                                let h = PrivateSize.held(frees: f, allocated: alloc, links: nlink, mayShare: mayShare, born: born, snapshots: snaps)
                                r.extra.heldBySnapshots += h.later
                                r.extra.heldByOtherSnapshots += h.byOtherApp
                            } else {
                                r.extra.privateBytes += priv
                            }
                        }
                    }
                }
                p += len
            }
        }
    }

    /// True when a folder name ends in a library extension. Reads the bytes only when the name has a dot.
    static func isLibrary(_ name: UnsafeRawBufferPointer) -> Bool {
        guard let dot = name.lastIndex(of: 0x2E), dot > 0, name.count - dot <= 16 else { return false }
        return ProtectedPlaces.isLibrary(name: String(decoding: name, as: UTF8.self))
    }

    private func noteFailure(_ e: Int32) {
        r.failed = e == EACCES || e == EPERM ? FolderFlags.refused : FolderFlags.error
    }
}

