// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The read of the folders of the person's own files (the Overview's Largest, Old and Duplicates): every folder, and every file at least `minListed` bytes with
// its size, kind and identity. Read-only. It never leaves the folders it is given, never enters a protected place the
// person did not choose, a library package, a cloud folder or a mount point, and never reads a file's contents.

import CoreServices
import Darwin
import Foundation

/// What a file is, told by its name's extension. Only for a quiet cue in the list and the Map.
public enum FileKind: UInt8, CaseIterable, Sendable, Codable {
    case movie, picture, audio, archive, diskImage, document, other

    static let byExtension: [String: FileKind] = {
        var m: [String: FileKind] = [:]
        for e in ["mov", "mp4", "m4v", "mkv", "avi", "wmv", "mpg", "mpeg", "webm", "mts", "m2ts", "braw", "r3d", "prores"] { m[e] = .movie }
        for e in ["jpg", "jpeg", "png", "heic", "heif", "gif", "tif", "tiff", "raw", "dng", "cr2", "cr3", "nef", "arw", "orf", "rw2", "psd", "psb", "webp", "bmp"] { m[e] = .picture }
        for e in ["mp3", "m4a", "aac", "wav", "aif", "aiff", "flac", "alac", "ogg", "caf", "logicx"] { m[e] = .audio }
        for e in ["zip", "tar", "gz", "tgz", "bz2", "xz", "zst", "7z", "rar", "lz4", "cpio", "xar", "sit", "sitx"] { m[e] = .archive }
        for e in ["dmg", "iso", "img", "sparseimage", "sparsebundle", "vmdk", "vdi", "qcow2", "vhd", "vhdx", "ipsw", "xip", "pkg", "utm"] { m[e] = .diskImage }
        for e in ["pdf", "doc", "docx", "pages", "key", "keynote", "numbers", "xls", "xlsx", "ppt", "pptx", "txt", "rtf", "md", "csv", "epub", "sketch", "fig", "ai", "indd"] { m[e] = .document }
        return m
    }()

    public static func of(name: String) -> FileKind {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return .other }
        return byExtension[name[name.index(after: dot)...].lowercased()] ?? .other
    }
}

/// One file of the read. Its identity is what the removal engine checks again before it moves the file.
public struct FileRecord: Sendable, Equatable {
    /// Index into `FilesIndex.folders`.
    public var folder: Int32
    public var name: String
    public var allocated: Int64
    public var size: Int64
    /// The last change, in nanoseconds since 1970.
    public var modified: Int64
    public var device: Int32
    public var inode: UInt64
    public var links: UInt32
    public var kind: FileKind

    public init(folder: Int32, name: String, allocated: Int64, size: Int64, modified: Int64, device: Int32, inode: UInt64,
                links: UInt32, kind: FileKind) {
        self.folder = folder; self.name = name; self.allocated = allocated; self.size = size; self.modified = modified
        self.device = device; self.inode = inode; self.links = links; self.kind = kind
    }

    public var identity: ItemIdentity {
        ItemIdentity(device: device, inode: inode, type: .file, size: size, mtimeNanos: modified)
    }
    public var modifiedDate: Date { Date(timeIntervalSince1970: Double(modified) / 1e9) }
}

/// Why a folder was not entered.
public enum NotEntered: UInt8, Sendable {
    case entered = 0
    /// macOS asks before an app reads it, and the person did not choose it, or it is a library of Photos, Music or TV.
    case protected = 1
    /// iCloud Drive, a File Provider folder, or a folder whose contents are not on this Mac.
    case cloud = 2
    /// The read was refused.
    case refused = 3
    /// Another volume, or a firmlink.
    case otherVolume = 4
}

public struct FilesIndex: Sendable {
    public struct Folder: Sendable, Equatable {
        /// The full path for a root, the name otherwise.
        public var name: String
        public var parent: Int32
        /// Bytes of the files directly in it that are not listed (smaller than `minListed`, hard links, cloud-only).
        public var looseBytes: Int64
        public var looseFiles: Int32
        public var notEntered: NotEntered

        public init(name: String, parent: Int32, looseBytes: Int64, looseFiles: Int32, notEntered: NotEntered) {
            self.name = name; self.parent = parent; self.looseBytes = looseBytes; self.looseFiles = looseFiles; self.notEntered = notEntered
        }
    }

    /// The folders that were read: folder `i` for `i < roots.count` is root `i`.
    public var roots: [String] = []
    public var folders: [Folder] = []
    public var files: [FileRecord] = []
    public var scannedAt: Double = 0
    /// Files smaller than this are counted in their folder and not listed one by one.
    public var minListed: Int64 = FilesScanner.defaultMinListed

    public init() {}

    public func path(folder i: Int) -> String {
        var parts: [String] = []
        var c = i
        while c >= 0 {
            let f = folders[c]
            if f.parent < 0 { parts.append(f.name); break }
            parts.append(f.name)
            c = Int(f.parent)
        }
        return parts.reversed().joined(separator: "/")
    }

    public func path(file i: Int) -> String { path(folder: Int(files[i].folder)) + "/" + files[i].name }

    /// Each folder's bytes with everything inside it.
    public func folderTotals() -> [Int64] {
        var t = folders.map(\.looseBytes)
        for f in files { t[Int(f.folder)] += f.allocated }
        // Children come after their parent, so one pass from the end adds each folder into its parent.
        for i in stride(from: folders.count - 1, through: 0, by: -1) where folders[i].parent >= 0 {
            t[Int(folders[i].parent)] += t[i]
        }
        return t
    }

    public var totalBytes: Int64 { folders.reduce(0) { $0 + $1.looseBytes } + files.reduce(0) { $0 + $1.allocated } }
}

/// What a running read has found so far: the largest files first.
public struct FilesProgress: Sendable {
    public var seconds: Double
    public var filesSeen: Int
    public var bytesSoFar: Int64
    /// The largest files found so far, largest first, with their paths.
    public var largest: [(path: String, record: FileRecord)]
    public var finished: Bool

    public init(seconds: Double, filesSeen: Int, bytesSoFar: Int64, largest: [(path: String, record: FileRecord)], finished: Bool) {
        self.seconds = seconds; self.filesSeen = filesSeen; self.bytesSoFar = bytesSoFar; self.largest = largest; self.finished = finished
    }
}

public struct FilesScanOptions: Sendable {
    public var threads = 4
    public var minListed: Int64 = FilesScanner.defaultMinListed
    /// Absolute paths not to enter: the protected places the person did not choose.
    public var avoid: [String] = []
    /// Enter the libraries of Photos, Music and TV. Only with Full Disk Access.
    public var enterLibraries = false
    public var progressInterval = 0.1
    public var progressCount = 300
    public var onProgress: (@Sendable (FilesProgress) -> Void)?
    public init() {}

    /// The options for folders a person chose: every protected place inside them that was not chosen itself is
    /// avoided. Without Full Disk Access library packages are not entered.
    public static func forChosen(_ roots: [String], home: String, fullDiskAccess: Bool) -> FilesScanOptions {
        var o = FilesScanOptions()
        o.enterLibraries = fullDiskAccess
        if !fullDiskAccess {
            o.avoid = ProtectedPlaces.toAvoid(home: home, fullDiskAccess: false).filter { p in
                !roots.contains { isSameOrUnder($0, p) }
            }
        }
        // Cloud folders are never read for removal, with or without Full Disk Access.
        for c in CloudPlaces.underHome { o.avoid.append(home + "/" + c) }
        return o
    }
}

/// Reads the folders it is given on a few threads with getattrlistbulk(2).
public struct FilesScanner: Sendable {
    public static let defaultMinListed: Int64 = 1 << 20
    public var options: FilesScanOptions
    public init(options: FilesScanOptions = FilesScanOptions()) { self.options = options }

    public func scan(_ roots: [String], cancellation: ScanCancellation = ScanCancellation()) -> FilesIndex {
        let t0 = monotonicSeconds()
        let shared = Shared(options: options)
        for r in roots {
            let id = shared.addFolder(name: r, parent: -1)
            if let why = notEnteredRoot(r) {
                shared.markRoot(id, why)
                continue
            }
            guard let st = lstatItem(r), st.st_mode & S_IFMT == S_IFDIR else { shared.markRoot(id, .refused); continue }
            shared.push(Job(folder: id, path: r, dev: st.st_dev))
        }
        shared.rootCount = roots.count
        let group = DispatchGroup()
        for _ in 0..<max(1, options.threads) {
            group.enter()
            let th = Thread {
                let w = FilesWorker(options: options, shared: shared)
                while let job = shared.pop() {
                    if cancellation.isCancelled { shared.cancel(); break }
                    w.read(job)
                    shared.done()
                    shared.maybeReport(t0: t0, final: false)
                }
                group.leave()
            }
            th.stackSize = 1 << 20
            th.qualityOfService = .userInitiated
            th.start()
        }
        group.wait()
        shared.maybeReport(t0: t0, final: true)
        var idx = shared.take()
        idx.roots = roots
        idx.minListed = options.minListed
        idx.scannedAt = Date().timeIntervalSince1970
        return idx
    }

    private func notEnteredRoot(_ r: String) -> NotEntered? {
        if CloudPlaces.containsCloudComponent(r) { return .cloud }
        if options.avoid.contains(where: { isSameOrUnder(r, $0) }) { return .protected }
        if !options.enterLibraries && r.split(separator: "/").contains(where: { ProtectedPlaces.isLibrary(name: $0) }) { return .protected }
        return nil
    }

    struct Job { var folder: Int32; var path: String; var dev: Int32 }

    /// The work queue and the result, behind one lock.
    final class Shared: @unchecked Sendable {
        let options: FilesScanOptions
        let lock = NSCondition()
        var queue: [Job] = []
        var busy = 0
        var cancelled = false
        var index = FilesIndex()
        var rootCount = 0
        var lastReport = 0.0
        var bytes: Int64 = 0
        /// The largest files so far, as indexes into `index.files`, kept as a min-heap by size.
        var heap: [Int32] = []

        init(options: FilesScanOptions) { self.options = options }

        func addFolder(name: String, parent: Int32) -> Int32 {
            index.folders.append(FilesIndex.Folder(name: name, parent: parent, looseBytes: 0, looseFiles: 0, notEntered: .entered))
            return Int32(index.folders.count - 1)
        }
        func markRoot(_ id: Int32, _ why: NotEntered) { index.folders[Int(id)].notEntered = why }

        func push(_ j: Job) { lock.lock(); queue.append(j); lock.signal(); lock.unlock() }

        func pop() -> Job? {
            lock.lock(); defer { lock.unlock() }
            while queue.isEmpty && busy > 0 && !cancelled { lock.wait() }
            if cancelled { return nil }
            guard let j = queue.popLast() else { lock.broadcast(); return nil }
            busy += 1
            return j
        }

        func done() {
            lock.lock(); busy -= 1
            if busy == 0 && queue.isEmpty { lock.broadcast() }
            lock.unlock()
        }

        func cancel() { lock.lock(); cancelled = true; lock.broadcast(); lock.unlock() }

        /// Adds one folder's read: its subfolders become jobs, its large files records.
        func commit(_ parent: Int32, _ r: FolderResult, dev: Int32, path: String) {
            lock.lock()
            index.folders[Int(parent)].looseBytes += r.looseBytes
            index.folders[Int(parent)].looseFiles += r.looseFiles
            if let failed = r.failed { index.folders[Int(parent)].notEntered = failed }
            bytes += r.looseBytes
            for f in r.files {
                var f = f
                f.folder = parent
                index.files.append(f)
                bytes += f.allocated
                heapPush(Int32(index.files.count - 1))
            }
            for d in r.dirs {
                index.folders.append(FilesIndex.Folder(name: d.name, parent: parent, looseBytes: 0, looseFiles: 0, notEntered: d.skip))
                if d.skip == .entered {
                    queue.append(Job(folder: Int32(index.folders.count - 1), path: path + "/" + d.name, dev: dev))
                }
            }
            if !r.dirs.isEmpty { lock.broadcast() }
            lock.unlock()
        }

        private func heapPush(_ i: Int32) {
            let cap = options.progressCount
            guard options.onProgress != nil, cap > 0 else { return }
            func size(_ k: Int32) -> Int64 { index.files[Int(k)].allocated }
            if heap.count < cap {
                heap.append(i)
                var c = heap.count - 1
                while c > 0 { let p = (c - 1) / 2; if size(heap[p]) <= size(heap[c]) { break }; heap.swapAt(p, c); c = p }
            } else if size(i) > size(heap[0]) {
                heap[0] = i
                var c = 0
                while true {
                    let l = 2 * c + 1, r = l + 1
                    var m = c
                    if l < heap.count && size(heap[l]) < size(heap[m]) { m = l }
                    if r < heap.count && size(heap[r]) < size(heap[m]) { m = r }
                    if m == c { break }
                    heap.swapAt(c, m); c = m
                }
            }
        }

        func maybeReport(t0: Double, final: Bool) {
            guard let f = options.onProgress else { return }
            let now = monotonicSeconds()
            lock.lock()
            guard final || now - lastReport >= options.progressInterval else { lock.unlock(); return }
            lastReport = now
            let largest = heap.sorted { index.files[Int($0)].allocated > index.files[Int($1)].allocated }
                .map { (index.path(file: Int($0)), index.files[Int($0)]) }
            let p = FilesProgress(seconds: now - t0, filesSeen: index.files.count, bytesSoFar: bytes, largest: largest, finished: final)
            lock.unlock()
            f(p)
        }

        func take() -> FilesIndex { lock.lock(); defer { lock.unlock() }; return index }
    }

    struct FolderResult {
        var files: [FileRecord] = []
        var dirs: [(name: String, skip: NotEntered)] = []
        var looseBytes: Int64 = 0
        var looseFiles: Int32 = 0
        var failed: NotEntered?
    }
}

/// One thread's reader.
final class FilesWorker {
    let options: FilesScanOptions
    let shared: FilesScanner.Shared
    var attrs = attrlist()
    let bufSize = 128 * 1024
    let buf: UnsafeMutableRawPointer

    init(options: FilesScanOptions, shared: FilesScanner.Shared) {
        self.options = options
        self.shared = shared
        buf = UnsafeMutableRawPointer.allocate(byteCount: bufSize, alignment: 8)
        attrs.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attrs.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME) | attrgroup_t(ATTR_CMN_ERROR)
            | attrgroup_t(ATTR_CMN_DEVID) | attrgroup_t(ATTR_CMN_OBJTYPE) | attrgroup_t(ATTR_CMN_MODTIME)
            | attrgroup_t(ATTR_CMN_FLAGS) | attrgroup_t(ATTR_CMN_FILEID)
        attrs.dirattr = attrgroup_t(ATTR_DIR_MOUNTSTATUS)
        attrs.fileattr = attrgroup_t(ATTR_FILE_LINKCOUNT) | attrgroup_t(ATTR_FILE_ALLOCSIZE) | attrgroup_t(ATTR_FILE_DATALENGTH)
    }
    deinit { buf.deallocate() }

    func read(_ job: FilesScanner.Job) {
        var r = FilesScanner.FolderResult()
        defer { shared.commit(job.folder, r, dev: job.dev, path: job.path) }
        FolderOpens.willOpen(job.path)
        let fd = open(job.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 { r.failed = .refused; return }
        defer { close(fd) }
        let opts = UInt64(FSOPT_NOFOLLOW)
        while true {
            let n = getattrlistbulk(fd, &attrs, buf, bufSize, opts)
            if n < 0 { r.failed = .refused; return }
            if n == 0 { return }
            var p = UnsafeRawPointer(buf)
            for _ in 0..<n {
                let len = Int(p.load(as: UInt32.self))
                var q = p + 4
                let rCommon = q.loadUnaligned(as: UInt32.self)
                let rDir = q.loadUnaligned(fromByteOffset: 8, as: UInt32.self)
                let rFile = q.loadUnaligned(fromByteOffset: 12, as: UInt32.self)
                q += 20
                var err: UInt32 = 0
                if rCommon & UInt32(ATTR_CMN_ERROR) != 0 { err = q.loadUnaligned(as: UInt32.self); q += 4 }
                let nameRef = q
                q += 8
                var devid: Int32 = job.dev
                if rCommon & UInt32(ATTR_CMN_DEVID) != 0 { devid = q.loadUnaligned(as: Int32.self); q += 4 }
                var objtype: UInt32 = 0
                if rCommon & UInt32(ATTR_CMN_OBJTYPE) != 0 { objtype = q.loadUnaligned(as: UInt32.self); q += 4 }
                var mtime: Int64 = 0
                if rCommon & UInt32(ATTR_CMN_MODTIME) != 0 {
                    let sec = q.loadUnaligned(as: Int.self), nsec = q.loadUnaligned(fromByteOffset: 8, as: Int.self)
                    mtime = Int64(sec) * 1_000_000_000 + Int64(nsec)
                    q += 16
                }
                var flags: UInt32 = 0
                if rCommon & UInt32(ATTR_CMN_FLAGS) != 0 { flags = q.loadUnaligned(as: UInt32.self); q += 4 }
                var fileid: UInt64 = 0
                if rCommon & UInt32(ATTR_CMN_FILEID) != 0 { fileid = q.loadUnaligned(as: UInt64.self); q += 8 }
                let off = Int(nameRef.loadUnaligned(as: Int32.self))
                let nlen = max(0, Int(nameRef.loadUnaligned(fromByteOffset: 4, as: UInt32.self)) - 1)
                let name = String(decoding: UnsafeRawBufferPointer(start: nameRef + off, count: nlen), as: UTF8.self)
                defer { p += len }
                if err != 0 && objtype != VREG.rawValue { continue }
                if objtype == VDIR.rawValue {
                    var mnt: UInt32 = 0
                    if rDir & UInt32(ATTR_DIR_MOUNTSTATUS) != 0 { mnt = q.loadUnaligned(as: UInt32.self) }
                    let full = job.path + "/" + name
                    let skip: NotEntered
                    if mnt & UInt32(DIR_MNTSTATUS_MNTPOINT) != 0 || devid != job.dev || flags & sfFirmlink != 0 {
                        skip = .otherVolume
                    } else if flags & sfDataless != 0 || CloudPlaces.containsCloudComponent(full) {
                        skip = .cloud
                    } else if options.avoid.contains(where: { isSameOrUnder(full, $0) })
                                || (!options.enterLibraries && ProtectedPlaces.isLibrary(name: name)) {
                        skip = .protected
                    } else {
                        skip = .entered
                    }
                    r.dirs.append((name, skip))
                } else if objtype == VREG.rawValue && rFile != 0 {
                    var nlink: UInt32 = 1, alloc: Int64 = 0, logical: Int64 = 0
                    if rFile & UInt32(ATTR_FILE_LINKCOUNT) != 0 { nlink = q.loadUnaligned(as: UInt32.self); q += 4 }
                    if rFile & UInt32(ATTR_FILE_ALLOCSIZE) != 0 { alloc = q.loadUnaligned(as: Int64.self); q += 8 }
                    if rFile & UInt32(ATTR_FILE_DATALENGTH) != 0 { logical = q.loadUnaligned(as: Int64.self); q += 8 }
                    // Cloud-only files take no room here, are never listed, and are never read.
                    if flags & sfDataless != 0 { continue }
                    if alloc >= options.minListed && nlink == 1 {
                        r.files.append(FileRecord(folder: -1, name: name, allocated: alloc, size: logical, modified: mtime,
                                                  device: devid, inode: fileid, links: nlink, kind: FileKind.of(name: name)))
                    } else if nlink == 1 {
                        r.looseBytes += alloc; r.looseFiles += 1
                    }
                    // A hard-linked file is left out: removing one name frees nothing while another name holds it.
                } else if objtype == VLNK.rawValue {
                    // A symlink takes almost no room and is never followed.
                }
            }
        }
    }
}

/// When a file was last opened in an app, as Spotlight recorded it. Nil when Spotlight has no date for it.
public enum LastOpened {
    public static func read(_ path: String) -> Date? {
        guard let item = MDItemCreate(kCFAllocatorDefault, path as CFString),
              let v = MDItemCopyAttribute(item, kMDItemLastUsedDate) else { return nil }
        return v as? Date
    }
}

// MARK: saving

extension FilesIndex {
    static let magic: [UInt8] = Array("OCFI".utf8)
    static let version: UInt8 = 1

    /// The read as bytes, so the next visit to Files shows it at once.
    public func encoded() -> Data {
        var w = FilesWriter()
        w.bytes(Self.magic); w.u8(Self.version)
        w.f64(scannedAt); w.i64(minListed)
        w.u32(UInt32(roots.count)); for r in roots { w.string(r) }
        w.u32(UInt32(folders.count))
        for f in folders { w.string(f.name); w.i32(f.parent); w.i64(f.looseBytes); w.i32(f.looseFiles); w.u8(f.notEntered.rawValue) }
        w.u32(UInt32(files.count))
        for f in files {
            w.i32(f.folder); w.string(f.name); w.i64(f.allocated); w.i64(f.size); w.i64(f.modified)
            w.i32(f.device); w.u64(f.inode); w.u32(f.links); w.u8(f.kind.rawValue)
        }
        return w.data
    }

    /// The read from `encoded()`, or nil when the bytes are not a whole, current copy.
    public init?(decoding d: Data) {
        var r = FilesReader(d)
        guard r.bytes(4) == Self.magic, r.u8() == Self.version, let at = r.f64(), let minL = r.i64(),
              let nr = r.u32(), nr <= 64 else { return nil }
        var out = FilesIndex()
        out.scannedAt = at; out.minListed = minL
        for _ in 0..<nr { guard let s = r.string() else { return nil }; out.roots.append(s) }
        guard let nf = r.u32(), nf <= 10_000_000 else { return nil }
        out.folders.reserveCapacity(Int(nf))
        for i in 0..<Int(nf) {
            guard let name = r.string(), let parent = r.i32(), parent < Int32(i), let lb = r.i64(), let lf = r.i32(),
                  let ne = r.u8().flatMap(NotEntered.init(rawValue:)) else { return nil }
            out.folders.append(Folder(name: name, parent: parent, looseBytes: lb, looseFiles: lf, notEntered: ne))
        }
        guard let nfi = r.u32(), nfi <= 20_000_000 else { return nil }
        out.files.reserveCapacity(Int(nfi))
        for _ in 0..<Int(nfi) {
            guard let fo = r.i32(), fo >= 0, Int(fo) < out.folders.count, let name = r.string(), let a = r.i64(), let s = r.i64(),
                  let m = r.i64(), let dv = r.i32(), let ino = r.u64(), let l = r.u32(),
                  let k = r.u8().flatMap(FileKind.init(rawValue:)) else { return nil }
            out.files.append(FileRecord(folder: fo, name: name, allocated: a, size: s, modified: m, device: dv, inode: ino, links: l, kind: k))
        }
        guard r.atEnd else { return nil }
        self = out
    }

    /// Where the read is kept: next to the scan index, under Application Support.
    public static func storePath(home: String) -> String { home + "/" + AppSupport.relative + "/Index/files.ocfiles" }

    public func save(to path: String) throws {
        try RealHomeGuard.check(path)
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try encoded().write(to: URL(fileURLWithPath: path), options: .atomic)
    }

    public static func load(from path: String) -> FilesIndex? {
        guard let d = FileManager.default.contents(atPath: path) else { return nil }
        return FilesIndex(decoding: d)
    }
}

struct FilesWriter {
    var data = Data()
    mutating func bytes(_ b: [UInt8]) { data.append(contentsOf: b) }
    mutating func u8(_ v: UInt8) { data.append(v) }
    mutating func int<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
    mutating func u32(_ v: UInt32) { int(v) }
    mutating func i32(_ v: Int32) { int(v) }
    mutating func i64(_ v: Int64) { int(v) }
    mutating func u64(_ v: UInt64) { int(v) }
    mutating func f64(_ v: Double) { int(v.bitPattern) }
    mutating func string(_ s: String) { let u = Array(s.utf8); u32(UInt32(u.count)); bytes(u) }
}

struct FilesReader {
    let d: Data
    var at: Int
    init(_ d: Data) { self.d = d; at = d.startIndex }
    var atEnd: Bool { at == d.endIndex }
    mutating func bytes(_ n: Int) -> [UInt8]? {
        guard n >= 0, d.endIndex - at >= n else { return nil }
        defer { at += n }
        return Array(d[at..<at + n])
    }
    mutating func int<T: FixedWidthInteger>(_: T.Type) -> T? {
        let n = MemoryLayout<T>.size
        guard d.endIndex - at >= n else { return nil }
        var v: T = 0
        withUnsafeMutableBytes(of: &v) { d.copyBytes(to: $0, from: at..<at + n) }
        at += n
        return T(littleEndian: v)
    }
    mutating func u8() -> UInt8? { int(UInt8.self) }
    mutating func u32() -> UInt32? { int(UInt32.self) }
    mutating func i32() -> Int32? { int(Int32.self) }
    mutating func i64() -> Int64? { int(Int64.self) }
    mutating func u64() -> UInt64? { int(UInt64.self) }
    mutating func f64() -> Double? { int(UInt64.self).map(Double.init(bitPattern:)) }
    mutating func string() -> String? {
        guard let n = u32(), n < 1 << 16, let b = bytes(Int(n)) else { return nil }
        return String(decoding: b, as: UTF8.self)
    }
}
