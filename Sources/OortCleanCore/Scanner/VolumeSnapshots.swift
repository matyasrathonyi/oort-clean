// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation

/// What is known about a volume's APFS snapshots: none, the creation time of the newest (seconds since 1970), or
/// nothing. A snapshot holds the blocks a file had when it was taken, so deleting the file does not free them.
public enum SnapshotState: Equatable, Sendable {
    case none
    case newest(Double)
    case unknown
}

/// Lists the snapshots of the volume holding a path with fs_snapshot_list(2), which needs no privilege to list.
/// Read at most every 10 seconds per volume.
enum VolumeSnapshots {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: (state: SnapshotState, at: Double)] = [:]

    static func state(forPath path: String) -> SnapshotState {
        var fs = statfs()
        guard statfs(path, &fs) == 0 else { return .unknown }
        let mount = withUnsafeBytes(of: fs.f_mntonname) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
        let now = monotonicSeconds()
        lock.lock()
        if let c = cache[mount], now - c.at < 10 { lock.unlock(); return c.state }
        lock.unlock()
        let s = read(mount: mount)
        lock.lock(); cache[mount] = (s, now); lock.unlock()
        return s
    }

    /// fs_snapshot_list(2) from libSystem. The Swift Darwin module does not import sys/snapshot.h.
    private typealias ListFn = @convention(c) (Int32, UnsafeMutablePointer<attrlist>, UnsafeMutableRawPointer, Int, UInt32) -> Int32
    private static let list: ListFn? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "fs_snapshot_list")
        .map { unsafeBitCast($0, to: ListFn.self) }

    static func read(mount: String) -> SnapshotState {
        guard let list else { return .unknown }
        let fd = open(mount, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        if fd < 0 { return .unknown }
        defer { close(fd) }
        var al = attrlist()
        al.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        al.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME) | attrgroup_t(ATTR_CMN_CRTIME)
        let size = 16 * 1024
        let buf = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { buf.deallocate() }
        var newest: Double? = nil
        while true {
            let n = list(fd, &al, buf, size, 0)
            if n < 0 { return .unknown }
            if n == 0 { break }
            var p = UnsafeRawPointer(buf)
            for _ in 0..<n {
                let len = Int(p.loadUnaligned(as: UInt32.self))
                let returned = p.loadUnaligned(fromByteOffset: 4, as: UInt32.self)
                // u32 length, attribute_set_t (5 x u32), the name's attrreference, then the creation time.
                guard returned & UInt32(ATTR_CMN_CRTIME) != 0, len >= 48 else { return .unknown }
                let sec = p.loadUnaligned(fromByteOffset: 32, as: Int.self)
                let nsec = p.loadUnaligned(fromByteOffset: 40, as: Int.self)
                let t = Double(sec) + Double(nsec) / 1e9
                newest = max(newest ?? t, t)
                p += len
            }
        }
        return newest.map { .newest($0) } ?? .none
    }
}
