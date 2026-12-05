// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation
import os

/// Every APFS snapshot of a volume, as `diskutil apfs listSnapshots -plist` lists them without root. Read-only:
/// no other `diskutil` verb is ever started. macOS gives no size, so none is kept.
public struct ApfsSnapshotList: Codable, Sendable, Equatable {
    public var readable: Bool
    public var names: [String]
    public var note: String

    public init(readable: Bool, names: [String], note: String) {
        self.readable = readable; self.names = names; self.note = note
    }

    /// The arguments, fixed. A test checks that nothing else is ever passed.
    public static func arguments(volume: String) -> [String] { ["apfs", "listSnapshots", "-plist", volume] }

    /// Runs `/usr/sbin/diskutil apfs listSnapshots -plist <volume>` through the runner, with the pinned environment
    /// and a 30 second limit. Any failure is "not readable".
    public static func read(volume: String, runner: CommandRunner, home: String) -> ApfsSnapshotList {
        do {
            let r = try runner.run(executable: "/usr/sbin/diskutil", arguments: arguments(volume: volume),
                                   environment: pinnedEnvironment(home: home), timeout: 30)
            guard r.status == 0 else { return .init(readable: false, names: [], note: "diskutil exited with status \(r.status)") }
            return parse(r.stdout)
        } catch {
            return .init(readable: false, names: [], note: "diskutil could not run: \(error)")
        }
    }

    /// Reads the property list defensively: a missing or odd field makes the list "not readable", never a guess.
    public static func parse(_ out: String) -> ApfsSnapshotList {
        guard let data = out.data(using: .utf8),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let snaps = plist["Snapshots"] as? [Any] else {
            return .init(readable: false, names: [], note: "diskutil's output could not be read")
        }
        var names: [String] = []
        for s in snaps {
            guard let d = s as? [String: Any], let n = d["SnapshotName"] as? String, !n.isEmpty, n.count < 1024 else {
                return .init(readable: false, names: [], note: "diskutil listed a snapshot without a name")
            }
            names.append(n)
        }
        return .init(readable: true, names: names, note: "macOS does not report snapshot sizes.")
    }
}

/// Swap in use, from `sysctl vm.swapusage` (a system call; no tool is started). Nil when it cannot be read.
public func swapUsedBytes() -> Int64? {
    var usage = xsw_usage()
    var size = MemoryLayout<xsw_usage>.size
    guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return nil }
    return Int64(usage.xsu_used)
}

/// The snapshot lists, read at most once a minute per volume: the Overview is rebuilt on every change on disk, and
/// two tools per change would cost more than they tell.
public enum SnapshotProbe {
    public struct Lists: Sendable {
        public var timeMachine: SnapshotList
        public var apfs: ApfsSnapshotList
    }

    private static let cache = OSAllocatedUnfairLock<[String: (at: Double, lists: Lists)]>(initialState: [:])
    public static let maxAge = 60.0

    /// `tmutil listlocalsnapshots` takes the mount point of the startup disk as "/", `diskutil` the data volume.
    public static func read(volumeMountPoint mount: String, runner: CommandRunner, home: String, cached: Bool = true) -> Lists {
        let now = monotonicSeconds()
        if cached, let hit = cache.withLock({ $0[mount] }), now - hit.at < maxAge { return hit.lists }
        let tm = SnapshotList.read(mountPoint: mount == "/System/Volumes/Data" ? "/" : mount, runner: runner, home: home)
        let apfs = ApfsSnapshotList.read(volume: mount, runner: runner, home: home)
        let lists = Lists(timeMachine: tm, apfs: apfs)
        if cached { cache.withLock { $0[mount] = (now, lists) } }
        return lists
    }
}
