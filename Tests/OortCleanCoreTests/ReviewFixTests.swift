// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The safety review of 2026-12-05, in the core: one removal at a time (finding 4), resource forks are contents (finding 7), the keep list when held items are freed (finding 8).
// Temporary folders only.

import Darwin
import Foundation
import Testing
@testable import OortCleanCore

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
