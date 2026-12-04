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
        guard source == nil, let folder = services.proposalsFolder else { return }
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
    /// Opens a proposal's review in the tab whose engine it uses, from the app's own fresh read.
    public func review(_ p: Proposal) async {
        proposals.record(p.id, ProposalStatus(state: .opened, at: junk.services.now()))
        switch p.kind {
        case .junk:
            tab = .junk
            await junk.reviewProposal(p)
        case .files:
            tab = .files
            await files.reviewProposal(p)
        }
    }

    /// The figure of a proposal's line, measured by the app: for files their size now, for Junk what its own list
    /// says. Nil when the app has not measured it, and then the line names the count.
    public func measured(_ p: Proposal) -> Int64? {
        switch p.kind {
        case .files:
            var total: Int64 = 0
            for i in p.items {
                var st = stat()
                guard lstat(i.path, &st) == 0, st.st_mode & S_IFMT == S_IFREG else { continue }
                total += Int64(st.st_blocks) * 512
            }
            return total
        case .junk:
            guard let r = junk.report else { return nil }
            let ids = Set(p.items.map(\.id))
            return r.groups.flatMap(\.items)
                .filter { ids.contains(AgentItemID.junk(ruleId: $0.ruleId, path: $0.path, identity: $0.identity)) }
                .reduce(0) { $0 + junk.frees($1) }
        }
    }
}

extension JunkModel {
    /// The review of a proposal: a fresh read, then exactly the proposed items that are in it and can be ticked.
    public func reviewProposal(_ p: Proposal) async {
        await scan()
        guard step == .none || proposal != nil, let r = report else { return }
        let (keys, refused) = ProposalCheck.junk(p, report: r, denyList: services.denyList, home: home)
        let items = r.groups.flatMap(\.items).filter { keys.contains(Self.key($0)) && canTick($0) }
        if ticksBeforeProposal == nil { ticksBeforeProposal = (ticked, tickedCommands) }
        ticked = Set(items.map(Self.key))
        tickedCommands = []
        proposal = ProposalShown(p, refused: refused)
        if let plan = plan(), !plan.items.isEmpty {
            step = .confirming(plan)
        } else {
            step = .failed("Nothing this agent proposed can be removed now. oort clean's own list does not hold it.")
        }
    }

    func proposalStepChanged(from old: Step) {
        guard let p = proposal else { return }
        switch (old, step) {
        case (.confirming, .cleaning):
            onProposal?(p.id, ProposalStatus(state: .approved, at: services.now()))
        case (_, .cleaned(let o)):
            onProposal?(p.id, ProposalStatus(state: .done, at: services.now(), gained: o.gained, moved: o.moved.count, notMoved: o.notMoved.count))
            proposal = nil
            ticksBeforeProposal = nil
        case (.cleaning, .failed):
            onProposal?(p.id, ProposalStatus(state: .done, at: services.now(), moved: 0))
            proposal = nil
            ticksBeforeProposal = nil
        case (_, .none), (_, .failed):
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
    /// The review of a proposal: only files inside the chosen folders, read now, that the app accepts.
    public func reviewProposal(_ p: Proposal) async {
        await appear()
        guard step == .none || proposal != nil else { return }
        closeDuplicates()
        offer = nil
        let roots = readPaths, deny = services.denyList, home = self.home, store = services.personalLists
        var (items, refused) = await Task.detached(priority: .userInitiated) { () -> ([PlanItem], [ProposalCheck.Refused]) in
            // If the lists cannot be read, nothing of the proposal is accepted (SPEC section 3, rule 11).
            guard let lists = try? store.load() else { return ([], p.items.map { .init(path: $0.path, why: "Your keep and skip lists could not be read.") }) }
            return ProposalCheck.files(p, chosen: roots, denyList: deny, home: home, lists: lists)
        }.value
        let paths = items.map(\.path), read = services.privateSizes
        let sizes = await Task.detached(priority: .userInitiated) { read(paths) }.value
        for i in items.indices { items[i].privateBytes = sizes[items[i].path] ?? nil }
        items.sort { $0.allocated > $1.allocated }
        proposal = ProposalShown(p, refused: refused)
        if items.isEmpty {
            step = .failed("Nothing this agent proposed can be removed now. It is not in the folders you chose, or it changed.")
        } else {
            step = .confirming(CleanPlan(rulesVersion: services.rules.rulesVersion, denyListVersion: deny?.listVersion ?? "",
                                         home: home, items: items, commands: []))
        }
    }

    func proposalStepChanged(from old: JunkModel.Step) {
        guard let p = proposal else { return }
        switch (old, step) {
        case (.confirming, .cleaning):
            onProposal?(p.id, ProposalStatus(state: .approved, at: services.now()))
        case (_, .cleaned(let o)):
            onProposal?(p.id, ProposalStatus(state: .done, at: services.now(), gained: o.gained, moved: o.moved.count, notMoved: o.notMoved.count))
            proposal = nil
        case (.cleaning, .failed):
            onProposal?(p.id, ProposalStatus(state: .done, at: services.now(), moved: 0))
            proposal = nil
        case (_, .none), (_, .failed):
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
