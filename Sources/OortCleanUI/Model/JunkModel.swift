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
        /// A delete that may have begun under its held name, on the keep or skip list now: the engine never frees it
        /// while it is listed (`keptMayBeHollow`), and it is never put back.
        public var kept = false
        /// File or folder, from the receipt: the mark its row shows once it is gone.
        public var kind: ObjectType? = nil
        public var id: String { heldName }
    }
    public var folder: String
    public var createdAt: Date
    public var keepUntil: Date
    /// Held: each can be put back.
    public var entries: [Entry]
    /// Whose delete began and could not finish: never put back, tried again by "Free now" and at every launch
    /// (SPEC section 3 rule 8). Never counted in `bytes`.
    public var notDeleted: [Entry] = []
    public var id: String { folder }
    /// What can be put back.
    public var bytes: Int64 { entries.reduce(0) { $0 + $1.allocated } }
    /// What could not finish deleting.
    public var notDeletedBytes: Int64 { notDeleted.reduce(0) { $0 + $1.allocated } }
    /// The one row of what could not finish deleting that carries "Free now": none when the clean holds items (its own
    /// "Free now" tries those deletes too), else the first one not kept by the keep list. One button per clean.
    public var freeRow: Entry.ID? { entries.isEmpty ? notDeleted.first { !$0.kept }?.id : nil }
}

extension HeldClean {
    /// The rule of a person's own files, removed from the Overview's lists.
    static let ownFilesRule = "own-files"

    /// Which tab a clean belongs to, by the rules of its items: the person's own files, the Apps tab's app rules
    /// (every id starts with "app-"), or Junk.
    enum Kind { case junk, files, apps }

    static func kind(_ r: Receipt) -> Kind {
        // Also by the entries that are no longer held: a clean whose only items could not finish deleting stays in its tab.
        let all = r.entries + (r.freedEntries ?? [])
        if all.contains(where: { $0.ruleId == ownFilesRule }) { return .files }
        if all.contains(where: { $0.ruleId.hasPrefix("app-") }) { return .apps }
        return .junk
    }

    /// The cleans held in an engine's holding folder: Junk's, or those of the person's own files.
    static func read(_ e: any CleanEngine, ownFiles: Bool, lists: PersonalLists?) -> [HeldClean] {
        read(e, kind: ownFiles ? .files : .junk, lists: lists)
    }

    /// The allocated bytes of what is at `path` in the holding folder: an item whose delete could not finish, which
    /// was at `original` before the clean. Never follows a link. Never crosses onto another volume: what is on another
    /// device than `device` (the items folder's, as read now, when nil) is neither counted nor entered, so a mount
    /// point inside it is not read, and an item that is one is not read at all. Never enters a cloud-only folder.
    /// "Don't look inside" (`skipped`, asked with the place each folder had before the clean): a listed folder inside
    /// it is not entered, and an item that is or lies inside one is not read at all. Nil when it is not read, cannot
    /// be read or holds more than 100,000 entries (then the receipt's figure).
    static func allocatedLeft(_ path: String, original: String, skipped: (String) -> Bool, device: dev_t? = nil) -> Int64? {
        guard !skipped(original) else { return nil }
        var st = stat()
        let dev: dev_t
        if let device { dev = device } else {
            guard lstat((path as NSString).deletingLastPathComponent, &st) == 0 else { return nil }
            dev = st.st_dev
        }
        guard lstat(path, &st) == 0, st.st_dev == dev else { return nil }
        var total = Int64(st.st_blocks) * 512
        guard st.st_mode & S_IFMT == S_IFDIR, st.st_flags & UInt32(SF_DATALESS) == 0 else { return total }
        // Folders still to read, relative to `path`.
        var folders = [""]
        var n = 0
        while let rel = folders.popLast() {
            guard let d = opendir(rel.isEmpty ? path : path + "/" + rel) else { return nil }
            defer { closedir(d) }
            while let ent = readdir(d) {
                let name = withUnsafeBytes(of: ent.pointee.d_name) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
                if name == "." || name == ".." { continue }
                n += 1
                if n > 100_000 { return nil }
                let r = rel.isEmpty ? name : rel + "/" + name
                guard lstat(path + "/" + r, &st) == 0, st.st_dev == dev else { continue }
                if st.st_mode & S_IFMT == S_IFDIR {
                    if st.st_flags & UInt32(SF_DATALESS) != 0 || skipped(original + "/" + r) { continue }
                    folders.append(r)
                }
                total += Int64(st.st_blocks) * 512
            }
        }
        return total
    }

    /// The cleans of one tab held in an engine's holding folder. `lists`: the person's keep and skip lists as read now;
    /// nil when they cannot be read, and then nothing left of a stuck item is read (the receipt's figure).
    static func read(_ e: any CleanEngine, kind: Kind, lists: PersonalLists?) -> [HeldClean] {
        e.cleanFolders().compactMap { f -> HeldClean? in
            guard let r = try? e.receipt(cleanFolder: f), !r.freed else { return nil }
            guard Self.kind(r) == kind else { return nil }
            func entry(_ x: ReceiptEntry) -> Entry {
                Entry(heldName: x.heldName, ruleId: x.ruleId, originalPath: x.originalPath, allocated: x.allocated, kind: x.identity.type)
            }
            let entries = r.entries.filter { !$0.putBack }.map(entry)
            // What is left of it, read from the holding folder: part of it was deleted already.
            let notDeleted = (r.freedEntries ?? []).filter { $0.freeing == true }.map { x -> Entry in
                var n = entry(x)
                let name = x.mayBeHollow == true ? x.heldName : Receipt.deletingName(x.heldName)
                n.allocated = lists.flatMap { l in
                    Self.allocatedLeft(f + "/" + Receipt.itemsFolder + "/" + name, original: x.originalPath, skipped: l.isSkipped)
                } ?? x.allocated
                // The same question the engine asks before it frees one (`RemovalEngine.keptCheck`).
                n.kept = x.mayBeHollow == true && lists?.protecting(x.originalPath) != nil
                return n
            }
            return entries.isEmpty && notDeleted.isEmpty ? nil
                : HeldClean(folder: f, createdAt: r.createdAt, keepUntil: r.keepUntil, entries: entries, notDeleted: notDeleted)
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
    /// What the review said it frees at once.
    public var bytes: Int64
    /// What the review said it frees once macOS removes the snapshots that hold it, when they still held it at
    /// clean time (`CleanPlan.laterStill`).
    public var later: Int64
    /// What the review said a snapshot another app made holds of it.
    public var heldByOtherSnapshots: Int64
    /// The rule that matched it, when known: the done list groups its rows by rule, as the review did.
    public var ruleId: String?
    /// File or folder, when known: the row's mark, as the review showed it.
    public var kind: ObjectType?
    public init(path: String, bytes: Int64, later: Int64 = 0, heldByOtherSnapshots: Int64 = 0, ruleId: String? = nil, kind: ObjectType? = nil) {
        self.path = path; self.bytes = bytes; self.later = later; self.heldByOtherSnapshots = heldByOtherSnapshots; self.ruleId = ruleId
        self.kind = kind
    }

    /// What a free of held cleans removed, where each item was before the clean moved it, with its rule and kind from
    /// the receipt, so its row reads as the review's did. `all`: every entry of the clean went.
    static func afterFree(_ held: HeldClean?, done: [ItemOutcome], all: Bool) -> [RemovedItem] {
        let entries = held.map { $0.entries + $0.notDeleted } ?? []
        func item(_ e: HeldClean.Entry) -> RemovedItem { RemovedItem(path: e.originalPath, bytes: e.allocated, ruleId: e.ruleId, kind: e.kind) }
        if all { return entries.map(item) }
        return done.map { o in
            var r = entries.first { $0.originalPath == o.path }.map(item) ?? RemovedItem(path: o.path, bytes: o.allocated, ruleId: o.ruleId)
            r.bytes = o.allocated
            return r
        }
    }
    /// The row's figure: the same as the review row's, what it frees at once plus later.
    public var upTo: Int64 { bytes + max(0, later) }
    /// The row's line, in the review row's words, past tense. Nil: no snapshot holds it, and the row names its folder.
    public var line: String? { JunkModel.heldLine(now: bytes, later: later, heldByOtherSnapshots: heldByOtherSnapshots, past: true) }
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
    /// A clean that freed at once: items that could not be deleted and were put back where they were.
    public var putBack: [ItemOutcome] = []
    /// A clean that freed at once: items that were not removed at all, because they changed or are in use.
    public var notRemoved: [ItemOutcome] = []
    /// A clean that freed at once: the tools' own cleanups.
    public var commands: [CommandOutcome] = []
    /// What the deleted items give back once macOS removes the local snapshots that hold them: never part of
    /// `gained` or `expected`, and never shown as gained. Never more than the deleted items took minus the measured
    /// gain, so "gained" and "later" never add up to more than the items took.
    public var later: Int64 = 0

    public init(freedItems: Int, failed: [ItemOutcome], expected: Int64, gained: Int64?, freeBefore: Int64? = nil, freeAfter: Int64? = nil,
                removed: [RemovedItem] = []) {
        self.freedItems = freedItems; self.failed = failed; self.expected = expected; self.gained = gained
        self.freeBefore = freeBefore; self.freeAfter = freeAfter; self.removed = removed
    }

    /// What a clean that freed its space at once did (`CleanEngine.runAndFree`). `shown` is the figure the person
    /// was shown for each item; `later`, what still comes back once macOS removes the snapshots that hold it, read at
    /// clean time (`CleanPlan.laterStill`); `heldByOther`, what another app's snapshot holds. Items that stay held
    /// (neither deleted nor put back) are in `failed`, as after a free.
    public init(freedAtOnce rep: RemovalReport, shown: [String: Int64], later: [String: Int64] = [:], heldByOther: [String: Int64] = [:],
                kinds: [String: ObjectType] = [:]) {
        let freed = rep.items.filter { $0.status == .freed }
        let gained = zip2(rep.availableBefore, rep.availableAfter).map { $1 - $0 }
        let expected = freed.reduce(0) { $0 + (shown[$1.path] ?? $1.allocated) }
        // A delete that began and could not finish is in `failed` too: it was removed from its place, is not held and
        // is never put back (SPEC section 3 rule 8). It is never "not removed".
        let begun = { (o: ItemOutcome) in o.status == .failed && o.reasons.contains { $0.code == "notDeleted" } }
        self.init(freedItems: freed.count, failed: rep.items.filter { $0.status == .moved || begun($0) }, expected: expected, gained: gained,
                  freeBefore: rep.availableBefore, freeAfter: rep.availableAfter,
                  removed: freed.map { RemovedItem(path: $0.path, bytes: shown[$0.path] ?? $0.allocated, later: max(0, later[$0.path] ?? 0),
                                                   heldByOtherSnapshots: max(0, heldByOther[$0.path] ?? 0), ruleId: $0.ruleId,
                                                   kind: kinds[$0.path]) })
        // The space a snapshot gave back between the reading and the press is in the measured gain already: what is
        // named as later is at most what the deleted items took beyond it.
        let took = freed.reduce(Int64(0)) { $0 + $1.allocated }
        let room = max(0, took - max(gained ?? expected, expected))
        self.later = min(freed.reduce(0) { $0 + max(0, later[$1.path] ?? 0) }, room)
        putBack = rep.items.filter { $0.status == .putBack }
        notRemoved = rep.items.filter { ($0.status == .skipped || $0.status == .failed) && !begun($0) }
        commands = rep.commands
    }
}

extension RemovalReport {
    /// Items that left their place: freed, held, or whose delete began and could not finish.
    var gone: [ItemOutcome] {
        items.filter { $0.status == .moved || $0.status == .freed || ($0.status == .failed && $0.reasons.contains { $0.code == "notDeleted" }) }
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
    /// When the read shown was made. Nil before any read.
    public private(set) var readAt: Date?
    /// Set while the read shown is the one saved by an earlier run of the app (`SavedJunkRead`): its figures are
    /// shown with their age, and a Clean reads the rules again before anything is removed. Nil once Junk read the disk
    /// in this run.
    public private(set) var savedAt: Date?
    /// What removing each item gives back, by path, read for the items a person may remove.
    public private(set) var privateBytes: [String: Int64] = [:]
    /// Items with hard-linked files whose other names stay outside them (`PrivateSize.Reading`), by path.
    public private(set) var heldByOtherNames: [String: Int64] = [:]
    /// Bytes a local snapshot holds, which removing each item gives back once macOS removes that snapshot, beyond
    /// what it frees at once (`PrivateSize.Reading.heldBySnapshots`), by path.
    public private(set) var heldBySnapshots: [String: Int64] = [:]
    /// Bytes a snapshot another app made holds of each item, which removing it does not give back until that snapshot
    /// is removed (`PrivateSize.Reading.heldByOtherSnapshots`), by path. Such an item is not ticked by default.
    public private(set) var heldByOtherSnapshots: [String: Int64] = [:]
    /// The volume's snapshots as each item's reading saw them, by path, checked again at clean time.
    public private(set) var snapshotsSeen: [String: SnapshotState] = [:]
    public var ticked: Set<String> = []
    public var tickedCommands: Set<String> = []
    public var expanded: Set<String> = []
    public var step: Step = .none
    /// True while and after a clean that frees its space at once; false for one that holds what it removed (the
    /// Settings switch, read when the clean starts).
    public private(set) var freesAtOnce = true
    /// The tab whose button started the clean shown now: the Overview's or Junk's own. Each tab shows only its own
    /// clean; elsewhere a running clean shows only as the sidebar's figure changing.
    public var origin: Tab = .junk
    /// The rule whose review is open on the stage, from a press on its block of the pile. Nil: the pile.
    /// The pile's block (a rule's id) under the pointer (or focused, or rested on), for the detail line under the picture. Set only when
    /// it changes, so the line is drawn again only then.
    public var hovered: String?
    public var openRule: String?
    /// True after the low-disk reminder's "Clean junk" brought the app forward (`AppModel.arrive(.junkReady)`): the page
    /// says the disk is nearly full. The Clean button does not take keyboard focus: a link any page can open must not
    /// leave one key press away from a clean. Over once a clean starts or the page is left.
    public var readyFromReminder = false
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

    /// When each tool's own cleanup last ran from this app (`ToolRuns`): one that ran is not ticked by default again
    /// until it is due. Read once here, written when a tool runs and when a read after it measures its folder.
    public private(set) var toolRuns: ToolRuns

    public init(services: Services) {
        self.services = services; detail = services.flags.load(Self.detailKey); toolRuns = services.toolRuns()
    }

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
        if services.junkReading != nil { await scanRuleByRule(); return }
        phase = .scanning
        let read = services.junkReport, sizes = services.freesReadings
        let result = await Task.detached(priority: .userInitiated) { () -> Result<(JunkReport, [String: PrivateSize.Reading?]), Error> in
            Result {
                let r = try read()
                // The private size is read only for items a person may remove (SPEC section 4).
                let paths = r.groups.flatMap { $0.items.filter { $0.blockers.isEmpty }.map(\.path) }
                return (r, sizes(paths))
            }
        }.value
        switch result {
        case .success(let (r, sizes)):
            apply(r, privateSizes: sizes.mapValues { $0?.frees }, heldByOtherNames: sizes.compactMapValues { $0?.heldByOtherNames },
                  heldBySnapshots: sizes.compactMapValues { $0?.heldBySnapshots },
                  heldByOtherSnapshots: sizes.compactMapValues { $0?.heldByOtherSnapshots },
                  snapshotsSeen: sizes.compactMapValues { $0?.snapshots })
            readAt = services.now()
            savedAt = nil
            save()
            measureToolFolders()
            OverviewModel.returnFreedMemory()
        case .failure(let e):
            // A failed read shows no figure from an earlier one.
            savedAt = nil
            phase = .failed("\(e)")
        }
    }

    // MARK: a read as it runs

    /// What a read of the rules has found so far while it runs (docs/DESIGN.md section 4, "A scan"). The pile, the
    /// headline, the sidebar and the Map's orange are drawn from it, so the result builds itself in front of the person:
    /// each rule's block arrives when its rule is read, at its final size. Nil when no such read runs.
    public struct Running: Equatable {
        /// The rules read so far in this read, those that found nothing included.
        public var read: Set<String> = []
        /// How far the read is (docs/DESIGN.md section 4, "A scan"): the rules done out of the rules it reads, as the
        /// matcher counts them (`JunkScanEvent.starts`). Both zero until the first rule is done.
        public var rulesDone = 0
        public var rulesToRead = 0
        /// The pile shown when the read began, one block per rule: a block of a rule not read yet stays on the pile as
        /// an outline at its earlier size, and its fresh block takes its place when its rule is read.
        var earlier: [PileItem] = []
        /// What the read shown before marked to go, for the Map's orange until each rule is read again.
        var earlierCanGo: [CanGoPart] = []
    }

    struct CanGoPart: Equatable {
        var rule: String
        var path: String
        var bytes: Int64
    }

    /// One thing the read hands over: a rule's group as matched, with what each of its items frees, and how far the
    /// read is with it: the rules started so far, this one included and done, out of the rules it reads.
    struct Found: Sendable {
        var group: JunkGroup
        var sizes: [String: PrivateSize.Reading?]
        var done = 0
        var of = 0
    }

    public private(set) var running: Running?
    /// The rule being read now, as the line under the headline says it ("Reading app caches…"). It changes at most
    /// twice a second, so it can be read. Nil when no read runs.
    public private(set) var readingLine: String?
    /// Which read hands over its findings now: findings of an earlier read that arrive late are dropped.
    private var readNumber = 0

    /// How often the findings of a running read reach the page: about six times a second (docs/DESIGN.md section 4).
    nonisolated static let feedInterval = 1.0 / 6
    /// How often the line naming what is read may change: twice a second.
    nonisolated static let lineInterval = 0.5

    /// A read of the rules that hands each rule's group to the page as it is matched, at most `feedInterval` apart,
    /// with what its items free read right after it (the same reads as a whole read makes, in the same order). The
    /// end is the same `apply` as a whole read's, so the page's last state while it ran is its result.
    func scanRuleByRule() async {
        guard let reading = services.junkReading else { return }
        let sizes = services.freesReadings
        let number = beginRead()
        final class All: @unchecked Sendable { var sizes: [String: PrivateSize.Reading?] = [:]; var started = 0; var rules = 0 }
        let result = await Task.detached(priority: .userInitiated) { [weak self] () -> Result<(JunkReport, [String: PrivateSize.Reading?]), Error> in
            let found = ThrottledFeed<Found>(interval: Self.feedInterval) { batch in
                Task { @MainActor in self?.absorb(batch, read: number) }
            }
            let line = ThrottledFeed<String>(interval: Self.lineInterval) { titles in
                guard let t = titles.last else { return }
                Task { @MainActor in self?.showLine(t, read: number) }
            }
            let all = All()
            defer { found.finish(); line.finish() }
            return Result {
                let r = try reading { event in
                    switch event {
                    case .starts(let n):
                        all.rules = n
                    case .reading(_, let title):
                        all.started += 1
                        line.add(Self.readingWords(title))
                    case .matched(let g):
                        // The private size is read only for items a person may remove (SPEC section 4).
                        let s = sizes(g.items.filter { $0.blockers.isEmpty }.map(\.path))
                        all.sizes.merge(s) { a, _ in a }
                        // How far the read is rides with what it found: no other hand-over, no other timer.
                        found.add(Found(group: g, sizes: s, done: all.started, of: all.rules))
                    }
                }
                return (r, all.sizes)
            }
        }.value
        endRead(number, result)
    }

    /// The start of a read rule by rule: the read shown before becomes outlines and the figure counts from nothing.
    /// Returns the read's number, which its findings carry.
    func beginRead() -> Int {
        readNumber += 1
        // The read shown before: its blocks stay as outlines until their rule is read, and its orange on the Map.
        let before = report == nil ? [] : PileItem.items(self).filter { !$0.unread }
        let earlierCanGo = (report?.groups ?? []).flatMap { g in
            g.items.filter(isTicked).map { CanGoPart(rule: g.ruleId, path: $0.path, bytes: $0.allocated) }
        }
        phase = .scanning
        // The figure counts from nothing: the read shown before is no longer the page's figure, and its age goes.
        savedAt = nil
        startPartial()
        running = Running(earlier: before, earlierCanGo: earlierCanGo)
        readingLine = nil
        return readNumber
    }

    /// The end of a read rule by rule: the whole report, as a whole read applies it, so the page's last state while it
    /// ran is its result. Nothing of the read arrives after this.
    func endRead(_ number: Int, _ result: Result<(JunkReport, [String: PrivateSize.Reading?]), Error>) {
        guard number == readNumber else { return }
        running = nil
        readingLine = nil
        switch result {
        case .success(let (r, sizes)):
            apply(r, privateSizes: sizes.mapValues { $0?.frees }, heldByOtherNames: sizes.compactMapValues { $0?.heldByOtherNames },
                  heldBySnapshots: sizes.compactMapValues { $0?.heldBySnapshots },
                  heldByOtherSnapshots: sizes.compactMapValues { $0?.heldByOtherSnapshots },
                  snapshotsSeen: sizes.compactMapValues { $0?.snapshots })
            readAt = services.now()
            savedAt = nil
            save()
            measureToolFolders()
            OverviewModel.returnFreedMemory()
        case .failure(let e):
            // A failed read shows no figure from an earlier one, nor what it had found when it failed: no orange on the
            // Map either.
            ticked = []; tickedCommands = []
            phase = .failed("\(e)")
        }
    }

    /// The page's state when a read rule by rule begins: nothing found yet, nothing ticked.
    private func startPartial() {
        report = JunkReport(rulesVersion: services.rules.rulesVersion, denyListVersion: "", home: home, groups: [])
        privateBytes = [:]; heldByOtherNames = [:]; heldBySnapshots = [:]; heldByOtherSnapshots = [:]; snapshotsSeen = [:]
        ticked = []; tickedCommands = []
        hovered = nil; openRule = nil
    }

    /// Takes in the groups a running read matched since the last time, as `apply` would take them in with the whole
    /// report: the same sizes, the same default ticks. Dropped when the read is over or another began.
    func absorb(_ batch: [Found], read: Int) {
        guard read == readNumber, phase == .scanning, var run = running, var r = report else { return }
        let defaults = services.prefs.get(Prefs.junkTicks)
        for f in batch {
            let s = f.sizes
            for (p, v) in s {
                if let v { privateBytes[p] = v.frees }
                if let n = v?.heldByOtherNames, n > 0 { heldByOtherNames[p] = n }
                if let o = v?.heldByOtherSnapshots, o > 0 { heldByOtherSnapshots[p] = o }
                if let snaps = v?.snapshots { snapshotsSeen[p] = snaps }
            }
            for (p, v) in s { if let h = v?.heldBySnapshots, h > 0, heldByOtherSnapshots[p] == nil { heldBySnapshots[p] = h } }
            let g = JunkReport(rulesVersion: r.rulesVersion, denyListVersion: r.denyListVersion, home: r.home, groups: [f.group])
                .withDefaultTicks(defaults).groups[0]
            r.groups.append(g)
            ticked.formUnion(g.items.filter { tickedByDefault($0) }.map(Self.key))
            if commandTickedByDefault(g) { tickedCommands.insert(g.ruleId) }
            run.read.insert(g.ruleId)
            run.rulesToRead = max(run.rulesToRead, f.of)
            run.rulesDone = max(run.rulesDone, min(f.done, run.rulesToRead))
        }
        report = JunkReport(rulesVersion: r.rulesVersion, denyListVersion: r.denyListVersion, home: r.home, groups: r.groups)
        running = run
    }

    /// How far a running read of the rules is, from 0 to 1: the rules done out of the rules it reads. It only rises
    /// while the read runs. Nil when no read rule by rule runs (docs/DESIGN.md section 4, "A scan").
    public var readFraction: Double? {
        guard let run = running else { return nil }
        guard run.rulesToRead > 0 else { return 0 }
        return min(1, Double(run.rulesDone) / Double(run.rulesToRead))
    }

    func showLine(_ words: String, read: Int) {
        guard read == readNumber, running != nil else { return }
        readingLine = words
    }

    /// The line for a rule being read: "Reading app caches…". The rule's short name, its first word in lower case when
    /// it is a plain word rather than the name of a thing ("Old iOS device support", not "Xcode").
    nonisolated static func readingWords(_ title: String) -> String {
        var t = PileItem.shortTitle(title)
        // "uv cache, unused entries": the line names the thing, the review says which part of it.
        if let c = t.range(of: ", ") { t = String(t[..<c.lowerBound]) }
        let first = t.split(separator: " ").first.map(String.init) ?? t
        if plainFirstWords.contains(first) { t = t.prefix(1).lowercased() + t.dropFirst() }
        return "Reading \(t)…"
    }

    /// First words of rule names that are plain words, set in lower case inside the line.
    nonisolated static let plainFirstWords: Set<String> = ["App", "Old", "Unavailable", "Stale", "Trash", "Simulator", "Files", "Downloaded"]

    /// At launch, when the app does not scan: the read saved by an earlier run, shown with its age and never cleaned
    /// from (`clean`). Reads nothing of the disk. Nothing when none was saved, or when the person's keep and skip
    /// lists cannot be read; what the lists now keep is not shown.
    /// `again`: a read from an earlier run is shown again, after a change to the keep or skip list.
    public func showSaved(again: Bool = false) {
        guard (phase == .idle && report == nil) || (again && savedAt != nil && step == .none), let saved = services.savedJunk(),
              let lists = try? services.personalLists.load() else { return }
        var r = saved.report
        for gi in r.groups.indices { r.groups[gi].items.removeAll { lists.protecting($0.path) != nil || lists.isSkipped($0.path) } }
        apply(r, privateSizes: saved.frees.mapValues { Optional($0) }, heldByOtherNames: saved.heldByOtherNames,
              heldBySnapshots: saved.heldBySnapshots, heldByOtherSnapshots: saved.heldByOtherSnapshots)
        readAt = Date(timeIntervalSince1970: saved.scannedAt)
        savedAt = readAt
    }

    /// Saves the read shown for the next launch, with the time it was made (`Services.saveJunk`). Off the main thread.
    func save() {
        guard let base = baseReport, let at = readAt else { return }
        let r = SavedJunkRead(scannedAt: at.timeIntervalSince1970, report: base, frees: privateBytes, heldByOtherNames: heldByOtherNames,
                              heldBySnapshots: heldBySnapshots, heldByOtherSnapshots: heldByOtherSnapshots)
        let write = services.saveJunk
        Task.detached(priority: .utility) { write(r) }
    }

    /// Sets a report directly, with what is ticked by default. Used by `scan`, tests and the offscreen renderer.
    public func apply(_ r: JunkReport, privateSizes: [String: Int64?], heldByOtherNames: [String: Int64] = [:],
                      heldBySnapshots: [String: Int64] = [:], heldByOtherSnapshots: [String: Int64] = [:],
                      snapshotsSeen: [String: SnapshotState] = [:]) {
        baseReport = r
        self.heldByOtherNames = heldByOtherNames.filter { $0.value > 0 }
        self.heldByOtherSnapshots = heldByOtherSnapshots.filter { $0.value > 0 }
        // An item another app's snapshot holds has no "later" figure (`PrivateSize.Reading`).
        self.heldBySnapshots = heldBySnapshots.filter { $0.value > 0 && self.heldByOtherSnapshots[$0.key] == nil }
        self.snapshotsSeen = snapshotsSeen
        // Ticked as the person's defaults in Settings tick it (`Prefs.junkTicks`).
        let r = r.withDefaultTicks(services.prefs.get(Prefs.junkTicks))
        report = r
        privateBytes = privateSizes.compactMapValues { $0 }
        // An item that frees nothing, now or once macOS removes its snapshots (an empty cache folder, or one whose
        // blocks another file shares), is never ticked: ticking it changes no figure, and the group's box would show a
        // partial tick next to "Zero KB chosen". An item a local snapshot holds is ticked like any other (the owner,
        // 2026-12-05): its space comes back once macOS removes the snapshot. An item a snapshot another app made holds
        // is not ticked: that snapshot may stay for weeks, so its space may never come back by itself.
        ticked = Set(r.groups.flatMap { $0.items.filter { tickedByDefault($0) }.map(Self.key) })
        tickedCommands = Set(r.groups.compactMap { commandTickedByDefault($0) ? $0.ruleId : nil })
        phase = .ready
    }

    /// A tool's own cleanup is ticked when a read ends as its rule and the person's defaults say, and only while it is
    /// due (`ToolRuns`, docs/SPEC.md section 2, "Junk"): one that ran from this app stays unticked, as any item not
    /// ticked by default, until 7 days have passed or its folder grew. The person can still tick it in Review.
    func commandTickedByDefault(_ g: JunkGroup) -> Bool {
        guard let c = g.command, c.ticked else { return false }
        return toolRuns.isDue(g.ruleId, folderBytes: c.folderBytes, now: services.now())
    }

    /// After a fresh read: what it measured of the folders of tools that ran before it is their size after the run,
    /// which later growth is measured from.
    func measureToolFolders() {
        guard let at = readAt, let r = report else { return }
        var changed = false
        for g in r.groups { if let c = g.command, toolRuns.measured(g.ruleId, folderBytes: c.folderBytes, readAt: at) { changed = true } }
        if changed { saveToolRuns() }
    }

    /// Writes when each tool's own cleanup last ran: one small file, at most once after a clean and once after the read
    /// that follows it, written at once so a quit right after the clean keeps it.
    func saveToolRuns() { services.saveToolRuns(toolRuns) }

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

    /// An item's name in a list: its folder's name, and for a rule that takes the same folder from several profiles
    /// (`foldersMatching`, the browser caches; `filesMatching`, their history) the folder above it too, "Default / Cache".
    public func title(_ i: JunkItem) -> String {
        let k = services.rules.rule(i.ruleId)?.target.kind
        guard k == .foldersMatching || k == .filesMatching else { return Format.name(i.path) }
        let parent = Format.name((i.path as NSString).deletingLastPathComponent)
        return parent + " / " + Format.name(i.path)
    }

    /// What removing an item gives back at once: its private size when read, else its allocated size.
    public func frees(_ i: JunkItem) -> Int64 { privateBytes[i.path] ?? i.allocated }

    /// What removing an item gives back once macOS removes the local snapshots that hold it, beyond `frees`.
    public func later(_ i: JunkItem) -> Int64 { heldBySnapshots[i.path] ?? 0 }

    /// The item's figure on every surface: what it frees at once, plus what it frees once macOS removes its
    /// snapshots. Equal to `frees` when no snapshot holds it.
    public func upTo(_ i: JunkItem) -> Int64 { frees(i) + later(i) }

    public func isTicked(_ i: JunkItem) -> Bool { ticked.contains(Self.key(i)) }

    /// Ticked when a scan ends: what the rules and the person's defaults tick, that frees something, and that no
    /// snapshot another app made holds.
    func tickedByDefault(_ i: JunkItem) -> Bool { i.ticked && canTick(i) && heldByOtherSnapshots[i.path] == nil }

    public func canTick(_ i: JunkItem) -> Bool { i.blockers.isEmpty && upTo(i) > 0 }

    /// Why an item cannot be ticked, or why it is not ticked by default, or, for an item a local snapshot holds,
    /// when its space comes back. Nil when there is nothing to say.
    public func reason(_ i: JunkItem) -> String? {
        if let b = i.blockers.first { return Self.text(b) }
        if upTo(i) <= 0 && heldByOtherNames[i.path] != nil { return Self.otherNameStays }
        if heldByOtherSnapshots[i.path] != nil { return Self.otherSnapshotLine(now: frees(i)) }
        if upTo(i) <= 0 { return "Frees no space" }
        if let c = i.cautions.first { return Self.text(c) }
        if later(i) > 0 { return Self.snapshotLine(now: frees(i), upTo: upTo(i)) }
        return nil
    }

    /// An item's line when a local snapshot holds part or all of its space (SPEC section 4): both true figures, and no
    /// promise of when.
    nonisolated public static func snapshotLine(now: Int64, upTo: Int64, past: Bool = false) -> String {
        let v = past ? "Freed" : "Frees"
        return now > 0 ? "\(v) \(Format.bytes(now)) now, up to \(Format.bytes(upTo)) once macOS removes its snapshots."
            : "\(v) nothing now, up to \(Format.bytes(upTo)) once macOS removes its snapshots."
    }

    /// An item's line when a snapshot another app made holds part or all of it (SPEC section 4): what it frees now,
    /// and that the rest comes back only when that snapshot is removed. No "later" figure and no promise of when:
    /// macOS does not remove another app's snapshot. oort clean never offers to remove it.
    nonisolated public static func otherSnapshotLine(now: Int64, past: Bool = false) -> String {
        let v = past ? "Freed" : "Frees"
        return now > 0 ? "\(v) only \(Format.bytes(now)) while another app's snapshot holds the rest."
            : "\(v) nothing while another app's snapshot holds it."
    }

    /// The line of a row in a clean's list, the review's and the done state's in the same words (`past` for the
    /// done state): a snapshot holds it, by kind. Nil when none does.
    nonisolated public static func heldLine(now: Int64, later: Int64, heldByOtherSnapshots: Int64, past: Bool) -> String? {
        if heldByOtherSnapshots > 0 { return otherSnapshotLine(now: now, past: past) }
        if later > 0 { return snapshotLine(now: now, upTo: now + later, past: past) }
        return nil
    }

    /// One line under a total when local snapshots hold part of it: how much comes back at once and how much later.
    /// Nil when none is held.
    public static func splitLine(now: Int64, later: Int64) -> String? {
        guard later > 0 else { return nil }
        return now > 0 ? "\(Format.bytes(now)) comes back at once, up to \(Format.bytes(later)) more once macOS removes its snapshots."
            : "A local snapshot holds this space, so it comes back once macOS removes its snapshots."
    }

    /// The done state's sentence for what deleted items give back once macOS removes the snapshots that hold them.
    public static func laterLine(_ later: Int64) -> String {
        "Up to \(Format.bytes(later)) more comes back once macOS removes its snapshots."
    }

    /// Said once, in the review, when a snapshot holds part of what is ticked: when macOS removes a snapshot. From
    /// Apple's "About Time Machine local snapshots" (docs/SYSTEM-DATA.md).
    public static let snapshotWhen = "Time Machine keeps a local snapshot up to 24 hours, and macOS removes snapshots sooner when space is needed."

    /// Put back refused for browser history: the browser made a new history since, and an old journal must never meet
    /// a new database, so neither half goes back.
    public static let historyNotPutBack = "The browser history stays in Recently removed, because the browser has made a new one since."

    /// Why removing a hard-linked file frees nothing (SPEC section 4).
    public static let otherNameStays = "Another name for this file stays, so removing this one frees no space."

    static func text(_ f: Finding) -> String {
        switch f.code {
        case "ownerRunning":
            // A rule's "Quit Chrome to clean this." names the app as the rule does; an owner read from a folder name does not.
            if f.message.hasPrefix("Quit ") { return String(f.message.dropLast()) }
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

    /// The one total: what the ticked items give back, at once and once macOS removes the local snapshots that hold
    /// them (`upTo`). The same figure on the Clean button, the pile, the sidebar, in the list a person sees before
    /// removal, and in the summary. `totalNow` and `totalLater` split it.
    public var total: Int64 {
        guard let r = report else { return 0 }
        return r.groups.reduce(0) { $0 + tickedBytes($1) }
    }

    /// What the ticked items give back at once: what "frees" means (SPEC rule 2).
    public var totalNow: Int64 { report?.groups.reduce(0) { $0 + $1.items.filter(isTicked).reduce(0) { $0 + frees($1) } } ?? 0 }

    /// What the ticked items give back only once macOS removes the local snapshots that hold them.
    public var totalLater: Int64 { report?.groups.reduce(0) { $0 + $1.items.filter(isTicked).reduce(0) { $0 + later($1) } } ?? 0 }

    /// `splitLine` for what is ticked now.
    public var totalSplitLine: String? { Self.splitLine(now: totalNow, later: totalLater) }

    public func tickedBytes(_ g: JunkGroup) -> Int64 {
        g.items.filter(isTicked).reduce(0) { $0 + upTo($1) }
    }

    public func foundBytes(_ g: JunkGroup) -> Int64 { g.items.reduce(0) { $0 + upTo($1) } }

    public var found: Int64 { report?.groups.reduce(0) { $0 + foundBytes($1) } ?? 0 }

    /// Something was found and nothing is ticked, not even a tool's own cleanup.
    public var nothingTicked: Bool { found > 0 && ticked.isEmpty && tickedCommands.isEmpty }

    /// Only tools' own cleanups are ticked: nothing of the pile goes, and the tools decide what goes of their folders.
    public var onlyToolsTicked: Bool { total == 0 && !tickedToolTitles.isEmpty }

    /// The names of the rules whose tool's own cleanup is ticked, in the rules' order ("Unavailable simulators").
    public var tickedToolTitles: [String] {
        report?.groups.filter { tickedCommands.contains($0.ruleId) && $0.command != nil }.map(\.title) ?? []
    }

    /// What an open app keeps from the pile, in the rule's own words: "Quit Chrome to clean Chrome cache." for the
    /// largest group of which nothing can be ticked because its app is running. Nil when there is none.
    public var quitToClean: String? {
        let held = (report?.groups ?? []).filter { g in
            !g.items.isEmpty && !g.mustBeClosed.isEmpty && tickedBytes(g) == 0
                && g.items.allSatisfy { i in i.blockers.contains { $0.code == "ownerRunning" } }
        }
        guard let g = held.max(by: { foundBytes($0) < foundBytes($1) }), let app = g.mustBeClosed.first else { return nil }
        return "Quit \(app) to clean \(PileItem.shortTitle(g))."
    }

    /// The folders' size of the tools whose own cleanup is ticked.
    public var toolBytes: Int64 {
        report?.groups.filter { tickedCommands.contains($0.ruleId) }.compactMap { $0.command?.folderBytes }.reduce(0, +) ?? 0
    }

    public var tickedCount: Int { ticked.count }

    // MARK: ticking

    public func toggle(_ i: JunkItem) {
        guard canTick(i) else { return }
        let k = Self.key(i)
        let on = !ticked.contains(k)
        if on { ticked.insert(k) } else { ticked.remove(k) }
        // A database and its journal are one choice (browser history): the engine takes a journal only with its
        // database, so they are ticked and unticked together.
        for c in companions(of: i) where canTick(c) {
            if on { ticked.insert(Self.key(c)) } else { ticked.remove(Self.key(c)) }
        }
    }

    /// The other half of a database and its journal, for a rule that names files (`filesMatching`).
    func companions(of i: JunkItem) -> [JunkItem] {
        guard services.rules.rule(i.ruleId)?.target.kind == .filesMatching || isOwnData(i.ruleId),
              let g = report?.groups.first(where: { $0.ruleId == i.ruleId }) else { return [] }
        let s = "-journal"
        let other = i.path.hasSuffix(s) ? String(i.path.dropLast(s.count)) : i.path + s
        return g.items.filter { $0.path == other }
    }

    /// True for a rule whose items are the person's own data that does not come back (`Rule.ownData`).
    public func isOwnData(_ ruleId: String) -> Bool {
        services.rules.rule(ruleId)?.ownData == true || report?.groups.first { $0.ruleId == ruleId }?.ownData == true
    }

    /// Takes the ticks off the person's own data (browser history): Junk ready from the reminder cleans only what
    /// rebuilds by itself. Nothing else changes.
    public func untickOwnData() {
        for g in report?.groups ?? [] where isOwnData(g.ruleId) { for i in g.items { ticked.remove(Self.key(i)) } }
    }

    /// True when a plan takes some of the person's own data: its list is shown first, as for Files.
    public func takesOwnData(_ plan: CleanPlan) -> Bool { plan.items.contains { isOwnData($0.ruleId) } }

    // MARK: history kept elsewhere

    /// A browser whose history oort clean does not remove, and that is on this Mac: Safari keeps it in a place
    /// macOS guards, and Firefox and Zen keep it in the same file as bookmarks (docs/RULES.md, "Browser history").
    public struct HistoryElsewhere: Equatable, Sendable {
        public var name: String
        public var bundleId: String
        public var app: URL
    }

    static let elsewhere: [(name: String, bundleId: String)] = [
        ("Safari", "com.apple.Safari"), ("Firefox", "org.mozilla.firefox"), ("Zen", "app.zen-browser.zen"),
    ]

    /// The browsers of `elsewhere` that are installed, in that order. Looked up when Review shows them.
    public var historyElsewhere: [HistoryElsewhere] {
        Self.elsewhere.compactMap { b in services.appURL(b.bundleId).map { HistoryElsewhere(name: b.name, bundleId: b.bundleId, app: $0) } }
    }

    /// Opens the browser, where the person clears its history. Nothing else.
    public func openBrowser(_ b: HistoryElsewhere) { services.openURL(b.app) }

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
        for i in p.items.indices {
            let path = p.items[i].path
            p.items[i].privateBytes = privateBytes[path]
            p.items[i].heldBySnapshots = heldBySnapshots[path]
            p.items[i].heldByOtherSnapshots = heldByOtherSnapshots[path]
            p.items[i].snapshotsSeen = snapshotsSeen[path]
        }
        return p
    }

    /// Bytes a plan's items give back, counted the same way as `total`: at once and once macOS removes their snapshots.
    public func bytes(of plan: CleanPlan) -> Int64 { plan.upTo }

    /// Whether Junk's "Scan again" can read now: not while the rules are read, nor while a clean runs.
    public var canScanAgain: Bool { phase != .scanning && step == .none }

    public var canClean: Bool { phase == .ready && !isWorking && (!ticked.isEmpty || !tickedCommands.isEmpty) }

    /// The report as the rules ticked it, before the person's defaults: what a change of a default starts from.
    public private(set) var baseReport: JunkReport?

    /// Settings: whether a rule is ticked by default for this person (`Prefs.junkTicks`). Applied at once: the
    /// current read's items of that rule are ticked or unticked as the new default says; other ticks stay.
    public func setDefaultTick(_ ruleId: String, _ on: Bool, ruleDefault: Bool) {
        let own = services.rules.rule(ruleId)?.ownData == true || baseReport?.groups.first { $0.ruleId == ruleId }?.ownData == true
        guard JunkTickDefaults.fixedReason(ruleId: ruleId, ownData: own) == nil else { return }
        var o = services.prefs.get(Prefs.junkTicks)
        o[ruleId] = on == ruleDefault ? nil : on
        services.prefs.set(Prefs.junkTicks, o)
        reapplyDefault(ruleId)
    }

    /// Settings' "Reset to defaults" for Junk's ticks: every rule back to its own default.
    public func resetDefaultTicks() {
        let changed = Array(services.prefs.get(Prefs.junkTicks).keys)
        services.prefs.reset(Prefs.junkTicks)
        for id in changed { reapplyDefault(id) }
    }

    private func reapplyDefault(_ ruleId: String) {
        guard let base = baseReport, !isWorking else { return }
        let r = base.withDefaultTicks(services.prefs.get(Prefs.junkTicks))
        report = r
        guard let g = r.groups.first(where: { $0.ruleId == ruleId }) else { return }
        let keys = Set(g.items.map(Self.key))
        ticked.subtract(keys)
        ticked.formUnion(g.items.filter { $0.ticked && canTick($0) }.map(Self.key))
        if commandTickedByDefault(g) { tickedCommands.insert(ruleId) } else { tickedCommands.remove(ruleId) }
    }

    /// True while the engine works. A finished clean's result is only shown, so a new clean may replace it.
    public var isWorking: Bool { step == .cleaning || step == .freeing }

    /// The step a tab shows: the clean it started, or nothing (each tab shows only its own clean).
    public func step(on tab: Tab) -> Step { origin == tab ? step : .none }

    /// The Clean button: one press cleans what is ticked, the list the page and its Review show (the owner,
    /// 2026-12-05: Junk holds only what rebuilds by itself, so its press goes straight to work). Nothing else.
    public func clean(from tab: Tab = .junk) async {
        // A read saved by an earlier run is never cleaned from (the owner, 2026-12-07; SPEC section 2, Overview): the
        // press reads the rules again first, and the clean takes only what that fresh read finds of what was ticked.
        if savedAt != nil {
            guard canClean else { return }
            let keys = ticked, commands = tickedCommands
            await scan()
            guard phase == .ready, savedAt == nil, let r = report else { return }
            ticked = Set(r.groups.flatMap { $0.items.filter { canTick($0) && keys.contains(Self.key($0)) }.map(Self.key) })
            tickedCommands = Set(r.groups.compactMap { g in g.command.flatMap { $0.blockers.isEmpty && commands.contains(g.ruleId) ? g.ruleId : nil } })
            // Nothing of what was ticked is there now: the page shows the fresh read, and nothing is removed.
            guard canClean else { return }
        }
        // "Ask before every clean" in Settings: the press shows the exact list first, as a state of the same page.
        if services.prefs.get(Prefs.askBeforeClean) { askToClean(from: tab); return }
        guard canClean, let p = plan() else { return }
        // The person's own data (browser history they ticked): the exact list first, as for Files (SPEC rule 8).
        if takesOwnData(p) { askToClean(from: tab); return }
        origin = tab
        await run(p)
    }

    /// Shows the exact list before anything is removed: with "Ask before every clean" on, and in the Dev window and
    /// the renders.
    public func askToClean(from tab: Tab = .junk) {
        guard canClean, let p = plan() else { return }
        origin = tab
        step = .confirming(p)
    }

    public func cancel() { step = .none }

    /// Runs the plan the person saw. Nothing else.
    public func confirmClean() async {
        guard case .confirming(let plan) = step else { return }
        await run(plan)
    }

    /// Runs a plan: freed at once, or held for 7 days when the person keeps removed things (Settings).
    func run(_ plan: CleanPlan) async {
        readyFromReminder = false
        let frees = !services.keepsRemoved
        freesAtOnce = frees
        freeingBytes = bytes(of: plan)
        step = .cleaning
        let make = services.engine, snapshots = services.snapshots
        let result = await Task.detached(priority: .userInitiated) { () -> Result<(RemovalReport, [String: Int64]), Error> in
            Result {
                guard let e = try make(true) else { throw CocoaError(.fileNoSuchFile) }
                let rep = frees ? e.runAndFree(plan) : e.run(plan, mode: .remove)
                // The snapshots are read again now, after the gain was measured: what a snapshot gave back since the
                // reading is in the gain, and is not promised as later.
                return (rep, plan.laterStill(now: snapshots))
            }
        }.value
        switch result {
        case .failure(let e):
            step = .failed("Nothing was removed. \(e)")
        case .success(let (rep, later)):
            let shown = Dictionary(plan.items.map { ($0.path, $0.privateBytes ?? $0.allocated) }, uniquingKeysWith: { a, _ in a })
            let moved = rep.items.filter { $0.status == .moved }
            // Each tool whose own cleanup ran and exited 0 is not ticked by default again until it is due (`ToolRuns`).
            let ran = rep.commands.filter { $0.status == .ran && $0.exitStatus == 0 }
            if !ran.isEmpty {
                let at = services.now()
                for c in ran { toolRuns.ran(c.ruleId, folderBytes: plan.commands.first { $0.ruleId == c.ruleId }?.folderBytes, at: at) }
                saveToolRuns()
            }
            // What left is no longer where the scan saw it: the Junk total and the sidebar drop by exactly that
            // figure now, not at the next scan. Put back rescans.
            dropMoved(Set(rep.gone.map(\.path)), ranCommands: Set(rep.commands.filter { $0.status == .ran }.map(\.ruleId)))
            if frees {
                step = .freed(FreeOutcome(freedAtOnce: rep, shown: shown, later: later, heldByOther: plan.heldByOtherSnapshotsByPath,
                                          kinds: plan.kinds))
                await loadHeld()
                return
            }
            step = .cleaned(CleanOutcome(
                moved: moved, notMoved: rep.items.filter { $0.status != .moved }, commands: rep.commands,
                movedBytes: moved.reduce(0) { $0 + (shown[$1.path] ?? $1.allocated) + (later[$1.path] ?? 0) },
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
        for p in paths {
            privateBytes.removeValue(forKey: p); heldBySnapshots.removeValue(forKey: p)
            heldByOtherSnapshots.removeValue(forKey: p); snapshotsSeen.removeValue(forKey: p)
        }
        if var b = baseReport {
            for gi in b.groups.indices { b.groups[gi].items.removeAll { paths.contains($0.path) } }
            baseReport = b
        }
        // The next launch shows the read as it is after the clean.
        save()
    }

    // MARK: held cleans

    public func loadHeld() async {
        let make = services.engine, store = services.personalLists
        let result = await Task.detached { () -> Result<[HeldClean], Error> in
            Result {
                guard let e = try make(false) else { return [] }
                // A clean of the person's own files is listed and put back by their own engine.
                return HeldClean.read(e, ownFiles: false, lists: try? store.load())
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
        // Nothing fails silently: what was not put back is said in the stage, as a failed step with its reason.
        let notBack = rep?.items.filter { $0.status != .putBack } ?? []
        if rep == nil {
            step = .failed("Nothing was put back: the items could not be read. They stay in Recently removed.")
        } else if notBack.contains(where: { $0.reasons.contains { $0.code == "newDatabaseThere" } }) {
            // Browser history and its journal go back together or not at all (`RemovalEngine.putBackHeld`).
            step = .failed(Self.historyNotPutBack)
        } else if !notBack.isEmpty {
            step = .failed("\(Format.count(notBack.count, "item was", "items were")) not put back. A put-back never overwrites, and the item stays held.")
        }
        await loadHeld()
        if phase == .ready { await scan() }
        return rep
    }

    /// Frees the space of one held clean now. Only what its receipt lists. `onlyNotDeleted`: tries again only the
    /// deletes that could not finish, and leaves what is held.
    public func freeNow(_ folder: String, onlyNotDeleted: Bool = false) async {
        let wasHeld = held.first { $0.folder == folder }
        freeingBytes = (onlyNotDeleted ? 0 : wasHeld?.bytes ?? 0) + (wasHeld?.notDeletedBytes ?? 0)
        step = .freeing
        let make = services.engine
        let result = await Task.detached { () -> Result<RemovalReport, Error> in
            Result {
                guard let e = try make(false) else { throw CocoaError(.fileNoSuchFile) }
                return onlyNotDeleted ? e.finishDeletes(cleanFolder: folder) : e.freeNow(cleanFolder: folder, mode: .remove)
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
            let removed = RemovedItem.afterFree(wasHeld, done: done, all: failed.isEmpty && !onlyNotDeleted)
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

    /// At launch: frees the cleans whose receipt says their 7 days are over, and tries once more every delete that could
    /// not finish, whatever its clean's date. Nothing else. A delete that fails again stays quiet until the next launch.
    public func freeExpired() async {
        let make = services.engine, now = services.now()
        let (freed, kept) = await Task.detached { () -> ([String], Int) in
            guard let e = try? make(false) else { return ([], 0) }
            var out: [String] = []
            var kept = 0
            for f in e.cleanFolders() {
                guard let r = try? e.receipt(cleanFolder: f), !r.freed else { continue }
                guard r.keepUntil <= now else {
                    if RemovalEngine.hasUnfinishedDeletes(r) { _ = e.finishDeletes(cleanFolder: f) }
                    continue
                }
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

extension CleanPlan {
    /// Each item's kind, file or folder, by path: the mark its row keeps in the list of what was removed.
    var kinds: [String: ObjectType] { Dictionary(items.map { ($0.path, $0.identity.type) }, uniquingKeysWith: { a, _ in a }) }
}

func zip2<A, B>(_ a: A?, _ b: B?) -> (A, B)? {
    guard let a, let b else { return nil }
    return (a, b)
}
