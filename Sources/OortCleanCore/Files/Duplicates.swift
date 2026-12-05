// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Duplicate files inside the folders a person chose in Files. Read-only. It works on the Files read
// (`FilesIndex`), so it never leaves the chosen folders, never enters a protected place the person did not choose, a
// cloud folder or a mount point, and never sees a cloud-only file. On top of that it skips everything inside a
// package (an app, a photo library, an Xcode project are one thing each), and every place on the deny list.
//
// Fast and exact: files are grouped by size; files under `minSize` are left out; files of one size are compared by
// a hash of their first and last blocks; only the survivors are hashed whole. A hard-linked file is never listed by
// the Files read, and one file reached twice (two chosen folders that overlap) is one file. Copies that are APFS
// clones of each other share their blocks: the gain is each copy's private size, never its full size.

import CryptoKit
import Darwin
import Foundation

/// One copy of a duplicated file.
public struct DuplicateCopy: Codable, Sendable, Equatable {
    /// The path, as data.
    public var path: String
    public var identity: ItemIdentity
    public var allocated: Int64
    /// What removing this copy alone gives back: its APFS private size. Nil when it could not be read.
    public var privateBytes: Int64?
    /// When the copy was made (its birth time), and last changed.
    public var created: Date
    public var modified: Date
    /// True when most of its blocks are shared with a clone, so removing it frees little.
    public var sharesSpace: Bool
    /// What removing this copy gives back once macOS removes the local snapshots that hold it, beyond `frees`
    /// (`PrivateSize.Reading.heldBySnapshots`). Nil or 0: none known.
    public var heldBySnapshots: Int64?
    /// What a snapshot another app made holds of this copy (`PrivateSize.Reading.heldByOtherSnapshots`). Nil or 0: none
    /// known.
    public var heldByOtherSnapshots: Int64?
    /// The volume's snapshots when the copy was read (`PrivateSize.Reading.snapshots`).
    public var snapshotsSeen: SnapshotState?

    public init(path: String, identity: ItemIdentity, allocated: Int64, privateBytes: Int64?, created: Date, modified: Date,
                sharesSpace: Bool, heldBySnapshots: Int64? = nil, heldByOtherSnapshots: Int64? = nil, snapshotsSeen: SnapshotState? = nil) {
        self.path = path; self.identity = identity; self.allocated = allocated; self.privateBytes = privateBytes
        self.created = created; self.modified = modified; self.sharesSpace = sharesSpace; self.heldBySnapshots = heldBySnapshots
        self.heldByOtherSnapshots = heldByOtherSnapshots; self.snapshotsSeen = snapshotsSeen
    }

    /// What removing this copy gives back at once: the private size where it was read, else the allocated size.
    public var frees: Int64 { privateBytes ?? allocated }

    /// What removing this copy gives back once macOS removes its snapshots: `frees` plus `heldBySnapshots`.
    public var upTo: Int64 { frees + max(0, heldBySnapshots ?? 0) }
}

/// Files with the same contents. `copies[0]` is the one kept by default.
public struct DuplicateGroup: Codable, Sendable, Equatable, Identifiable {
    /// Made from the size and the contents' hash: the same in every read while the contents stay.
    public var id: String
    /// Logical bytes of one copy.
    public var size: Int64
    /// The copy kept by default first: the one outside Downloads, then the oldest.
    public var copies: [DuplicateCopy]
    /// True when every copy but the kept one shares most of its blocks: removing them frees little.
    public var sharesSpace: Bool

    public init(id: String, size: Int64, copies: [DuplicateCopy], sharesSpace: Bool) {
        self.id = id; self.size = size; self.copies = copies; self.sharesSpace = sharesSpace
    }

    /// The path of the copy kept by default, as data.
    public var keepsByDefault: String { copies[0].path }
    /// What removing every copy but the kept one gives back, read as private sizes.
    public var gain: Int64 { copies.dropFirst().reduce(0) { $0 + $1.frees } }
}

/// The result of a search for duplicates.
public struct DuplicateReport: Codable, Sendable, Equatable {
    public struct Skipped: Codable, Sendable, Equatable {
        /// Files inside a package (an app, a library, a project).
        public var inPackages = 0
        /// Files on the deny list, or inside a library of Photos, Music or TV.
        public var denied = 0
        /// Files that could not be opened, or changed while they were read.
        public var unreadable = 0
        public init() {}
    }
    /// The chosen folders, as data.
    public var roots: [String]
    public var minSize: Int64
    /// Largest gain first.
    public var groups: [DuplicateGroup]
    /// Files of one size with another file, compared by their contents.
    public var compared: Int
    /// Bytes read to compare them.
    public var bytesRead: Int64
    public var skipped: Skipped
    public var cancelled: Bool
    public var seconds: Double

    public init(roots: [String], minSize: Int64, groups: [DuplicateGroup], compared: Int, bytesRead: Int64, skipped: Skipped,
                cancelled: Bool, seconds: Double) {
        self.roots = roots; self.minSize = minSize; self.groups = groups; self.compared = compared; self.bytesRead = bytesRead
        self.skipped = skipped; self.cancelled = cancelled; self.seconds = seconds
    }

    /// What removing every copy but the kept one, in every group, gives back.
    public var gain: Int64 { groups.reduce(0) { $0 + $1.gain } }
}

/// Finds duplicate files in a Files read. Reads file contents only of local files of the chosen folders.
public struct DuplicateFinder: Sendable {
    /// Files smaller than this are not compared.
    public static let defaultMinSize: Int64 = 1 << 20
    /// The first and the last this many bytes are compared before a whole file is.
    public static let edgeBytes = 64 * 1024
    /// The buffer one thread reads a whole file with.
    static let chunkBytes = 1 << 20
    /// Folder extensions that are one thing each, whether or not Launch Services knows them on this Mac.
    public static let packageExtensions: Set<String> = [
        "app", "appex", "bundle", "framework", "plugin", "kext", "xpc", "qlgenerator", "mdimporter", "prefpane", "saver",
        "xcodeproj", "xcworkspace", "xcarchive", "playground", "xcassets", "photoslibrary", "photolibrary", "musiclibrary",
        "tvlibrary", "aplibrary", "imovielibrary", "fcpbundle", "logicx", "band", "rtfd", "pages", "numbers", "key",
        "sparsebundle", "pkg", "mpkg", "lproj", "docset", "scptd", "workflow", "utm", "pvm", "vmwarevm",
    ]

    public var home: String
    public var denyList: DenyList?
    public var minSize: Int64 = DuplicateFinder.defaultMinSize
    public var threads = 4
    /// What removing a file gives back, at once and once macOS removes its snapshots. Injected so a test can stand
    /// for clones and snapshots on a file system that has none.
    public var reading: @Sendable (String) -> PrivateSize.Reading? = { PrivateSize.reading($0) }
    /// True when a folder is a package. The extension list is always checked first.
    public var isPackage: @Sendable (String) -> Bool = { p in
        (try? URL(fileURLWithPath: p).resourceValues(forKeys: [.isPackageKey]).isPackage) ?? false
    }

    public init(home: String, denyList: DenyList?) { self.home = home; self.denyList = denyList }

    public func find(in idx: FilesIndex, cancellation: ScanCancellation = ScanCancellation()) -> DuplicateReport {
        let t0 = monotonicSeconds()
        var skipped = DuplicateReport.Skipped()
        // 1. Same size. One file reached twice is one file.
        var bySize: [Int64: [Int]] = [:]
        var seen = Set<FileKey>()
        for (i, f) in idx.files.enumerated() where f.size >= minSize && f.links == 1 {
            guard seen.insert(FileKey(device: f.device, inode: f.inode)).inserted else { continue }
            bySize[f.size, default: []].append(i)
        }
        bySize = bySize.filter { $0.value.count > 1 }
        // 2. Never inside a package, on the deny list, or inside a library of Photos, Music or TV.
        var inPackage: [Int32: Bool] = [:]
        func folderInPackage(_ fo: Int32) -> Bool {
            if let v = inPackage[fo] { return v }
            let folder = idx.folders[Int(fo)]
            let up = folder.parent >= 0 ? folderInPackage(folder.parent) : false
            let v = up || isPackageFolder(idx.path(folder: Int(fo)))
            inPackage[fo] = v
            return v
        }
        var candidates: [Candidate] = []
        for (_, list) in bySize {
            var kept: [Candidate] = []
            for i in list {
                let f = idx.files[i]
                if folderInPackage(f.folder) { skipped.inPackages += 1; continue }
                let p = idx.path(file: i)
                if p.split(separator: "/").contains(where: { ProtectedPlaces.isLibrary(name: $0) })
                    || CloudPlaces.containsCloudComponent(p)
                    || denyList?.denial(for: p, home: home, allowing: .ownFiles) != nil {
                    skipped.denied += 1; continue
                }
                kept.append(Candidate(path: p, record: f))
            }
            if kept.count > 1 { candidates += kept }
        }
        let compared = candidates.count
        var bytesRead: Int64 = 0
        func finish(_ groups: [DuplicateGroup], cancelled: Bool) -> DuplicateReport {
            DuplicateReport(roots: idx.roots, minSize: minSize, groups: groups, compared: compared, bytesRead: bytesRead,
                            skipped: skipped, cancelled: cancelled, seconds: monotonicSeconds() - t0)
        }
        // 3. The first and last blocks.
        let edges = hashAll(candidates, whole: false, cancellation: cancellation)
        bytesRead += edges.bytes
        if cancellation.isCancelled { return finish([], cancelled: true) }
        var survivors: [(Candidate, Data)] = []
        var byEdge: [Data: [Int]] = [:]
        for (i, h) in edges.hashes.enumerated() {
            guard let h else { skipped.unreadable += 1; continue }
            byEdge[sizeKey(candidates[i].record.size) + h, default: []].append(i)
        }
        // 4. The whole file, only for the survivors. A file no larger than its two edges was read whole already.
        var needWhole: [Candidate] = []
        for (_, list) in byEdge where list.count > 1 {
            for i in list {
                if candidates[i].record.size <= Int64(2 * Self.edgeBytes) {
                    survivors.append((candidates[i], edges.hashes[i]!))
                } else {
                    needWhole.append(candidates[i])
                }
            }
        }
        let wholes = hashAll(needWhole, whole: true, cancellation: cancellation)
        bytesRead += wholes.bytes
        if cancellation.isCancelled { return finish([], cancelled: true) }
        for (i, h) in wholes.hashes.enumerated() {
            guard let h else { skipped.unreadable += 1; continue }
            survivors.append((needWhole[i], h))
        }
        var byContent: [Data: [Candidate]] = [:]
        for (c, h) in survivors { byContent[sizeKey(c.record.size) + h, default: []].append(c) }
        // 5. Groups, with the copy kept by default first and the true gain of each copy.
        var groups: [DuplicateGroup] = []
        for (key, list) in byContent where list.count > 1 {
            let copies = list.map { c -> DuplicateCopy in
                let r = reading(c.path)
                let priv = r?.frees
                var created = c.record.modifiedDate
                if let st = lstatItem(c.path) {
                    created = Date(timeIntervalSince1970: Double(st.st_birthtimespec.tv_sec) + Double(st.st_birthtimespec.tv_nsec) / 1e9)
                }
                // A clone shares its space; a copy a snapshot holds does not (its own line says which snapshot).
                let shares = r.map { $0.upTo + $0.heldByOtherSnapshots < c.record.allocated / 2 } ?? false
                return DuplicateCopy(path: c.path, identity: c.record.identity, allocated: c.record.allocated, privateBytes: priv,
                                     created: created, modified: c.record.modifiedDate, sharesSpace: shares,
                                     heldBySnapshots: r.flatMap { $0.heldBySnapshots > 0 ? $0.heldBySnapshots : nil },
                                     heldByOtherSnapshots: r.flatMap { $0.heldByOtherSnapshots > 0 ? $0.heldByOtherSnapshots : nil },
                                     snapshotsSeen: r?.snapshots)
            }
            let ordered = Self.keeperOrder(copies, home: home)
            let hex = key.dropFirst(8).prefix(12).map { String(format: "%02x", $0) }.joined()
            groups.append(DuplicateGroup(id: "\(list[0].record.size)-\(hex)", size: list[0].record.size, copies: ordered,
                                         sharesSpace: ordered.dropFirst().allSatisfy(\.sharesSpace)))
        }
        groups.sort { ($0.gain, $0.size, $0.id) > ($1.gain, $1.size, $1.id) }
        return finish(groups, cancelled: false)
    }

    /// The copy kept by default first: a copy outside Downloads before one in it, then the oldest by birth time, then
    /// by last change, then by path.
    public static func keeperOrder(_ copies: [DuplicateCopy], home: String) -> [DuplicateCopy] {
        let downloads = home + "/Downloads"
        return copies.sorted { a, b in
            let da = isSameOrUnder(a.path, downloads), db = isSameOrUnder(b.path, downloads)
            if da != db { return !da }
            if a.created != b.created { return a.created < b.created }
            if a.modified != b.modified { return a.modified < b.modified }
            return a.path < b.path
        }
    }

    func isPackageFolder(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        if let dot = name.lastIndex(of: "."), dot != name.startIndex,
           Self.packageExtensions.contains(name[name.index(after: dot)...].lowercased()) { return true }
        return isPackage(path)
    }

    struct FileKey: Hashable { var device: Int32; var inode: UInt64 }
    struct Candidate { var path: String; var record: FileRecord }

    func sizeKey(_ s: Int64) -> Data { withUnsafeBytes(of: s.littleEndian) { Data($0) } }

    /// Hashes each candidate on a few threads, one buffer each. Nil for a file that could not be read, or that is not
    /// the file the Files read saw.
    func hashAll(_ list: [Candidate], whole: Bool, cancellation: ScanCancellation) -> (hashes: [Data?], bytes: Int64) {
        guard !list.isEmpty else { return ([], 0) }
        final class Out: @unchecked Sendable {
            var hashes: [Data?]; var bytes: Int64 = 0; let lock = NSLock()
            init(_ n: Int) { hashes = Array(repeating: nil, count: n) }
        }
        let out = Out(list.count)
        let workers = max(1, min(threads, list.count))
        DispatchQueue.concurrentPerform(iterations: workers) { w in
            let buf = UnsafeMutableRawPointer.allocate(byteCount: Self.chunkBytes, alignment: 16)
            defer { buf.deallocate() }
            var i = w
            while i < list.count {
                if cancellation.isCancelled { return }
                let r = Self.hash(list[i].path, expect: list[i].record.identity, whole: whole, buffer: buf, cancellation: cancellation)
                out.lock.lock(); out.hashes[i] = r?.0; out.bytes += r?.1 ?? 0; out.lock.unlock()
                i += workers
            }
        }
        return (out.hashes, out.bytes)
    }

    /// The hash of a file's first and last `edgeBytes`, or of all of it, with the bytes read, followed in both cases
    /// by its whole resource fork. Nil when it cannot be opened without following a link, is not a regular local
    /// file, is not the file `expect` names, or its resource fork cannot be read.
    ///
    /// What counts as a file's contents (decided 2026-12-05): its data and its resource fork. Two files whose data is
    /// the same but whose resource forks differ are not copies. Other extended attributes (Finder tags, the
    /// quarantine flag, where it was downloaded from, Spotlight's notes) describe a file, not its contents; copies may
    /// differ in them, and the copy that stays keeps its own.
    static func hash(_ path: String, expect: ItemIdentity, whole: Bool, buffer: UnsafeMutableRawPointer,
                     cancellation: ScanCancellation) -> (Data, Int64)? {
        guard let fd = openSame(path, expect: expect) else { return nil }
        defer { close(fd) }
        var h = SHA256()
        var read: Int64 = 0
        let size = expect.size
        if whole {
            while true {
                if cancellation.isCancelled { return nil }
                let n = Darwin.read(fd, buffer, chunkBytes)
                if n < 0 { return nil }
                if n == 0 { break }
                h.update(bufferPointer: UnsafeRawBufferPointer(start: buffer, count: n))
                read += Int64(n)
            }
            guard read == size else { return nil }
        } else {
            for (offset, count) in edgeRanges(size) {
                guard let n = preadAll(fd, buffer, count, offset), n == count else { return nil }
                h.update(bufferPointer: UnsafeRawBufferPointer(start: buffer, count: n))
                read += Int64(n)
            }
        }
        guard let fork = hashResourceFork(fd, into: &h, buffer: buffer, cancellation: cancellation) else { return nil }
        return (Data(h.finalize()), read + fork)
    }

    static let resourceFork = "com.apple.ResourceFork"

    /// Adds a marker, the resource fork's length and its bytes to `h`. Returns the bytes read, or nil when it cannot
    /// be read whole. A file with no resource fork adds the marker and a length of zero.
    static func hashResourceFork(_ fd: Int32, into h: inout SHA256, buffer: UnsafeMutableRawPointer, cancellation: ScanCancellation) -> Int64? {
        let len = fgetxattr(fd, resourceFork, nil, 0, 0, 0)
        var total: Int64 = 0
        if len < 0 {
            guard errno == ENOATTR else { return nil }
        } else {
            total = Int64(len)
        }
        withUnsafeBytes(of: total.littleEndian) { h.update(data: Data("rsrc".utf8) + Data($0)) }
        var pos: Int64 = 0
        while pos < total {
            if cancellation.isCancelled { return nil }
            let want = Int(min(Int64(chunkBytes), total - pos))
            let n = fgetxattr(fd, resourceFork, buffer, want, UInt32(pos), 0)
            guard n > 0 else { return nil }
            h.update(bufferPointer: UnsafeRawBufferPointer(start: buffer, count: n))
            pos += Int64(n)
        }
        return total
    }

    /// The first and last blocks of a file of `size` bytes, without overlap.
    static func edgeRanges(_ size: Int64) -> [(Int64, Int)] {
        let e = Int64(edgeBytes)
        if size <= 2 * e { return [(0, Int(size))] }
        return [(0, edgeBytes), (size - e, edgeBytes)]
    }

    static func preadAll(_ fd: Int32, _ buf: UnsafeMutableRawPointer, _ count: Int, _ offset: Int64) -> Int? {
        var got = 0
        while got < count {
            let n = pread(fd, buf + got, count - got, offset + Int64(got))
            if n < 0 { return nil }
            if n == 0 { break }
            got += n
        }
        return got
    }

    /// Opens a file for reading only when it is the regular, local, unlinked file `expect` names. Never follows a
    /// symlink, never opens a cloud-only file, and asks the system not to keep what it reads in its cache.
    static func openSame(_ path: String, expect: ItemIdentity) -> Int32? {
        guard let st = lstatItem(path), st.st_mode & S_IFMT == S_IFREG, st.st_flags & sfDataless == 0,
              ItemIdentity(st) == expect else { return nil }
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        var fst = stat()
        guard fstat(fd, &fst) == 0, fst.st_mode & S_IFMT == S_IFREG, fst.st_flags & sfDataless == 0,
              ItemIdentity(fst) == expect else { close(fd); return nil }
        _ = fcntl(fd, F_NOCACHE, 1)
        return fd
    }

    /// True when two files are the files named and have the same contents, compared whole.
    public static func sameContents(_ a: String, _ ia: ItemIdentity, _ b: String, _ ib: ItemIdentity) -> Bool {
        guard !(ia.device == ib.device && ia.inode == ib.inode) else { return false }
        return compareContents(a, ia, b, ib) == true
    }

    /// Whether two files have the same contents, compared whole: nil when one of them cannot be read, or is not the
    /// file named. Callers that must fail closed treat nil as "the same".
    public static func compareContents(_ a: String, _ ia: ItemIdentity, _ b: String, _ ib: ItemIdentity) -> Bool? {
        guard ia.size == ib.size else { return false }
        let buf = UnsafeMutableRawPointer.allocate(byteCount: chunkBytes, alignment: 16)
        defer { buf.deallocate() }
        let c = ScanCancellation()
        guard let ha = hash(a, expect: ia, whole: true, buffer: buf, cancellation: c),
              let hb = hash(b, expect: ib, whole: true, buffer: buf, cancellation: c) else { return nil }
        return ha.0 == hb.0
    }

    /// True when two files are the files the plan names and their sizes, first and last blocks are the same. The
    /// removal engine asks this again before it moves a copy whose kept copy is named.
    public static func sameEdges(_ a: String, _ ia: ItemIdentity, _ b: String, _ ib: ItemIdentity) -> Bool {
        guard ia.size == ib.size else { return false }
        let buf = UnsafeMutableRawPointer.allocate(byteCount: chunkBytes, alignment: 16)
        defer { buf.deallocate() }
        let c = ScanCancellation()
        guard let ha = hash(a, expect: ia, whole: false, buffer: buf, cancellation: c),
              let hb = hash(b, expect: ib, whole: false, buffer: buf, cancellation: c) else { return false }
        return ha.0 == hb.0
    }
}
