// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The safety review of 2026-12-05, in the core: the last-copy rule for agents' plans (finding 3), one removal at a
// time (finding 4), resource forks are contents (finding 7), the keep list when held items are freed (finding 8).
// Temporary folders only.

import Darwin
import Foundation
import Testing
@testable import OortCleanCore

@Suite struct AgentLastCopy {
    func engine(_ s: DupSandbox, lists: PersonalListsStore = .memory()) throws -> RemovalEngine {
        var e = RemovalEnvironment(allowedRoots: [s.home + "/Movies"], holdingRoot: s.holding, home: s.home,
                                   rules: try RuleLoader.loadBundled(), denyList: s.deny, liveState: FakeLiveState(), runner: FakeRunner())
        e.scope = .chosenFolders
        e.personal = lists
        return try RemovalEngine(e)
    }

    func item(_ p: String, keeps k: String? = nil) -> PlanItem {
        let st = lstatItem(p)!
        return PlanItem(ruleId: "own-files", path: p, identity: ItemIdentity(st), allocated: Int64(st.st_blocks) * 512,
                        keeps: k.map { KeptCopy(path: $0, identity: ItemIdentity(lstatItem($0)!)) })
    }

    func plan(_ s: DupSandbox, _ items: [PlanItem], proposal: String? = UUID().uuidString) -> CleanPlan {
        CleanPlan(rulesVersion: "t", denyListVersion: s.deny.listVersion, home: s.home, items: items, commands: [], proposalId: proposal)
    }

    func copies() -> (DupSandbox, String, String, String) {
        let s = DupSandbox()
        let x = s.write("Movies/x.mov", bytes: 2 * DupSandbox.mb, seed: 1)
        let y = s.write("Movies/y.mov", bytes: 2 * DupSandbox.mb, seed: 1)
        let other = s.write("Movies/other.mov", bytes: 2 * DupSandbox.mb, seed: 2)
        return (s, x, y, other)
    }

    /// Review R-M1 at the engine: both copies of a file as plain items of one agent's plan. Neither goes.
    @Test func bothCopiesInOnePlanStay() throws {
        let (s, x, y, other) = copies()
        let rep = try engine(s).run(plan(s, [item(x), item(y), item(other)]), mode: .remove)
        #expect(rep.items.filter { $0.path != other }.allSatisfy { $0.status == .skipped && $0.reasons.contains { $0.code == "agentLastCopy" } })
        #expect(rep.items.first { $0.path == other }?.status == .moved)
        #expect(exists(x) && exists(y) && !exists(other))
    }

    /// The same, split across two proposals: the copy held from the first clean protects the second.
    @Test func theOtherCopyOfAHeldOneStays() throws {
        let (s, x, y, _) = copies()
        let e = try engine(s)
        #expect(e.run(plan(s, [item(x)]), mode: .remove).items.map(\.status) == [.moved])
        let rep = e.run(plan(s, [item(y)]), mode: .remove)
        #expect(rep.items.map(\.status) == [.skipped])
        #expect(rep.items[0].reasons.map(\.code).contains("agentLastCopy"))
        #expect(exists(y))
    }

    /// A copy that names the copy that stays goes.
    @Test func aNamedCopyThatStaysLetsItGo() throws {
        let (s, x, y, _) = copies()
        let rep = try engine(s).run(plan(s, [item(y, keeps: x)]), mode: .remove)
        #expect(rep.items.map(\.status) == [.moved])
        #expect(exists(x) && !exists(y))
    }

    /// A person's own plan in Files is not held to the agent rule: removing two identical files by hand is their
    /// choice (SPEC section 5 states the limit).
    @Test func aPersonsOwnPlanIsNot() throws {
        let (s, x, y, _) = copies()
        let rep = try engine(s).run(plan(s, [item(x), item(y)], proposal: nil), mode: .remove)
        #expect(rep.items.map(\.status) == [.moved, .moved])
    }

    /// The receipt names the proposal its plan came from.
    @Test func theReceiptNamesTheProposal() throws {
        let (s, _, _, other) = copies()
        let e = try engine(s)
        let pid = UUID().uuidString
        let rep = e.run(plan(s, [item(other)], proposal: pid), mode: .remove)
        #expect(try e.receipt(cleanFolder: rep.holdingFolder!).proposalId == pid)
    }
}

@Suite struct OneRemovalAtATime {
    /// Review R-U3 at the engine: while one removal holds the lock, another run, put-back or free changes nothing.
    @Test func aSecondStartIsRefused() throws {
        let s = Sandbox()
        let a = s.tmp.write("home/Library/Caches/com.example.a/x.bin", bytes: 1000)
        let e = s.engine()
        let first = e.run(s.plan([s.item(s.caches + "/com.example.a")]), mode: .remove)
        #expect(first.items.map(\.status) == [.moved])
        let b = s.tmp.write("home/Library/Caches/com.example.b/x.bin", bytes: 1000)
        let other = s.engine()
        let inner = e.exclusively { () -> (RemovalReport, RemovalReport, RemovalReport) in
            (other.run(s.plan([s.item(s.caches + "/com.example.b")]), mode: .remove),
             other.putBack(cleanFolder: first.holdingFolder!, mode: .remove),
             other.freeNow(cleanFolder: first.holdingFolder!, mode: .remove))
        }
        let (run, back, free) = try #require(inner)
        for r in [run, back, free] {
            #expect(r.items.allSatisfy { $0.status == .skipped && $0.reasons.map(\.code) == ["anotherRemovalRuns"] })
        }
        #expect(exists(b) && !exists(a))
        // Once the lock is free, the same call works; a dry run never waits for it.
        #expect(e.exclusively { other.run(s.plan([s.item(s.caches + "/com.example.b")]), mode: .dryRun).items.map(\.status) } == [.wouldMove])
        #expect(other.run(s.plan([s.item(s.caches + "/com.example.b")]), mode: .remove).items.map(\.status) == [.moved])
    }
}

@Suite struct ResourceForks {
    func setxattrData(_ path: String, _ name: String, _ d: Data) -> Int32 {
        d.withUnsafeBytes { setxattr(path, name, $0.baseAddress, d.count, 0, 0) }
    }

    /// Review R-C1: two files with the same data, one with a resource fork, are not copies.
    @Test func aResourceForkMakesAnotherFile() {
        let s = DupSandbox()
        let a = s.write("Documents/plain.bin", bytes: 2 * DupSandbox.mb, seed: 9)
        let b = s.write("Documents/withfork.bin", bytes: 2 * DupSandbox.mb, seed: 9)
        #expect(setxattrData(b, "com.apple.ResourceFork", Data(repeating: 0x5A, count: 4096)) == 0)
        #expect(s.find(["Documents"]).groups.isEmpty)
        let ia = ItemIdentity(lstatItem(a)!), ib = ItemIdentity(lstatItem(b)!)
        #expect(DuplicateFinder.compareContents(a, ia, b, ib) == false)
        #expect(!DuplicateFinder.sameEdges(a, ia, b, ib))
    }

    /// Two different resource forks on the same data: not copies. The same fork on both: copies.
    @Test func resourceForksAreCompared() {
        let s = DupSandbox()
        let a = s.write("Documents/a.bin", bytes: 2 * DupSandbox.mb, seed: 9)
        let b = s.write("Documents/b.bin", bytes: 2 * DupSandbox.mb, seed: 9)
        #expect(setxattrData(a, "com.apple.ResourceFork", Data(repeating: 1, count: 3 * DupSandbox.mb)) == 0)
        #expect(setxattrData(b, "com.apple.ResourceFork", Data(repeating: 2, count: 3 * DupSandbox.mb)) == 0)
        #expect(s.find(["Documents"]).groups.isEmpty)
        #expect(setxattrData(b, "com.apple.ResourceFork", Data(repeating: 1, count: 3 * DupSandbox.mb)) == 0)
        #expect(s.find(["Documents"]).groups.count == 1)
    }

    /// Finder tags and the quarantine flag describe a file, not its contents: copies that differ only there are
    /// copies (SPEC section 2, Duplicates in Files).
    @Test func tagsAreNotContents() {
        let s = DupSandbox()
        s.write("Documents/a.bin", bytes: 2 * DupSandbox.mb, seed: 9)
        let b = s.write("Documents/b.bin", bytes: 2 * DupSandbox.mb, seed: 9)
        #expect(setxattrData(b, "com.apple.metadata:_kMDItemUserTags", Data("bplist00".utf8)) == 0)
        #expect(setxattrData(b, "com.apple.quarantine", Data("0081;00000000;test;".utf8)) == 0)
        #expect(s.find(["Documents"]).groups.count == 1)
    }
}

@Suite struct KeepListWhenFreeing {
    /// Review finding 8: an item held before it was put on the keep list is never freed, by hand or at expiry; it
    /// stays held, can be put back, and the report says why.
    @Test func aKeptHeldItemIsNotFreed() throws {
        let s = Sandbox()
        s.tmp.write("home/Library/Caches/com.example.a/x.bin", bytes: 1000)
        s.tmp.write("home/Library/Caches/com.example.b/x.bin", bytes: 1000)
        let lists = PersonalListsStore.memory()
        var env = s.env()
        env.personal = lists
        let e = try RemovalEngine(env)
        let rep = e.run(s.plan([s.item(s.caches + "/com.example.a"), s.item(s.caches + "/com.example.b")]), mode: .remove)
        #expect(rep.items.map(\.status) == [.moved, .moved])
        try lists.save(try PersonalLists(keep: [s.caches + "/com.example.a"]))
        let free = e.freeNow(cleanFolder: rep.holdingFolder!, mode: .remove)
        #expect(free.items.first { $0.path.hasSuffix("com.example.a") }?.reasons.map(\.code) == ["keptByYou"])
        #expect(free.items.first { $0.path.hasSuffix("com.example.b") }?.status == .freed)
        // Still held, not marked freed, and it can be put back.
        #expect(try e.receipt(cleanFolder: rep.holdingFolder!).freed == false)
        let back = e.putBack(cleanFolder: rep.holdingFolder!, mode: .remove)
        #expect(back.items.first { $0.path.hasSuffix("com.example.a") }?.status == .putBack)
        #expect(exists(s.caches + "/com.example.a/x.bin"))
    }

    @Test func unreadableListsFreeNothing() throws {
        let s = Sandbox()
        s.tmp.write("home/Library/Caches/com.example.a/x.bin", bytes: 1000)
        var env = s.env()
        env.personal = .memory()
        let rep = try RemovalEngine(env).run(s.plan([s.item(s.caches + "/com.example.a")]), mode: .remove)
        env.personal = .broken
        let free = try RemovalEngine(env).freeNow(cleanFolder: rep.holdingFolder!, mode: .remove)
        #expect(free.items.allSatisfy { $0.status != .freed })
        #expect(free.items.first?.reasons.map(\.code) == ["personalListsUnreadable"])
    }
}
