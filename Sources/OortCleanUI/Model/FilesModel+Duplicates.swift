// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Duplicates: a view of the Overview's Details. In each group one copy stays, marked "Keeps"; nothing is ticked
// by default; the person ticks copies and the button says what removing them gives back, read as each copy's
// private size. Removal goes through the Files engine, its review, holding folder and undo, like any other Files
// removal. Every removed copy names the copy that stays, so the engine refuses a plan that would leave a group
// with no copy.

import Foundation
import OortCleanCore

/// What the duplicates pane shows.
public struct DupesState: Equatable, Sendable {
    /// Nil while the copies are being compared.
    public var report: DuplicateReport?
    /// The copy each group keeps, by group id. Starts as the finder's choice.
    public var keeper: [String: String] = [:]
    /// The ticked copies, by path. Never a kept copy.
    public var ticked: Set<String> = []

    public init(report: DuplicateReport? = nil) {
        self.report = report
        if let r = report { for g in r.groups { keeper[g.id] = g.keepsByDefault } }
    }

    public func keeps(_ g: DuplicateGroup) -> String { keeper[g.id] ?? g.keepsByDefault }

    /// What removing the ticked copies gives back: each copy's private size where it was read, plus what a local
    /// snapshot holds of it, which comes back once macOS removes the snapshot (`DuplicateCopy.upTo`).
    public var tickedFrees: Int64 {
        guard let r = report else { return 0 }
        return r.groups.reduce(0) { t, g in t + g.copies.filter { ticked.contains($0.path) }.reduce(0) { $0 + $1.upTo } }
    }

    /// What removing every copy but the kept one would give back, in every group.
    public var possibleFrees: Int64 {
        guard let r = report else { return 0 }
        return r.groups.reduce(0) { t, g in t + g.copies.filter { $0.path != keeps(g) }.reduce(0) { $0 + $1.upTo } }
    }
}

extension FilesModel {
    /// The Duplicates view is open, its read is in and its copies are not compared yet: compares the files of the
    /// read shown now, off the main thread. Reads only, and only while the view is open.
    func compareIfWanted() async {
        guard lens == .duplicates, let idx = index, !scanning, dupes?.report == nil, dupesCancel == nil else { return }
        let cancel = ScanCancellation()
        dupesCancel = cancel
        dupes = DupesState()
        let find = services.findDuplicates
        let r = await Task.detached(priority: .userInitiated) { find(idx, cancel) }.value
        guard dupesCancel === cancel, !r.cancelled else { return }
        dupesCancel = nil
        // The least size Settings chose (`Prefs.duplicatesMinMB`): smaller copies are not shown.
        var sized = r
        let least = Int64(services.prefs.get(Prefs.duplicatesMinMB)) << 20
        sized.minSize = max(r.minSize, least)
        sized.groups.removeAll { $0.size < least }
        dupes = keptAware(DupesState(report: sized))
    }

    /// Copies under a keep entry are never offered (SPEC section 3, rule 11). A group that holds one keeps it: it
    /// becomes the copy that stays, and further kept copies are not shown. A group left with one copy is not shown.
    func keptAware(_ d: DupesState) -> DupesState {
        guard var r = d.report else { return d }
        var keeper = d.keeper
        r.groups = r.groups.compactMap { g in
            var g = g
            let kept = g.copies.filter { isKept($0.path) }
            guard let stays = kept.first else { return g }
            g.copies.removeAll { isKept($0.path) && $0.path != stays.path }
            guard g.copies.count > 1 else { return nil }
            keeper[g.id] = stays.path
            return g
        }
        var out = DupesState(report: r)
        out.keeper.merge(keeper.filter { k, _ in r.groups.contains { $0.id == k } }) { _, new in new }
        out.ticked = d.ticked.filter { p in !isKept(p) && r.groups.contains { g in g.copies.contains { $0.path == p } && out.keeps(g) != p } }
        return out
    }

    /// Leaves Duplicates. A comparison still running stops.
    public func closeDuplicates() {
        dupesCancel?.cancel()
        dupesCancel = nil
        dupes = nil
        if lens == .duplicates { lens = nil }
    }

    /// Settings' "Duplicates from" changed while the view is open: its copies are compared again.
    public func compareAgain() async {
        guard lens == .duplicates else { return }
        dupesCancel?.cancel()
        dupesCancel = nil
        dupes = DupesState()
        await compareIfWanted()
    }

    /// Ticks or unticks a copy. The copy a group keeps cannot be ticked.
    public func toggleDuplicate(_ path: String) {
        guard var d = dupes, let r = d.report, let g = r.groups.first(where: { $0.copies.contains { $0.path == path } }),
              d.keeps(g) != path, !isKept(path) else { return }
        if d.ticked.contains(path) { d.ticked.remove(path) } else { d.ticked.insert(path) }
        dupes = d
    }

    /// Makes another copy the one its group keeps. It is unticked, and the copy kept before is not ticked.
    public func keepInstead(_ path: String) {
        guard var d = dupes, let r = d.report, let g = r.groups.first(where: { $0.copies.contains { $0.path == path } }),
              !isKept(d.keeps(g)) else { return }
        d.keeper[g.id] = path
        d.ticked.remove(path)
        dupes = d
    }

    /// The exact list of the ticked copies, before anything moves. Each names the copy its group keeps.
    public func askToRemoveDuplicates() {
        guard let d = dupes, let r = d.report, !d.ticked.isEmpty else { return }
        var items: [PlanItem] = []
        for g in r.groups {
            let keep = d.keeps(g)
            guard let k = g.copies.first(where: { $0.path == keep }) else { continue }
            for c in g.copies where c.path != keep && d.ticked.contains(c.path) {
                items.append(PlanItem(ruleId: HeldClean.ownFilesRule, path: c.path, identity: c.identity, allocated: c.allocated,
                                      privateBytes: c.privateBytes, keeps: KeptCopy(path: k.path, identity: k.identity),
                                      heldBySnapshots: c.heldBySnapshots, heldByOtherSnapshots: c.heldByOtherSnapshots,
                                      snapshotsSeen: c.snapshotsSeen))
            }
        }
        guard !items.isEmpty else { return }
        items.sort { $0.allocated > $1.allocated }
        step = .confirming(services.keeping(CleanPlan(rulesVersion: services.rules.rulesVersion, denyListVersion: services.denyList?.listVersion ?? "",
                                                      home: home, items: items, commands: [])))
    }

    func duplicatesReviewSentence(_ plan: CleanPlan) -> String {
        let n = plan.items.count
        if !services.keepsRemoved {
            return "One copy of each file stays where it is. \(Format.count(n, "copy is", "copies are")) deleted for good. This cannot be undone."
        }
        return "One copy of each file stays where it is. \(Format.count(n, "copy moves", "copies move")) to Recently removed and \(n == 1 ? "is" : "are") kept 7 days, so you can put \(n == 1 ? "it" : "them") back, unless you free the space."
    }

    /// The Map follows Duplicates: every copy lit, the ticked ones in the colour of what goes. The copies are found
    /// by name and size first, so the whole read is not turned into paths.
    func dupesChanged() {
        guard let idx = index, let d = dupes, let r = d.report else {
            if dupesLit != nil { dupesLit = nil; dupesTicked = [] }
            return
        }
        var byName: [String: [String]] = [:]
        for g in r.groups { for c in g.copies { byName[Format.name(c.path), default: []].append(c.path) } }
        var lit: Set<Int32> = []
        var ticked: Set<Int32> = []
        for (i, f) in idx.files.enumerated() {
            guard let paths = byName[f.name] else { continue }
            let p = idx.path(file: i)
            guard paths.contains(p) else { continue }
            lit.insert(Int32(i))
            if d.ticked.contains(p) { ticked.insert(Int32(i)) }
        }
        dupesLit = lit
        dupesTicked = ticked
        rebuildMap(arrival: .reflow)
    }

    /// After a removal: the moved copies leave their groups, and a group with one copy left is gone.
    func dupesRemoved(_ gone: Set<String>) {
        guard var d = dupes, var r = d.report else { return }
        r.groups = r.groups.compactMap { g in
            var g = g
            g.copies.removeAll { gone.contains($0.path) }
            return g.copies.count > 1 ? g : nil
        }
        d.report = r
        d.ticked.subtract(gone)
        d.keeper = d.keeper.filter { k, _ in r.groups.contains { $0.id == k } }
        dupes = d
    }
}
