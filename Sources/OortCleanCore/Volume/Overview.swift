// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation

/// The four bands of SPEC section 2, Overview.
public enum BandKind: String, Codable, Sendable, CaseIterable {
    /// Named by a scan with no permission.
    case namedWithoutPermission
    /// Can be named once the person grants Full Disk Access.
    case namedWithFullDiskAccess
    /// Can be named only with an administrator's approval.
    case namedWithAdministrator
    /// macOS reports this and no app can see inside.
    case notVisibleToAnyApp
}

/// One named part of the disk. `path` comes from the file system and is data.
public struct OverviewPart: Codable, Sendable, Equatable {
    public var path: String
    /// Nil when the size cannot be read at this level of access.
    public var bytes: Int64?
    /// Where the person can deal with it, or that they cannot.
    public var dealtWith: String
    /// True when the scan was refused inside this part, so `bytes` is a lower bound.
    public var partlyRefused: Bool

    public init(path: String, bytes: Int64?, dealtWith: String, partlyRefused: Bool) {
        self.path = path; self.bytes = bytes; self.dealtWith = dealtWith; self.partlyRefused = partlyRefused
    }
}

public struct OverviewBand: Codable, Sendable, Equatable {
    public var kind: BandKind
    public var title: String
    /// Nil when the size of the band is not visible at this level of access. It is then inside the remainder.
    public var bytes: Int64?
    public var parts: [OverviewPart]
    public var note: String
}

public struct Overview: Codable, Sendable {
    public var volume: VolumeFacts
    public var snapshots: SnapshotList
    /// The space the bar adds up to: this volume's used space.
    public var used: Int64
    /// Bytes the scan could name, with hard links and pure clones counted once.
    public var named: Int64
    /// Used minus named. It holds the bands whose size is not visible, and is never shown as zero by mistake.
    public var remainder: Int64
    public var remainderLabel: String
    /// True when the scan named more than the volume reports used. Large files that may share blocks are counted
    /// by their private size, with the shared part once (see `ScanState.countShared`), but small partial copies
    /// are counted in full and files change during a scan. The remainder is then zero and the label says why.
    public var namedExceedsUsed: Bool
    public var bands: [OverviewBand]
    public var scanRoot: String
    public var refusedFolders: Int
    public var scanSeconds: Double
    public var storageSettingsNote: String
    /// System Data by cause (`SystemDataReport`). Nil in an Overview saved before it was built.
    public var systemData: SystemDataReport?

    /// True when the remainder holds places only Full Disk Access would let the scan read, so the Map shows it as its
    /// own hatched block, "Needs Full Disk Access". False, or in an Overview saved without System Data: the remainder
    /// is a part of "macOS and system" (the owner, 2026-12-07).
    public var remainderNeedsFullDiskAccess: Bool { systemData?.needsFullDiskAccess ?? false }
}

/// Builds the Overview from facts that are read elsewhere, so the arithmetic can be tested with fixed numbers.
public enum OverviewBuilder {
    /// Places that need Full Disk Access to read, relative to the home folder.
    public static let fullDiskAccessPlaces = [
        "Library/Containers", "Library/Group Containers", "Library/Mail", "Library/Messages",
        "Library/Safari", "Library/Biome", "Library/Trial", "Library/Metadata", ".Trash",
    ]
    /// Places only an administrator can read, relative to the volume root.
    public static let administratorPlaces = [
        "private/var/db", "private/var/folders", ".Spotlight-V100", "private/var/log",
    ]

    public static func build(volume: VolumeFacts, snapshots: SnapshotList, scan: ScanResult, home: String,
                             systemData: SystemDataInputs? = nil) -> Overview {
        let used = volume.volumeUsed ?? volume.containerUsed
        let named = scan.totals.allocated
        let remainder = max(0, used - named)
        let index = scan.index
        let children = index?.childTable() ?? ChildTable(parent: [])
        let root = scan.root
        // The home folder as seen from the scan root. On a data volume mounted elsewhere the home path is joined.
        let homeInScan: String = isSameOrUnder(home, root) ? home : (root == "/" ? home : root + home)

        func size(_ path: String) -> (Int64?, Bool) {
            guard let idx = index, let id = idx.id(of: path, table: children) else { return (nil, false) }
            if idx.wasNotRead(id) { return (nil, idx.isRefused(id)) }
            return (idx.totalAllocated[id], subtreeHasRefusal(idx, id, children))
        }

        var namedParts: [OverviewPart] = []
        if let idx = index {
            let homeId = idx.id(of: homeInScan, table: children)
            for c in children.isEmpty ? [] : children[0] {
                let id = Int(c)
                let p = idx.path(id)
                if let h = homeId, isSameOrUnder(idx.path(h), p) { continue }  // split below
                if idx.wasNotRead(id) { continue }
                namedParts.append(OverviewPart(path: p, bytes: idx.totalAllocated[id], dealtWith: dealtWith(p, root: root, home: homeInScan),
                                               partlyRefused: subtreeHasRefusal(idx, id, children)))
            }
            if let h = homeId {
                // Siblings of the home folder (other users), then the home folder's own parts.
                var cur = h
                while let parent = idx.parentOf(cur), parent != 0 {
                    for s in children[parent] where Int(s) != cur && !idx.wasNotRead(Int(s)) {
                        let p = idx.path(Int(s))
                        namedParts.append(OverviewPart(path: p, bytes: idx.totalAllocated[Int(s)], dealtWith: dealtWith(p, root: root, home: homeInScan),
                                                       partlyRefused: subtreeHasRefusal(idx, Int(s), children)))
                    }
                    cur = parent
                }
                let libId = idx.id(of: homeInScan + "/Library", table: children)
                for c in children[h] where !idx.wasNotRead(Int(c)) && Int(c) != libId {
                    let p = idx.path(Int(c))
                    namedParts.append(OverviewPart(path: p, bytes: idx.totalAllocated[Int(c)], dealtWith: dealtWith(p, root: root, home: homeInScan),
                                                   partlyRefused: subtreeHasRefusal(idx, Int(c), children)))
                }
                if let lib = libId {
                    for c in children[lib] where !idx.wasNotRead(Int(c)) {
                        let p = idx.path(Int(c))
                        namedParts.append(OverviewPart(path: p, bytes: idx.totalAllocated[Int(c)], dealtWith: dealtWith(p, root: root, home: homeInScan),
                                                       partlyRefused: subtreeHasRefusal(idx, Int(c), children)))
                    }
                }
            }
        }
        namedParts.sort { ($0.bytes ?? 0) > ($1.bytes ?? 0) }

        var fdaParts = fullDiskAccessPlaces.map { rel -> OverviewPart in
            let p = homeInScan + "/" + rel
            let (b, refused) = size(p)
            return OverviewPart(path: p, bytes: b, dealtWith: "Grant Full Disk Access to see inside. Leftovers of removed apps can then be reviewed.",
                                partlyRefused: refused || b == nil)
        }
        // Folders the scan did not enter so that macOS would not ask the person (ProtectedPlaces): Full Disk
        // Access names them too.
        if let idx = index {
            let listed = Set(fdaParts.map(\.path))
            var stack = [0]
            while let i = stack.popLast() {
                if idx.wasAvoided(i) {
                    let p = idx.path(i)
                    if !listed.contains(p) {
                        fdaParts.append(OverviewPart(path: p, bytes: nil,
                                                     dealtWith: "macOS asks before an app reads this folder. Full Disk Access lets oort clean read it without asking.",
                                                     partlyRefused: true))
                    }
                    continue
                }
                stack.append(contentsOf: children[i].map(Int.init))
            }
            fdaParts.sort { a, b in a.bytes == nil && b.bytes == nil ? a.path < b.path : (a.bytes ?? -1) > (b.bytes ?? -1) }
        }
        let adminParts = administratorPlaces.map { rel -> OverviewPart in
            let p = root == "/" ? "/" + rel : root + "/" + rel
            let (b, refused) = size(p)
            return OverviewPart(path: p, bytes: b, dealtWith: "macOS manages this. oort clean does not remove it.",
                                partlyRefused: refused || b == nil)
        }
        let bands = [
            OverviewBand(kind: .namedWithoutPermission, title: "Named with no permission", bytes: named, parts: namedParts,
                         note: "Allocated bytes. A hard link and a clone are counted once."),
            OverviewBand(kind: .namedWithFullDiskAccess, title: "Named with Full Disk Access", bytes: nil, parts: fdaParts,
                         note: "Without Full Disk Access these sizes cannot be read. They are inside the remainder."),
            OverviewBand(kind: .namedWithAdministrator, title: "Named only with an administrator's approval", bytes: nil, parts: adminParts,
                         note: "Only root can read these. They are inside the remainder."),
            OverviewBand(kind: .notVisibleToAnyApp, title: "macOS reports this and no app can see inside", bytes: nil, parts: [],
                         note: "APFS metadata, space macOS attributes privately, and files that changed during the scan. It is inside the remainder."),
        ]
        return Overview(volume: volume, snapshots: snapshots, used: used, named: named, remainder: remainder,
                        remainderLabel: named > used
                            ? "The scan named more than the volume reports used, so the remainder is shown as zero. Small files that share only part of their blocks are counted in full, and files changed during the scan."
                            : "Not named by this scan. It holds the last three bands. Their split is not visible without more access, and part of it no app can see.",
                        namedExceedsUsed: named > used, bands: bands, scanRoot: root, refusedFolders: scan.totals.refused,
                        scanSeconds: scan.seconds,
                        storageSettingsNote: "Storage settings computes System Data privately as what is left over. These numbers will not match it, and oort clean does not claim they do.",
                        systemData: SystemDataBuilder.build(volume: volume, scan: scan, home: home,
                                                            inputs: systemData ?? SystemDataInputs(snapshots: snapshots)))
    }

    static func subtreeHasRefusal(_ idx: FolderIndex, _ id: Int, _ children: ChildTable) -> Bool {
        var stack = [id]
        while let i = stack.popLast() {
            if idx.isRefused(i) { return true }
            stack.append(contentsOf: children[i].map(Int.init))
        }
        return false
    }

    static func dealtWith(_ path: String, root: String, home: String) -> String {
        let rel = isSameOrUnder(path, home) ? String(path.dropFirst(home.count)) : ""
        switch true {
        case path == (root == "/" ? "/Applications" : root + "/Applications"): return "Apps tab"
        case rel == "/Library/Caches", rel == "/Library/Developer", rel == "/Library/Logs", rel == "/.Trash": return "Junk tab"
        case rel == "/Library/Mobile Documents", rel == "/Library/CloudStorage":
            return "Cloud files. oort clean never removes them; the provider can free their space."
        case rel.hasPrefix("/Library"): return "Apps tab, for leftovers of removed apps"
        case !rel.isEmpty: return "Details, Largest and Old"
        case path.hasSuffix("/private") || path.hasSuffix("/System") || path.hasSuffix("/usr"): return "macOS manages this. It cannot be removed here."
        default: return "Details, Largest and Old"
        }
    }
}
