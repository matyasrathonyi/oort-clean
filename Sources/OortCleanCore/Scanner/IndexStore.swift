// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import CryptoKit
import Darwin
import Foundation

/// Saves and loads a `ScanState` so the app can show the last result at launch and bring it up to date from
/// file-system events instead of walking the disk again.
///
/// The file is a cache. It is versioned and checksummed; one that fails any check is ignored and the app scans
/// again. It is safe to delete at any time. It is never used to decide a removal: removal re-checks the real file.
/// It lives under the app's Application Support folder, never in a cloud folder, readable by this user only.
public struct IndexStore: Sendable {
    public let directory: String

    /// Format version. Raise it whenever the layout below changes; older files are then ignored.
    static let version: UInt32 = 1
    static let magic: [UInt8] = Array("OCIX".utf8)

    public init(directory: String) { self.directory = directory }

    /// `~/Library/Application Support/oort clean/Index` for a home folder.
    public static func standard(home: String) -> IndexStore {
        IndexStore(directory: home + "/" + AppSupport.relative + "/Index")
    }

    /// One file per scan root and avoid list, so the Overview's and other scans' states do not overwrite each other.
    func fileName(root: String, options: ScanOptions) -> String {
        var key = "root=\(root)\nprivate=\(options.privateSizes)\nshared=\(options.sharedFileThreshold.map(String.init) ?? "nil")\n"
        for a in options.avoid { key += "avoid=\(a)\n" }
        if options.enterLibraries { key += "libraries=enter\n" }
        let digest = SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return "scan-\(digest).ocindex"
    }

    public func path(root: String, options: ScanOptions) -> String { directory + "/" + fileName(root: root, options: options) }

    /// Writes the state atomically: to a temporary file in the same folder, then renamed over the old one.
    public func save(_ state: ScanState, options: ScanOptions) throws {
        try RealHomeGuard.check(directory)
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        guard !isInCloudFolder(directory) else { throw IndexStoreError.cloudFolder }
        let target = path(root: state.root, options: options)
        let tmp = target + ".tmp-\(getpid())"
        // Streamed to the file and hashed on the way, so no second copy of the index is made in memory.
        let fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw IndexStoreError.writeFailed }
        var w = StreamWriter(fd: fd)
        Self.write(state, to: &w)
        let ok = w.finish()
        close(fd)
        if !ok || rename(tmp, target) != 0 { unlink(tmp); throw IndexStoreError.writeFailed }
    }

    /// The saved state for this root and options, or nil when there is none or it fails a check.
    public func load(root: String, options: ScanOptions) -> ScanState? {
        // Mapped, not read: the pages stay the file's and do not count against the app's memory.
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path(root: root, options: options)), options: .alwaysMapped),
              let s = Self.decode(data), s.matches(root: root, options: options) else { return nil }
        return s
    }

    /// Deletes every saved file. The app works the same without them.
    public func removeAll() {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else { return }
        for n in names where n.hasSuffix(".ocindex") || n.hasSuffix(".json") || n.hasSuffix(".bin") || n.contains(".tmp-") { unlink(directory + "/" + n) }
    }

    // MARK: small JSON side files (the last Overview)

    public func saveJSON<T: Encodable>(_ value: T, name: String) throws {
        try RealHomeGuard.check(directory)
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        guard !isInCloudFolder(directory) else { throw IndexStoreError.cloudFolder }
        let data = try JSONEncoder().encode(value)
        let target = directory + "/" + name + ".json"
        let tmp = target + ".tmp-\(getpid())"
        guard FileManager.default.createFile(atPath: tmp, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw IndexStoreError.writeFailed
        }
        if rename(tmp, target) != 0 { unlink(tmp); throw IndexStoreError.writeFailed }
    }

    /// Writes bytes atomically as `<name>.bin`, readable by this user only.
    public func saveData(_ data: Data, name: String) throws {
        try RealHomeGuard.check(directory)
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        guard !isInCloudFolder(directory) else { throw IndexStoreError.cloudFolder }
        let target = directory + "/" + name + ".bin"
        let tmp = target + ".tmp-\(getpid())"
        guard FileManager.default.createFile(atPath: tmp, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw IndexStoreError.writeFailed
        }
        if rename(tmp, target) != 0 { unlink(tmp); throw IndexStoreError.writeFailed }
    }

    public func loadData(name: String) -> Data? { FileManager.default.contents(atPath: directory + "/" + name + ".bin") }

    public func loadJSON<T: Decodable>(_ type: T.Type, name: String) -> T? {
        guard let data = FileManager.default.contents(atPath: directory + "/" + name + ".json") else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    // MARK: format

    struct Header: Codable {
        var root: String
        var device: Int32
        var avoid: [String]
        var privateSizes: Bool
        var sharedFileThreshold: Int64?
        var eventId: UInt64
        var scannedAt: Double
        var historyId: String?
        var folders: Int
        var arenaBytes: Int
        var extras: Int
        var shared: Int
    }

    /// Layout: "OCIX", version (UInt32), payload length (UInt64), SHA-256 of the payload (32 bytes), payload.
    /// Payload: header JSON length (UInt32), header JSON, then the arrays in native little-endian order.
    /// The whole file in memory. Tests use it; the app streams with `write(_:to:)`.
    static func encode(_ s: ScanState) -> Data {
        var w = DataWriter()
        write(s, to: &w)
        return w.finish()
    }

    static func header(_ s: ScanState) -> Data {
        let header = Header(root: s.root, device: s.device, avoid: s.avoid, privateSizes: s.privateSizes,
                            sharedFileThreshold: s.sharedFileThreshold, eventId: s.eventId, scannedAt: s.scannedAt,
                            historyId: s.historyId, folders: s.parent.count, arenaBytes: s.arena.count, extras: s.extras.count,
                            shared: s.shared.count + s.large.count)
        return (try? JSONEncoder().encode(header)) ?? Data()
    }

    static let extraRecordBytes = 4 * 5 + 8 * 2
    /// Plus the name's bytes.
    static let sharedRecordBytes = 4 * 2 + 8 * 4 + 8 * 2 + 4

    /// Writes prefix and payload. The payload's length is known before it is written, and its SHA-256 is
    /// computed while it is written and put in the prefix at the end.
    static func write<W: PayloadSink>(_ s: ScanState, to w: inout W) {
        let h = header(s)
        let n = s.parent.count
        let len = 4 + h.count + n * (4 + 4 + 4 + 1 + 8 + 8 + 4 + 4) + s.arena.count
            + s.extras.count * extraRecordBytes + s.shared.count * sharedRecordBytes
            + s.large.reduce(0) { $0 + sharedRecordBytes + $1.name.count }
        var prefix = Data(magic)
        append(&prefix, version)
        append(&prefix, UInt64(len))
        prefix.append(Data(count: 32))  // the hash, filled in by `finish`
        w.begin(prefix: prefix)
        var u = Data(); append(&u, UInt32(h.count)); w.payload(u); w.payload(h)
        w.array(s.parent); w.array(s.nameStart); w.array(s.nameLen); w.array(s.flags)
        w.array(s.ownAllocated); w.array(s.ownLogical); w.array(s.files); w.array(s.symlinks); w.array(s.arena)
        var chunk = Data()
        chunk.reserveCapacity(64 << 10)
        func flush(_ force: Bool) { if force || chunk.count >= 60 << 10 { w.payload(chunk); chunk.removeAll(keepingCapacity: true) } }
        for (id, e) in s.extras.sorted(by: { $0.key < $1.key }) {
            append(&chunk, id); append(&chunk, e.other); append(&chunk, e.cloudOnlyFiles); append(&chunk, e.purgeableFiles)
            append(&chunk, e.entryErrors); append(&chunk, e.purgeableAllocated); append(&chunk, e.privateBytes)
            flush(false)
        }
        // Same record for both kinds; links and clones have no inode, time or name. A link's count takes the
        // inode's place (0 in files written before it was kept, which reads as "not known").
        for e in s.shared {
            append(&chunk, e.dir); append(&chunk, UInt32(e.kind.rawValue)); append(&chunk, e.key); append(&chunk, e.allocated)
            append(&chunk, e.logical); append(&chunk, e.privateBytes)
            append(&chunk, UInt64(e.links)); append(&chunk, Int64(0)); append(&chunk, UInt32(0))
            flush(false)
        }
        for e in s.large {
            append(&chunk, e.dir); append(&chunk, UInt32(SharedEntry.Kind.large.rawValue)); append(&chunk, e.key); append(&chunk, e.allocated)
            append(&chunk, e.logical); append(&chunk, e.privateBytes)
            append(&chunk, e.fileId); append(&chunk, e.mtime); append(&chunk, UInt32(e.name.count)); chunk.append(contentsOf: e.name)
            flush(false)
        }
        flush(true)
    }

    static func decode(_ d: Data) -> ScanState? {
        d.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> ScanState? in
            var r = Reader(raw: raw)
            guard r.bytes(4).map(Array.init) == magic, r.read(UInt32.self) == version,
                  let len = r.read(UInt64.self), let sum = r.bytes(32), Int(len) == raw.count - r.at,
                  let payload = r.bytes(Int(len)), Array(SHA256.hash(data: payload)) == Array(sum) else { return nil }
            var q = Reader(raw: payload)
            guard let hl = q.read(UInt32.self), let hb = q.bytes(Int(hl)),
                  let h = try? JSONDecoder().decode(Header.self, from: Data(hb)), h.folders >= 1, h.arenaBytes >= 0 else { return nil }
            let n = h.folders
            guard let parent = q.array(Int32.self, n), let nameStart = q.array(UInt32.self, n), let nameLen = q.array(UInt32.self, n),
                  let flags = q.array(UInt8.self, n), let own = q.array(Int64.self, n), let logical = q.array(Int64.self, n),
                  let files = q.array(Int32.self, n), let symlinks = q.array(Int32.self, n),
                  let arena = q.array(UInt8.self, h.arenaBytes) else { return nil }
            // Every link and name must point inside the file; a child must come after its parent.
            guard parent[0] == -1 else { return nil }
            for i in 0..<n {
                if i > 0 && (parent[i] < 0 || Int(parent[i]) >= i) { return nil }
                if Int(nameStart[i]) + Int(nameLen[i]) > arena.count { return nil }
            }
            var extras: [Int32: FolderExtra] = [:]
            for _ in 0..<h.extras {
                guard let id = q.read(Int32.self), id >= 0, Int(id) < n, let o = q.read(Int32.self), let c = q.read(Int32.self),
                      let pf = q.read(Int32.self), let er = q.read(Int32.self), let pa = q.read(Int64.self), let pb = q.read(Int64.self)
                else { return nil }
                extras[id] = FolderExtra(other: o, cloudOnlyFiles: c, purgeableFiles: pf, entryErrors: er, purgeableAllocated: pa, privateBytes: pb)
            }
            var shared = ChunkedArray<SharedEntry>()
            var large: [LargeFile] = []
            for _ in 0..<h.shared {
                guard let dir = q.read(Int32.self), dir >= 0, Int(dir) < n, let k = q.read(UInt32.self),
                      let kind = SharedEntry.Kind(rawValue: UInt8(truncatingIfNeeded: k)), k < 3, let key = q.read(UInt64.self),
                      let a = q.read(Int64.self), let l = q.read(Int64.self), let pb = q.read(Int64.self),
                      let fid = q.read(UInt64.self), let mt = q.read(Int64.self), let nl = q.read(UInt32.self),
                      let nb = q.bytes(Int(nl)) else { return nil }
                if kind == .large {
                    large.append(LargeFile(dir: dir, key: key, allocated: a, logical: l, privateBytes: pb, fileId: fid, mtime: mt,
                                           name: Array(nb), fresh: false))
                } else {
                    shared.append(SharedEntry(dir: dir, kind: kind, links: kind == .link ? UInt16(clamping: fid) : 0, key: key,
                                              allocated: a, logical: l, privateBytes: pb))
                }
            }
            guard q.at == payload.count else { return nil }
            var o = ScanOptions()
            o.avoid = h.avoid; o.privateSizes = h.privateSizes; o.sharedFileThreshold = h.sharedFileThreshold
            var s = ScanState(root: h.root, device: h.device, options: o)
            guard Array(arena[Int(nameStart[0])..<Int(nameStart[0]) + Int(nameLen[0])]) == Array(h.root.utf8) else { return nil }
            s.eventId = h.eventId; s.scannedAt = h.scannedAt; s.historyId = h.historyId
            s.parent = parent; s.nameStart = nameStart; s.nameLen = nameLen; s.flags = flags; s.arena = arena
            s.ownAllocated = own; s.ownLogical = logical; s.files = files; s.symlinks = symlinks
            s.extras = extras; s.shared = shared; s.large = large
            return s
        }
    }

    private static func append<T: FixedWidthInteger>(_ d: inout Data, _ v: T) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
    }


    struct Reader {
        let raw: UnsafeRawBufferPointer
        var at = 0
        mutating func bytes(_ n: Int) -> UnsafeRawBufferPointer? {
            guard n >= 0, at + n <= raw.count else { return nil }
            defer { at += n }
            return UnsafeRawBufferPointer(rebasing: raw[at..<at + n])
        }
        mutating func read<T: FixedWidthInteger>(_: T.Type) -> T? {
            guard let b = bytes(MemoryLayout<T>.size) else { return nil }
            return T(littleEndian: b.loadUnaligned(as: T.self))
        }
        mutating func array<T: FixedWidthInteger>(_: T.Type, _ n: Int) -> [T]? {
            guard n >= 0, let b = bytes(n * MemoryLayout<T>.size) else { return nil }
            return [T](unsafeUninitializedCapacity: n) { buf, count in
                if n > 0 { UnsafeMutableRawBufferPointer(buf).copyMemory(from: b) }
                count = n
            }
        }
    }

    func isInCloudFolder(_ p: String) -> Bool {
        p.contains("/Library/Mobile Documents") || p.contains("/Library/CloudStorage")
    }
}

/// Where an index is written: a file, or memory for tests.
protocol PayloadSink {
    mutating func begin(prefix: Data)
    mutating func payloadBytes(_ b: UnsafeRawBufferPointer)
}

extension PayloadSink {
    mutating func payload(_ d: Data) { d.withUnsafeBytes { payloadBytes($0) } }
    /// arm64 and x86_64 are little-endian, so arrays are written as they are in memory.
    mutating func array<T: FixedWidthInteger>(_ a: [T]) { a.withUnsafeBytes { payloadBytes($0) } }
}

struct StreamWriter: PayloadSink {
    let fd: Int32
    var hasher = SHA256()
    var ok = true
    var prefixCount = 0

    mutating func begin(prefix: Data) { prefixCount = prefix.count; prefix.withUnsafeBytes { put($0, at: nil) } }
    mutating func payloadBytes(_ b: UnsafeRawBufferPointer) { hasher.update(bufferPointer: b); put(b, at: nil) }

    private mutating func put(_ b: UnsafeRawBufferPointer, at offset: off_t?) {
        var off = 0
        while ok && off < b.count {
            let n = offset.map { pwrite(fd, b.baseAddress! + off, b.count - off, $0 + off_t(off)) } ?? write(fd, b.baseAddress! + off, b.count - off)
            if n <= 0 { ok = false } else { off += n }
        }
    }

    /// Puts the hash into the prefix. False when any write failed.
    mutating func finish() -> Bool {
        let digest = Data(hasher.finalize())
        digest.withUnsafeBytes { put($0, at: off_t(prefixCount - 32)) }
        return ok
    }
}

struct DataWriter: PayloadSink {
    var data = Data()
    var hasher = SHA256()
    var prefixCount = 0
    mutating func begin(prefix: Data) { data = prefix; prefixCount = prefix.count }
    mutating func payloadBytes(_ b: UnsafeRawBufferPointer) { hasher.update(bufferPointer: b); data.append(contentsOf: b) }
    mutating func finish() -> Data {
        let digest = Data(hasher.finalize())
        data.replaceSubrange((prefixCount - 32)..<prefixCount, with: digest)
        return data
    }
}

public enum IndexStoreError: Error {
    case cloudFolder, writeFailed
}
