// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation

/// What a process with no permission can read about the volume that holds a path.
public struct VolumeFacts: Codable, Sendable, Equatable {
    public var mountPoint: String
    public var fileSystem: String
    public var device: Int32
    /// Size of the space the volume can use. On APFS this is the container.
    public var totalCapacity: Int64
    /// Free space a normal process may use (NSURLVolumeAvailableCapacityKey).
    public var available: Int64
    /// Free space counting what macOS would purge for an important write
    /// (NSURLVolumeAvailableCapacityForImportantUsageKey). Nil when not given.
    public var availableForImportantUsage: Int64?
    public var availableForOpportunisticUsage: Int64?
    /// Space this volume uses (ATTR_VOL_SPACEUSED). On a shared APFS container this is the volume alone.
    public var volumeUsed: Int64?

    public init(mountPoint: String, fileSystem: String, device: Int32, totalCapacity: Int64, available: Int64,
                availableForImportantUsage: Int64?, availableForOpportunisticUsage: Int64?, volumeUsed: Int64?) {
        self.mountPoint = mountPoint; self.fileSystem = fileSystem; self.device = device
        self.totalCapacity = totalCapacity; self.available = available
        self.availableForImportantUsage = availableForImportantUsage
        self.availableForOpportunisticUsage = availableForOpportunisticUsage
        self.volumeUsed = volumeUsed
    }

    /// Everything in use in the container: total minus available. Includes the other volumes that share it.
    public var containerUsed: Int64 { max(0, totalCapacity - available) }

    /// Bytes macOS would purge on demand, where the public keys give it: important-usage minus available.
    /// macOS already counts this as free. Nil when the key was not given.
    public var purgeable: Int64? {
        guard let imp = availableForImportantUsage else { return nil }
        return max(0, imp - available)
    }

    /// Reads the facts for the volume that holds `path`.
    public static func read(path: String) throws -> VolumeFacts {
        var sfs = statfs()
        guard statfs(path, &sfs) == 0 else { throw VolumeError.unreadable(path, errnoText(errno)) }
        let mount = withUnsafeBytes(of: sfs.f_mntonname) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
        let fstype = withUnsafeBytes(of: sfs.f_fstypename) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
        let url = URL(fileURLWithPath: mount)
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                         .volumeAvailableCapacityForImportantUsageKey,
                                         .volumeAvailableCapacityForOpportunisticUsageKey]
        let v = try url.resourceValues(forKeys: keys)
        guard let total = v.volumeTotalCapacity, let avail = v.volumeAvailableCapacity else {
            throw VolumeError.unreadable(path, "no capacity values")
        }
        var st = stat()
        lstat(mount, &st)
        return VolumeFacts(mountPoint: mount, fileSystem: fstype, device: st.st_dev,
                           totalCapacity: Int64(total), available: Int64(avail),
                           availableForImportantUsage: v.volumeAvailableCapacityForImportantUsage,
                           availableForOpportunisticUsage: v.volumeAvailableCapacityForOpportunisticUsage,
                           volumeUsed: spaceUsed(mount))
    }

    /// ATTR_VOL_SPACEUSED from getattrlist(2). Nil when the volume does not give it.
    static func spaceUsed(_ mount: String) -> Int64? {
        var al = attrlist()
        al.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        al.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS)
        al.volattr = attrgroup_t(ATTR_VOL_INFO) | attrgroup_t(ATTR_VOL_SPACEUSED)
        var buf = [UInt8](repeating: 0, count: 64)
        let rc = buf.withUnsafeMutableBytes { getattrlist(mount, &al, $0.baseAddress, $0.count, 0) }
        if rc != 0 { return nil }
        return buf.withUnsafeBytes { b -> Int64? in
            // u32 length, attribute_set_t (common, vol, dir, file, fork), then the off_t.
            let returnedVol = b.loadUnaligned(fromByteOffset: 8, as: UInt32.self)
            guard returnedVol & UInt32(ATTR_VOL_SPACEUSED) != 0 else { return nil }
            return b.loadUnaligned(fromByteOffset: 24, as: Int64.self)
        }
    }
}

/// How many objects a volume holds, as the file system keeps the count (ATTR_VOL_OBJCOUNT, FILECOUNT and DIRCOUNT in
/// getattrlist(2)). Read at once, without a walk, so a scan of the whole volume can show "N of M". A scan sees
/// fewer: it does not enter protected or other volumes' folders, and the count includes what macOS hides.
public struct VolumeObjectCounts: Codable, Sendable, Equatable {
    public var objects: Int
    public var files: Int
    public var folders: Int

    /// The counts of the volume mounted at `mountPoint`. Nil when the volume does not give them.
    public static func read(mountPoint: String) -> VolumeObjectCounts? {
        var al = attrlist()
        al.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        al.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS)
        al.volattr = attrgroup_t(ATTR_VOL_INFO) | attrgroup_t(ATTR_VOL_OBJCOUNT) | attrgroup_t(ATTR_VOL_FILECOUNT)
            | attrgroup_t(ATTR_VOL_DIRCOUNT)
        var buf = [UInt8](repeating: 0, count: 64)
        let rc = buf.withUnsafeMutableBytes { getattrlist(mountPoint, &al, $0.baseAddress, $0.count, 0) }
        if rc != 0 { return nil }
        return buf.withUnsafeBytes { b -> VolumeObjectCounts? in
            // u32 length, attribute_set_t (common, vol, dir, file, fork), then the u32 values in bit order.
            let returnedVol = b.loadUnaligned(fromByteOffset: 8, as: UInt32.self)
            let want = UInt32(ATTR_VOL_OBJCOUNT) | UInt32(ATTR_VOL_FILECOUNT) | UInt32(ATTR_VOL_DIRCOUNT)
            guard returnedVol & want == want else { return nil }
            return VolumeObjectCounts(objects: Int(b.loadUnaligned(fromByteOffset: 24, as: UInt32.self)),
                                      files: Int(b.loadUnaligned(fromByteOffset: 28, as: UInt32.self)),
                                      folders: Int(b.loadUnaligned(fromByteOffset: 32, as: UInt32.self)))
        }
    }
}

public enum VolumeError: Error, CustomStringConvertible {
    case unreadable(String, String)
    public var description: String {
        switch self { case .unreadable(let p, let why): return "cannot read the volume of \(p): \(why)" }
    }
}

/// Local Time Machine snapshots, as `tmutil listlocalsnapshots` gives them without root.
/// macOS does not report a snapshot's size, so none is given.
public struct SnapshotList: Codable, Sendable, Equatable {
    public var readable: Bool
    public var names: [String]
    public var note: String

    public init(readable: Bool, names: [String], note: String) {
        self.readable = readable; self.names = names; self.note = note
    }

    /// Runs `/usr/bin/tmutil listlocalsnapshots <mountPoint>` through the runner. Read-only.
    public static func read(mountPoint: String, runner: CommandRunner, home: String) -> SnapshotList {
        do {
            let r = try runner.run(executable: "/usr/bin/tmutil", arguments: ["listlocalsnapshots", mountPoint],
                                   environment: pinnedEnvironment(home: home), timeout: 30)
            guard r.status == 0 else {
                return SnapshotList(readable: false, names: [], note: "tmutil exited with status \(r.status)")
            }
            return parse(r.stdout)
        } catch {
            return SnapshotList(readable: false, names: [], note: "tmutil could not run: \(error)")
        }
    }

    static func parse(_ out: String) -> SnapshotList {
        let names = out.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("com.apple.") }
        return SnapshotList(readable: true, names: names,
                            note: "macOS does not report snapshot sizes. It removes local snapshots by itself when space is needed.")
    }
}
