// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Proposals an agent left through `oortclean mcp` (SPEC section 5, docs/MCP.md). The app watches the proposals
// folder and shows a waiting proposal as one quiet line. Pressing it opens the same review as any clean, rebuilt
// from the app's own fresh read; only the person's press on that review's button runs a clean. Nothing here runs
// one: it reads proposals and records what the person did.

import Darwin
import Foundation
import Observation
import OortCleanCore

/// What the review shows of a proposal: who says they sent it, its note, and what of it was not accepted.
public struct ProposalShown: Equatable, Sendable {
    public var id: String
    /// As the agent's client reported it. A claim.
    public var clientName: String
    /// Plain text, capped. Shown quoted, never as markup or as a button.
    public var note: String?
    /// Items of the proposal the app did not accept, with the reason.
    public var refused: [ProposalCheck.Refused]

    public init(_ p: Proposal, refused: [ProposalCheck.Refused]) {
        id = p.id
        clientName = ProposalLimits.plain(p.client.name, max: ProposalLimits.clientNameLength)
        let n = p.note.map { ProposalLimits.plain($0, max: ProposalLimits.noteLength) }
        note = (n?.isEmpty ?? true) ? nil : n
        self.refused = refused
    }
}

@MainActor @Observable
public final class ProposalsModel {
    /// Proposals that wait for a person, newest first.
    public private(set) var waiting: [Proposal] = []
    let services: Services
    @ObservationIgnored private var source: DispatchSourceFileSystemObject?
    @ObservationIgnored private var started = false

    public init(services: Services) { self.services = services }

    /// Reads the folder, then watches it. Never asks for anything and opens nothing outside the app's own folder.
    public func start() async {
        guard !started else { return }
        started = true
        await refresh()
        watch()
    }

    public func refresh() async {
        guard let load = services.loadProposals else { waiting = []; return }
        let now = services.now()
        let ps = await Task.detached(priority: .utility) { load() }.value
        waiting = ps.filter { !$0.isExpired(at: now) }
    }

    private func watch() {
        guard source == nil, let folder = services.proposalsFolder, RealHomeGuard.allows(folder) else { return }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = open(folder, O_EVTONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return }
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        s.setEventHandler { [weak self] in Task { @MainActor in await self?.refresh() } }
        s.setCancelHandler { close(fd) }
        s.resume()
        source = s
    }

    /// Records what the person did. A final state takes the proposal off the line.
    public func record(_ id: String, _ status: ProposalStatus) {
        services.recordProposal(id, status)
        if status.state != .opened { waiting.removeAll { $0.id == id } }
    }

    /// "Not now": the proposal is declined and leaves the line.
    public func dismiss(_ p: Proposal) { record(p.id, ProposalStatus(state: .declined, at: services.now())) }
}

extension AppModel {
    /// Opens a proposal's review in the tab whose engine it uses, from the app's own fresh read. Nothing happens
    /// while that tab shows anything but its page or another proposal's review: a clean that runs, its result, a
    /// free or a put-back are never replaced.
    public func review(_ p: Proposal) async {
        switch p.kind {
        case .junk:
            guard junk.acceptsProposal else { return }
            proposals.record(p.id, ProposalStatus(state: .opened, at: junk.services.now()))
            tab = .junk
            await junk.reviewProposal(p)
        case .files:
            guard files.acceptsProposal else { return }
            proposals.record(p.id, ProposalStatus(state: .opened, at: junk.services.now()))
            tab = .files
            await files.reviewProposal(p)
        }
    }

    /// The figure of a proposal's line: only what the app's own check accepted. For Junk, the items of its own
    /// list the proposal names that a person could tick; for files, the review's own figure once the person opened
    /// it. Nil until then, and the line names the count. Nothing here opens or looks up a path a proposal names.
    public func measured(_ p: Proposal) -> Int64? {
        switch p.kind {
        case .files:
            return files.proposalBytes[p.id]
        case .junk:
            guard let r = junk.report else { return nil }
            let (keys, _) = ProposalCheck.junk(p, report: r, denyList: junk.services.denyList, home: junk.home)
            return r.groups.flatMap(\.items)
                .filter { keys.contains(JunkModel.key($0)) && junk.canTick($0) }
                .reduce(0) { $0 + junk.frees($1) }
        }
    }
}

extension JunkModel.Step {
    var isConfirming: Bool { if case .confirming = self { return true }; return false }
}

extension JunkModel {
    /// True when a proposal's review may open: nothing is shown, or another proposal's review waits for the press.
    public var acceptsProposal: Bool { step == .none || (proposal != nil && step.isConfirming) }

    /// The review of a proposal: a fresh read, then exactly the proposed items that are in it and can be ticked.
    public func reviewProposal(_ p: Proposal) async {
        guard acceptsProposal else { return }
        await scan()
        // Checked again: the person may have started something while the list was read.
        guard acceptsProposal, let r = report else { return }
        let (keys, refused) = ProposalCheck.junk(p, report: r, denyList: services.denyList, home: home)
        let items = r.groups.flatMap(\.items).filter { keys.contains(Self.key($0)) && canTick($0) }
        if let old = proposal, old.id != p.id { onProposal?(old.id, ProposalStatus(state: .declined, at: services.now())) }
        if ticksBeforeProposal == nil { ticksBeforeProposal = (ticked, tickedCommands) }
        ticked = Set(items.map(Self.key))
        tickedCommands = []
        proposal = ProposalShown(p, refused: refused)
        if var plan = plan(), !plan.items.isEmpty {
            plan.proposalId = p.id
            step = .confirming(plan)
        } else {
            step = .failed("Nothing this agent proposed can be removed now. oort clean's own list does not hold it.")
        }
    }

    /// A clean of a proposal's plan records `approved`, then `done` from the engine's own report of that plan, for
    /// that proposal only, whatever the screen shows by then.
    func proposalCleanStarted(_ plan: CleanPlan) {
        guard let id = plan.proposalId else { return }
        onProposal?(id, ProposalStatus(state: .approved, at: services.now()))
    }

    func proposalCleanEnded(_ plan: CleanPlan, report: RemovalReport?) {
        guard let id = plan.proposalId else { return }
        // `done` only from the engine's own report of this plan. When no engine ran, it stays `approved`.
        if let rep = report, rep.planId == plan.id {
            let moved = rep.items.filter { $0.status == .moved }.count
            onProposal?(id, ProposalStatus(state: .done, at: services.now(),
                                           gained: zip2(rep.availableBefore, rep.availableAfter).map { $1 - $0 },
                                           moved: moved, notMoved: rep.items.count - moved))
        }
        if proposal?.id == id { proposal = nil; ticksBeforeProposal = nil }
    }

    func proposalStepChanged(from old: Step) {
        guard let p = proposal else { return }
        switch (old, step) {
        case (.confirming, .none), (.confirming, .failed), (.none, .failed):
            // Cancelled, or nothing of it could be removed: declined, and the person's own ticks come back.
            onProposal?(p.id, ProposalStatus(state: .declined, at: services.now()))
            proposal = nil
            if let (t, c) = ticksBeforeProposal { ticked = t; tickedCommands = c }
            ticksBeforeProposal = nil
        default:
            break
        }
    }
}

extension FilesModel {
    /// True when a proposal's review may open: nothing is shown, or another proposal's review waits for the press.
    public var acceptsProposal: Bool { step == .none || (proposal != nil && step.isConfirming) }

    /// The review of a proposal: only files of the app's own fresh read of the chosen folders, found by the ids the
    /// agent gave (ProposalCheck.files).
    public func reviewProposal(_ p: Proposal) async {
        guard acceptsProposal else { return }
        if !(await appearReading()) { await scan() }
        guard acceptsProposal else { return }
        closeDuplicates()
        offer = nil
        let roots = readPaths, deny = services.denyList, home = self.home, store = services.personalLists
        let idx = index ?? FilesIndex()
        var (items, refused) = await Task.detached(priority: .userInitiated) { () -> ([PlanItem], [ProposalCheck.Refused]) in
            // If the lists cannot be read, nothing of the proposal is accepted (SPEC section 3, rule 11).
            guard let lists = try? store.load() else { return ([], p.items.map { .init(path: $0.path, why: "Your keep and skip lists could not be read.") }) }
            return ProposalCheck.files(p, index: idx, chosen: roots, denyList: deny, home: home, lists: lists)
        }.value
        let paths = items.map(\.path), read = services.privateSizes
        let sizes = await Task.detached(priority: .userInitiated) { read(paths) }.value
        for i in items.indices { items[i].privateBytes = sizes[items[i].path] ?? nil }
        items.sort { $0.allocated > $1.allocated }
        // Checked again after the reads: a clean the person started meanwhile is never replaced.
        guard acceptsProposal else { return }
        if let old = proposal, old.id != p.id { onProposal?(old.id, ProposalStatus(state: .declined, at: services.now())) }
        proposal = ProposalShown(p, refused: refused)
        if items.isEmpty {
            step = .failed("Nothing this agent proposed can be removed now. It is not in the folders you chose, or it changed.")
        } else {
            let plan = CleanPlan(rulesVersion: services.rules.rulesVersion, denyListVersion: deny?.listVersion ?? "",
                                 home: home, items: items, commands: [], proposalId: p.id)
            proposalBytes[p.id] = bytes(of: plan)
            step = .confirming(plan)
        }
    }

    func proposalCleanStarted(_ plan: CleanPlan) {
        guard let id = plan.proposalId else { return }
        onProposal?(id, ProposalStatus(state: .approved, at: services.now()))
    }

    func proposalCleanEnded(_ plan: CleanPlan, report: RemovalReport?) {
        guard let id = plan.proposalId else { return }
        // `done` only from the engine's own report of this plan. When no engine ran, it stays `approved`.
        if let rep = report, rep.planId == plan.id {
            let moved = rep.items.filter { $0.status == .moved }.count
            onProposal?(id, ProposalStatus(state: .done, at: services.now(),
                                           gained: zip2(rep.availableBefore, rep.availableAfter).map { $1 - $0 },
                                           moved: moved, notMoved: rep.items.count - moved))
        }
        if proposal?.id == id { proposal = nil }
    }

    func proposalStepChanged(from old: JunkModel.Step) {
        guard let p = proposal else { return }
        switch (old, step) {
        case (.confirming, .none), (.confirming, .failed), (.none, .failed):
            onProposal?(p.id, ProposalStatus(state: .declined, at: services.now()))
            proposal = nil
        default:
            break
        }
    }
}

extension AppsModel {
    /// Apps cannot be proposed.
    public var proposal: ProposalShown? { nil }
}
