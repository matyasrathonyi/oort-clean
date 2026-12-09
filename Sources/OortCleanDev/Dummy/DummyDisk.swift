// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// A made-up Mac's disk, in memory. Every figure the dummy services hand the screens is worked out from this one
// state, so a clean, a put-back or freeing the space changes the Map, the free space, Junk and Recently removed
// together. Nothing here reads or writes a file.

import Foundation
import OortCleanCore
import OortCleanUI

/// One thing on the made-up disk: filler that stands for many small files, a Junk item, or a file Largest and Old list.
public struct DummyLeaf: Sendable, Equatable {
    public enum Role: Sendable, Equatable {
        case filler
        /// Found by a Junk rule.
        case junk(rule: String)
        /// A file Largest and Old list.
        case file(modifiedDaysAgo: Int)
        /// What an owner's command works on: part of it goes when the command runs.
        case commandTarget(rule: String)
    }
    public var path: String
    public var bytes: Int64
    public var role: Role
    /// Arrived since the saved Map was made: the saved Overview at launch does not have it yet.
    public var recent = false
}

/// A Junk rule as the dummy report shows it.
public struct DummyRule: Sendable, Equatable {
    public var id: String
    public var group: String
    public var title: String
    public var what: String
    public var why: String
    public var mustBeClosed: [String] = []
    public var tickedByDefault: Bool
    public var command: (executable: String, arguments: [String])? = nil
    /// Places the rule could not read without Full Disk Access.
    public var refused: [String] = []

    public static func == (a: DummyRule, b: DummyRule) -> Bool { a.id == b.id }
}

/// One clean on the made-up disk: what it moved and where each item was.
struct DummyClean: Sendable {
    /// One item a clean moved: a leaf, or a folder with every leaf inside it.
    struct Entry: Sendable {
        var rule: String
        var path: String
        var leaves: [DummyLeaf]
        var heldName: String
        var putBack = false
        var bytes: Int64 { leaves.reduce(0) { $0 + $1.bytes } }
    }
    var folder: String
    var createdAt: Date
    var keepUntil: Date
    var entries: [Entry]
    var freed = false
    var heldBytes: Int64 { entries.filter { !$0.putBack }.reduce(0) { $0 + $1.bytes } }
}

/// What goes wrong in a clean, for the scenario of skipped and failed items.
public struct DummyTrouble: Sendable, Equatable {
    /// Items under these paths are skipped: their app is open now.
    public var skipUnder: [(path: String, app: String)] = []
    /// Items with these paths fail to move.
    public var fail: Set<String> = []
    public static func == (a: DummyTrouble, b: DummyTrouble) -> Bool {
        a.fail == b.fail && a.skipUnder.map(\.path) == b.skipUnder.map(\.path)
    }
    public init() {}
}

/// The made-up disk. Thread-safe: the screens call it from background tasks.
public final class DummyDisk: @unchecked Sendable {
    /// The made-up home folder. It sits under `/dev/null`, which is a file, so no folder can ever exist there: a path
    /// from the dummy disk that reached a real file call by mistake would fail.
    public static let home = "/dev/null/sample"
    static let rulesVersion = "dummy-2026-12-04"
    static let heldRoot = home + "/Library/Application Support/oort clean/Held"
    static let gb: Int64 = 1_000_000_000

    public let scenario: DummyScenario
    public let clock: DummyClock
    private let lock = NSLock()
    private var leaves: [String: DummyLeaf] = [:]
    private var cleans: [DummyClean] = []
    private var cleanCount = 0
    private var listeners: [Int: @Sendable () -> Void] = [:]
    private var nextListener = 0
    private var builds = 0
    /// How many fresh Overviews were made from this disk: each one is the whole disk's totals, as a scan makes them.
    public var overviewBuilds: Int { lock.lock(); defer { lock.unlock() }; return builds }
    /// True once a scan finished: a later scan in the same run replays instead of walking.
    private var scanned = false
    /// When this disk was made: the dummy's "now" for the age of an earlier run's scan.
    let madeAt = Date()
    /// Junk's read as the app saved it in this run (`Services.saveJunk`).
    private var junkKept: SavedJunkRead?
    /// When each tool's own cleanup last ran, as the app keeps `tool-runs.json` (`Services.saveToolRuns`): a new
    /// app on the same made-up Mac, as after a relaunch, reads it back.
    private var toolRunsKept = ToolRuns()
    /// What a tool's own cleanup already took: a second run with nothing new in its folder frees nothing, as the real
    /// tools do. A leaf leaves this set when its folder grows (`grow`).
    private var toolCleaned: Set<String> = []
    /// Full access now, in the scenarios of the first-launch choice (`DummyScenario.access`). It can appear while the
    /// app runs, as it does when the person turns it on in System Settings.
    private var fullAccess: Bool
    /// The folders macOS allowed one by one, by name.
    private var allowedFolders: Set<String> = []
    /// What the dummy did instead of something real, newest last: "Would open ...". The window shows the last.
    public private(set) var notices: [String] = []
    public var onNotice: (@Sendable (String) -> Void)?

    public init(_ scenario: DummyScenario, clock: DummyClock = DummyClock()) {
        self.scenario = scenario
        self.clock = clock
        fullAccess = scenario.access == nil ? scenario.fullDiskAccess : false
        for l in scenario.leaves { leaves[l.path] = l }
        let now = Date()
        for (i, h) in scenario.held.enumerated() {
            let folder = Self.heldRoot + "/clean-\(i + 1)"
            cleanCount = i + 1
            let entries = h.leaves.enumerated().map {
                DummyClean.Entry(rule: Self.rule(of: $1), path: $1.path, leaves: [$1], heldName: "\($0 + 1)-" + ($1.path as NSString).lastPathComponent)
            }
            cleans.append(DummyClean(folder: folder, createdAt: now.addingTimeInterval(-h.daysAgo * 86_400),
                                     keepUntil: now.addingTimeInterval((7 - h.daysAgo) * 86_400), entries: entries))
        }
    }

    // MARK: listening

    func listen(_ f: @escaping @Sendable () -> Void) -> Int {
        lock.lock(); defer { lock.unlock() }
        nextListener += 1
        listeners[nextListener] = f
        return nextListener
    }

    func stopListening(_ id: Int) { lock.lock(); listeners[id] = nil; lock.unlock() }

    private func changed() {
        lock.lock(); let l = Array(listeners.values); lock.unlock()
        for f in l { f() }
    }

    /// Another program wrote files on the disk: a build, a sync, a browser's cache.
    public func otherProgramWrote() { changed() }

    func notice(_ s: String) {
        lock.lock(); notices.append(s); let f = onNotice; lock.unlock()
        f?(s)
    }

    // MARK: figures

    private func inPlace(includeRecent: Bool = true) -> [DummyLeaf] {
        let hidden = hiddenLocked()
        return leaves.values.filter { l in (includeRecent || !l.recent) && !hidden.contains { under(l.path, $0) } }
    }

    // MARK: access

    /// Full access now, as the screens ask it.
    public var fullAccessNow: Bool { lock.lock(); defer { lock.unlock() }; return fullAccess }

    /// The places the scans cannot see now: in the scenarios of the first-launch choice, without full access, the
    /// places only Full Disk Access opens, the Photos library, the Trash, and each of Desktop, Documents and Downloads
    /// macOS did not allow. Their bytes are in the hatched part instead.
    /// Without full access, a folder the scenario makes unreadable is not seen either, as macOS refuses it to a real scan.
    private func hiddenLocked() -> [String] {
        guard !fullAccess else { return [] }
        let unreadable = scenario.unreadable.sorted()
        guard scenario.access != nil else { return unreadable }
        return scenario.fullDiskAccessPlaces.map(\.path) + [Self.home + "/Pictures/Photos Library.photoslibrary", Self.home + "/.Trash"]
            + AccessModel.folders.filter { !allowedFolders.contains($0) }.map { Self.home + "/" + $0 } + unreadable
    }

    /// What no scan sees now: the scenario's own part and the hidden places.
    private func notVisibleLocked() -> Int64 {
        let hidden = hiddenLocked()
        guard !hidden.isEmpty else { return scenario.notVisible }
        return scenario.notVisible + leaves.values.filter { l in hidden.contains { under(l.path, $0) } }.reduce(0) { $0 + $1.bytes }
    }

    /// The person turned on full access in System Settings.
    func grantFullAccess() {
        lock.lock(); fullAccess = true; lock.unlock()
        changed()
    }

    /// macOS's answer when the app opens one of Desktop, Documents and Downloads for the first time.
    func answer(_ name: String) -> Bool {
        guard let plan = scenario.access else { return true }
        let ok = !plan.refuse.contains(name)
        lock.lock(); if ok { allowedFolders.insert(name) }; lock.unlock()
        return ok
    }

    private var heldBytesLocked: Int64 { cleans.filter { !$0.freed }.reduce(0) { $0 + $1.heldBytes } }

    /// Bytes the scan can name: everything in place and everything held.
    public var named: Int64 { lock.lock(); defer { lock.unlock() }; return namedLocked() }
    private func namedLocked(includeRecent: Bool = true) -> Int64 {
        inPlace(includeRecent: includeRecent).reduce(0) { $0 + $1.bytes } + heldBytesLocked
    }
    /// The volume's used space: what is named and what no scan sees.
    public var used: Int64 { lock.lock(); defer { lock.unlock() }; return namedLocked() + notVisibleLocked() }
    /// Free space now.
    public var available: Int64 {
        lock.lock(); defer { lock.unlock() }
        return availableLocked()
    }
    private func availableLocked(includeRecent: Bool = true) -> Int64 {
        scenario.capacity - scenario.otherVolumes - notVisibleLocked() - namedLocked(includeRecent: includeRecent)
    }
    public var heldBytes: Int64 { lock.lock(); defer { lock.unlock() }; return heldBytesLocked }
    /// Bytes of every leaf in place under `path`.
    public func bytes(under path: String) -> Int64 {
        lock.lock(); defer { lock.unlock() }
        return leaves.values.filter { under($0.path, path) }.reduce(0) { $0 + $1.bytes }
    }
    public func contains(_ path: String) -> Bool { lock.lock(); defer { lock.unlock() }; return leaves[path] != nil }

    func volume(includeRecent: Bool = true) -> VolumeFacts {
        lock.lock(); defer { lock.unlock() }
        let used = namedLocked(includeRecent: includeRecent) + notVisibleLocked()
        let free = availableLocked(includeRecent: includeRecent)
        return VolumeFacts(mountPoint: "/", fileSystem: "apfs", device: 1, totalCapacity: scenario.capacity, available: free,
                           availableForImportantUsage: free + scenario.purgeable, availableForOpportunisticUsage: nil, volumeUsed: used)
    }

    // MARK: the Overview and the Map

    /// The Overview and the Map's folders, now or as the saved copy of an earlier run.
    func overview(saved: Bool = false) -> (Overview, MapFolders) {
        let vol = volume(includeRecent: !saved)
        lock.lock()
        if !saved { builds += 1 }
        let all = inPlace(includeRecent: !saved)
        let named = namedLocked(includeRecent: !saved)
        let held = heldBytesLocked
        let hidden = hiddenLocked()
        let notVisible = notVisibleLocked()
        let fda = fullAccess
        lock.unlock()
        func size(_ p: String) -> Int64 { all.filter { under($0.path, p) }.reduce(0) { $0 + $1.bytes } }
        func tree(_ p: String) -> MapFolderTree {
            let kids = scenario.folders.filter { f in parent(of: f) == p && !hidden.contains { under(f, $0) } }
            return MapFolderTree(path: p, bytes: size(p), children: kids.map(tree))
        }
        var groups: [(kind: MapKind, tops: [MapFolderTree])] = []
        var parts: [OverviewPart] = []
        for t in scenario.tops where !hidden.contains(where: { under(t.path, $0) }) {
            let node = tree(t.path)
            groups.append((t.kind, [node]))
            // The holding folder counts in the Overview; the Map leaves it out and shows a held block instead.
            parts.append(OverviewPart(path: t.path, bytes: node.bytes + (t.path == Self.heldParent ? held : 0),
                                      dealtWith: Self.dealtWith(t.kind), partlyRefused: scenario.hidden.contains(t.path)))
        }
        parts.sort { ($0.bytes ?? 0) > ($1.bytes ?? 0) }
        let fdaParts = scenario.fullDiskAccessPlaces.map {
            OverviewPart(path: $0.path, bytes: fda ? $0.bytes : nil,
                         dealtWith: "Grant Full Disk Access to see inside. Leftovers of removed apps can then be reviewed.", partlyRefused: !fda)
        }
        let adminParts = ["/private/var/db", "/private/var/folders", "/.Spotlight-V100", "/private/var/log"].map {
            OverviewPart(path: $0, bytes: nil, dealtWith: "macOS manages this. oort clean does not remove it.", partlyRefused: true)
        }
        var o = Make.overview(volume: vol, used: named + notVisible, named: named, parts: parts, fullDiskAccessParts: fdaParts,
                              adminParts: adminParts, refused: scenario.hidden.count * 37, scanSeconds: 2.9)
        o.snapshots = SnapshotList(readable: true, names: scenario.snapshots, note: o.snapshots.note)
        // The holding folder is in Application Support, so its bytes are app support files, as on a real Mac.
        o.systemData = DummySystemData.report(
            volume: vol, leaves: all.map { ($0.path, $0.bytes) } + [(Self.heldParent + "/oort clean/Held", held)], named: named,
            notVisible: notVisible, fullDiskAccess: fda, fullDiskAccessPlaces: scenario.fullDiskAccessPlaces.map(\.path),
            snapshots: scenario.snapshots, home: Self.home)
        return (o, MapFolders(groups: groups, home: Self.home))
    }

    /// The folder that holds the holding folder, so held bytes are taken out of it the way the real Map does.
    static let heldParent = home + "/Library/Application Support"

    static func dealtWith(_ k: MapKind) -> String {
        switch k {
        case .yourFiles: "Details, Largest and Old"
        case .developer: "Details, Largest and Old. Build leftovers are in Junk."
        case .apps: "Apps tab"
        default: "macOS manages most of this. Caches and logs are in Junk."
        }
    }

    /// A first-ever scan's running sizes after `fraction` of it: the biggest top folders first.
    public func progress(_ fraction: Double, seconds: Double) -> OverviewProgress {
        let (o, _) = overview()
        let parts = o.bands[0].parts
        let shown = max(1, Int((Double(parts.count) * min(1, fraction * 1.4)).rounded(.up)))
        let running = parts.prefix(shown).map { p -> OverviewPart in
            var q = p
            q.bytes = p.bytes.map { Int64(Double($0) * min(1, 0.25 + fraction)) }
            return q
        }
        return OverviewProgress(seconds: seconds, entries: Int(fraction * 1_001_000), namedSoFar: running.reduce(0) { $0 + ($1.bytes ?? 0) },
                                parts: running, volume: o.volume)
    }

    var hasSavedScan: Bool { lock.lock(); defer { lock.unlock() }; return scenario.savedMap || scanned }
    func markScanned() { lock.lock(); scanned = true; lock.unlock() }

    /// When the saved Map of an earlier run was made: two hours before the disk was made.
    var savedScanAt: Date { madeAt.addingTimeInterval(-2 * 3600) }

    /// Junk's read as the app last saved it: the one it saved in this run, else, when the scenario has a saved Map,
    /// the read of the same earlier run.
    func savedJunk() -> SavedJunkRead? {
        lock.lock(); let kept = junkKept; let saved = scenario.savedMap; lock.unlock()
        if let kept { return kept }
        guard saved else { return nil }
        let r = junkReport()
        let paths = r.groups.flatMap { $0.items.filter { $0.blockers.isEmpty }.map(\.path) }
        var frees: [String: Int64] = [:]
        for p in paths where contains(p) { frees[p] = bytes(under: p) }
        return SavedJunkRead(scannedAt: savedScanAt.timeIntervalSince1970, report: r, frees: frees)
    }

    func keepJunk(_ r: SavedJunkRead) { lock.lock(); junkKept = r; lock.unlock() }

    func toolRuns() -> ToolRuns { lock.lock(); defer { lock.unlock() }; return toolRunsKept }
    func keepToolRuns(_ r: ToolRuns) { lock.lock(); toolRunsKept = r; lock.unlock() }

    /// A tool's folder grows, as a package cache does after installs: what is new there its cleanup can take again.
    public func grow(toolOf rule: String, by bytes: Int64) {
        lock.lock()
        if let (p, l) = leaves.first(where: { $0.value.role == .commandTarget(rule: rule) }) {
            leaves[p]?.bytes = l.bytes + bytes
            toolCleaned.remove(p)
        }
        lock.unlock()
        changed()
    }

    // MARK: Junk

    /// The share of Junk's read each rule takes, as on a real home folder: the app caches and the project folders take
    /// the most (not measured per rule; the whole read is, about 1.5 s).
    public static func readShare(_ rule: String) -> Double {
        switch rule {
        case "user-caches": 0.3
        case "project-artifacts": 0.25
        default: 0.45 / Double(max(1, DummyRules.all.count - 2))
        }
    }

    /// Junk's read. `onEvent` hears each rule as it starts and its group once matched, as `Matcher.report(onEvent:)`
    /// tells it; `wait` is given each rule's share of the read's time, between the two.
    func junkReport(onEvent: ((JunkScanEvent) -> Void)? = nil, wait: ((Double) -> Void)? = nil) -> JunkReport {
        lock.lock()
        let all = inPlace()
        let fda = fullAccess
        lock.unlock()
        var groups: [JunkGroup] = []
        onEvent?(.starts(rules: DummyRules.all.count))
        for r in DummyRules.all {
            onEvent?(.reading(ruleId: r.id, title: r.title))
            wait?(Self.readShare(r.id))
            defer { if let g = groups.last, g.ruleId == r.id { onEvent?(.matched(g)) } }
            let found = all.filter { $0.role == .junk(rule: r.id) }.sorted { $0.bytes > $1.bytes }
            let items = found.map { l -> JunkItem in
                let blockers = scenario.blocked[l.path].map { [Finding("ownerRunning", "Its app is running.", data: [$0])] } ?? []
                let cautions = scenario.cautioned[l.path].map { [Finding("tooNew", $0 + ".")] } ?? []
                return Make.junkItem(rule: r.id, path: l.path, bytes: l.bytes, ticked: r.tickedByDefault, blockers: blockers, cautions: cautions)
            }
            var command: JunkCommand?
            if let c = r.command {
                let target = all.filter { $0.role == .commandTarget(rule: r.id) }.reduce(Int64(0)) { $0 + $1.bytes }
                if target > Self.gb / 20 {
                    command = Make.junkCommand(rule: r.id, executable: c.executable, arguments: c.arguments, folderBytes: target,
                                               ticked: r.tickedByDefault)
                }
            }
            let refused = fda ? [] : r.refused
            if items.isEmpty && command == nil && refused.isEmpty { continue }
            groups.append(Make.junkGroup(r, items: items, command: command, refused: refused))
        }
        return Make.junkReport(home: Self.home, groups: groups)
    }

    // MARK: Apps

    func appsReport() -> AppsReport {
        func part(_ p: DummyApp.Part, id: String) -> AppPart? {
            let b = bytes(under: p.path)
            guard b > 0 else { return nil }
            return AppPart(placeId: p.place, title: p.title, path: p.path, evidence: p.evidence, evidenceId: id,
                           because: p.evidence == .appBundle ? "The app itself." : "Its name is the app's identifier, \(id).",
                           identity: Make.identity(p.path, bytes: b), allocated: b, privateBytes: nil, removable: true,
                           tickedByDefault: true, note: nil, sharedWith: [])
        }
        let apps = scenario.apps.compactMap { a -> AppEntry? in
            let parts = a.parts.compactMap { part($0, id: a.bundleId) }
            guard let bundle = parts.first(where: { $0.evidence == .appBundle }) else { return nil }
            let b = AppBundle(path: bundle.path, bundleId: a.bundleId, name: a.name, version: a.version, teamId: "SAMPLE", groupIds: [],
                              nestedIds: [], executables: [a.name], fromAppStore: false, hasSystemExtension: false, movable: true,
                              moveBlock: nil, identity: bundle.identity)
            return AppEntry(bundle: b, parts: parts, running: a.running, notRemovable: a.notRemovable)
        }.sorted { $0.trueSize > $1.trueSize }
        let leftovers = scenario.leftovers.compactMap { l -> Leftover? in
            let parts = l.parts.compactMap { part($0, id: l.bundleId) }
            return parts.isEmpty ? nil : Leftover(bundleId: l.bundleId, parts: parts, why: "No app with this identifier is on this Mac.")
        }
        return AppsReport(rulesVersion: Self.rulesVersion, home: Self.home, apps: apps, leftovers: leftovers,
                          unseen: fullAccessNow ? [] : [Self.home + "/Library/Containers", Self.home + "/Library/Group Containers"],
                          fullDiskAccess: fullAccessNow, seconds: 1.2)
    }

    // MARK: Files

    func filesIndex(_ roots: [String], at: Date) -> FilesIndex {
        lock.lock()
        let all = Array(leaves.values)
        lock.unlock()
        var idx = FilesIndex()
        idx.roots = roots
        idx.scannedAt = at.timeIntervalSince1970
        for r in roots {
            idx.folders.append(.init(name: r, parent: -1, looseBytes: 0, looseFiles: 0, notEntered: .entered))
        }
        var folderOf: [String: Int32] = [:]
        for (i, r) in roots.enumerated() {
            folderOf[r] = Int32(i)
            for f in scenario.folders where parent(of: f) == r {
                folderOf[f] = Int32(idx.folders.count)
                idx.folders.append(.init(name: (f as NSString).lastPathComponent, parent: Int32(i), looseBytes: 0, looseFiles: 0,
                                         notEntered: .entered))
            }
        }
        for l in all {
            guard let f = folderOf[parent(of: l.path)] ?? roots.firstIndex(where: { under(l.path, $0) }).map(Int32.init) else { continue }
            if case .file(let days) = l.role {
                let modified = Int64(at.addingTimeInterval(-Double(days) * 86_400).timeIntervalSince1970 * 1e9)
                idx.files.append(FileRecord(folder: f, name: (l.path as NSString).lastPathComponent, allocated: l.bytes, size: l.bytes,
                                            modified: modified, device: 1, inode: Make.stableHash(l.path), links: 1,
                                            kind: FileKind.of(name: l.path)))
            } else {
                idx.folders[Int(f)].looseBytes += l.bytes
                idx.folders[Int(f)].looseFiles += 1 + Int32(l.bytes / 4_000_000)
            }
        }
        return idx
    }

    /// Duplicates in a Files read: files of one size whose names are the same once " copy" or " (1)" is taken off.
    /// The made-up disk has no clones, so each copy frees its whole size.
    func duplicates(_ idx: FilesIndex) -> DuplicateReport {
        func key(_ name: String) -> String {
            let ext = (name as NSString).pathExtension
            var base = (name as NSString).deletingPathExtension
            for suffix in [" copy", " (1)", " (2)", " 2"] where base.hasSuffix(suffix) { base = String(base.dropLast(suffix.count)) }
            return base + "." + ext
        }
        var by: [String: [Int]] = [:]
        for (i, f) in idx.files.enumerated() where f.size >= DuplicateFinder.defaultMinSize {
            by["\(f.size)/" + key(f.name), default: []].append(i)
        }
        var groups: [DuplicateGroup] = []
        for (k, list) in by where list.count > 1 {
            let copies = list.map { i -> DuplicateCopy in
                let f = idx.files[i]
                return DuplicateCopy(path: idx.path(file: i), identity: f.identity, allocated: f.allocated, privateBytes: f.allocated,
                                     created: f.modifiedDate, modified: f.modifiedDate, sharesSpace: false)
            }
            groups.append(DuplicateGroup(id: String(Make.stableHash(k)), size: idx.files[list[0]].size,
                                         copies: DuplicateFinder.keeperOrder(copies, home: Self.home), sharesSpace: false))
        }
        groups.sort { ($0.gain, $0.id) > ($1.gain, $1.id) }
        let compared = by.values.filter { $0.count > 1 }.reduce(0) { $0 + $1.count }
        return DuplicateReport(roots: idx.roots, minSize: DuplicateFinder.defaultMinSize, groups: groups, compared: compared,
                               bytesRead: 0, skipped: .init(), cancelled: false, seconds: 0.9)
    }

    /// The folders directly in the made-up home folder, as listing it would give them.
    var homeFolders: [String] { scenario.tops.map(\.path).filter { parent(of: $0) == Self.home }.sorted() }

    // MARK: removal

    /// Moves what a plan lists into a new held clean. Items the scenario names are skipped or fail.
    func clean(_ plan: CleanPlan) -> RemovalReport {
        let before = available
        var outcomes: [ItemOutcome] = []
        var commands: [CommandOutcome] = []
        lock.lock()
        var entries: [DummyClean.Entry] = []
        let planPaths = Set(plan.items.map(\.path))
        for i in plan.items {
            if let k = i.keeps, planPaths.contains(k.path) || leaves[k.path] == nil || k.path == i.path {
                // As the real engine: a duplicate goes only while the copy that stays is there and not in the plan.
                outcomes.append(Make.outcome(rule: i.ruleId, path: i.path, status: .skipped, bytes: i.allocated,
                                             reasons: [Finding("lastCopy", "The copy that stays is gone or in the same plan, so this copy stays too.", data: [k.path])]))
            } else if let s = scenario.trouble.skipUnder.first(where: { under(i.path, $0.path) }) {
                outcomes.append(Make.outcome(rule: i.ruleId, path: i.path, status: .skipped, bytes: i.allocated,
                                             reasons: [Finding("ownerRunning", "\(s.app) is open.", data: [s.app])]))
            } else if scenario.trouble.fail.contains(i.path) {
                outcomes.append(Make.outcome(rule: i.ruleId, path: i.path, status: .failed, bytes: i.allocated,
                                             reasons: [Finding("posix", "Operation not permitted.")]))
            } else if case let found = leaves.values.filter({ under($0.path, i.path) }), !found.isEmpty {
                // An item is a leaf, or a folder with every leaf inside it (an app, its support folder).
                for l in found { leaves[l.path] = nil }
                let e = DummyClean.Entry(rule: i.ruleId, path: i.path, leaves: found,
                                         heldName: "\(entries.count + 1)-" + (i.path as NSString).lastPathComponent)
                entries.append(e)
                outcomes.append(Make.outcome(rule: i.ruleId, path: i.path, status: .moved, bytes: e.bytes))
            } else {
                outcomes.append(Make.outcome(rule: i.ruleId, path: i.path, status: .skipped, bytes: i.allocated,
                                             reasons: [Finding("changed", "It changed since the scan.")]))
            }
        }
        for c in plan.commands {
            // The owner's command deletes part of what it works on, once: run again with nothing new, it frees nothing.
            // It cannot be put back.
            for (p, l) in leaves where l.role == .commandTarget(rule: c.ruleId) && !toolCleaned.contains(p) {
                leaves[p]?.bytes = l.bytes * 3 / 10
                toolCleaned.insert(p)
            }
            commands.append(Make.commandOutcome(c, status: .ran))
        }
        var folder: String?
        if !entries.isEmpty {
            cleanCount += 1
            let f = Self.heldRoot + "/clean-\(cleanCount)"
            let now = Date()
            cleans.append(DummyClean(folder: f, createdAt: now, keepUntil: now.addingTimeInterval(7 * 86_400), entries: entries))
            folder = f
        }
        lock.unlock()
        let r = Make.report(planId: plan.id, items: outcomes, commands: commands, holding: folder, before: before, after: available)
        changed()
        return r
    }

    func cleanFolders() -> [String] { lock.lock(); defer { lock.unlock() }; return cleans.map(\.folder) }

    func receipt(_ folder: String) throws -> Receipt {
        lock.lock(); defer { lock.unlock() }
        guard let c = cleans.first(where: { $0.folder == folder }) else { throw CocoaError(.fileNoSuchFile) }
        return Make.receipt(id: (folder as NSString).lastPathComponent, createdAt: c.createdAt, keepUntil: c.keepUntil,
                            entries: c.entries.map { Make.receiptEntry(rule: $0.rule, path: $0.path, heldName: $0.heldName,
                                                                       bytes: $0.bytes, putBack: $0.putBack) },
                            freed: c.freed)
    }

    static func rule(of l: DummyLeaf) -> String {
        switch l.role {
        case .junk(let r), .commandTarget(let r): r
        case .file, .filler: "own-files"
        }
    }

    /// Puts held items back where they were. A put-back never overwrites.
    func putBack(_ folder: String, only: Set<String>?) -> RemovalReport {
        let before = available
        lock.lock()
        var out: [ItemOutcome] = []
        if let ci = cleans.firstIndex(where: { $0.folder == folder }), !cleans[ci].freed {
            for ei in cleans[ci].entries.indices where !cleans[ci].entries[ei].putBack {
                let e = cleans[ci].entries[ei]
                guard only?.contains(e.heldName) ?? true else { continue }
                if e.leaves.contains(where: { leaves[$0.path] != nil }) {
                    out.append(Make.outcome(rule: e.rule, path: e.path, status: .skipped, bytes: e.bytes,
                                            reasons: [Finding("exists", "Something is in its place now.")]))
                    continue
                }
                for var l in e.leaves { l.recent = false; leaves[l.path] = l }
                cleans[ci].entries[ei].putBack = true
                out.append(Make.outcome(rule: e.rule, path: e.path, status: .putBack, bytes: e.bytes))
            }
            if cleans[ci].entries.allSatisfy(\.putBack) { cleans.remove(at: ci) }
        }
        lock.unlock()
        let r = Make.report(planId: folder, items: out, holding: folder, before: before, after: available)
        changed()
        return r
    }

    /// Deletes a held clean's items for good: the space comes back.
    func freeNow(_ folder: String) -> RemovalReport {
        let before = available
        lock.lock()
        var out: [ItemOutcome] = []
        if let ci = cleans.firstIndex(where: { $0.folder == folder }), !cleans[ci].freed {
            for e in cleans[ci].entries where !e.putBack {
                out.append(Make.outcome(rule: e.rule, path: e.path, status: .freed, bytes: e.bytes))
            }
            cleans[ci].freed = true
        }
        lock.unlock()
        let r = Make.report(planId: folder, items: out, holding: folder, before: before, after: available)
        changed()
        return r
    }

    /// Drops a freed clean, as the real engine removes the folder of a clean that freed its space at once.
    func forget(_ folder: String) {
        lock.lock(); cleans.removeAll { $0.folder == folder && $0.freed }; lock.unlock()
    }

    /// How long a step takes on a real Mac, before the timing setting.
    func seconds(cleaning n: Int) -> Double { min(2.2, 0.35 + 0.03 * Double(n)) }
    func seconds(freeing bytes: Int64) -> Double { min(2.4, 0.45 + Double(bytes) / Double(Self.gb) * 0.03) }
    func seconds(puttingBack n: Int) -> Double { min(1.6, 0.3 + 0.025 * Double(n)) }
    func heldCount(_ folder: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        return cleans.first { $0.folder == folder }?.entries.filter { !$0.putBack }.count ?? 0
    }
    func heldBytes(_ folder: String) -> Int64 {
        lock.lock(); defer { lock.unlock() }
        return cleans.first { $0.folder == folder }?.heldBytes ?? 0
    }

    func parent(of p: String) -> String { (p as NSString).deletingLastPathComponent }
}

func under(_ p: String, _ root: String) -> Bool { p == root || p.hasPrefix(root == "/" ? "/" : root + "/") }
