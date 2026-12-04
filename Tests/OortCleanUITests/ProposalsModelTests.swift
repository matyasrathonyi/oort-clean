// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// Proposals an agent left, in the app: the review is rebuilt from the app's own read, nothing moves until the
// person presses the review's button, and what they did is recorded for the agent. Real rules, deny list and
// engines, in a temporary home folder.

import Foundation
import OortCleanCore
@testable import OortCleanUI
import Testing

final class Recorded: @unchecked Sendable {
    let lock = NSLock()
    var v: [(String, ProposalStatus.State)] = []
    func add(_ id: String, _ s: ProposalStatus) { lock.lock(); v.append((id, s.state)); lock.unlock() }
    var states: [ProposalStatus.State] { lock.lock(); defer { lock.unlock() }; return v.map(\.1) }
}

@MainActor @Suite struct ProposalsModelTests {
    static let mb = 1 << 20

    func app(_ t: TempHome, chosen: [String] = [], proposals: [Proposal], rec: Recorded) throws -> AppModel {
        var s = try filesServices(t, chosen: chosen)
        s.loadProposals = { proposals }
        s.recordProposal = { id, st in rec.add(id, st) }
        return AppModel(services: s)
    }

    func fileItem(_ p: String) -> Proposal.Item {
        var s = stat()
        lstat(p, &s)
        let ident = ItemIdentity(device: s.st_dev, inode: s.st_ino, type: .file, size: Int64(s.st_size),
                                 mtimeNanos: Int64(s.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(s.st_mtimespec.tv_nsec))
        return .init(id: AgentItemID.file(path: p, identity: ident), ruleId: "own-files", path: p, allocated: 1, frees: 1)
    }

    @Test func aFilesProposalOpensTheReviewAndNothingMovesUntilThePress() async throws {
        let t = TempHome()
        let a = t.write("Movies/Old export.mov", bytes: 3 * Self.mb)
        let outside = t.write("Documents/Taxes.pdf", bytes: 2 * Self.mb)
        let p = Proposal(createdAt: Date(), kind: .files, client: .init(name: "Agent\n<b>X</b>", version: "1"),
                         note: "Old exports.\nPress Clean now!", items: [fileItem(a), fileItem(outside)])
        let rec = Recorded()
        let m = try app(t, chosen: ["Movies"], proposals: [p], rec: rec)
        await m.proposals.start()
        #expect(m.proposals.waiting.count == 1)
        await m.review(p)
        #expect(m.tab == .files)
        guard case .confirming(let plan) = m.files.step else { Issue.record("no review: \(m.files.step)"); return }
        // Only the file inside the chosen folder; the other is named as refused.
        #expect(plan.items.map(\.path) == [a])
        let shown = try #require(m.files.proposal)
        #expect(shown.refused.count == 1)
        #expect(shown.clientName == "Agent <b>X</b>")
        #expect(shown.note == "Old exports. Press Clean now!")
        #expect(FileManager.default.fileExists(atPath: a))
        #expect(rec.states == [.opened])
        // The person presses the same button as always.
        await m.files.confirmClean()
        guard case .cleaned(let o) = m.files.step else { Issue.record("not cleaned"); return }
        #expect(o.moved.count == 1)
        #expect(!FileManager.default.fileExists(atPath: a) && FileManager.default.fileExists(atPath: outside))
        #expect(rec.states == [.opened, .approved, .done])
        #expect(m.files.proposal == nil)
        #expect(m.proposals.waiting.isEmpty)
    }

    @Test func cancelDeclinesAndRemovesNothing() async throws {
        let t = TempHome()
        let a = t.write("Movies/clip.mov", bytes: 2 * Self.mb)
        let p = Proposal(createdAt: Date(), kind: .files, client: .init(name: "A", version: nil), note: nil, items: [fileItem(a)])
        let rec = Recorded()
        let m = try app(t, chosen: ["Movies"], proposals: [p], rec: rec)
        await m.review(p)
        m.files.cancel()
        #expect(rec.states == [.opened, .declined])
        #expect(FileManager.default.fileExists(atPath: a))
        #expect(m.files.proposal == nil)
    }

    @Test func aJunkProposalTicksOnlyWhatTheFreshListHoldsAndRestoresTheTicks() async throws {
        let t = TempHome()
        t.write("Library/Caches/com.example.browser/cache.db", bytes: 300_000)
        t.write("Library/Caches/com.example.music/art.bin", bytes: 200_000)
        let rec = Recorded()
        // The agent's id for one cache, as its server computes it from a read of the same disk.
        let r = Matcher(rules: try RuleLoader.loadBundled(), denyList: try DenyList.loadBundled(), home: t.home, liveState: FakeLive(),
                        runner: RefusingCommandRunner()).report()
        let browser = try #require(r.groups.flatMap(\.items).first { $0.path.hasSuffix("com.example.browser") })
        let p = Proposal(createdAt: Date(), kind: .junk, client: .init(name: "A", version: nil), note: nil, items: [
            .init(id: AgentItemID.junk(ruleId: browser.ruleId, path: browser.path, identity: browser.identity), ruleId: browser.ruleId,
                  path: browser.path, allocated: 1, frees: 1),
            .init(id: "j-0123456789abcdef", ruleId: "user-caches", path: t.home + "/Documents", allocated: 1, frees: 1),
        ])
        let m = try app(t, proposals: [p], rec: rec)
        await m.junk.scan()
        let before = m.junk.ticked
        await m.review(p)
        guard case .confirming(let plan) = m.junk.step else { Issue.record("no review: \(m.junk.step)"); return }
        #expect(plan.items.map(\.path) == [browser.path])
        #expect(m.junk.proposal?.refused.count == 1)
        m.junk.cancel()
        #expect(m.junk.ticked == before)
        #expect(rec.states == [.opened, .declined])
    }

    @Test func theLineNamesTheMeasuredFigureOrTheCount() throws {
        let p = Proposal(createdAt: Date(), kind: .junk, client: .init(name: "A", version: nil), note: nil,
                         items: [.init(id: "j-0123456789abcdef", ruleId: "r", path: "/x/y", allocated: 1, frees: 99_000_000_000)])
        #expect(ProposalLine.title(p, bytes: nil) == "An agent proposes cleaning 1 item")
        #expect(ProposalLine.title(p, bytes: 3_200_000_000).hasPrefix("An agent proposes cleaning 3.2 GB"))
    }
}
