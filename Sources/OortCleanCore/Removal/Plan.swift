// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation

/// One item a clean would move into the holding folder.
public struct PlanItem: Codable, Sendable, Equatable {
    public var ruleId: String
    /// The path, as data.
    public var path: String
    public var identity: ItemIdentity
    public var allocated: Int64
    public var privateBytes: Int64?
    /// Bytes a local snapshot holds, which removing the item gives back once macOS removes that snapshot, beyond
    /// `privateBytes` (`PrivateSize.Reading.heldBySnapshots`). Nil or 0: none known.
    public var heldBySnapshots: Int64?
    /// Bytes a snapshot another app made holds, which removing the item does not give back until that snapshot is
    /// removed (`PrivateSize.Reading.heldByOtherSnapshots`). Never counted in a figure. Nil or 0: none known.
    public var heldByOtherSnapshots: Int64?
    /// The volume's snapshots when `heldBySnapshots` was read (`PrivateSize.Reading.snapshots`). Nil: not known.
    public var snapshotsSeen: SnapshotState?
    /// Apps and tools that must be closed, copied from the rule.
    public var mustBeClosed: [CloseRequirement]
    /// The app that owns a cache folder, when its name says so. In the Apps tab: the app the item belongs to.
    public var ownerBundleId: String?
    /// Apps tab only: the identifier or path the evidence names. The engine checks the evidence again before a move.
    public var evidenceId: String?
    /// The person's own files only, for a duplicate: the copy that stays. The engine refuses to move this item unless that copy is
    /// still there, unchanged, the same contents at its edges, and not in the same plan, so a group of duplicates
    /// never loses its last copy.
    public var keeps: KeptCopy?
    /// The person's own files only, for a whole folder (a block of the Map): how many files and folders it holds, for the exact
    /// list. Nil for a file.
    public var itemCount: Int?

    public init(ruleId: String, path: String, identity: ItemIdentity, allocated: Int64, privateBytes: Int64? = nil,
                mustBeClosed: [CloseRequirement] = [], ownerBundleId: String? = nil, evidenceId: String? = nil,
                keeps: KeptCopy? = nil, heldBySnapshots: Int64? = nil, heldByOtherSnapshots: Int64? = nil, snapshotsSeen: SnapshotState? = nil,
                itemCount: Int? = nil) {
        self.ruleId = ruleId; self.path = path; self.identity = identity; self.allocated = allocated
        self.privateBytes = privateBytes; self.heldBySnapshots = heldBySnapshots; self.mustBeClosed = mustBeClosed; self.ownerBundleId = ownerBundleId
        self.evidenceId = evidenceId; self.keeps = keeps
        self.heldByOtherSnapshots = heldByOtherSnapshots; self.snapshotsSeen = snapshotsSeen; self.itemCount = itemCount
    }

    /// Takes a reading's figures: what the item frees, what it frees once macOS removes its snapshots, what another
    /// app's snapshot holds, and the snapshots the reading saw.
    public mutating func take(_ r: PrivateSize.Reading?) {
        privateBytes = r?.frees
        heldBySnapshots = r.flatMap { $0.heldBySnapshots > 0 ? $0.heldBySnapshots : nil }
        heldByOtherSnapshots = r.flatMap { $0.heldByOtherSnapshots > 0 ? $0.heldByOtherSnapshots : nil }
        snapshotsSeen = r?.snapshots
    }
}

/// The copy of a duplicated file that stays when another copy is removed.
public struct KeptCopy: Codable, Sendable, Equatable {
    /// The path, as data.
    public var path: String
    public var identity: ItemIdentity
    public init(path: String, identity: ItemIdentity) { self.path = path; self.identity = identity }
}

/// One owner's command a clean would run. It cannot be put back.
public struct PlanCommand: Codable, Sendable, Equatable {
    public var ruleId: String
    public var executable: String
    public var arguments: [String]
    public var mustBeClosed: [CloseRequirement]
    public var folderBytes: Int64?

    public init(ruleId: String, executable: String, arguments: [String], mustBeClosed: [CloseRequirement] = [], folderBytes: Int64? = nil) {
        self.ruleId = ruleId; self.executable = executable; self.arguments = arguments
        self.mustBeClosed = mustBeClosed; self.folderBytes = folderBytes
    }
}

/// The exact list a person saw. Removal acts on this and nothing else (SPEC section 3 rule 7).
public struct CleanPlan: Codable, Sendable, Equatable {
    public static let schemaVersion = 1
    public var schemaVersion: Int
    public var id: String
    public var createdAt: Date
    public var rulesVersion: String
    public var denyListVersion: String
    public var home: String
    public var items: [PlanItem]
    public var commands: [PlanCommand]
    public init(id: String = UUID().uuidString, createdAt: Date = Date(), rulesVersion: String, denyListVersion: String,
                home: String, items: [PlanItem], commands: [PlanCommand]) {
        self.schemaVersion = Self.schemaVersion; self.id = id; self.createdAt = createdAt
        self.rulesVersion = rulesVersion; self.denyListVersion = denyListVersion; self.home = home
        self.items = items; self.commands = commands
    }

    public var allocated: Int64 { items.reduce(0) { $0 + $1.allocated } }
    /// Sum of private sizes, when every item has one.
    public var privateBytes: Int64? {
        var s: Int64 = 0
        for i in items { guard let p = i.privateBytes else { return nil }; s += p }
        return s
    }

    /// Bytes local snapshots hold that the plan's items give back once macOS removes those snapshots, beyond
    /// `privateBytes`. 0 when none is known.
    public var heldBySnapshots: Int64 { items.reduce(0) { $0 + max(0, $1.heldBySnapshots ?? 0) } }

    /// What the items give back at once (their private size, else their allocated size) plus what they give back once
    /// macOS removes the snapshots that hold them: the figure a person is shown before a clean.
    public var upTo: Int64 { items.reduce(0) { $0 + ($1.privateBytes ?? $1.allocated) + max(0, $1.heldBySnapshots ?? 0) } }

    /// `PlanItem.heldBySnapshots` by path, for the items that have some.
    public var heldBySnapshotsByPath: [String: Int64] {
        Dictionary(items.compactMap { i in i.heldBySnapshots.flatMap { $0 > 0 ? (i.path, $0) : nil } }, uniquingKeysWith: { a, _ in a })
    }

    /// The command-line tool's line for a plan's figures: what it frees at once, and, when a snapshot holds part, the
    /// plan's own "up to" figure (`upTo`, the figure the app shows). `bytes` formats a figure; nil: not known.
    public func figuresLine(_ bytes: (Int64?) -> String) -> String {
        var s = "frees about \(bytes(privateBytes))"
        if heldBySnapshots > 0 { s += ", up to \(bytes(upTo)) once macOS removes its snapshots" }
        let other = heldByOtherSnapshotsByPath.values.reduce(0, +)
        if other > 0 { s += "; a snapshot another app made holds \(bytes(other)) more until that snapshot is removed" }
        return s
    }

    /// `PlanItem.heldByOtherSnapshots` by path, for the items that have some.
    public var heldByOtherSnapshotsByPath: [String: Int64] {
        Dictionary(items.compactMap { i in i.heldByOtherSnapshots.flatMap { $0 > 0 ? (i.path, $0) : nil } }, uniquingKeysWith: { a, _ in a })
    }

    /// `heldBySnapshotsByPath` at clean time: only the items whose snapshots, read again now (`now`, for a path), still
    /// hold what the reading counted as later (`SnapshotState.keepsLater`). A snapshot that went between the reading
    /// and the clean gave its space back into the measured gain, so it is not promised again.
    public func laterStill(now: (String) -> SnapshotState) -> [String: Int64] {
        var out: [String: Int64] = [:]
        for i in items {
            guard let h = i.heldBySnapshots, h > 0, now(i.path).keepsLater(seen: i.snapshotsSeen ?? .unknown) else { continue }
            out[i.path] = out[i.path] ?? h
        }
        return out
    }

    /// The plan without anything on the person's keep or skip list, inside an entry or holding one, and without an
    /// owner's command whose folder overlaps one (SPEC section 3, rule 11). The engine checks the same again.
    public func keeping(_ lists: PersonalLists, rules: RuleSet? = nil) -> CleanPlan {
        var p = self
        p.items.removeAll { lists.protecting($0.path) != nil || resolvedPath($0.path).map { lists.protecting($0) != nil } ?? false }
        p.commands.removeAll { c in
            (rules?.rule(c.ruleId)?.target.sizeFrom ?? []).contains { lists.protecting(home + "/" + $0) != nil }
        }
        return p
    }

    /// The plan made of what is ticked in a report. With `ruleIds`, only those rules.
    public static func fromReport(_ report: JunkReport, rules: RuleSet, ruleIds: Set<String>? = nil,
                                  readPrivateSizes: Bool = false) -> CleanPlan {
        var items: [PlanItem] = []
        var commands: [PlanCommand] = []
        for g in report.groups where ruleIds?.contains(g.ruleId) ?? true {
            let closes = rules.rule(g.ruleId)?.mustBeClosed ?? []
            for i in g.items where i.ticked {
                items.append(PlanItem(ruleId: g.ruleId, path: i.path, identity: i.identity, allocated: i.allocated,
                                      mustBeClosed: closes, ownerBundleId: i.ownerBundleId))
            }
            if let c = g.command, c.ticked {
                commands.append(PlanCommand(ruleId: g.ruleId, executable: c.executable, arguments: c.arguments,
                                            mustBeClosed: closes, folderBytes: c.folderBytes))
            }
        }
        if readPrivateSizes {
            let sizes = PrivateSize.readings(paths: items.map(\.path))
            for i in items.indices { items[i].take(sizes[items[i].path] ?? nil) }
        }
        return CleanPlan(rulesVersion: report.rulesVersion, denyListVersion: report.denyListVersion, home: report.home,
                         items: items, commands: commands)
    }
}
