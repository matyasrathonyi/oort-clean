// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// A clean is one pane that changes state in place: the work, then what freeing the space gave back (the owner,
// 2026-12-05: a clean frees the space). A person's own files, copies and apps show their exact list first. With
// "Keep removed things for 7 days" on in Settings, the clean holds what it removed and says so instead. Nothing is put on top of the page: the
// result of an action is a state of the pane (docs/DESIGN.md, section 5). Each tab keeps its own picture on the
// stage through every step (the Overview's Map, Junk's pile and meter, a view's Map, the app's tile), so its own
// motion carries the moment.

import AppKit
import OortCleanCore
import SwiftUI

extension EnvironmentValues {
    /// A fixed moment of a pane's motion, from 0 to 1, for the offscreen renders. Nil in the app, where it animates.
    @Entry var stillProgress: Double?
    /// The offscreen renders: the done state with its list open, as after "See what was removed". False in the app.
    @Entry var stillShowList = false
}

extension View {
    /// Draws a clean's done state with its list open, for the offscreen renders.
    public func showingCleanList() -> some View { environment(\.stillShowList, true) }
}

/// What a pane of a clean needs from its model. Junk, Files and Apps run a clean through the same engine, so they
/// share these views.
@MainActor protocol CleanFlow: AnyObject {
    var step: JunkModel.Step { get }
    var services: Services { get }
    /// True while and after a clean that frees its space at once.
    var freesAtOnce: Bool { get }
    var home: String { get }
    var held: [HeldClean] { get }
    func bytes(of plan: CleanPlan) -> Int64
    /// The verb of the clean button: "Clean" in Junk, "Remove" for the person's own files.
    var cleanVerb: String { get }
    /// The one sentence under the figure before anything moves.
    func reviewSentence(_ plan: CleanPlan) -> String
    func cancel()
    func confirmClean() async
    func putBackFromResult(_ clean: HeldClean) async
    func freeNowAfterClean() async
    func done() async
    /// The plain name of what a tool's own cleanup removes ("Unavailable simulators"), when the flow knows it.
    func commandTitle(_ c: PlanCommand) -> String?
    /// The same name for a tool's cleanup that ran, by its rule, for the result's sentence.
    func toolTitle(ruleId: String) -> String?
    /// The group a row of a clean's list sits under: its rule's name and mark in Junk. Nil: its folder.
    func listGroup(ruleId: String) -> (title: String, mark: OortIcon)?
    /// A row's own name and mark, when the flow showed the item under a name before the review (an app's parts:
    /// "Container", "Saved windows"), so the review and the result say it the same way. Nil: its readable name.
    func rowLook(path: String) -> (name: String, mark: OortIcon)?
    /// The review's figure and its button's: what the plan frees. Apps say it as the sum of the rows as shown, so the
    /// figure is what a person adds up from the list.
    func reviewFigure(of plan: CleanPlan) -> Int64
}

extension CleanFlow {
    func commandTitle(_ c: PlanCommand) -> String? { nil }
    func toolTitle(ruleId: String) -> String? { nil }
    func listGroup(ruleId: String) -> (title: String, mark: OortIcon)? { nil }
    func rowLook(path: String) -> (name: String, mark: OortIcon)? { nil }
    func reviewFigure(of plan: CleanPlan) -> Int64 { bytes(of: plan) }
    /// True when a clean started now frees at once: what the review says before the press.
    var willFree: Bool { !services.keepsRemoved }
}

extension JunkModel: CleanFlow {
    var cleanVerb: String { "Clean" }
    /// One sentence. Browser history is the person's own data, so when it is on the list the sentence is the one that
    /// says it does not come back (SPEC rule 8). A tool's own cleanup says it cannot be put back on its group in the
    /// list, once. Empty when only a tool's own cleanup runs: the figure and that group say it all.
    func reviewSentence(_ plan: CleanPlan) -> String {
        let own = plan.items.filter { isOwnData($0.ruleId) }
        let n = plan.items.count - own.count
        if !own.isEmpty {
            let names = Array(Set(own.compactMap { i in report?.groups.first { $0.ruleId == i.ruleId }?.mustBeClosed.first })).sorted()
            let whose = names.isEmpty ? "Your browser history" : "Your browser history in \(Format.list(names))"
            return willFree ? "\(whose) is deleted for good. This cannot be undone."
                : "\(whose) moves to Recently removed and is kept 7 days and can be put back, unless you free the space."
        }
        guard n > 0 else { return "" }
        return willFree
            ? "\(n == 1 ? "This item rebuilds by itself and is" : "These \(n) items rebuild by themselves and are") deleted for good."
            : "\(Format.count(n, "item moves", "items move")) to Recently removed and can be put back until the space is freed."
    }

    func commandTitle(_ c: PlanCommand) -> String? { toolTitle(ruleId: c.ruleId) }

    func toolTitle(ruleId: String) -> String? {
        report?.groups.first { $0.ruleId == ruleId }?.title ?? services.rules.rule(ruleId)?.title
    }

    func listGroup(ruleId: String) -> (title: String, mark: OortIcon)? {
        guard let title = report?.groups.first(where: { $0.ruleId == ruleId }).map(PileItem.shortTitle)
                ?? services.rules.rule(ruleId).map({ PileItem.shortTitle($0.title) }) else { return nil }
        return (title, PileItem.glyph(ruleId))
    }
}

/// Which state the pane of a clean is in.
enum CleanPaneState: Equatable {
    case none
    case review(CleanPlan)
    case result(JunkModel.Step)

    init(_ step: JunkModel.Step) {
        switch step {
        case .none: self = .none
        case .confirming(let p): self = .review(p)
        default: self = .result(step)
        }
    }

    var isActive: Bool { self != .none }
}

// MARK: the parts of a clean's stage

/// What a clean's stage shows at each step: the title, the figure, the sentence and the buttons. Each tab puts these
/// on its own stage around its own picture, so the picture stays the same view through every step and its motion
/// carries the moment (docs/DESIGN.md sections 5 and 8). Every figure is the engine's.
@MainActor struct CleanParts {
    var flow: any CleanFlow
    var step: JunkModel.Step
    /// 0 to 1: how far the figure has rolled.
    var progress: Double

    var plan: CleanPlan? { if case .confirming(let p) = step { return p }; return nil }
    var isFreed: Bool { if case .freed = step { return true }; return false }
    /// A free that removed nothing and in which no tool's own cleanup freed space: no "Space freed", no check, no list.
    var removedNothing: Bool {
        if case .freed(let o) = step { return o.freedItems == 0 && o.removed.isEmpty && !(toolsOnly && gained > 0) }
        return false
    }

    /// The names of the tools whose own cleanup ran and exited 0 at this step, in the run's order.
    var toolsRan: [String] {
        let commands: [CommandOutcome]
        switch step {
        case .freed(let o): commands = o.commands
        case .cleaned(let o): commands = o.commands
        default: return []
        }
        return commands.filter { $0.status == .ran }.map { flow.toolTitle(ruleId: $0.ruleId) ?? Format.name($0.executable) }
    }

    /// Only tools' own cleanups did something: nothing on the list was removed or moved, and at least one tool ran.
    var toolsOnly: Bool {
        switch step {
        case .freed(let o): o.freedItems == 0 && o.removed.isEmpty && !toolsRan.isEmpty
        case .cleaned(let o): o.moved.isEmpty && !toolsRan.isEmpty
        default: false
        }
    }

    /// What the disk gained, measured before and after. Zero when it was not read.
    var gained: Int64 {
        switch step {
        case .freed(let o): o.gained ?? 0
        case .cleaned(let o): o.gained ?? 0
        default: 0
        }
    }

    /// The sentence after a run in which only tools' own cleanups ran: which ran, and what the disk measured, never
    /// "could not be removed" (2026-12-09). "Unavailable simulators and uv cache ran their own cleanups. Measured on
    /// the disk before and after, the free space did not grow."
    var toolsRanLine: String {
        let names = toolsRan
        var s = "\(Format.list(names)) ran \(names.count == 1 ? "its own cleanup" : "their own cleanups")."
        s += gained > 0 ? " Measured on the disk before and after." : " Measured on the disk before and after, the free space did not grow."
        return s
    }

    /// The figure's roll, eased out, and the check's settle after it.
    var rolled: Double { 1 - pow(1 - min(1, progress / 0.8), 3) }
    var settle: Double? { isFreed && !removedNothing ? min(1, max(0, (progress - 0.8) / 0.2)) : nil }

    var title: String {
        switch step {
        case .confirming: flow.willFree ? "Before anything is removed" : "Before anything moves"
        case .cleaning: flow.freesAtOnce ? "Freeing the space" : "Moving the items"
        case .cleaned where toolsOnly, .freed where toolsOnly: gained > 0 ? "Space freed" : "Nothing was freed"
        case .cleaned(let o): o.moved.isEmpty ? "Nothing was moved" : "Moved to Recently removed"
        case .freeing: "Freeing the space"
        case .freed(let o): o.freedItems == 0 && o.removed.isEmpty ? "Nothing was removed" : "Space freed"
        case .failed: "Something went wrong"
        case .none: ""
        }
    }

    var figure: StageFigure? {
        func rolling(_ b: Int64, _ q: String) -> StageFigure {
            let to = Format.bytes(b)
            return StageFigure(text: to, value: Double(b), qualifier: q,
                               rollFrom: to.map { $0.isNumber ? "0" : $0 }.map(String.init).joined(), rolled: rolled)
        }
        switch step {
        case .confirming(let p):
            let b = flow.reviewFigure(of: p)
            // Only tools' own cleanups: what runs, counted, not "Zero KB", and never their folders' size as what goes.
            if p.items.isEmpty && !p.commands.isEmpty { return CanGo.toolsOnly(p.commands.count) }
            return StageFigure(text: Format.bytes(b), value: Double(b), qualifier: flow.cleanVerb == "Clean" ? "to clean" : "to remove")
        // Only tools ran: the disk's measured gain when it grew, else no figure: never "Zero KB freed".
        case .cleaned where toolsOnly, .freed where toolsOnly: return gained > 0 ? rolling(gained, "freed") : nil
        case .cleaned(let o): return rolling(o.movedBytes, "moved")
        case .freed(let o): return rolling(max(0, o.gained ?? 0), "freed")
        // The figure's line keeps its height while the engine works, so nothing below it jumps.
        case .cleaning, .freeing: return StageFigure(text: " ", value: 0)
        default: return nil
        }
    }

    var sentence: String? {
        switch step {
        case .confirming(let p):
            // A local snapshot holds part of the list: how much comes back at once and how much later, and once,
            // here, when macOS removes a snapshot (SPEC section 4).
            let held = p.heldBySnapshots
            let said = flow.reviewSentence(p)
            guard held > 0, let split = JunkModel.splitLine(now: max(0, p.upTo - held), later: held) else { return said.isEmpty ? nil : said }
            return (said.isEmpty ? "" : said + " ") + split + " " + JunkModel.snapshotWhen
        case .cleaning:
            return flow.freesAtOnce ? "Each item is checked again, then deleted for good." : "Each item is checked again before it moves."
        case .freeing: return "Deleting the held items for good."
        case .cleaned where toolsOnly, .freed where toolsOnly: return toolsRanLine
        case .cleaned(let o):
            guard !o.moved.isEmpty else { return "Nothing on the list could be moved." }
            return "\(Format.count(o.moved.count, "item is", "items are")) held for 7 days and can be put back. The space is freed after 7 days, or when you say."
        case .freed(let o):
            guard o.freedItems > 0 || o.removed.count > 0 else { return "Nothing on the list could be removed." }
            // The figure says how much; the sentence says it was measured, not counted, and does not repeat it.
            var s = "Measured on the disk before and after. \(Format.count(o.freedItems, "item was", "items were")) deleted for good."
            // What a local snapshot still holds is never shown as gained: it is named as later (SPEC rule 2).
            if o.later > 0 { s += " " + JunkModel.laterLine(o.later) }
            // The disk's own figure differs from the list's: an ordinary note, in the sentence's quiet tone. Only what
            // went wrong is the note in the colour of a problem.
            if let d = Self.delayLine(o) { s += " " + d }
            return s
        case .failed(let why): return why
        case .none: return nil
        }
    }

    var problem: Bool {
        switch step {
        case .cleaned(let o): !o.notMoved.isEmpty || o.commands.contains { $0.status != .ran }
        case .freed(let o): !o.failed.isEmpty || !o.putBack.isEmpty || !o.notRemoved.isEmpty || o.commands.contains { $0.status != .ran }
        case .failed: true
        default: false
        }
    }

    var note: String? {
        switch step {
        case .cleaned(let o):
            var s = o.notMoved.isEmpty ? "" : "\(Format.count(o.notMoved.count, "item was", "items were")) not moved, because they changed or are in use."
            for c in o.commands where c.status != .ran { s += (s.isEmpty ? "" : " ") + "\(Format.name(c.executable)) did not run." }
            return s.isEmpty ? nil : s
        case .freed(let o):
            var s = ""
            let kept = o.failed.filter { $0.reasons.contains { $0.code == "keptByYou" } }.count
            // A delete that began and could not finish: never put back, so never "stays in Recently removed" as held.
            let begun = o.failed.filter { $0.reasons.contains { $0.code == "notDeleted" } }.count
            // One whose delete may have begun, on the keep list: nothing tries it again while it is listed.
            let keptBegun = o.failed.filter { $0.reasons.contains { $0.code == "keptMayBeHollow" } }.count
            let other = o.failed.count - kept - begun - keptBegun
            if kept > 0 { s += (s.isEmpty ? "" : " ") + "\(Format.count(kept, "item is", "items are")) on your keep list, so \(kept == 1 ? "it was" : "they were") not freed and \(kept == 1 ? "stays" : "stay") held. You can put \(kept == 1 ? "it" : "them") back." }
            if other > 0 { s += (s.isEmpty ? "" : " ") + "\(Format.count(other, "item", "items")) could not be deleted or put back. \(other == 1 ? "It stays" : "They stay") in Recently removed." }
            if begun > 0 { s += (s.isEmpty ? "" : " ") + Self.notDeletedLine(begun) }
            if keptBegun > 0 { s += (s.isEmpty ? "" : " ") + Self.keptNotDeletedLine(keptBegun) }
            if !o.putBack.isEmpty {
                s += (s.isEmpty ? "" : " ") + "\(Format.count(o.putBack.count, "item", "items")) could not be deleted, so \(o.putBack.count == 1 ? "it was" : "they were") put back where \(o.putBack.count == 1 ? "it was" : "they were")."
            }
            if !o.notRemoved.isEmpty {
                s += (s.isEmpty ? "" : " ") + "\(Format.count(o.notRemoved.count, "item was", "items were")) not removed, because \(o.notRemoved.count == 1 ? "it" : "they") changed or \(o.notRemoved.count == 1 ? "is" : "are") in use."
            }
            for c in o.commands where c.status != .ran { s += (s.isEmpty ? "" : " ") + "\(Format.name(c.executable)) did not run." }
            return s.isEmpty ? nil : s
        default: return nil
        }
    }

    /// When the disk's measured gain differs from the list's figure: why, as a plain note.
    static func delayLine(_ o: FreeOutcome) -> String? {
        guard let g = o.gained, differs(g, o.expected) else { return nil }
        return "The list said \(Format.bytes(o.expected)). The disk reports its free space with a delay, and shares blocks between files."
    }

    /// Items whose delete began and could not finish (SPEC section 3 rule 8).
    static func notDeletedLine(_ n: Int) -> String {
        "\(Format.count(n, "item", "items")) could not finish deleting, so \(n == 1 ? "it" : "they") cannot be put back. Free now in Recently removed tries again."
    }

    /// Items on the keep list whose delete may have begun (SPEC section 3 rule 8): not freed, never put back.
    static func keptNotDeletedLine(_ n: Int) -> String {
        "\(Format.count(n, "item is", "items are")) on your keep list, so \(n == 1 ? "it was" : "they were") not freed. \(n == 1 ? "Its delete" : "Their deletes") may have begun, so \(n == 1 ? "it" : "they") cannot be put back."
    }

    /// More than 1 percent apart, or more than 1 MB.
    static func differs(_ a: Int64, _ b: Int64) -> Bool {
        let d = abs(a - b)
        return d > 1_000_000 && Double(d) > 0.01 * Double(max(a, b))
    }

    /// The meter's figures when the disk was read before and after.
    func meter(capacity: Int64?) -> MeterFigures? {
        guard case .freed(let o) = step, let before = o.freeBefore, let after = o.freeAfter, let cap = capacity, cap > 0 else { return nil }
        return MeterFigures(capacity: cap, before: before, after: after)
    }

    /// The rows of the list a step can show: the exact list before, what moved, or what was deleted for good. A tool's
    /// own cleanup is not a file: it is in `commandRows`.
    var rows: [CleanRow] {
        let home = flow.home, apps = flow.services.appURL
        func row(_ path: String, rule: String?, line: String?, bytes: Int64, kind: ObjectType?) -> CleanRow {
            let group = rule.flatMap { flow.listGroup(ruleId: $0) }
            let own = flow.rowLook(path: path)
            let mark: OortIcon? = own?.mark ?? group?.mark ?? kind.map { $0 == .directory ? .folder : .file }
            let name = own.map { ReadableName(name: $0.name) } ?? ReadableName.of(path, appURL: apps)
            return CleanRow(id: path, name: name, line: line, place: Format.path(path, home: home),
                            folder: Format.folder(path, home: home), bytes: bytes, group: group.map { "rule\u{0}" + $0.title },
                            groupTitle: group?.title, mark: mark)
        }
        switch step {
        case .confirming(let p):
            // Each row's figure adds up to the review's figure: what it frees at once and once macOS removes its snapshots.
            // A row a snapshot holds says both on its line; the done list says the same, past tense.
            return p.items.map { i in
                let now = i.privateBytes ?? i.allocated, later = max(0, i.heldBySnapshots ?? 0)
                let line = JunkModel.heldLine(now: now, later: later, heldByOtherSnapshots: i.heldByOtherSnapshots ?? 0, past: false)
                // A whole folder (a block of the Map) says how many items it holds; its folder heads its group.
                let count = i.itemCount.map { "Folder with \(Format.count($0, "item", "items"))" }
                return row(i.path, rule: i.ruleId, line: line ?? count, bytes: now + later, kind: i.identity.type)
            }
        case .cleaned(let o): return o.moved.map { row($0.path, rule: $0.ruleId, line: nil, bytes: $0.allocated, kind: nil) }
        case .freed(let o): return o.removed.map { row($0.path, rule: $0.ruleId, line: $0.line, bytes: $0.upTo, kind: $0.kind) }
        default: return []
        }
    }
}

/// One row of a clean's list. `place` is the whole path, shown on hover; `folder` heads its group when the group is a
/// folder, or when every row of a rule's group shares it.
struct CleanRow: Identifiable, Equatable {
    var id: String
    var name: ReadableName
    /// A sentence the row always shows: what a snapshot holds, or the command a tool runs.
    var line: String?
    var place: String
    var folder: String
    /// -1: the tool does not say.
    var bytes: Int64
    /// The rule's group, when the flow groups by rule. Nil: the row's folder is its group.
    var group: String?
    var groupTitle: String?
    var mark: OortIcon?
}

/// Rows under one head: a rule's name with its folder once, or a folder's name with where it is.
struct CleanGroup: Identifiable {
    var id: String
    /// Nil: rows with no head.
    var title: String?
    var place: String?
    var rows: [CleanRow]

    /// The rows in groups, in the order they first appear.
    static func of(_ rows: [CleanRow]) -> [CleanGroup] {
        var out: [CleanGroup] = []
        for r in rows {
            let key = r.group ?? "folder\u{0}" + r.folder
            if let i = out.firstIndex(where: { $0.id == key }) { out[i].rows.append(r); continue }
            let title = r.groupTitle ?? (r.folder as NSString).lastPathComponent
            let place = r.group == nil ? (r.folder as NSString).deletingLastPathComponent : nil
            out.append(CleanGroup(id: key, title: title, place: place, rows: [r]))
        }
        // A rule's group names its folder once, when all its rows share one. A folder's place says where it is,
        // unless that is the disk or the home folder itself.
        for i in out.indices {
            if out[i].place == nil {
                let folders = Set(out[i].rows.map(\.folder))
                if folders.count == 1 { out[i].place = folders.first }
            } else if out[i].place == "/" || out[i].place == "~" || out[i].place == "" {
                out[i].place = nil
            }
        }
        // A folder that holds one row heads nothing: such rows stand together without a head, their folder on hover.
        let alone = out.filter { $0.id.hasPrefix("folder\u{0}") && $0.rows.count == 1 }
        guard !alone.isEmpty else { return out }
        var merged = out.filter { !($0.id.hasPrefix("folder\u{0}") && $0.rows.count == 1) }
        merged.append(CleanGroup(id: "alone", title: nil, place: nil, rows: alone.flatMap(\.rows)))
        return merged
    }
}

/// The tools' own cleanups in the exact list: the rule's name, the command it runs, and its folder's size. That it
/// cannot be put back is said once, on their group (`ToolCleanupGroup`).
extension CleanParts {
    var commandRows: [CleanRow] {
        guard let p = plan else { return [] }
        return p.commands.map { c in
            let command = ([Format.name(c.executable)] + c.arguments).joined(separator: " ")
            // No size: the tool decides what goes of its folder, so the list promises none (2026-12-09).
            return CleanRow(id: "tool\u{0}" + c.ruleId, name: ReadableName(name: flow.commandTitle(c) ?? command), line: command,
                            place: command, folder: "", bytes: -1, group: nil, groupTitle: nil, mark: .tools)
        }
    }
}

/// The quiet controls of a clean's step, at the lower left of the stage.
struct CleanQuiet: View {
    var parts: CleanParts
    @Binding var showList: Bool

    var body: some View {
        switch parts.step {
        case .confirming:
            // Escape cancels through the window's one Back (AppCommands.swift).
            QuietButton(title: "Cancel") { parts.flow.cancel() }
        case .cleaned(let o) where !o.moved.isEmpty:
            QuietButton(title: showList ? "Hide the list" : "See what was moved") { showList.toggle() }
            if let f = o.cleanFolder, let held = parts.flow.held.first(where: { $0.folder == f }) {
                QuietButton(title: "Put back") { Task { await parts.flow.putBackFromResult(held) } }
                QuietButton(title: "Free now") { Task { await parts.flow.freeNowAfterClean() } }
            }
        case .freed where !parts.rows.isEmpty:
            QuietButton(title: showList ? "Hide the list" : "See what was removed") { showList.toggle() }
        default:
            EmptyView()
        }
    }
}

/// The one filled button of a clean's step, at the lower right.
struct CleanFilled: View {
    var parts: CleanParts

    var body: some View {
        let s = Self.spec(parts)
        FilledButton(title: s.title, enabled: s.enabled, action: s.action)
    }

    /// What the filled button says, whether it can be pressed and what it does at a step. A page that keeps one
    /// filled button through every step (Junk) draws it from this, so its name swaps in place and the button never
    /// leaves (docs/DESIGN.md section 4, "A step of a page"). Return presses it whenever it can be pressed.
    static func spec(_ parts: CleanParts) -> (title: String, enabled: Bool, action: () -> Void) {
        switch parts.step {
        case .confirming(let p):
            // Named by what it does: the verb and what moves; just the verb when only a tool's own cleanup runs.
            let b = parts.flow.reviewFigure(of: p)
            return (b > 0 ? "\(parts.flow.cleanVerb) \(Format.bytes(b))" : parts.flow.cleanVerb, true,
                    { Task { await parts.flow.confirmClean() } })
        case .cleaning, .freeing:
            return ("Done", false, {})
        default:
            return ("Done", true, { Task { await parts.flow.done() } })
        }
    }
}

/// A clean's items in a box: the exact list before anything moves, or what moved or was deleted. Grouped under their
/// rule or folder, which shows once; one line per item, with a share bar where sizes differ.
struct CleanBox: View {
    var rows: [CleanRow]
    /// The tools' own cleanups, last, in a group of their own.
    var tools: [CleanRow] = []

    var body: some View {
        let groups = CleanGroup.of(rows)
        let sizes = rows.map(\.bytes).filter { $0 >= 0 }
        let largest = sizes.max() ?? 0
        let bars = RowShare.shows(sizes)
        // Rows that would read the same (an app and its folders) say which folder each is.
        let same = Set(Dictionary(grouping: rows, by: \.name.name).filter { $0.value.count > 1 }.keys)
        Box(tone: Palette.box) {
            VStack(alignment: .leading, spacing: Space.s) {
                ForEach(groups) { g in
                    VStack(alignment: .leading, spacing: 0) {
                        if let title = g.title { ListGroupHeader(mark: nil, title: title, place: g.place) }
                        ForEach(g.rows) { r in
                            CleanRowView(row: r, share: bars ? RowShare(bytes: r.bytes, chosen: r.bytes, largest: largest) : nil,
                                         sayFolder: same.contains(r.name.name))
                        }
                    }
                }
                if !tools.isEmpty { ToolCleanupGroup(rows: tools) }
            }
            .environment(\.rowsSpeak, rows.contains { $0.line != nil })
        }
    }
}

/// One item of a clean's list: its app's icon or its rule's mark, its readable name, its line, its share and its size.
struct CleanRowView: View {
    var row: CleanRow
    var share: RowShare?
    /// Show the folder's name beside the item's, when another row reads the same.
    var sayFolder = false

    var body: some View {
        let folder = sayFolder ? (row.folder as NSString).lastPathComponent : nil
        ItemRow(title: row.name.name, detail: row.line ?? folder, detailIsSentence: true, place: row.place, share: share) {
            RowMark(name: row.name, glyph: row.mark)
        } trailing: {
            Text(row.bytes >= 0 ? Format.bytes(row.bytes) : "").font(TypeStyle.amount)
                .frame(minWidth: GroupBar.amountWidth, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([row.name.name, row.line, row.place, row.bytes >= 0 ? Format.bytes(row.bytes) : nil]
            .compactMap { $0 }.joined(separator: ", "))
    }
}

/// A clean's items in a box that scrolls inside the stage's middle.
struct CleanList: View {
    var rows: [CleanRow]

    var body: some View { StageScroll(content: CleanBox(rows: rows)) }
}

/// The exact list before anything moves (SPEC rule 7), in one order: the items that move, then the tools' own
/// cleanups, set apart as what they are. It scrolls inside the stage's middle, so the header above and the two choices
/// below ("Cancel" and the filled button) never leave the window.
struct CleanReviewList: View {
    var parts: CleanParts

    var body: some View { StageScroll(content: CleanBox(rows: parts.rows, tools: parts.commandRows)) }
}

/// A tool's own cleanup in the exact list. It is not a file that moves, so it has its own group and mark: a quiet
/// tool glyph where a file has its mark, the rule's name and the command. The group says once that it cannot be put
/// back (docs/DESIGN.md section 8). No warning colour: it is chosen like any other row.
struct ToolCleanupGroup: View {
    var rows: [CleanRow]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ListGroupHeader(mark: nil, title: "Cleaned by its own tool",
                            place: rows.count == 1 ? "It cannot be put back" : "They cannot be put back")
            ForEach(rows) { r in CleanRowView(row: r, share: nil) }
        }
    }
}

/// Plays a step's roll: the figure rolls up, the meter grows, and when space was freed one haptic tap on a trackpad
/// that supports it. No sound. Off screen, `stillProgress` sets the moment instead.
struct CleanRoll: ViewModifier {
    var step: JunkModel.Step
    @Binding var progress: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.live) private var live
    @Environment(\.stillProgress) private var still

    private var key: String {
        switch step {
        case .cleaned: "cleaned"
        case .freed: "freed"
        default: "other"
        }
    }

    func body(content: Content) -> some View {
        content.task(id: key) {
            guard still == nil else { return }
            progress = 0
            switch step {
            case .freed, .cleaned: break
            default: progress = 1; return
            }
            if reduceMotion || !live { progress = 1; return }
            // The blocks leave in about 125 ms; the figure rolls with them and settles just after.
            withAnimation(.linear(duration: Motion.roll * 1.25)) { progress = 1 }
            try? await Task.sleep(for: .milliseconds(Int(Motion.roll * 1250)))
            if case .freed = step {
                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            }
        }
    }
}

extension View {
    func cleanRoll(_ step: JunkModel.Step, progress: Binding<Double>) -> some View { modifier(CleanRoll(step: step, progress: progress)) }
}

/// Digits that roll to a new value, column by column, with tabular widths so nothing beside them moves. Each digit
/// rolls upward from its old value to its new one; characters that are not digits change in place. It always ends
/// on `to`, exactly.
struct RollingText: View, Animatable {
    var from: String
    var to: String
    /// 0 shows `from`, 1 shows `to`.
    var progress: Double
    var font: Font
    var lineHeight: CGFloat

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    /// The share of the roll by which each column to the left starts later.
    static let stagger = 0.08

    var body: some View {
        let t = Array(to), f = Array(from)
        let digits = t.filter(\.isNumber).count
        func start(_ i: Int) -> Int { let j = f.count - t.count + i; return j >= 0 ? (f[j].wholeNumberValue ?? 0) : 0 }
        func rank(_ i: Int) -> Int { t[i...].filter(\.isNumber).count - 1 }
        // Zeros in front of a number are not drawn while it rolls: the start of "38 GB" reads "0 GB", never "00 GB".
        // Their columns keep their width, so nothing beside them moves.
        var leading = Set<Int>()
        if progress < 1 {
            for i in t.indices {
                guard let d1 = t[i].wholeNumberValue, i + 1 < t.count, t[i + 1].isNumber else { break }
                let d0 = start(i)
                let v = Double(d0) + Double((d1 - d0 + 10) % 10) * local(rank(i), of: digits)
                guard Int(v.rounded()) % 10 == 0 else { break }
                leading.insert(i)
            }
        }
        let hidden = leading
        return HStack(spacing: 0) {
            ForEach(Array(t.enumerated()), id: \.offset) { i, c in
                if let d1 = c.wholeNumberValue, progress < 1 {
                    DigitColumn(from: start(i), to: d1, progress: local(rank(i), of: digits), font: font, lineHeight: lineHeight)
                        .opacity(hidden.contains(i) ? 0 : 1)
                } else {
                    Text(String(c)).font(font).frame(height: lineHeight)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(to)
    }

    /// The progress of one column: the rightmost starts first; each eases out.
    private func local(_ rank: Int, of n: Int) -> Double {
        let span = 1 - Self.stagger * Double(max(0, n - 1))
        let p = min(1, max(0, (progress - Self.stagger * Double(rank)) / max(0.01, span)))
        return 1 - pow(1 - p, 3)
    }
}

struct DigitColumn: View {
    var from: Int
    var to: Int
    var progress: Double
    var font: Font
    var lineHeight: CGFloat

    var body: some View {
        let distance = (to - from + 10) % 10
        let v = Double(from) + Double(distance) * progress
        let a = Int(v.rounded(.down)) % 10
        let frac = v - v.rounded(.down)
        return ZStack(alignment: .top) {
            Text("0").font(font).hidden()
            VStack(spacing: 0) {
                Text("\(a)").font(font).frame(height: lineHeight)
                Text("\((a + 1) % 10)").font(font).frame(height: lineHeight)
            }
            .offset(y: -CGFloat(frac) * lineHeight)
        }
        .frame(height: lineHeight, alignment: .top)
        .clipped()
    }
}
