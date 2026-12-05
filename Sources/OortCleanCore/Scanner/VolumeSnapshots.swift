// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation

/// What is known about a volume's APFS snapshots: none, the creation time of the newest of each kind, or nothing. A
/// snapshot holds the blocks a file had when it was taken, so deleting the file does not free them until every
/// snapshot that holds them is gone.
public enum SnapshotState: Equatable, Sendable, Codable {
    case none
    case listed(SnapshotTimes)
    case unknown

    /// A volume whose only snapshots are Time Machine's, the newest taken at `t`.
    public static func timeMachine(_ t: Double) -> SnapshotState { .listed(SnapshotTimes(timeMachine: t)) }

    /// The creation time of the newest snapshot of any kind. Nil when there is none or the list cannot be read.
    public var newest: Double? { if case .listed(let t) = self { return t.newest }; return nil }

    /// True when the bytes a reading made at `seen` counted as coming back once macOS removes its snapshots are still
    /// held, and only by Time Machine's snapshots, now: the newest Time Machine snapshot of then, or a newer one, is
    /// still listed, and no other snapshot was taken since. A file held then was made before that snapshot, so a
    /// snapshot as new or newer holds it too. Anything else, or a list that cannot be read: false, and nothing is
    /// promised as later.
    public func keepsLater(seen: SnapshotState) -> Bool {
        if self == seen { return true }
        guard case .listed(let now) = self, case .listed(let then) = seen,
              let t = then.timeMachine, let n = now.timeMachine, n >= t else { return false }
        return (now.otherApp ?? -.infinity) <= (then.otherApp ?? -.infinity)
            && (now.macOSOther ?? -.infinity) <= (then.macOSOther ?? -.infinity)
    }
}

/// The creation time (seconds since 1970) of a volume's newest snapshot of each kind. Nil: none of that kind.
public struct SnapshotTimes: Equatable, Sendable, Codable {
    /// Time Machine's local snapshots (`com.apple.TimeMachine.*`, also what `tmutil localsnapshot` makes). macOS removes
    /// them by itself: Time Machine keeps one about 24 hours, and deletes them sooner as space is needed (Apple, "About
    /// Time Machine local snapshots").
    public var timeMachine: Double?
    /// A snapshot another app made (any name outside `com.apple.`, for example a backup app's). It stays until that
    /// app or the person removes it, which can be weeks.
    public var otherApp: Double?
    /// macOS's other snapshots (`com.apple.os.update-*` and any other `com.apple.` name). Apple does not document that
    /// macOS removes an update snapshot of the Data volume by itself, and some stay, so when is not known.
    public var macOSOther: Double?

    public init(timeMachine: Double? = nil, otherApp: Double? = nil, macOSOther: Double? = nil) {
        self.timeMachine = timeMachine; self.otherApp = otherApp; self.macOSOther = macOSOther
    }

    public var newest: Double? { [timeMachine, otherApp, macOSOther].compactMap { $0 }.max() }

    public enum Kind: Equatable, Sendable { case timeMachine, otherApp, macOSOther }

    /// A snapshot's kind, by its name.
    public static func kind(name: String) -> Kind {
        if name.hasPrefix("com.apple.TimeMachine.") { return .timeMachine }
        if name.hasPrefix("com.apple.") { return .macOSOther }
        return .otherApp
    }

    mutating func add(_ kind: Kind, _ t: Double) {
        switch kind {
        case .timeMachine: timeMachine = max(timeMachine ?? t, t)
        case .otherApp: otherApp = max(otherApp ?? t, t)
        case .macOSOther: macOSOther = max(macOSOther ?? t, t)
        }
    }
}

/// Lists the snapshots of the volume holding a path with fs_snapshot_list(2), which needs no privilege to list.
/// Read at most every 10 seconds per volume, unless the caller asks for a fresher list.
enum VolumeSnapshots {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: (state: SnapshotState, at: Double)] = [:]

    static func state(forPath path: String, maxAge: Double = 10) -> SnapshotState {
        var fs = statfs()
        guard statfs(path, &fs) == 0 else { return .unknown }
        let mount = withUnsafeBytes(of: fs.f_mntonname) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
        let now = monotonicSeconds()
        lock.lock()
        if let c = cache[mount], now - c.at < maxAge { lock.unlock(); return c.state }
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
        var times = SnapshotTimes()
        var any = false
        while true {
            let n = list(fd, &al, buf, size, 0)
            if n < 0 { return .unknown }
            if n == 0 { break }
            var p = UnsafeRawPointer(buf)
            for _ in 0..<n {
                let len = Int(p.loadUnaligned(as: UInt32.self))
                let returned = p.loadUnaligned(fromByteOffset: 4, as: UInt32.self)
                // u32 length, attribute_set_t (5 x u32), the name's attrreference, then the creation time.
                guard returned & UInt32(ATTR_CMN_CRTIME) != 0, returned & UInt32(ATTR_CMN_NAME) != 0, len >= 48 else { return .unknown }
                let sec = p.loadUnaligned(fromByteOffset: 32, as: Int.self)
                let nsec = p.loadUnaligned(fromByteOffset: 40, as: Int.self)
                let t = Double(sec) + Double(nsec) / 1e9
                // The attrreference: an offset from itself and a length that counts the closing NUL.
                let off = Int(p.loadUnaligned(fromByteOffset: 24, as: Int32.self))
                let nlen = Int(p.loadUnaligned(fromByteOffset: 28, as: UInt32.self))
                guard nlen > 0, 24 + off >= 0, 24 + off + nlen <= len else { return .unknown }
                let bytes = UnsafeRawBufferPointer(start: p + 24 + off, count: nlen - 1)
                times.add(SnapshotTimes.kind(name: String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)), t)
                any = true
                p += len
            }
        }
        return any ? .listed(times) : .none
    }
}
