// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation

/// What the report needs besides the scan, read elsewhere so the arithmetic can be tested with fixed values.
public struct SystemDataInputs: Sendable {
    /// Time Machine's local snapshots (`tmutil listlocalsnapshots`).
    public var snapshots: SnapshotList
    /// Every snapshot of the volume (`diskutil apfs listSnapshots`), update snapshots too. Nil: not read.
    public var apfsSnapshots: ApfsSnapshotList?
    /// Swap in use (`sysctl vm.swapusage`). Nil: not read.
    public var swapUsed: Int64?
    /// The person's skip list, so a folder it keeps out is named as such and not as "needs access".
    public var skipped: [String]
    /// True when the scan ran with Full Disk Access.
    public var fullDiskAccess: Bool

    public init(snapshots: SnapshotList, apfsSnapshots: ApfsSnapshotList? = nil, swapUsed: Int64? = nil,
                skipped: [String] = [], fullDiskAccess: Bool = false) {
        self.snapshots = snapshots; self.apfsSnapshots = apfsSnapshots; self.swapUsed = swapUsed
        self.skipped = skipped; self.fullDiskAccess = fullDiskAccess
    }
}

/// Builds `SystemDataReport` from the Overview's finished scan. It opens no file and starts no tool: every size is
/// read from the scan's folder index, so it raises no prompt and follows the scan's size rules (allocated bytes,
/// hard links and clones once, large files that share blocks by their private size).
public enum SystemDataBuilder {
    /// Places listed per cause, at most.
    static let placesPerCause = 8

    enum Owner: Hashable { case cause(Int), yourFiles, apps }

    struct Entry {
        var owner: Owner
        var path: String
        /// The folder in the index, when it was read.
        var id: Int?
        /// The place, when it was not looked at.
        var unread: SystemDataPlace?
    }

    public static func build(volume: VolumeFacts, scan: ScanResult, home: String, inputs: SystemDataInputs) -> SystemDataReport {
        let used = volume.volumeUsed ?? volume.containerUsed
        let named = scan.totals.allocated
        let root = scan.root
        let homeInScan: String = isSameOrUnder(home, root) ? home : (root == "/" ? home : root + home)
        let skipped = inputs.skipped.map { root == "/" || isSameOrUnder($0, root) ? $0 : root + $0 }
        let catalog = SystemDataCatalog.causes

        func access(_ path: String) -> SystemDataAccess {
            if skipped.contains(where: { isSameOrUnder(path, $0) }) { return .skipList }
            if !inputs.fullDiskAccess && ProtectedPlaces.isProtected(path, home: homeInScan) { return .fullDiskAccess }
            return .administrator
        }

        var causeBytes = [Int64?](repeating: nil, count: catalog.count)
        var causePaths = [[String]](repeating: [], count: catalog.count)
        var causeUnread = [[SystemDataPlace]](repeating: [], count: catalog.count)
        var yourFilesUnread: [SystemDataPlace] = []
        var yourFiles: Int64 = 0, apps: Int64 = 0
        var unexplainedPlaces: [(depth: Int, place: SystemDataPlace)] = []
        var counts: [String: Int] = [:]

        if let idx = scan.index {
            let children = idx.childTable()
            func absolute(_ s: SystemDataPlaceSpec) -> String {
                let base = s.base == .home ? homeInScan : root
                if s.rel.isEmpty { return base }
                return base == "/" ? "/" + s.rel : base + "/" + s.rel
            }
            func countsAsUnread(_ id: Int) -> Bool {
                idx.wasNotRead(id) && !idx.isMountPoint(id) && !idx.isFirmlink(id) && !idx.isCloudOnly(id)
            }
            enum Resolved { case found(Int), absent, unread(String) }
            func resolve(_ path: String) -> Resolved {
                guard isSameOrUnder(path, root) else { return .absent }
                if let id = idx.id(of: path, table: children) {
                    return idx.wasNotRead(id) ? (countsAsUnread(id) ? .unread(path) : .absent) : .found(id)
                }
                // Not in the index: absent, unless a folder above it was not looked at.
                var p = (path as NSString).deletingLastPathComponent
                while isSameOrUnder(p, root) {
                    if let id = idx.id(of: p, table: children) {
                        // The place itself is named: whether it exists is not known, and the folder above says why.
                        return idx.wasNotRead(id) && countsAsUnread(id) ? .unread(path) : .absent
                    }
                    if p == root || p == "/" { break }
                    p = (p as NSString).deletingLastPathComponent
                }
                return .absent
            }
            func matches(_ name: String, _ m: SystemDataPlaceSpec.Match) -> Bool {
                switch m {
                case .name(let pre, let suf): return name.hasPrefix(pre) && name.hasSuffix(suf)
                case .contains(let s): return name.contains(s)
                case .hidden(let except): return name.hasPrefix(".") && !except.contains(name)
                case .visible(let except): return !name.hasPrefix(".") && !except.contains(name)
                }
            }

            // Each owner's places, in order of claim: the causes in the catalog's order, then your files and apps.
            // A path claimed once is not claimed again, so nothing is counted twice.
            var entries: [Entry] = []
            var claimed = Set<String>()
            func add(_ owner: Owner, _ specs: [SystemDataPlaceSpec]) {
                for s in specs {
                    let path = absolute(s)
                    switch resolve(path) {
                    case .absent: continue
                    case .unread(let p):
                        // A place not looked at, or inside a folder not looked at.
                        if claimed.insert(p).inserted {
                            entries.append(Entry(owner: owner, path: p, id: nil, unread: SystemDataPlace(path: p, access: access(p))))
                        }
                    case .found(let id):
                        guard let m = s.match else {
                            if claimed.insert(path).inserted { entries.append(Entry(owner: owner, path: path, id: id, unread: nil)) }
                            continue
                        }
                        for c in children[id] {
                            let cid = Int(c)
                            let name = idx.name(cid)
                            guard matches(name, m) else { continue }
                            let cp = idx.path(cid)
                            guard claimed.insert(cp).inserted else { continue }
                            if idx.wasNotRead(cid) {
                                if countsAsUnread(cid) {
                                    entries.append(Entry(owner: owner, path: cp, id: nil, unread: SystemDataPlace(path: cp, access: access(cp))))
                                }
                            } else {
                                entries.append(Entry(owner: owner, path: cp, id: cid, unread: nil))
                            }
                        }
                    }
                }
            }
            for (i, c) in catalog.enumerated() where !c.places.isEmpty { add(.cause(i), c.places) }
            add(.yourFiles, SystemDataCatalog.yourFiles)
            add(.apps, SystemDataCatalog.apps)

            // Each read entry's own bytes: its folder's total minus the entries nearest inside it.
            var entryAt: [Int: Int] = [:]
            for (k, e) in entries.enumerated() { if let id = e.id { entryAt[id] = k } }
            var own = [Int64](repeating: 0, count: entries.count)
            for (k, e) in entries.enumerated() { if let id = e.id { own[k] = idx.totalAllocated[id] } }
            for e in entries {
                guard let id = e.id else { continue }
                var p = idx.parentOf(id)
                while let q = p {
                    if let outer = entryAt[q] { own[outer] -= idx.totalAllocated[id]; break }
                    p = idx.parentOf(q)
                }
            }

            // Places not looked at inside each read entry, not descending into another entry.
            func unreadInside(_ id: Int) -> [SystemDataPlace] {
                var out: [SystemDataPlace] = []
                var stack = children[id].map(Int.init)
                while let i = stack.popLast() {
                    if entryAt[i] != nil { continue }
                    if idx.wasNotRead(i) {
                        if countsAsUnread(i) { let p = idx.path(i); out.append(SystemDataPlace(path: p, access: access(p))) }
                        continue
                    }
                    stack.append(contentsOf: children[i].map(Int.init))
                }
                return out
            }

            for (k, e) in entries.enumerated() {
                switch e.owner {
                case .yourFiles:
                    if let p = e.unread { yourFilesUnread.append(p) } else { yourFiles += max(0, own[k]) }
                case .apps: apps += max(0, own[k])
                case .cause(let i):
                    if let p = e.unread { causeUnread[i].append(p); continue }
                    causeBytes[i] = (causeBytes[i] ?? 0) + max(0, own[k])
                    causePaths[i].append(e.path)
                    if let id = e.id { causeUnread[i] += unreadInside(id) }
                }
            }
            // Loose files directly in the home folder are the person's own.
            if let h = idx.id(of: homeInScan, table: children), !idx.wasNotRead(h) { yourFiles += idx.ownAllocated[h] }

            // Every place the scan did not look at. Their bytes are all inside the unexplained part.
            var stack = [(0, 0)]
            while let (i, depth) = stack.popLast() {
                if idx.wasNotRead(i) {
                    if countsAsUnread(i) {
                        let p = idx.path(i)
                        let a = access(p)
                        counts[a.rawValue, default: 0] += 1
                        unexplainedPlaces.append((depth, SystemDataPlace(path: p, access: a)))
                    }
                    continue
                }
                stack.append(contentsOf: children[i].map { (Int($0), depth + 1) })
            }
        }

        var causes: [SystemDataCause] = []
        for (i, c) in catalog.enumerated() {
            if c.id == SystemDataCatalog.snapshotsId {
                causes.append(snapshotCause(c, inputs))
                continue
            }
            let unread = causeUnread[i]
            let bytes: Int64? = causeBytes[i] ?? (unread.isEmpty ? 0 : nil)
            var needs: [SystemDataAccess] = []
            for p in unread where !needs.contains(p.access) { needs.append(p.access) }
            causes.append(SystemDataCause(id: c.id, name: c.name, bytes: bytes, partly: causeBytes[i] != nil && !unread.isEmpty,
                                          what: c.what, reclaims: c.reclaims, action: c.action, storageSettings: c.storageSettings,
                                          needs: needs, source: c.source, paths: causePaths[i],
                                          notLookedAt: Array(unread.prefix(placesPerCause)), count: nil))
        }
        causes.sort { a, b in
            switch (a.bytes, b.bytes) {
            case let (x?, y?): return x != y ? x > y : a.id < b.id
            case (nil, nil): return a.id < b.id
            case (nil, let y?): return y == 0
            case (_?, nil): return (a.bytes ?? 0) > 0
            }
        }

        let causesBytes = causes.reduce(Int64(0)) { $0 + ($1.bytes ?? 0) }
        let exceeds = named > used
        let unexplained = max(0, used - named)
        let other = max(0, named - yourFiles - apps - causesBytes)
        unexplainedPlaces.sort { $0.depth != $1.depth ? $0.depth < $1.depth : $0.place.path < $1.place.path }

        var report = SystemDataReport(
            volumeUsed: used, otherVolumes: max(0, volume.containerUsed - used), yourFiles: yourFiles, apps: apps,
            total: max(0, used - yourFiles - apps), causes: causes, other: other, unexplained: unexplained,
            unexplainedNotLookedAt: Array(unexplainedPlaces.prefix(SystemDataReport.notLookedAtLimit).map(\.place)),
            notLookedAtCounts: counts, namedExceedsUsed: exceeds, purgeable: volume.purgeable, swapUsed: inputs.swapUsed,
            fullDiskAccess: inputs.fullDiskAccess,
            storageSettingsNote: storageSettingsNote)
        report.yourFilesNotLookedAt = yourFilesUnread
        report.largeFilesSharedNotCounted = max(0, scan.totals.sharedLargeBytesCountedOnce)
        // Named under the snapshots (the owner, 2026-12-05): how much of the person's large files' blocks a snapshot
        // also holds, at most. Only while a snapshot is listed; the sum above does not change.
        if let i = report.causes.firstIndex(where: { $0.id == SystemDataCatalog.snapshotsId }), (report.causes[i].count ?? 0) > 0,
           let shared = report.largeFilesSharedNotCounted, shared > 0 {
            report.causes[i].yourFilesBlocksUpTo = shared
        }
        return report
    }

    public static let storageSettingsNote = "Storage settings works out System Data privately, so its figure will differ. These are the parts oort clean can name, and what it cannot."

    public static func snapshotCause(_ c: SystemDataCauseSpec, _ inputs: SystemDataInputs) -> SystemDataCause {
        var names = Set<String>()
        var readable = false
        if inputs.snapshots.readable { readable = true; names.formUnion(inputs.snapshots.names) }
        if let a = inputs.apfsSnapshots, a.readable { readable = true; names.formUnion(a.names) }
        let source = readable ? c.source : c.source + " Neither could be read this time."
        return SystemDataCause(id: c.id, name: c.name, bytes: nil, partly: false, what: c.what, reclaims: c.reclaims,
                               action: c.action, storageSettings: c.storageSettings, needs: [.noApp], source: source,
                               paths: [], notLookedAt: [], count: readable ? names.count : nil)
    }
}
