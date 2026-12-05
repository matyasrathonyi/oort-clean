// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation
import OortCleanCore

/// System Data by cause for a dummy Mac. The dummy has leaves, not a scan, so this assigns each leaf to the place of
/// `SystemDataCatalog` that holds it most closely, as `SystemDataBuilder` does with folders: the deepest place wins,
/// and of two equal places the one claimed first. The parts add up to the dummy's used space the same way.
enum DummySystemData {
    enum Owner: Hashable { case cause(Int), yourFiles, apps }

    static func report(volume: VolumeFacts, leaves: [(path: String, bytes: Int64)], named: Int64, notVisible: Int64,
                       fullDiskAccess: Bool, fullDiskAccessPlaces: [String], snapshots: [String], home: String) -> SystemDataReport {
        let catalog = SystemDataCatalog.causes
        var specs: [(Owner, SystemDataPlaceSpec)] = []
        for (i, c) in catalog.enumerated() { for p in c.places { specs.append((.cause(i), p)) } }
        for p in SystemDataCatalog.yourFiles { specs.append((.yourFiles, p)) }
        for p in SystemDataCatalog.apps { specs.append((.apps, p)) }

        func base(_ s: SystemDataPlaceSpec) -> String {
            let b = s.base == .home ? home : ""
            return s.rel.isEmpty ? (b.isEmpty ? "/" : b) : b + "/" + s.rel
        }
        func under(_ p: String, _ r: String) -> Bool { p == r || r == "/" || p.hasPrefix(r + "/") }
        func matches(_ name: String, _ m: SystemDataPlaceSpec.Match) -> Bool {
            switch m {
            case .name(let pre, let suf): return name.hasPrefix(pre) && name.hasSuffix(suf)
            case .contains(let s): return name.contains(s)
            case .hidden(let except): return name.hasPrefix(".") && !except.contains(name)
            case .visible(let except): return !name.hasPrefix(".") && !except.contains(name)
            }
        }
        /// The place of `spec` that holds `path`, or nil.
        func place(_ spec: SystemDataPlaceSpec, holding path: String) -> String? {
            let b = base(spec)
            guard under(path, b), path != b || spec.match == nil else { return nil }
            guard let m = spec.match else { return b }
            let rest = path.dropFirst(b == "/" ? 1 : b.count + 1)
            guard let first = rest.split(separator: "/").first.map(String.init), matches(first, m) else { return nil }
            return (b == "/" ? "" : b) + "/" + first
        }

        var bytes: [Owner: Int64] = [:]
        var paths: [Owner: Set<String>] = [:]
        for leaf in leaves {
            var best: (Owner, String)?
            for (o, s) in specs {
                guard let p = place(s, holding: leaf.path) else { continue }
                if best == nil || p.count > best!.1.count { best = (o, p) }
            }
            guard let (o, p) = best else { continue }
            bytes[o, default: 0] += leaf.bytes
            paths[o, default: []].insert(p)
        }

        // Places not looked at: the Full Disk Access places without it, and what only an administrator reads.
        var unread: [Owner: [SystemDataPlace]] = [:]
        let notRead = (fullDiskAccess ? [] : fullDiskAccessPlaces.map { ($0, SystemDataAccess.fullDiskAccess) })
            + [("/.Spotlight-V100", .administrator), ("/private/var/db", .administrator)]
        for (o, s) in specs {
            let b = base(s)
            for (p, access) in notRead where under(b, p) {
                unread[o, default: []].append(SystemDataPlace(path: b, access: access))
            }
        }

        var causes: [SystemDataCause] = []
        for (i, c) in catalog.enumerated() {
            if c.id == SystemDataCatalog.snapshotsId {
                causes.append(SystemDataBuilder.snapshotCause(c, SystemDataInputs(
                    snapshots: SnapshotList(readable: true, names: snapshots, note: ""))))
                continue
            }
            let u = unread[.cause(i)] ?? []
            let b = bytes[.cause(i)]
            var needs: [SystemDataAccess] = []
            for p in u where !needs.contains(p.access) { needs.append(p.access) }
            causes.append(SystemDataCause(id: c.id, name: c.name, bytes: b ?? (u.isEmpty ? 0 : nil), partly: b != nil && !u.isEmpty,
                                          what: c.what, reclaims: c.reclaims, action: c.action, storageSettings: c.storageSettings,
                                          needs: needs, source: c.source, paths: (paths[.cause(i)] ?? []).sorted(), notLookedAt: u,
                                          count: nil))
        }
        causes.sort { a, b in
            switch (a.bytes, b.bytes) {
            case let (x?, y?): return x != y ? x > y : a.id < b.id
            case (nil, nil): return a.id < b.id
            case (nil, let y?): return y == 0
            case (_?, nil): return (a.bytes ?? 0) > 0
            }
        }
        let yourFiles = bytes[.yourFiles] ?? 0, apps = bytes[.apps] ?? 0
        let causesBytes = causes.reduce(Int64(0)) { $0 + ($1.bytes ?? 0) }
        let used = named + notVisible
        let places = notRead.map { SystemDataPlace(path: $0.0, access: $0.1) }
        var counts: [String: Int] = [:]
        for p in places { counts[p.access.rawValue, default: 0] += 1 }
        return SystemDataReport(volumeUsed: used, otherVolumes: max(0, volume.containerUsed - used), yourFiles: yourFiles, apps: apps,
                                total: max(0, used - yourFiles - apps), causes: causes,
                                other: max(0, named - yourFiles - apps - causesBytes), unexplained: notVisible,
                                unexplainedNotLookedAt: places, notLookedAtCounts: counts, namedExceedsUsed: false,
                                purgeable: volume.purgeable, swapUsed: nil, fullDiskAccess: fullDiskAccess,
                                storageSettingsNote: SystemDataBuilder.storageSettingsNote)
    }
}
