// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The safety review of 2026-12-05, in the app's models: the review's sentence is true (finding 2), both copies of a
// file never go on an agent's word (finding 3), a running clean is never replaced (finding 4), the line's figure is
// only what the app accepted (finding 6), kept files are never offered (finding 8). Temporary home only.

import Darwin
import Foundation
import OortCleanCore
@testable import OortCleanUI
import Testing

@MainActor @Suite struct ReviewFixModelTests {
    static let mb = 1 << 20

    func ident(_ p: String) -> ItemIdentity {
        var s = stat(); lstat(p, &s)
        return ItemIdentity(device: s.st_dev, inode: s.st_ino, type: .file, size: Int64(s.st_size),
                            mtimeNanos: Int64(s.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(s.st_mtimespec.tv_nsec))
    }
    func f(_ p: String) -> Proposal.Item { .init(id: AgentItemID.file(path: p, identity: ident(p)), ruleId: "own-files", path: p, allocated: 1, frees: 1) }
    func d(_ p: String, keeps k: String) -> Proposal.Item {
        .init(id: AgentItemID.duplicate(path: p, identity: ident(p)), ruleId: "own-files", path: p, allocated: 1, frees: 1,
              keeps: KeptCopy(path: k, identity: ident(k)))
    }
    func proposal(_ items: [Proposal.Item], note: String? = nil) -> Proposal {
        Proposal(createdAt: Date(), kind: .files, client: .init(name: "A", version: nil), note: note, items: items)
    }
    func app(_ t: TempHome, chosen: [String], proposals: [Proposal], rec: Recorded, lists: PersonalListsStore = .memory()) throws -> AppModel {
        var s = try filesServices(t, chosen: chosen)
        s.loadProposals = { proposals }
        s.recordProposal = { id, st in rec.add(id, st) }
        s.personalLists = lists
        let home = t.home, rules = s.rules, deny = s.denyList!
        // The engine reads the same lists as the app.
        s.filesEngine = { chosen, create in
            if create { try EngineConfiguration.makeHoldingFolder(home: home) }
            else if !FileManager.default.fileExists(atPath: EngineConfiguration.holdingFolder(home: home)) { return nil }
            var env = EngineConfiguration.filesEnvironment(chosen: chosen, home: home, rules: rules, denyList: deny, liveState: FakeLive())
            env.personal = lists
            return try RemovalEngine(env)
        }
        return AppModel(services: s)
    }
    /// Files with distinct contents, so only the copies the test makes are copies.
    func write(_ t: TempHome, _ rel: String, bytes: Int, seed: UInt8) -> String {
        let p = t.home + "/" + rel
        try! FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        var data = Data(count: bytes)
        data.withUnsafeMutableBytes { b in for i in 0..<bytes { b[i] = UInt8(truncatingIfNeeded: i &* 13) ^ seed } }
        FileManager.default.createFile(atPath: p, contents: data)
        return p
    }

    /// Review R-U1: a duplicate item mixed with plain files made the review say "One copy of each file stays" and
    /// both copies of another file went. Now a mixed proposal is refused whole, nothing moves.
    @Test func aMixedProposalIsRefusedWhole() async throws {
        let t = TempHome()
        let a = write(t, "Movies/a.mov", bytes: 2 * Self.mb, seed: 1), b = write(t, "Movies/b.mov", bytes: 2 * Self.mb, seed: 1)
        let c = write(t, "Movies/c.mov", bytes: 3 * Self.mb, seed: 2), dd = write(t, "Movies/d.mov", bytes: 3 * Self.mb, seed: 2)
        let p = proposal([d(a, keeps: b), f(c), f(dd)], note: "Duplicates only, one copy of each stays.")
        let rec = Recorded()
        let m = try app(t, chosen: ["Movies"], proposals: [p], rec: rec)
        await m.review(p)
        guard case .failed = m.files.step else { Issue.record("expected a refusal, got \(m.files.step)"); return }
        #expect(m.files.proposal == nil)
        #expect([a, b, c, dd].allSatisfy { FileManager.default.fileExists(atPath: $0) })
        #expect(rec.states == [.opened, .declined])
    }

    /// Both copies of a file proposed as plain files: the review refuses both and names why; another file of the
    /// proposal still goes. (The engine refuses them again: AgentLastCopy in the core tests.)
    @Test func bothCopiesAsPlainFilesBothStay() async throws {
        let t = TempHome()
        let c = write(t, "Movies/c.mov", bytes: 3 * Self.mb, seed: 2), dd = write(t, "Movies/d.mov", bytes: 3 * Self.mb, seed: 2)
        let other = write(t, "Movies/other.mov", bytes: 2 * Self.mb, seed: 7)
        let p = proposal([f(c), f(dd), f(other)])
        let rec = Recorded()
        let m = try app(t, chosen: ["Movies"], proposals: [p], rec: rec)
        await m.review(p)
        guard case .confirming(let plan) = m.files.step else { Issue.record("no review \(m.files.step)"); return }
        #expect(plan.items.map(\.path) == [other])
        #expect(m.files.proposal?.refused.count == 2)
        #expect(!m.files.reviewSentence(plan).hasPrefix("One copy of each file stays"))
        await m.files.confirmClean()
        #expect(FileManager.default.fileExists(atPath: c) && FileManager.default.fileExists(atPath: dd) && !FileManager.default.fileExists(atPath: other))
        #expect(rec.states == [.opened, .approved, .done])
    }

    /// The duplicates sentence only for a proposal of copies, each naming the copy that stays, and it holds.
    @Test func theDuplicatesSentenceIsTrue() async throws {
        let t = TempHome()
        let a = write(t, "Movies/a.mov", bytes: 2 * Self.mb, seed: 1), b = write(t, "Movies/b.mov", bytes: 2 * Self.mb, seed: 1)
        let p = proposal([d(b, keeps: a)])
        let rec = Recorded()
        let m = try app(t, chosen: ["Movies"], proposals: [p], rec: rec)
        await m.review(p)
        guard case .confirming(let plan) = m.files.step else { Issue.record("no review \(m.files.step)"); return }
        #expect(m.files.reviewSentence(plan).hasPrefix("One copy of each file stays where it is."))
        await m.files.confirmClean()
        #expect(FileManager.default.fileExists(atPath: a) && !FileManager.default.fileExists(atPath: b))
    }

    /// Review R-U2: the line counted paths outside the chosen folders, and one path 500 times. Now it shows the count
    /// until the app's own check accepted something, and then only that.
    @Test func theLineShowsOnlyWhatTheAppAccepted() async throws {
        let t = TempHome()
        let big = write(t, "Documents/big.bin", bytes: 3 * Self.mb, seed: 3)
        let p = proposal(Array(repeating: f(big), count: 500))
        let rec = Recorded()
        let m = try app(t, chosen: ["Movies"], proposals: [p], rec: rec)
        #expect(m.measured(p) == nil)
        #expect(ProposalLine.title(p, bytes: m.measured(p)) == "An agent proposes cleaning 500 items")
        await m.review(p)
        if case .failed = m.files.step {} else { Issue.record("expected nothing accepted, got \(m.files.step)") }
        #expect(m.measured(p) == nil)

        // Inside the chosen folders, repeated: counted once, at what the review shows.
        let t2 = TempHome()
        let mov = write(t2, "Movies/one.mov", bytes: 3 * Self.mb, seed: 4)
        let p2 = proposal(Array(repeating: f(mov), count: 3))
        let m2 = try app(t2, chosen: ["Movies"], proposals: [p2], rec: Recorded())
        await m2.review(p2)
        guard case .confirming(let plan) = m2.files.step else { Issue.record("no review"); return }
        #expect(plan.items.count == 1)
        #expect(m2.measured(p2) == m2.files.bytes(of: plan))
    }

    /// A file the agent names that is not in the app's own read (made after it) is refused, though it exists and
    /// its id is right: the proposal's path is never looked up on its own.
    @Test func onlyFilesOfTheAppsOwnReadAreAccepted() async throws {
        let t = TempHome()
        let mov = write(t, "Movies/one.mov", bytes: 3 * Self.mb, seed: 4)
        let m = try app(t, chosen: ["Movies"], proposals: [], rec: Recorded())
        await m.files.appear()
        let late = write(t, "Movies/late.mov", bytes: 3 * Self.mb, seed: 5)
        let idx = try #require(m.files.index)
        let (items, refused) = ProposalCheck.files(proposal([f(mov), f(late)]), index: idx, chosen: [t.home + "/Movies"],
                                                   denyList: m.files.services.denyList, home: t.home)
        #expect(items.map(\.path) == [mov])
        #expect(refused.map(\.path) == [late])
    }

    /// Review R-U3: a second proposal's review while the first proposal's clean runs. Refused; the first is recorded
    /// done from its own report; the second stays waiting, never recorded done.
    @Test func noReviewDuringARunningClean() async throws {
        let t = TempHome()
        var paths: [String] = []
        // Files the Files read lists one by one: at least 1 MB each.
        for i in 0..<40 { paths.append(write(t, "Movies/p1-\(i).mov", bytes: Self.mb + 4096 * i, seed: UInt8(i))) }
        let c = write(t, "Movies/c.mov", bytes: 3 * Self.mb, seed: 251)
        let p1 = proposal(paths.map(f)), p2 = proposal([f(c)])
        let rec = Recorded()
        let m = try app(t, chosen: ["Movies"], proposals: [p1, p2], rec: rec)
        await m.review(p1)
        let t1 = Task { await m.files.confirmClean() }
        var spins = 0
        while true { if case .cleaning = m.files.step { break }; await Task.yield(); spins += 1; if spins > 10_000 { break } }
        let wasCleaning: Bool = { if case .cleaning = m.files.step { return true }; return false }()
        await m.review(p2)
        let stillCleaningOrDone: Bool = { switch m.files.step { case .cleaning, .cleaned: return true; default: return false } }()
        await t1.value
        #expect(wasCleaning)
        #expect(stillCleaningOrDone)
        #expect(!rec.v.contains { $0.0 == p2.id })
        #expect(rec.v.filter { $0.0 == p1.id }.map(\.1) == [.opened, .approved, .done])
        #expect(FileManager.default.fileExists(atPath: c))
        // Once the result is closed, the second proposal opens.
        await m.files.done()
        await m.review(p2)
        if case .confirming = m.files.step {} else { Issue.record("p2 did not open: \(m.files.step)") }
    }

    /// One proposal's review replaced by another's, before the press: the first is declined.
    @Test func aReviewReplacedBeforeThePressIsDeclined() async throws {
        let t = TempHome()
        let a = write(t, "Movies/a.mov", bytes: 2 * Self.mb, seed: 1), b = write(t, "Movies/b.mov", bytes: 2 * Self.mb, seed: 2)
        let p1 = proposal([f(a)]), p2 = proposal([f(b)])
        let rec = Recorded()
        let m = try app(t, chosen: ["Movies"], proposals: [p1, p2], rec: rec)
        await m.review(p1)
        await m.review(p2)
        #expect(rec.v.map { ($0.0 == p1.id ? "p1" : "p2") + ":" + $0.1.rawValue } == ["p1:opened", "p2:opened", "p1:declined"])
        #expect(m.files.proposal?.id == p2.id)
    }

    /// Review finding 8: a file under a keep entry is not listed in Files, cannot be selected, and in Duplicates it is
    /// the copy that stays and cannot be ticked.
    @Test func keptFilesAreNeverOffered() async throws {
        let t = TempHome()
        let kept = write(t, "Movies/Kept/a.mov", bytes: 2 * Self.mb, seed: 1)
        let copy = write(t, "Movies/b.mov", bytes: 2 * Self.mb, seed: 1)
        let other = write(t, "Movies/c.mov", bytes: 3 * Self.mb, seed: 2)
        let lists = PersonalListsStore.memory(try PersonalLists(keep: [t.home + "/Movies/Kept"]))
        var s = try filesServices(t, chosen: ["Movies"])
        s.personalLists = lists
        let home = t.home
        s.findDuplicates = { idx, cancel in DuplicateFinder(home: home, denyList: try? DenyList.loadBundled()).find(in: idx, cancellation: cancel) }
        let m = AppModel(services: s)
        await m.files.appear()
        let listed = m.files.rows.map { m.files.path(row: $0) }
        #expect(!listed.contains(kept) && listed.contains(copy) && listed.contains(other))
        let idx = try #require(m.files.index)
        let keptRow = try #require(idx.files.indices.first { idx.path(file: $0) == kept })
        m.files.selection = [Int32(keptRow)]
        #expect(m.files.selection.isEmpty)
        await m.files.showDuplicates()
        let d = try #require(m.files.dupes)
        let g = try #require(d.report?.groups.first)
        #expect(d.keeps(g) == kept)
        m.files.toggleDuplicate(kept)
        m.files.keepInstead(copy)
        #expect(m.files.dupes?.keeps(g) == kept && m.files.dupes?.ticked.isEmpty == true)
        m.files.toggleDuplicate(copy)
        #expect(m.files.dupes?.ticked == [copy])
        // Taken off the list, it is listed again, and nothing is ticked by it.
        try lists.save(PersonalLists())
        await m.files.listsChanged()
        #expect(m.files.rows.map { m.files.path(row: $0) }.contains(kept))
        #expect(m.files.selection.isEmpty)
    }
}
