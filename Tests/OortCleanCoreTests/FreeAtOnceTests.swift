// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// A clean frees the space (the owner, 2026-12-05; SPEC section 3, rule 8): `RemovalEngine.runAndFree` moves and
// checks each item as `run` does, deletes it, puts back what could not be deleted, and leaves nothing held. Every
// check of `run` still applies. Temporary folders only.

import Darwin
import Foundation
import Testing
@testable import OortCleanCore

@Suite struct FreeAtOnce {
    @Test func aCleanFreesAndLeavesTheHoldingFolderEmpty() throws {
        let s = Sandbox()
        let a = s.tmp.write("home/Library/Caches/com.example.a/x.bin", bytes: 200_000)
        let b = s.tmp.write("home/Library/Caches/com.example.b/y.bin", bytes: 100_000)
        let e = s.engine()
        let rep = e.runAndFree(s.plan([s.item(s.caches + "/com.example.a"), s.item(s.caches + "/com.example.b")]))
        #expect(rep.items.map(\.status) == [.freed, .freed])
        #expect(rep.items.allSatisfy { $0.reasons.isEmpty })
        #expect(!exists(a) && !exists(b))
        #expect(rep.holdingFolder == nil && rep.receiptPath == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: s.holding).isEmpty)
        #expect(e.cleanFolders().isEmpty)
        #expect(rep.availableBefore != nil && rep.availableAfter != nil)
    }

    /// A step that fails midway: one item cannot be deleted (a file inside it is locked). It is put back where it
    /// was, whole as far as the delete did not reach, the other item is freed, and nothing stays held.
    @Test func aFailureMidwayPutsBackWhatWasNotFreed() throws {
        let s = Sandbox()
        let a = s.tmp.write("home/Library/Caches/com.example.a/x.bin", bytes: 200_000)
        let locked = s.tmp.write("home/Library/Caches/com.example.b/locked.bin", bytes: 100_000)
        #expect(chflags(locked, UInt32(UF_IMMUTABLE)) == 0)
        defer {
            // The locked file may be back in place or still held; unlock it wherever it is, so the folder can go.
            chflags(locked, 0)
            if let en = FileManager.default.enumerator(atPath: s.holding) {
                while let rel = en.nextObject() as? String { chflags(s.holding + "/" + rel, 0) }
            }
        }
        let e = s.engine()
        let rep = e.runAndFree(s.plan([s.item(s.caches + "/com.example.a"), s.item(s.caches + "/com.example.b")]))
        #expect(rep.items[0].status == .freed)
        #expect(rep.items[1].status == .putBack)
        #expect(reasons(rep, 1).contains("freeFailed") && reasons(rep, 1).contains("notFreedPutBack"))
        #expect(!exists(a))
        #expect(exists(locked))
        // Nothing stays held, so the clean left no folder behind.
        #expect(e.cleanFolders().isEmpty)
    }

    /// Every check of a clean still applies: an item that changed after the scan is not removed and stays in place.
    @Test func aChangedItemIsNotRemoved() throws {
        let s = Sandbox()
        let a = s.tmp.write("home/Library/Caches/com.example.a/x.bin", bytes: 1000)
        var changed = s.item(s.caches + "/com.example.a")
        changed.identity.mtimeNanos -= 1_000_000_000
        let rep = s.engine().runAndFree(s.plan([changed]))
        #expect(rep.items.map(\.status) == [.skipped])
        #expect(exists(a))
        #expect(try FileManager.default.contentsOfDirectory(atPath: s.holding).isEmpty)
    }

    /// One removal at a time: while another clean holds the lock, a clean that frees moves nothing.
    @Test func itWaitsForNoOneAndChangesNothingWhileAnotherRuns() throws {
        let s = Sandbox()
        let a = s.tmp.write("home/Library/Caches/com.example.a/x.bin", bytes: 1000)
        let e = s.engine(), other = s.engine()
        let inner = e.exclusively { other.runAndFree(s.plan([s.item(s.caches + "/com.example.a")])) }
        let r = try #require(inner)
        #expect(r.items.allSatisfy { $0.status == .skipped && $0.reasons.map(\.code) == ["anotherRemovalRuns"] })
        #expect(exists(a))
    }

    /// The keep list holds for a clean that frees: a kept item is refused before it moves.
    @Test func aKeptItemIsNeverFreed() throws {
        let s = Sandbox()
        let a = s.tmp.write("home/Library/Caches/com.example.a/x.bin", bytes: 1000)
        var env = s.env()
        env.personal = .memory(try PersonalLists(keep: [s.caches + "/com.example.a"]))
        let rep = try RemovalEngine(env).runAndFree(s.plan([s.item(s.caches + "/com.example.a")]))
        #expect(rep.items.map(\.status) == [.skipped])
        #expect(reasons(rep).contains("keptByYou"))
        #expect(exists(a))
    }
}
