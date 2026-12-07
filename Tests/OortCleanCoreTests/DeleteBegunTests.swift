// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// A re-check of PR 82 found five faults in how a free deletes a held item. Each test here failed before its fix:
// - recovery freed an item whose delete never started, also one the person had since put on the keep list, and such an
//   untouched item was no longer offered for put-back (SPEC section 3 rules 8 and 11);
// - a held item whose device number changed (a volume renumbered after a restart) was marked swapped for good and
//   never freed;
// - a delete that could not finish (a locked file) left a half-deleted folder listed as held and put back hollow;
// - nothing checked that recovery's delete compares the object's identity;
// - the free checked the item by path and the delete read the name again without comparing.
// Since then a delete begins with a rename to the item's second name, and "begun" is read from the disk
// (`ReceiptLog.swift`). The kill test (`KillRecoveryTests`) covers the same instants with SIGKILL.

import Darwin
import Foundation
import Testing
@testable import OortCleanCore

@Suite struct DeleteBegunTests {
    func folders(_ s: Sandbox, _ n: Int) -> [String] {
        (0..<n).map { i in
            s.tmp.write("home/Library/Caches/com.example.q\(i)/blob", bytes: 10 + i, byte: UInt8(i + 1))
            return s.caches + "/com.example.q\(i)"
        }
    }

    func rawLines(_ dir: String) throws -> [ReceiptLogLine] { try Receipt.lines(contents(dir + "/" + Receipt.logFileName)!) }

    func keeping(_ s: Sandbox, _ paths: [String]) throws -> RemovalEngine {
        var env = s.env()
        env.personal = .memory(try PersonalLists(keep: paths))
        return try RemovalEngine(env)
    }

    // MARK: finding 1, a delete that never started

    /// The re-check's probe A: killed right after a free named its batch, before any delete. The person then puts one
    /// item on the keep list. Recovery keeps it held, it is offered for put-back, and the next free leaves it.
    @Test func aKillBeforeAnyDeleteLeavesItHeldAndTheKeepListWins() throws {
        let s = Sandbox()
        let p = folders(s, 2)
        let dir = try #require(s.engine().run(s.plan(p.map { s.item($0) }), mode: .remove).holdingFolder)
        let w = try ReceiptLogWriter(cleanFolder: dir)
        try w.mark(.freeing, "0"); try w.mark(.freeing, "1"); try w.sync()
        #expect(exists(dir + "/items/1/blob"))
        let r = try Receipt.read(cleanFolder: dir)
        #expect(r.entries.map(\.heldName) == ["0", "1"] && r.entries.allSatisfy { !$0.putBack } && r.freedEntries == nil)
        #expect(s.engine().putBack(cleanFolder: dir, mode: .dryRun).items.map(\.path) == p)
        let e = try keeping(s, [p[1]])
        #expect(try #require(e.recover()).map(\.found) == [.held, .held])
        #expect(exists(dir + "/items/1/blob") && exists(dir + "/items/0/blob"))
        #expect(try rawLines(dir).suffix(2).map(\.t) == [.held, .held])
        let free = e.freeNow(cleanFolder: dir, mode: .remove)
        #expect(free.items.map(\.status) == [.freed, .skipped] && free.items[1].reasons.map(\.code) == ["keptByYou"])
        #expect(exists(dir + "/items/1/blob") && !exists(dir + "/items/0"))
        #expect(e.putBack(cleanFolder: dir, mode: .remove).items.map(\.status) == [.putBack])
        #expect(contents(p[1] + "/blob")?.count == 11)
    }

    /// Killed after the rename to the second name: the delete began, so recovery finishes it whatever the lists say.
    @Test func aKillAfterTheRenameIsFinishedWhateverTheListsSay() throws {
        let s = Sandbox()
        let p = folders(s, 2)
        let dir = try #require(s.engine().run(s.plan(p.map { s.item($0) }), mode: .remove).holdingFolder)
        let w = try ReceiptLogWriter(cleanFolder: dir)
        try w.mark(.freeing, "1"); try w.sync()
        #expect(rename(dir + "/items/1", dir + "/items/1-deleting") == 0)
        let r = try Receipt.read(cleanFolder: dir)
        #expect(r.entries.map(\.heldName) == ["0"] && r.freedEntries?.map(\.freeing) == [true])
        #expect(s.engine().putBack(cleanFolder: dir, mode: .dryRun).items.map(\.path) == [p[0]])
        let e = try keeping(s, [p[1]])
        #expect(try #require(e.recover()).map(\.found) == [.freed])
        #expect(!exists(dir + "/items/1-deleting") && !exists(dir + "/items/1"))
        #expect(try rawLines(dir).last?.t == .gone)
    }

    /// A real free, step by step: the rename comes after the batch is named and before anything is deleted.
    @Test func aFreeRenamesBeforeItDeletes() throws {
        let s = Sandbox()
        let p = folders(s, 1)
        final class Seen: @unchecked Sendable { var atRename: [String] = [] }
        let seen = Seen()
        var env = s.env()
        let holding = s.holding
        env.testStep = { name in
            guard name == "free.afterRename" else { return }
            let d = (try? FileManager.default.contentsOfDirectory(atPath: holding)) ?? []
            for c in d { seen.atRename += ((try? FileManager.default.contentsOfDirectory(atPath: holding + "/" + c + "/items/0-deleting")) ?? []) }
        }
        let e = try RemovalEngine(env)
        let dir = try #require(e.run(s.plan([s.item(p[0])]), mode: .remove).holdingFolder)
        #expect(e.freeNow(cleanFolder: dir, mode: .remove).items.map(\.status) == [.freed])
        #expect(seen.atRename == ["blob"])
        #expect(try rawLines(dir).suffix(3).map(\.t) == [.freeing, .gone, .freed])
    }

    // MARK: finding 2, a renumbered device

    /// The re-check's probe B: only the device number differs (inode unchanged). The free frees it and marks nothing.
    @Test func aDeviceOnlyDifferenceIsFreedAndNotMarkedSwapped() throws {
        let s = Sandbox()
        let p = folders(s, 2)
        let e = s.engine()
        let dir = try #require(e.run(s.plan([s.item(p[0])]), mode: .remove).holdingFolder)
        var id = ItemIdentity.read(p[1])!
        id.device &+= 1
        let w = try ReceiptLogWriter(cleanFolder: dir)
        try w.intent(ReceiptEntry(ruleId: "user-caches", originalPath: p[1], parentDevice: lstatItem(s.caches)!.st_dev,
                                  parentInode: lstatItem(s.caches)!.st_ino, heldName: "1", identity: id,
                                  allocated: 4096, putBack: false))
        #expect(rename(p[1], dir + "/items/1") == 0)
        // Read before the closing line: the open intent is held, not swapped.
        #expect(try e.receipt(cleanFolder: dir).entries.first { $0.heldName == "1" }?.swapped == nil)
        try w.mark(.held, "1")
        let free = e.freeNow(cleanFolder: dir, mode: .remove)
        #expect(free.items.map(\.status) == [.freed, .freed], "\(free.items.map(\.reasons))")
        #expect(!(try rawLines(dir).contains { $0.swap == true }))
    }

    /// An open intent over a renumbered device: recovery keeps the item held, it does not move it back as a swap.
    @Test func anOpenIntentOverARenumberedDeviceIsHeld() throws {
        let s = Sandbox()
        let p = folders(s, 2)
        let e = s.engine()
        let dir = try #require(e.run(s.plan([s.item(p[0])]), mode: .remove).holdingFolder)
        var id = ItemIdentity.read(p[1])!
        id.device &+= 1
        try ReceiptLogWriter(cleanFolder: dir).intent(ReceiptEntry(ruleId: "user-caches", originalPath: p[1],
            parentDevice: lstatItem(s.caches)!.st_dev, parentInode: lstatItem(s.caches)!.st_ino, heldName: "1", identity: id,
            allocated: 4096, putBack: false))
        #expect(rename(p[1], dir + "/items/1") == 0)
        #expect(try #require(e.recover()).map(\.found) == [.held])
        #expect(exists(dir + "/items/1") && !exists(p[1]))
    }

    // MARK: finding 3, a delete that cannot finish

    /// The re-check's probe C: recovery cannot finish a delete (a locked file inside). It is never offered for
    /// put-back and never put back hollow; it reads as not deleted, and a later free finishes it.
    @Test func aDeleteRecoveryCannotFinishIsNeverPutBack() throws {
        let s = Sandbox()
        let p = folders(s, 2)
        s.tmp.write("home/Library/Caches/com.example.q1/locked", bytes: 5, byte: 7)
        let e = s.engine()
        let dir = try #require(e.run(s.plan(p.map { s.item($0) }), mode: .remove).holdingFolder)
        let second = dir + "/items/1-deleting"
        defer { chflags(second + "/locked", 0); chflags(dir + "/items/1/locked", 0); chflags(p[1] + "/locked", 0) }
        #expect(chflags(dir + "/items/1/locked", UInt32(UF_IMMUTABLE)) == 0)
        try ReceiptLogWriter(cleanFolder: dir).mark(.freeing, "1")
        #expect(rename(dir + "/items/1", second) == 0)
        #expect(unlink(second + "/blob") == 0)    // the kill landed after this file went
        #expect(try #require(e.recover()).map(\.found) == [.notDeleted])
        #expect(try rawLines(dir).last?.t == .notDeleted)
        #expect(e.recover() == [])
        let r = try e.receipt(cleanFolder: dir)
        #expect(r.entries.map(\.heldName) == ["0"] && r.freedEntries?.map(\.heldName) == ["1"] && r.freedEntries?.first?.freeing == true)
        let t = try Receipt.totals(cleanFolder: dir).totals
        #expect(t.held == 1 && t.notDeleted == 1 && t.freed == 0)
        #expect(!e.putBack(cleanFolder: dir, mode: .dryRun).items.map(\.path).contains(p[1]))
        _ = e.putBack(cleanFolder: dir, mode: .remove)
        #expect(!exists(p[1]) && exists(second + "/locked"))
        // Still locked: a free tries again and says so; unlocked: a free finishes it.
        let again = e.freeNow(cleanFolder: dir, mode: .remove)
        #expect(again.items.map(\.status) == [.failed] && again.items[0].reasons.map(\.code) == ["freeFailed", "notDeleted"])
        chflags(second + "/locked", 0)
        #expect(e.freeNow(cleanFolder: dir, mode: .remove).items.map(\.status) == [.freed])
        #expect(try !exists(second) && e.receipt(cleanFolder: dir).freed)
    }

    /// A free's own delete stops at a locked file after deleting another: the folder is not put back, not listed as
    /// held, and the clean's result says why.
    @Test func aFreeThatCannotFinishLeavesNothingHollowToPutBack() throws {
        let s = Sandbox()
        let p = folders(s, 2)
        s.tmp.write("home/Library/Caches/com.example.q1/locked", bytes: 5, byte: 7)
        #expect(chflags(p[1] + "/locked", UInt32(UF_IMMUTABLE)) == 0)
        let e = s.engine()
        let rep = e.runAndFree(s.plan(p.map { s.item($0) }))
        let dir = try #require(rep.holdingFolder)
        defer { chflags(dir + "/items/1-deleting/locked", 0) }
        #expect(rep.items.map(\.status) == [.freed, .failed])
        #expect(rep.items[1].reasons.map(\.code) == ["freeFailed", "notDeleted"])
        #expect(!exists(p[1]) && exists(dir + "/items/1-deleting/locked") && !exists(dir + "/items/1-deleting/blob"))
        let r = try e.receipt(cleanFolder: dir)
        #expect(r.entries.filter { !$0.putBack }.isEmpty && r.freedEntries?.first { $0.heldName == "1" }?.freeing == true)
        #expect(e.putBack(cleanFolder: dir, mode: .remove).items.isEmpty && !exists(p[1]))
    }

    /// A delete that fails before anything of the item is deleted leaves it whole: held again under its held name, so
    /// a clean that frees puts it back where it was, as before.
    @Test func aDeleteThatDeletedNothingIsHeldWhole() throws {
        let s = Sandbox()
        let p = folders(s, 2)
        #expect(chflags(p[1] + "/blob", UInt32(UF_IMMUTABLE)) == 0)
        defer { chflags(p[1] + "/blob", 0) }
        let rep = s.engine().runAndFree(s.plan(p.map { s.item($0) }))
        #expect(rep.items.map(\.status) == [.freed, .putBack])
        #expect(rep.items[1].reasons.map(\.code) == ["freeFailed", "notFreedPutBack"])
        #expect(contents(p[1] + "/blob")?.count == 11)
    }

    // MARK: finding 4, the identity check before recovery's delete

    /// An open delete whose second name holds another object: recovery never deletes it. It goes back under the held
    /// name, marked swapped, and no free takes it.
    @Test func anOpenDeleteOverAnotherInodeIsKept() throws {
        let s = Sandbox()
        let p = folders(s, 2)
        let e = s.engine()
        let dir = try #require(e.run(s.plan(p.map { s.item($0) }), mode: .remove).holdingFolder)
        try ReceiptLogWriter(cleanFolder: dir).mark(.freeing, "1")
        #expect(rename(dir + "/items/1", s.tmp.path + "/aside") == 0)
        #expect(mkdir(dir + "/items/1-deleting", 0o700) == 0)
        FileManager.default.createFile(atPath: dir + "/items/1-deleting/fresh", contents: Data("Y".utf8))
        let y = try #require(ItemIdentity.read(dir + "/items/1-deleting"))
        #expect(try #require(e.recover()).map(\.found) == [.heldInItsPlace])
        #expect(lstatItem(dir + "/items/1")?.st_ino == y.inode && !exists(dir + "/items/1-deleting"))
        #expect(try rawLines(dir).last == ReceiptLogLine(t: .held, n: "1", identity: y, swap: true))
        #expect(try e.receipt(cleanFolder: dir).entries.first { $0.heldName == "1" }?.swapped == true)
        let free = e.freeNow(cleanFolder: dir, mode: .remove)
        #expect(free.items.map(\.status) == [.freed, .skipped] && free.items[1].reasons == [RemovalEngine.notChosen])
        #expect(lstatItem(dir + "/items/1")?.st_ino == y.inode)
    }

    /// The same under the held name, as a build of PR 82 leaves it: not begun, held, marked swapped, never freed.
    @Test func anOpenDeleteUnderItsHeldNameOverAnotherInodeIsHeldSwapped() throws {
        let s = Sandbox()
        let p = folders(s, 2)
        let e = s.engine()
        let dir = try #require(e.run(s.plan(p.map { s.item($0) }), mode: .remove).holdingFolder)
        try ReceiptLogWriter(cleanFolder: dir).mark(.freeing, "1")
        #expect(rename(dir + "/items/1", s.tmp.path + "/aside") == 0)
        #expect(mkdir(dir + "/items/1", 0o700) == 0)
        let y = try #require(ItemIdentity.read(dir + "/items/1"))
        #expect(try #require(e.recover()).map(\.found) == [.held])
        #expect(try rawLines(dir).last == ReceiptLogLine(t: .held, n: "1", identity: y, swap: true))
        let free = e.freeNow(cleanFolder: dir, mode: .remove)
        #expect(free.items.map(\.status) == [.freed, .skipped])
        #expect(lstatItem(dir + "/items/1")?.st_ino == y.inode)
    }

    // MARK: finding 5, check and delete on the same object

    /// Another object takes the second name between the rename and the delete. The delete compares the object it
    /// opens with the inode the entry records, deletes nothing of it, and it is held, marked swapped.
    @Test func theDeleteComparesTheObjectItOpens() throws {
        let s = Sandbox()
        let p = folders(s, 1)
        final class Box: @unchecked Sendable { var y: UInt64 = 0 }
        let box = Box()
        var env = s.env()
        let holding = s.holding, aside = s.tmp.path + "/aside"
        env.testStep = { name in
            guard name == "free.afterRename" else { return }
            for c in (try? FileManager.default.contentsOfDirectory(atPath: holding)) ?? [] {
                let second = holding + "/" + c + "/items/0-deleting"
                guard rename(second, aside) == 0 else { continue }
                mkdir(second, 0o700)
                FileManager.default.createFile(atPath: second + "/fresh", contents: Data("Y".utf8))
                box.y = lstatItem(second)!.st_ino
            }
        }
        let e = try RemovalEngine(env)
        let dir = try #require(e.run(s.plan([s.item(p[0])]), mode: .remove).holdingFolder)
        let free = e.freeNow(cleanFolder: dir, mode: .remove)
        #expect(free.items.map(\.status) == [.skipped] && free.items[0].reasons == [RemovalEngine.notChosen])
        #expect(lstatItem(dir + "/items/0")?.st_ino == box.y && exists(dir + "/items/0/fresh"))
        #expect(exists(aside + "/blob"))
        #expect(try e.receipt(cleanFolder: dir).entries.first?.swapped == true)
    }

    // MARK: receipts of PR 82

    /// A receipt exactly as PR 82's build wrote it: a plain held item; one freed (`gone`); an open `freeing` over an
    /// item still under its held name; one PR 82 marked swapped when only its device number differed; a real swap; and
    /// a delete that failed, closed with `held`. PR 82 deleted under the held name, so the open `freeing` and the failed
    /// delete may be hollow: never put back, freed by the next free (since 2026-12-07, `ReceiptLog.swift`). The others
    /// are read, recovered, put back and freed as before.
    @Test func aReceiptWrittenByPR82IsReadRecoveredAndFreed() throws {
        let s = Sandbox()
        let p = folders(s, 6)
        let dir = s.holding + "/2026-12-07T150000Z-0a1b2c3e"
        try FileManager.default.createDirectory(atPath: dir + "/items", withIntermediateDirectories: true)
        let header = """
        {
          "cleanId" : "2026-12-07T150000Z-0a1b2c3e",
          "createdAt" : "2026-12-07T15:00:00Z",
          "entries" : [

          ],
          "freed" : false,
          "keepUntil" : "2026-12-14T15:00:00Z",
          "planId" : "0B0E2C7A-0000-4000-8000-000000000082",
          "schemaVersion" : 2
        }
        """
        try header.write(toFile: dir + "/" + Receipt.fileName, atomically: false, encoding: .utf8)
        let parent = lstatItem(s.caches)!
        func idJSON(_ id: ItemIdentity) -> String {
            #"{"device":\#(id.device),"inode":\#(id.inode),"mtimeNanos":\#(id.mtimeNanos),"size":\#(id.size),"type":"\#(id.type.rawValue)"}"#
        }
        var log = ""
        var ids: [ItemIdentity] = []
        for (i, path) in p.enumerated() {
            var id = ItemIdentity.read(path)!
            ids.append(id)
            if i == 3 { id.device &+= 1 }    // recorded before a restart renumbered the volume
            log += #"{"entry":{"allocated":4096,"heldName":"\#(i)","identity":\#(idJSON(id)),"originalPath":"\#(path)","parentDevice":\#(parent.st_dev),"parentInode":\#(parent.st_ino),"putBack":false,"ruleId":"user-caches"},"n":"\#(i)","t":"intent"}"# + "\n"
        }
        for i in 0..<6 { #expect(rename(p[i], dir + "/items/\(i)") == 0); log += #"{"n":"\#(i)","t":"held"}"# + "\n" }
        // 1 freed; 2 named and killed before its delete; 5 a delete that failed (PR 82 wrote `held`).
        log += #"{"n":"1","t":"freeing"}"# + "\n" + #"{"n":"2","t":"freeing"}"# + "\n" + #"{"n":"5","t":"freeing"}"# + "\n"
        try FileManager.default.removeItem(atPath: dir + "/items/1")
        log += #"{"n":"1","t":"gone"}"# + "\n" + #"{"n":"5","t":"held"}"# + "\n"
        // 3: PR 82's free compared the stored device and marked it swapped with its identity as read then.
        log += #"{"identity":\#(idJSON(ItemIdentity.read(dir + "/items/3")!)),"n":"3","swap":true,"t":"held"}"# + "\n"
        // 4: a real swap, another object under its held name.
        #expect(rename(dir + "/items/4", s.tmp.path + "/aside") == 0)
        #expect(mkdir(dir + "/items/4", 0o700) == 0)
        let y = ItemIdentity.read(dir + "/items/4")!
        log += #"{"identity":\#(idJSON(y)),"n":"4","swap":true,"t":"held"}"# + "\n"
        try log.write(toFile: dir + "/" + Receipt.logFileName, atomically: false, encoding: .utf8)

        let e = s.engine()
        let r = try e.receipt(cleanFolder: dir)
        #expect(r.entries.map(\.heldName) == ["0", "3", "4"] && r.entries.allSatisfy { !$0.putBack })
        #expect(r.entries.map(\.swapped) == [nil, nil, true] && r.freedEntries?.map(\.heldName) == ["1", "2", "5"])
        #expect(r.freedEntries?.map(\.freeing) == [nil, true, true] && r.freedEntries?.map(\.mayBeHollow) == [nil, true, true])
        #expect(try #require(e.recover()) == [RemovalEngine.Recovery(cleanFolder: dir, heldName: "2", found: .notDeleted)])
        #expect(try rawLines(dir).last?.t == .hollow)
        #expect(!e.putBack(cleanFolder: dir, only: ["2", "5"], mode: .remove).items.contains { $0.status == .putBack })
        #expect(!exists(p[2]) && !exists(p[5]))
        let free = e.freeNow(cleanFolder: dir, mode: .remove)
        #expect(free.items.map(\.path) == [p[2], p[5], p[0], p[3], p[4]] && free.items.map(\.status) == [.freed, .freed, .freed, .freed, .skipped])
        #expect(lstatItem(dir + "/items/4")?.st_ino == y.inode)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir + "/items") == ["4"])
    }
}
