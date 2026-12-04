// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation
import Observation
import OortCleanCore

/// One clean whose items are held, as "Recently removed" shows it.
public struct HeldClean: Identifiable, Equatable, Sendable {
    public struct Entry: Identifiable, Equatable, Sendable {
        public var heldName: String
        public var ruleId: String
        /// Where it was, as data.
        public var originalPath: String
        public var allocated: Int64
        public var id: String { heldName }
    }
    public var folder: String
    public var createdAt: Date
    public var keepUntil: Date
    public var entries: [Entry]
    public var id: String { folder }
    public var bytes: Int64 { entries.reduce(0) { $0 + $1.allocated } }
}

extension HeldClean {
    /// The rule of a person's own files, removed from the Files tab.
    static let ownFilesRule = "own-files"

    /// Which tab a clean belongs to, by the rules of its items: the Files tab's own files, the Apps tab's app rules
    /// (every id starts with "app-"), or Junk.
    enum Kind { case junk, files, apps }

    static func kind(_ r: Receipt) -> Kind {
        if r.entries.contains(where: { $0.ruleId == ownFilesRule }) { return .files }
        if r.entries.contains(where: { $0.ruleId.hasPrefix("app-") }) { return .apps }
        return .junk
    }

    /// The cleans held in an engine's holding folder: Junk's, or the Files tab's.
    static func read(_ e: any CleanEngine, ownFiles: Bool) -> [HeldClean] { read(e, kind: ownFiles ? .files : .junk) }

    /// The cleans of one tab held in an engine's holding folder.
    static func read(_ e: any CleanEngine, kind: Kind) -> [HeldClean] {
        e.cleanFolders().compactMap { f -> HeldClean? in
            guard let r = try? e.receipt(cleanFolder: f), !r.freed else { return nil }
            guard Self.kind(r) == kind else { return nil }
            let entries = r.entries.filter { !$0.putBack }.map {
                HeldClean.Entry(heldName: $0.heldName, ruleId: $0.ruleId, originalPath: $0.originalPath, allocated: $0.allocated)
            }
            return entries.isEmpty ? nil : HeldClean(folder: f, createdAt: r.createdAt, keepUntil: r.keepUntil, entries: entries)
        }.sorted { $0.createdAt > $1.createdAt }
    }
}

/// What a clean did.
public struct CleanOutcome: Equatable, Sendable {
    public var moved: [ItemOutcome]
    public var notMoved: [ItemOutcome]
    public var commands: [CommandOutcome]
    /// The figure the person was shown for the moved items.
    public var movedBytes: Int64
    public var cleanFolder: String?
    /// What the volume gained during the clean. Moving into the holding folder frees nothing yet.
    public var gained: Int64?

    public init(moved: [ItemOutcome], notMoved: [ItemOutcome], commands: [CommandOutcome], movedBytes: Int64, cleanFolder: String?,
                gained: Int64?) {
        self.moved = moved; self.notMoved = notMoved; self.commands = commands; self.movedBytes = movedBytes
        self.cleanFolder = cleanFolder; self.gained = gained
    }
}

/// What freeing the space did.
public struct RemovedItem: Equatable, Sendable {
    public var path: String
    public var bytes: Int64
    public init(path: String, bytes: Int64) { self.path = path; self.bytes = bytes }
}

public struct FreeOutcome: Equatable, Sendable {
    public var freedItems: Int
    public var failed: [ItemOutcome]
    /// The figure the person was shown before freeing.
    public var expected: Int64
    /// What the volume gained, read before and after.
    public var gained: Int64?
    /// The volume's free space before and after, as read by the engine.
    public var freeBefore: Int64? = nil
    public var freeAfter: Int64? = nil
    /// What was deleted for good: where each item was, and its size.
    public var removed: [RemovedItem] = []

    public init(freedItems: Int, failed: [ItemOutcome], expected: Int64, gained: Int64?, freeBefore: Int64? = nil, freeAfter: Int64? = nil,
                removed: [RemovedItem] = []) {
        self.freedItems = freedItems; self.failed = failed; self.expected = expected; self.gained = gained
        self.freeBefore = freeBefore; self.freeAfter = freeAfter; self.removed = removed
    }
}

@MainActor @Observable
public final class JunkModel {
    public enum Phase: Equatable { case idle, scanning, ready, failed(String) }
    public enum Step: Equatable {
        case none
        /// The exact list a clean will follow, before anything moves.
        case confirming(CleanPlan)
        case cleaning
        /// After a clean: what moved, and the question of SPEC rule 8.
        case cleaned(CleanOutcome)
        case freeing
        case freed(FreeOutcome)
        case failed(String)
    }

    public private(set) var phase: Phase = .idle
    public private(set) var report: JunkReport?
    /// What removing each item gives back, by path, read for the items a person may remove.
    public private(set) var privateBytes: [String: Int64] = [:]
    public var ticked: Set<String> = []
    public var tickedCommands: Set<String> = []
    public var expanded: Set<String> = []
    public var step: Step = .none { didSet { proposalStepChanged(from: oldValue) } }
    /// A clean an agent proposed, while its review or its clean is shown (JunkModel+Proposal.swift).
    public internal(set) var proposal: ProposalShown?
    @ObservationIgnored var ticksBeforeProposal: (Set<String>, Set<String>)?
    @ObservationIgnored public var onProposal: (@MainActor (String, ProposalStatus) -> Void)?
    /// The rule whose review is open on the stage, from a press on its block of the pile. Nil: the pile.
    public var openRule: String?
    public private(set) var held: [HeldClean] = []
    public private(set) var heldError: String?
    /// Held cleans freed while the app ran, so the Map can take their items out of the places the scan saw.
    public private(set) var freedThisSession: [HeldClean] = []
    /// What the held clean being freed holds, while it is freed: the held block's figure on the way to the disk.
    public internal(set) var freeingBytes: Int64 = 0
    /// Clean folders freed at launch because their 7 days were over.
    public private(set) var freedAtLaunch: [String] = []
    /// Held items past their 7 days that were not freed at launch because they are on the keep list.
    public private(set) var keptAtLaunch = 0

    let services: Services
    public var home: String { services.home }
    /// The detail level the person chose: every item with its tick and its reason. Remembered between launches
    /// (docs/DESIGN.md section 7).
    public var detail: Bool = false { didSet { if detail != oldValue { services.flags.save(Self.detailKey, detail) } } }
    static let detailKey = "OortCleanJunkDetail"

    public init(services: Services) { self.services = services; detail = services.flags.load(Self.detailKey) }

    /// The simple page's tiles: the groups of rules by what they free, largest first, at most `limit`; the rest
    /// are one tile "Other". The tiles' figures add up to `total`, the figure on the Clean button.
    public func tiles(limit: Int = 3) -> [(name: String, chosen: Int64, found: Int64)] {
        var t = sections.map { s in
            (name: s.name, chosen: s.groups.reduce(Int64(0)) { $0 + tickedBytes($1) }, found: s.groups.reduce(Int64(0)) { $0 + foundBytes($1) })
        }.filter { $0.found > 0 }
        t.sort { ($0.chosen, $0.found) > ($1.chosen, $1.found) }
        guard t.count > limit else { return t }
        let rest = t[(limit - 1)...]
        return Array(t.prefix(limit - 1)) + [(name: "Other", chosen: rest.reduce(0) { $0 + $1.chosen }, found: rest.reduce(0) { $0 + $1.found })]
    }

    // MARK: reading

    public func scan() async {
        if phase == .scanning { return }
        phase = .scanning
        let read = services.junkReport, sizes = services.privateSizes
        let result = await Task.detached(priority: .userInitiated) { () -> Result<(JunkReport, [String: Int64?]), Error> in
            Result {
                let r = try read()
                // The private size is read only for items a person may remove (SPEC section 4).
                let paths = r.groups.flatMap { $0.items.filter { $0.blockers.isEmpty }.map(\.path) }
                return (r, sizes(paths))
            }
        }.value
        switch result {
        case .success(let (r, sizes)): apply(r, privateSizes: sizes); OverviewModel.returnFreedMemory()
        case .failure(let e): phase = .failed("\(e)")
        }
    }

    /// Sets a report directly, with what is ticked by default. Used by `scan`, tests and the offscreen renderer.
    public func apply(_ r: JunkReport, privateSizes: [String: Int64?]) {
        report = r
        privateBytes = privateSizes.compactMapValues { $0 }
        // An item that frees nothing (an empty cache folder, or one whose blocks are all shared) is never ticked:
        // ticking it changes no figure, and the group's box would show a partial tick next to "Zero KB chosen".
        ticked = Set(r.groups.flatMap { $0.items.filter { $0.ticked && canTick($0) }.map(Self.key) })
        tickedCommands = Set(r.groups.compactMap { $0.command?.ticked == true ? $0.ruleId : nil })
        phase = .ready
    }

    public static func key(_ i: JunkItem) -> String { i.ruleId + "\u{0}" + i.path }

    // MARK: what is shown

    /// The rule groups in the order of the rules, each with the rules that found something.
    public var sections: [(name: String, groups: [JunkGroup])] {
        guard let r = report else { return [] }
        var out: [(name: String, groups: [JunkGroup])] = []
        for g in r.groups where !g.items.isEmpty || g.command != nil || needsAccess(g) {
            if let i = out.firstIndex(where: { $0.name == g.group }) { out[i].groups.append(g) }
            else { out.append((g.group, [g])) }
        }
        return out
    }

    /// True when a rule found nothing because the folder it looks in cannot be read without Full Disk Access.
    public func needsAccess(_ g: JunkGroup) -> Bool { g.items.isEmpty && g.command == nil && !g.refused.isEmpty }

    /// What removing an item gives back: its private size when read, else its allocated size.
    public func frees(_ i: JunkItem) -> Int64 { privateBytes[i.path] ?? i.allocated }

    public func isTicked(_ i: JunkItem) -> Bool { ticked.contains(Self.key(i)) }

    public func canTick(_ i: JunkItem) -> Bool { i.blockers.isEmpty && frees(i) > 0 }

    /// Why an item cannot be ticked, or why it is not ticked by default. Nil when nothing holds it back.
    public func reason(_ i: JunkItem) -> String? {
        if let b = i.blockers.first { return Self.text(b) }
        if frees(i) <= 0 { return "Frees no space" }
        if let c = i.cautions.first { return Self.text(c) }
        return nil
    }

    static func text(_ f: Finding) -> String {
        switch f.code {
        case "ownerRunning":
            return f.data.isEmpty ? "Its app is running" : "Open in \(f.data.joined(separator: ", "))"
        case "open":
            let names = f.data.map { $0.components(separatedBy: " (").first ?? $0 }
            return names.isEmpty ? "Open in another app" : "Open in \(Array(Set(names)).sorted().joined(separator: ", "))"
        case "denied": return "On the deny list"
        case "tooNew": return f.message.replacingOccurrences(of: ".", with: "")
        case "keptNewest": return "Kept: one of the newest"
        case "cloud": return "In a cloud folder"
        case "notGitIgnored": return "Not ignored by git"
        case "gitUnavailable": return "git is not installed"
        case "ownerUnknown": return "Its app is not known"
        case "partlyUnread": return "Part of it cannot be read"
        case "liveStateUnknown": return "Cannot tell if it is in use"
        case "keptByYou": return "On your keep list"
        case "releasedByYou": return "You took it off your keep list"
        default: return f.message.hasSuffix(".") ? String(f.message.dropLast()) : f.message
        }
    }

    /// The one total: what the ticked items give back. The same figure on the Clean button, in the list a person
    /// sees before removal, and in the summary.
    public var total: Int64 {
        guard let r = report else { return 0 }
        return r.groups.reduce(0) { $0 + tickedBytes($1) }
    }

    public func tickedBytes(_ g: JunkGroup) -> Int64 {
        g.items.filter(isTicked).reduce(0) { $0 + frees($1) }
    }

    public func foundBytes(_ g: JunkGroup) -> Int64 { g.items.reduce(0) { $0 + frees($1) } }

    public var found: Int64 { report?.groups.reduce(0) { $0 + foundBytes($1) } ?? 0 }

    public var tickedCount: Int { ticked.count }

    // MARK: ticking

    public func toggle(_ i: JunkItem) {
        guard canTick(i) else { return }
        let k = Self.key(i)
        if ticked.contains(k) { ticked.remove(k) } else { ticked.insert(k) }
    }

    public enum GroupTick { case none, some, all }

    public func groupTick(_ g: JunkGroup) -> GroupTick {
        let can = g.items.filter(canTick)
        let on = can.filter(isTicked).count + (g.command != nil && tickedCommands.contains(g.ruleId) ? 1 : 0)
        let all = can.count + (g.command.map { $0.blockers.isEmpty ? 1 : 0 } ?? 0)
        if on == 0 { return .none }
        return on == all ? .all : .some
    }

    /// Ticks every item of a rule that can be ticked, or unticks them all.
    public func toggleGroup(_ g: JunkGroup) {
        let on = groupTick(g) != .all
        for i in g.items where canTick(i) {
            if on { ticked.insert(Self.key(i)) } else { ticked.remove(Self.key(i)) }
        }
        if let c = g.command, c.blockers.isEmpty {
            if on { tickedCommands.insert(g.ruleId) } else { tickedCommands.remove(g.ruleId) }
        }
    }

    /// Ticks or unticks a rule's owner command.
    public func toggleGroupCommand(_ g: JunkGroup) {
        guard g.command?.blockers.isEmpty == true else { return }
        if tickedCommands.contains(g.ruleId) { tickedCommands.remove(g.ruleId) } else { tickedCommands.insert(g.ruleId) }
    }

    public func toggleExpanded(_ g: JunkGroup) {
        if expanded.contains(g.ruleId) { expanded.remove(g.ruleId) } else { expanded.insert(g.ruleId) }
    }

    // MARK: the plan

    /// The plan made of what is ticked now.
    public func plan() -> CleanPlan? {
        guard var r = report else { return nil }
        for gi in r.groups.indices {
            for ii in r.groups[gi].items.indices {
                let i = r.groups[gi].items[ii]
                r.groups[gi].items[ii].ticked = canTick(i) && isTicked(i)
            }
            if r.groups[gi].command != nil {
                r.groups[gi].command!.ticked = r.groups[gi].command!.blockers.isEmpty && tickedCommands.contains(r.groups[gi].ruleId)
            }
        }
        var p = services.keeping(CleanPlan.fromReport(r, rules: services.rules))
        for i in p.items.indices { p.items[i].privateBytes = privateBytes[p.items[i].path] }
        return p
    }

    /// Bytes a plan's items give back, counted the same way as `total`.
    public func bytes(of plan: CleanPlan) -> Int64 {
        plan.items.reduce(0) { $0 + ($1.privateBytes ?? $1.allocated) }
    }

    public var canClean: Bool { phase == .ready && (!ticked.isEmpty || !tickedCommands.isEmpty) }

    /// Shows the exact list before anything is removed.
    public func askToClean() {
        guard canClean, let p = plan() else { return }
        step = .confirming(p)
    }

    public func cancel() { step = .none }

    /// Runs the plan the person saw. Nothing else.
    public func confirmClean() async {
        guard case .confirming(let plan) = step else { return }
        step = .cleaning
        proposalCleanStarted(plan)
        let make = services.engine
        let result = await Task.detached(priority: .userInitiated) { () -> Result<RemovalReport, Error> in
            Result {
                guard let e = try make(true) else { throw CocoaError(.fileNoSuchFile) }
                return e.run(plan, mode: .remove)
            }
        }.value
        proposalCleanEnded(plan, report: try? result.get())
        switch result {
        case .failure(let e):
            step = .failed("Nothing was removed. \(e)")
        case .success(let rep):
            let shown = Dictionary(plan.items.map { ($0.path, $0.privateBytes ?? $0.allocated) }, uniquingKeysWith: { a, _ in a })
            let moved = rep.items.filter { $0.status == .moved }
            // What moved is no longer where the scan saw it: the Junk total and the sidebar drop by exactly the
            // moved figure now, not at the next scan. Put back rescans.
            dropMoved(Set(moved.map(\.path)), ranCommands: Set(rep.commands.filter { $0.status == .ran }.map(\.ruleId)))
            step = .cleaned(CleanOutcome(
                moved: moved, notMoved: rep.items.filter { $0.status != .moved }, commands: rep.commands,
                movedBytes: moved.reduce(0) { $0 + (shown[$1.path] ?? $1.allocated) },
                cleanFolder: rep.holdingFolder,
                gained: zip2(rep.availableBefore, rep.availableAfter).map { $1 - $0 }))
        }
        await loadHeld()
    }

    /// Takes what a clean moved out of the report, its ticks and its sizes, and unticks the owner commands that ran.
    func dropMoved(_ paths: Set<String>, ranCommands: Set<String>) {
        tickedCommands.subtract(ranCommands)
        guard var r = report, !paths.isEmpty else { return }
        for gi in r.groups.indices { r.groups[gi].items.removeAll { paths.contains($0.path) } }
        report = r
        ticked = ticked.filter { k in !paths.contains(String(k.split(separator: "\u{0}", maxSplits: 1).last ?? "")) }
        for p in paths { privateBytes.removeValue(forKey: p) }
    }

    /// The person chose to keep the moved items for 7 days.
    public func keep() async {
        step = .none
        await scan()
    }

    // MARK: held cleans

    public func loadHeld() async {
        let make = services.engine
        let result = await Task.detached { () -> Result<[HeldClean], Error> in
            Result {
                guard let e = try make(false) else { return [] }
                // A Files clean is listed and put back by the Files tab, whose engine has the chosen folders.
                return HeldClean.read(e, ownFiles: false)
            }
        }.value
        switch result {
        case .success(let h): held = h; heldError = nil
        case .failure(let e): heldError = "\(e)"
        }
    }

    /// Puts held items back where they were: one, or all of a clean.
    @discardableResult
    public func putBack(_ clean: HeldClean, only entry: HeldClean.Entry? = nil) async -> RemovalReport? {
        let make = services.engine, folder = clean.folder
        let only = entry.map { Set([$0.heldName]) }
        let rep = await Task.detached { () -> RemovalReport? in
            (try? make(false))?.putBack(cleanFolder: folder, only: only, mode: .remove)
        }.value
        await loadHeld()
        if phase == .ready { await scan() }
        return rep
    }

    /// Frees the space of one held clean now. Only what its receipt lists.
    public func freeNow(_ folder: String) async {
        let wasHeld = held.first { $0.folder == folder }
        freeingBytes = wasHeld?.bytes ?? 0
        step = .freeing
        let make = services.engine
        let result = await Task.detached { () -> Result<RemovalReport, Error> in
            Result {
                guard let e = try make(false) else { throw CocoaError(.fileNoSuchFile) }
                return e.freeNow(cleanFolder: folder, mode: .remove)
            }
        }.value
        switch result {
        case .failure(let e): step = .failed("Nothing was freed. \(e)")
        case .success(let rep):
            let done = rep.items.filter { $0.status == .freed }
            // Items that failed stay held; the next load of the held list shows them again.
            if let h = wasHeld, !done.isEmpty { freedThisSession.append(h) }
            let failed = rep.items.filter { $0.status != .freed }
            // Where each freed item was before the clean moved it. When some failed, their held paths are left out.
            let removed: [RemovedItem] = failed.isEmpty
                ? (wasHeld?.entries.map { RemovedItem(path: $0.originalPath, bytes: $0.allocated) } ?? [])
                : done.map { RemovedItem(path: $0.path, bytes: $0.allocated) }
            step = .freed(FreeOutcome(freedItems: done.count, failed: failed,
                                      expected: done.reduce(0) { $0 + $1.allocated },
                                      gained: zip2(rep.availableBefore, rep.availableAfter).map { $1 - $0 },
                                      freeBefore: rep.availableBefore, freeAfter: rep.availableAfter, removed: removed))
        }
        await loadHeld()
    }

    /// The person freed the space right after a clean.
    public func freeNowAfterClean() async {
        guard case .cleaned(let o) = step, let f = o.cleanFolder else { step = .none; return }
        await freeNow(f)
    }

    /// Puts a whole clean back from its result, and closes the result: the Map unfolds what the clean folded.
    public func putBackFromResult(_ clean: HeldClean) async {
        step = .none
        await putBack(clean)
    }

    public func done() async {
        step = .none
        await scan()
    }

    /// At launch: frees the cleans whose receipt says their 7 days are over. Nothing else.
    public func freeExpired() async {
        let make = services.engine, now = services.now()
        let (freed, kept) = await Task.detached { () -> ([String], Int) in
            guard let e = try? make(false) else { return ([], 0) }
            var out: [String] = []
            var kept = 0
            for f in e.cleanFolders() {
                guard let r = try? e.receipt(cleanFolder: f), !r.freed, r.keepUntil <= now else { continue }
                let rep = e.freeNow(cleanFolder: f, mode: .remove)
                if rep.items.contains(where: { $0.status == .freed }) { out.append(f) }
                kept += rep.items.filter { $0.reasons.contains { $0.code == "keptByYou" } }.count
            }
            return (out, kept)
        }.value
        freedAtLaunch = freed
        keptAtLaunch = kept
        await loadHeld()
    }
}

func zip2<A, B>(_ a: A?, _ b: B?) -> (A, B)? {
    guard let a, let b else { return nil }
    return (a, b)
}
