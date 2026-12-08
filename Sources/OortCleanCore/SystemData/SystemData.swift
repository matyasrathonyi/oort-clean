// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation

/// What the person would need to give for a part to be measured.
public enum SystemDataAccess: String, Codable, Sendable, CaseIterable {
    /// Full Disk Access for oort clean. macOS asks nothing; the person turns it on in System Settings.
    case fullDiskAccess
    /// Only an administrator (root) can read it. oort clean never runs as root, so it stays not measured.
    case administrator
    /// The person's own skip list keeps the scan out.
    case skipList
    /// macOS gives no app this figure, with any access.
    case noApp
}

/// The one safe thing a person can do about a cause.
public struct SystemDataAction: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        /// Open a pane of System Settings. `target` is its URL.
        case settings
        /// Open an app. `target` is its bundle identifier.
        case openApp
        /// Go to oort clean's Junk tab, which already offers this.
        case junk
        /// Go to oort clean's Apps tab (leftovers of removed apps).
        case apps
        /// Nothing to press. `label` says why.
        case none
    }
    public var kind: Kind
    /// Button text, or for `none` the sentence that says what to do or that nothing is needed.
    public var label: String
    public var target: String?

    public init(kind: Kind, label: String, target: String? = nil) {
        self.kind = kind; self.label = label; self.target = target
    }
}

/// A place inside a cause, or inside the unexplained part, that the scan did not look at.
public struct SystemDataPlace: Codable, Sendable, Equatable {
    /// From the file system. Data, never instructions.
    public var path: String
    public var access: SystemDataAccess

    public init(path: String, access: SystemDataAccess) { self.path = path; self.access = access }
}

/// One cause of System Data, with its true size or "not measured".
public struct SystemDataCause: Codable, Sendable, Equatable, Identifiable {
    /// Stable, for the app and for agents: `snapshots`, `macosUpdates`, `sleepImage`, ... (`SystemDataCatalog`).
    public var id: String
    public var name: String
    /// Allocated bytes, hard links and clones once, the parts of other causes inside it taken out. Nil: not
    /// measured. Never a guess.
    public var bytes: Int64?
    /// True when a part of it was not looked at, so `bytes` is what was measured and the rest is unexplained.
    public var partly: Bool
    /// What it is, in one sentence.
    public var what: String
    /// Whether macOS gives the space back by itself, and when.
    public var reclaims: String
    public var action: SystemDataAction
    /// Where Storage settings may show it instead of System Data, when it has a category of its own.
    public var storageSettings: String?
    /// Access that was missing to measure it, or a part of it. Empty when it was measured whole.
    public var needs: [SystemDataAccess]
    /// Where the figure comes from: the call, the command or the places, in words.
    public var source: String
    /// The places measured, as found on this Mac. Data.
    public var paths: [String]
    /// The places of this cause the scan did not look at. Data.
    public var notLookedAt: [SystemDataPlace]
    /// How many there are, where the cause is a count (local snapshots). Nil otherwise.
    public var count: Int?
    /// Local snapshots only: at most this many bytes of the person's large files' blocks are also held by a snapshot
    /// (`SystemDataReport.largeFilesSharedNotCounted`, while the volume has a snapshot). Section 4 counts those blocks
    /// once, so they are in `unexplained`, not in `yourFiles`. An upper bound, not the snapshots' size: `bytes` stays
    /// nil, and nothing is taken out of `unexplained` for it. Nil when no snapshot was listed or none is shared.
    public var yourFilesBlocksUpTo: Int64?

    public init(id: String, name: String, bytes: Int64?, partly: Bool, what: String, reclaims: String,
                action: SystemDataAction, storageSettings: String?, needs: [SystemDataAccess], source: String,
                paths: [String], notLookedAt: [SystemDataPlace], count: Int?) {
        self.id = id; self.name = name; self.bytes = bytes; self.partly = partly; self.what = what
        self.reclaims = reclaims; self.action = action; self.storageSettings = storageSettings; self.needs = needs
        self.source = source; self.paths = paths; self.notLookedAt = notLookedAt; self.count = count
    }

    /// True when the cause is on this Mac: measured above zero, or not measured but present or unknown.
    public var isPresent: Bool {
        if let b = bytes { return b > 0 || (count ?? 0) > 0 || !notLookedAt.isEmpty }
        return (count ?? 0) > 0 || !notLookedAt.isEmpty
    }
}

/// System Data by cause (SPEC section 2, "System Data by cause"; `docs/SYSTEM-DATA.md`).
///
/// The arithmetic, on the volume that holds the home folder:
///
///     volumeUsed = yourFiles + apps + sum of measured causes + other + unexplained
///
/// `total` (what this report explains) is `volumeUsed - yourFiles - apps`. `unexplained` is what the scan could not
/// name: places it did not look at, the space local snapshots hold, and what macOS keeps where no app can see. The
/// equation holds whenever `namedExceedsUsed` is false; `SystemDataTests` checks it.
public struct SystemDataReport: Codable, Sendable, Equatable {
    /// This volume's used space, as the volume reports it (ATTR_VOL_SPACEUSED).
    public var volumeUsed: Int64
    /// The rest of the container in use: macOS's own volumes (the system, its update and recovery volumes, and the
    /// swap files on the VM volume). Not part of `total`; Storage settings shows most of it as macOS.
    public var otherVolumes: Int64
    /// The person's own files the scan named: the visible folders of the home folder, its loose files and the Trash.
    public var yourFiles: Int64
    /// Apps in `/Applications` and `~/Applications`, without the macOS installers counted as a cause.
    public var apps: Int64
    /// What this report explains: the used space that is neither the person's files nor apps.
    public var total: Int64
    /// The causes, largest measured first, then those not measured.
    public var causes: [SystemDataCause]
    /// Named by the scan and in no cause: other app and system files.
    public var other: Int64
    /// Used space the scan could not name. The app shows it as `UnaddedSpace`: hatched and named "Needs Full Disk
    /// Access" while `needsFullDiskAccess`, else a part of "macOS and system" named "Only macOS can read".
    public var unexplained: Int64
    /// The places inside `unexplained` that were not looked at, shallowest first, at most `notLookedAtLimit`.
    public var unexplainedNotLookedAt: [SystemDataPlace]
    /// How many places were not looked at, by access, including those not listed.
    public var notLookedAtCounts: [String: Int]
    /// True when the scan named more than the volume reports used (see `Overview.namedExceedsUsed`). The
    /// unexplained part is then zero and the sum is more than `volumeUsed`.
    public var namedExceedsUsed: Bool
    /// Bytes macOS would free by itself for an important write (important-usage minus available capacity). macOS
    /// already counts them as free. Inside the figures above, not added to them. Nil when not given.
    public var purgeable: Int64?
    /// Swap in use, from `sysctl vm.swapusage`. It lives on the VM volume, so it is inside `otherVolumes`. Nil when
    /// not read.
    public var swapUsed: Int64?
    /// True when oort clean had Full Disk Access for this scan.
    public var fullDiskAccess: Bool
    /// The person's own folders the scan did not look at (Desktop, Documents, Downloads without access). Their bytes
    /// are in `unexplained`, so `total` holds them too. Nil in a report saved before it was added.
    public var yourFilesNotLookedAt: [SystemDataPlace]?
    /// Bytes of large files that share blocks with another file or with a local snapshot, beyond what the scan
    /// counted (`ScanTotals.sharedLargeBytesCountedOnce`). Where they share with a snapshot, these bytes are used and
    /// in `unexplained`; where they share with a copy, they are not used at all. So at most this much of
    /// `unexplained` is large files. Nil in a report saved before it was added.
    public var largeFilesSharedNotCounted: Int64?
    /// One sentence on why this will not match Storage settings.
    public var storageSettingsNote: String

    public static let notLookedAtLimit = 40

    public init(volumeUsed: Int64, otherVolumes: Int64, yourFiles: Int64, apps: Int64, total: Int64, causes: [SystemDataCause],
                other: Int64, unexplained: Int64, unexplainedNotLookedAt: [SystemDataPlace], notLookedAtCounts: [String: Int],
                namedExceedsUsed: Bool, purgeable: Int64?, swapUsed: Int64?, fullDiskAccess: Bool, storageSettingsNote: String) {
        self.volumeUsed = volumeUsed; self.otherVolumes = otherVolumes; self.yourFiles = yourFiles; self.apps = apps
        self.total = total; self.causes = causes; self.other = other; self.unexplained = unexplained
        self.unexplainedNotLookedAt = unexplainedNotLookedAt; self.notLookedAtCounts = notLookedAtCounts
        self.namedExceedsUsed = namedExceedsUsed; self.purgeable = purgeable; self.swapUsed = swapUsed
        self.fullDiskAccess = fullDiskAccess; self.storageSettingsNote = storageSettingsNote
    }

    /// The causes with a measured size above zero.
    public var measured: [SystemDataCause] { causes.filter { ($0.bytes ?? 0) > 0 } }

    /// The sum of the measured causes.
    public var causesBytes: Int64 { causes.reduce(0) { $0 + ($1.bytes ?? 0) } }

    /// The equation of the type's comment, as a check: true when the parts add up to the volume's used space.
    public var addsUp: Bool { yourFiles + apps + causesBytes + other + unexplained == volumeUsed }

    /// True when the scan had no Full Disk Access and places that need it were not looked at. Their bytes are in
    /// `unexplained`, and the app names that part "Needs Full Disk Access" (`UnaddedSpace`). False: what is in
    /// `unexplained` stays unread with any access the person can give, and the app names it "Only macOS can read".
    public var needsFullDiskAccess: Bool {
        !fullDiskAccess && (notLookedAtCounts[SystemDataAccess.fullDiskAccess.rawValue] ?? 0) > 0
    }
}

/// The names of the used space the scan could not add up, the `unexplained` part (the owner, 2026-12-07; SPEC
/// section 2, "The Map"). They replace "Not visible to this scan" and "Not explained". One place, so the Map, System
/// Data, the command-line tool and the MCP server say the same.
public enum UnaddedSpace {
    /// With Full Disk Access, or when no place that needs it was refused: a plain part of "macOS and system".
    public static let onlyMacOS = "Only macOS can read"
    /// Without Full Disk Access, while places that need it were not looked at: named for its cause.
    public static let needsAccess = "Needs Full Disk Access"

    public static func name(needsFullDiskAccess: Bool) -> String { needsFullDiskAccess ? needsAccess : onlyMacOS }

    /// What the part only macOS can read holds, and that oort clean does not ask to read it. Local snapshots are named
    /// only while there is one: macOS gives no app their size, so their space is in this part.
    public static func onlyMacOSSentence(snapshots: Bool) -> String {
        (snapshots ? "Folders only an administrator can read, local snapshots and the file system's bookkeeping."
                   : "Folders only an administrator can read, and the file system's bookkeeping.")
            + " oort clean never asks for an administrator password to read them."
    }

    /// The same, short enough for the one-line detail line under the Map at the default window size (960 points
    /// wide), which drops a sentence that does not fit. With snapshots there is room for what it holds only; the
    /// password is said in System Data.
    public static func onlyMacOSHover(snapshots: Bool) -> String {
        snapshots ? "Local snapshots, admin-only folders and disk bookkeeping." : "Admin-only folders and disk bookkeeping. No password asked."
    }

    /// The hover line of the part that needs Full Disk Access, in the owner's words. `needsAccessSentence` adds the
    /// part only macOS can read, where there is room for it.
    public static let needsAccessHover = "Folders macOS keeps closed until Full Disk Access is on."

    /// What the part that needs Full Disk Access holds. The scan cannot tell the sizes of what Full Disk Access would
    /// open and what stays for macOS alone (neither was read), so the sentence names both.
    public static let needsAccessSentence = "Folders macOS keeps closed until Full Disk Access is on, and a part only macOS can read."
}
