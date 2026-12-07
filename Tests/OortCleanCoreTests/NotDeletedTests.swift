// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// A third review of the removal engine (after PR 83) found two faults. Each test here failed before its fix:
// - an item whose delete began and could not finish (a locked file inside) was tried again only by the free after its
//   clean's 7 days, and a free could not be asked to try it without freeing what is held beside it;
// - a receipt of a PR 82 build killed inside a delete was put back hollow: PR 82 deleted under the held name, and PR 83
//   read an open `freeing` over an item still under that name as "never began". Since then the writer puts a `format`
//   line into every log it opens, and a `freeing` before any such line is treated as possibly hollow (`ReceiptLog.swift`).
// The review's three probes are here too, adapted.

import Darwin
import Foundation
import Testing
@testable import OortCleanCore
import OortCleanMCP

@Suite struct NotDeletedTests {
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

    /// A log as a build of PR 82 or PR 83 left it: the same lines without any `format` line.
    func asWrittenBeforeTheFormatLine(_ dir: String) throws {
        let lines = String(decoding: contents(dir + "/" + Receipt.logFileName)!, as: UTF8.self).split(separator: "\n")
        try (lines.filter { !$0.contains(#""t":"format""#) }.joined(separator: "\n") + "\n")
            .write(toFile: dir + "/" + Receipt.logFileName, atomically: false, encoding: .utf8)
    }

    func append(_ dir: String, _ line: String) throws {
        let fh = try #require(FileHandle(forWritingAtPath: dir + "/" + Receipt.logFileName))
        fh.seekToEndOfFile(); fh.write(Data(line.utf8 + [0x0A])); try fh.close()
    }

    // MARK: finding 1, a delete that could not finish

    /// The review's probe 1: a clean that frees at once, one folder with a locked file. The delete begins, deletes the
    /// other file, fails. The receipt lists it as not deleted (never held), and `finishDeletes`, which the launch pass
    /// runs whatever the clean's date, tries it once per call: no loop, one `notDeleted` line. Unlocked, it is freed.
    @Test func aDeleteThatCouldNotFinishIsTriedAgainOncePerCall() throws {
        let s = Sandbox()
        let p = folders(s, 1)
        s.tmp.write("home/Library/Caches/com.example.q0/locked", bytes: 5, byte: 7)
        #expect(chflags(p[0] + "/locked", UInt32(UF_IMMUTABLE)) == 0)
        let rep = s.engine().runAndFree(s.plan([s.item(p[0])]))
        let dir = try #require(rep.holdingFolder)
        defer { chflags(dir + "/items/0-deleting/locked", 0); chflags(p[0] + "/locked", 0) }
        #expect(rep.items.map(\.status) == [.failed] && rep.items[0].reasons.map(\.code).contains("notDeleted"))
        var r = try Receipt.read(cleanFolder: dir)
        #expect(r.entries.isEmpty && r.freedEntries?.map(\.freeing) == [true] && RemovalEngine.hasUnfinishedDeletes(r))
        #expect(r.keepUntil.timeIntervalSinceNow > 6 * 86_400)
        #expect(exists(dir + "/items/0-deleting/locked") && !exists(dir + "/items/0-deleting/blob"))
        let before = try rawLines(dir).count
        let again = s.engine().finishDeletes(cleanFolder: dir)
        #expect(again.items.map(\.status) == [.failed] && again.items[0].reasons.map(\.code) == ["freeFailed", "notDeleted"])
        #expect(try rawLines(dir).dropFirst(before).map(\.t) == [.format, .notDeleted])
        r = try Receipt.read(cleanFolder: dir)
        #expect(r.freedEntries?.map(\.freeing) == [true] && !r.freed)
        #expect(!exists(p[0]))
        chflags(dir + "/items/0-deleting/locked", 0)
        #expect(s.engine().finishDeletes(cleanFolder: dir).items.map(\.status) == [.freed])
        r = try Receipt.read(cleanFolder: dir)
        #expect(r.freed && !RemovalEngine.hasUnfinishedDeletes(r))
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir + "/items").isEmpty)
    }

    /// A clean with a held item beside one whose delete could not finish: `finishDeletes` tries the second and leaves
    /// the first held, untouched and ready to be put back; "Free now" of the whole clean frees both.
    @Test func tryingAgainFreesNothingHeld() throws {
        let s = Sandbox()
        let p = folders(s, 2)
        s.tmp.write("home/Library/Caches/com.example.q0/locked", bytes: 5, byte: 7)
        #expect(chflags(p[0] + "/locked", UInt32(UF_IMMUTABLE)) == 0)
        let e = s.engine()
        let dir = try #require(e.run(s.plan(p.map { s.item($0) }), mode: .remove).holdingFolder)
        defer { chflags(dir + "/items/0-deleting/locked", 0) }
        let first = e.withRemovalLock { e.freeHeld(cleanFolder: dir, mode: .remove, only: ["0"]) }
        #expect(try first.get().items.map(\.status) == [.failed])
        var r = try Receipt.read(cleanFolder: dir)
        #expect(r.entries.map(\.heldName) == ["1"] && r.freedEntries?.map(\.heldName) == ["0"])
        let again = e.finishDeletes(cleanFolder: dir)
        #expect(again.items.map(\.path) == [p[0]] && again.items.map(\.status) == [.failed])
        #expect(exists(dir + "/items/1/blob"))
        chflags(dir + "/items/0-deleting/locked", 0)
        #expect(e.finishDeletes(cleanFolder: dir).items.map(\.status) == [.freed])
        r = try Receipt.read(cleanFolder: dir)
        #expect(r.entries.map(\.heldName) == ["1"] && !r.freed && !RemovalEngine.hasUnfinishedDeletes(r))
        #expect(e.putBack(cleanFolder: dir, mode: .remove).items.map(\.status) == [.putBack])
        #expect(contents(p[1] + "/blob")?.count == 11)
    }

    /// The review's probe 3: a locked plain file. Whatever step refuses it (the move or the delete), it is never freed
    /// and ends whole at its place, its extended attribute with it.
    @Test func aLockedPlainFileGoesBackWholeWithItsAttribute() throws {
        let s = Sandbox()
        let f = s.tmp.write("home/Library/Caches/com.example.file", bytes: 33, byte: 3)
        #expect(setxattr(f, "com.example.r83", "v", 1, 0, 0) == 0)
        #expect(chflags(f, UInt32(UF_IMMUTABLE)) == 0)
        defer { chflags(f, 0) }
        let rep = s.engine().runAndFree(s.plan([s.item(f, rule: "user-caches")]))
        #expect(rep.items.map(\.status) != [.freed], "\(rep.items.map(\.status)) \(rep.items.flatMap { $0.reasons.map(\.code) })")
        var v = [UInt8](repeating: 0, count: 4)
        #expect(contents(f)?.count == 33 && getxattr(f, "com.example.r83", &v, 4, 0, 0) == 1)
    }

    // MARK: finding 2, logs without a format line

    @Test func everyWriterPutsAFormatLineFirst() throws {
        let s = Sandbox()
        let p = folders(s, 1)
        let e = s.engine()
        let dir = try #require(e.run(s.plan([s.item(p[0])]), mode: .remove).holdingFolder)
        let lines = try rawLines(dir)
        #expect(lines.first?.t == .format && lines.first?.v == ReceiptLogLine.formatVersion)
        _ = e.freeNow(cleanFolder: dir, mode: .remove)
        #expect(try rawLines(dir).filter { $0.t == .format }.count == 2)
    }

    /// The review's probe 2: a PR 82 build named a delete (`freeing`), deleted part of the folder under its held name,
    /// and was killed. Its log has no format line. Never offered for put-back, never put back; recovery closes it as
    /// possibly hollow, and the next free deletes it.
    @Test func aKilledDeleteOfPR82IsNeverPutBackHollow() throws {
        let s = Sandbox()
        let p = folders(s, 2)
        s.tmp.write("home/Library/Caches/com.example.q0/second", bytes: 9, byte: 9)
        let dir = try #require(s.engine().run(s.plan(p.map { s.item($0) }), mode: .remove).holdingFolder)
        try asWrittenBeforeTheFormatLine(dir)
        try append(dir, #"{"n":"0","t":"freeing"}"#)
        #expect(unlink(dir + "/items/0/blob") == 0)
        var r = try Receipt.read(cleanFolder: dir)
        #expect(r.entries.map(\.heldName) == ["1"] && r.freedEntries?.map(\.mayBeHollow) == [true])
        #expect(s.engine().putBack(cleanFolder: dir, mode: .dryRun).items.map(\.path) == [p[1]])
        let e = s.engine()
        #expect(try #require(e.recover()) == [RemovalEngine.Recovery(cleanFolder: dir, heldName: "0", found: .notDeleted)])
        #expect(try rawLines(dir).last?.t == .hollow)
        let back = e.putBack(cleanFolder: dir, mode: .remove)
        #expect(back.items.map(\.path) == [p[1]] && back.items.map(\.status) == [.putBack])
        #expect(!exists(p[0]))
        r = try Receipt.read(cleanFolder: dir)
        #expect(r.freedEntries?.map(\.freeing) == [true] && RemovalEngine.hasUnfinishedDeletes(r))
        let free = e.finishDeletes(cleanFolder: dir)
        #expect(free.items.map(\.path) == [p[0]] && free.items.map(\.status) == [.freed])
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir + "/items").isEmpty)
        #expect(!exists(p[0]))
    }

    /// The same, the item on the keep list: never deleted, never put back; it stays, listed as not deleted, and says so.
    @Test func aPossiblyHollowItemOnTheKeepListStaysAndIsNotPutBack() throws {
        let s = Sandbox()
        let p = folders(s, 1)
        s.tmp.write("home/Library/Caches/com.example.q0/second", bytes: 9, byte: 9)
        let dir = try #require(s.engine().run(s.plan([s.item(p[0])]), mode: .remove).holdingFolder)
        try asWrittenBeforeTheFormatLine(dir)
        try append(dir, #"{"n":"0","t":"freeing"}"#)
        #expect(unlink(dir + "/items/0/second") == 0)
        let e = try keeping(s, [p[0]])
        let free = e.freeNow(cleanFolder: dir, mode: .remove)
        #expect(free.items.map(\.status) == [.skipped] && free.items[0].reasons.map(\.code) == ["keptMayBeHollow"])
        #expect(exists(dir + "/items/0/blob"))
        #expect(!e.putBack(cleanFolder: dir, mode: .remove).items.contains { $0.status == .putBack })
        #expect(!exists(p[0]))
        let r = try Receipt.read(cleanFolder: dir)
        #expect(r.entries.isEmpty && r.freedEntries?.map(\.freeing) == [true] && r.freedEntries?.map(\.mayBeHollow) == [true])
        #expect(e.finishDeletes(cleanFolder: dir).items.map { $0.reasons.map(\.code) } == [["keptMayBeHollow"]])
    }

    /// SPEC section 10: nothing on the keep list is written to the journal with its path. A kept possibly hollow item
    /// in a run that frees something beside it is written without its path and without the keep entry.
    @Test func aKeptPossiblyHollowItemLeavesNoPathInTheJournal() throws {
        let s = Sandbox()
        let p = folders(s, 2)
        s.tmp.write("home/Library/Caches/com.example.q0/second", bytes: 9, byte: 9)
        let dir = try #require(s.engine().run(s.plan(p.map { s.item($0) }), mode: .remove).holdingFolder)
        try asWrittenBeforeTheFormatLine(dir)
        try append(dir, #"{"n":"0","t":"freeing"}"#)
        #expect(unlink(dir + "/items/0/second") == 0)
        let e = s.engine(journal: s.journal(), lists: .memory(try PersonalLists(keep: [p[0]])))
        let free = e.freeNow(cleanFolder: dir, mode: .remove)
        let kept = try #require(free.items.first { $0.path == p[0] })
        #expect(kept.reasons.map(\.code) == ["keptMayBeHollow"])
        #expect(free.items.contains { $0.path == p[1] && $0.status == .freed })
        let text = s.journalText()
        #expect(text.contains("com.example.q1"), "the run is written")
        #expect(!text.contains("com.example.q0"), "neither the kept item's path nor its keep entry")
        let run = try #require(JournalReader.runs(folder: s.journalFolder, limit: 1, items: true).first)
        let line = try #require(run.items?.first { $0.reasons?.first?.code == "keptMayBeHollow" })
        #expect(line.path == nil && line.reasons?.first?.data == nil)
    }

    /// Finding (b) of PR 87: the launch pass ran `finishDeletes` on such a clean at every launch, forever, and each run
    /// wrote a journal run and receipt log lines though it changed nothing. With only kept possibly hollow items left it
    /// takes no lock and writes nothing, and still says why the item stays.
    @Test func aCleanWithOnlyAKeptPossiblyHollowItemLeavesNoTraceAtLaunch() throws {
        let s = Sandbox()
        let p = folders(s, 1)
        s.tmp.write("home/Library/Caches/com.example.q0/second", bytes: 9, byte: 9)
        let dir = try #require(s.engine().run(s.plan([s.item(p[0])]), mode: .remove).holdingFolder)
        try asWrittenBeforeTheFormatLine(dir)
        try append(dir, #"{"n":"0","t":"freeing"}"#)
        #expect(unlink(dir + "/items/0/second") == 0)
        let e = s.engine(journal: s.journal(), lists: .memory(try PersonalLists(keep: [p[0]])))
        // The first pass closes the open `freeing` above (recovery writes its line); from then on nothing changes.
        #expect(e.finishDeletes(cleanFolder: dir).items.first?.reasons.map(\.code) == ["keptMayBeHollow"])
        #expect(try rawLines(dir).contains { $0.t == .hollow })
        #expect(s.journalText().isEmpty)
        let log = try #require(contents(dir + "/" + Receipt.logFileName))
        for _ in 0..<3 {
            let rep = e.finishDeletes(cleanFolder: dir)
            #expect(rep.items.map(\.status) == [.skipped] && rep.items[0].reasons.map(\.code) == ["keptMayBeHollow"])
        }
        #expect(contents(dir + "/" + Receipt.logFileName) == log)
        #expect(s.journalText().isEmpty)
        #expect(exists(dir + "/items/0/blob"))
        // Off the keep list, the next pass deletes it, and that run is written.
        let off = s.engine(journal: s.journal())
        #expect(off.finishDeletes(cleanFolder: dir).items.map(\.status) == [.freed])
        let runs = JournalReader.runs(folder: s.journalFolder, limit: 5, items: true)
        #expect(runs.count == 1 && runs.first?.items?.map(\.outcome) == ["freed"])
    }

    /// A delete that keeps failing the same way (still locked, nothing of it deleted) is tried at every launch, and a
    /// try that changed nothing writes no journal run. Once it changes something, the run is written, with the free
    /// space read before the try.
    @Test func aTryThatChangedNothingIsNotJournaled() throws {
        let s = Sandbox()
        let p = folders(s, 1)
        s.tmp.write("home/Library/Caches/com.example.q0/locked", bytes: 5, byte: 7)
        #expect(chflags(p[0] + "/locked", UInt32(UF_IMMUTABLE)) == 0)
        let e = s.engine(journal: s.journal())
        let dir = try #require(e.runAndFree(s.plan([s.item(p[0])])).holdingFolder)
        defer { chflags(dir + "/items/0-deleting/locked", 0); chflags(p[0] + "/locked", 0) }
        func runs() -> [JournalRunSummary] { JournalReader.runs(folder: s.journalFolder, limit: 10, items: true) }
        #expect(runs().count == 1)
        for _ in 0..<2 {
            let again = e.finishDeletes(cleanFolder: dir)
            #expect(again.items.map(\.status) == [.failed] && again.items[0].reasons.map(\.code).contains("notDeleted"))
        }
        #expect(runs().count == 1)
        chflags(dir + "/items/0-deleting/locked", 0)
        #expect(e.finishDeletes(cleanFolder: dir).items.map(\.status) == [.freed])
        let last = try #require(runs().first { $0.operation == "free" })
        #expect(runs().count == 2 && last.finished && last.items?.map(\.outcome) == ["freed"])
    }

    /// PR 83's build wrote the same shape for a delete that never began (killed after `freeing`, before the rename).
    /// The two cannot be told apart, so it is treated the same way: freed, never put back. After a format line, the
    /// same shape means "never began": held and offered for put-back, as before.
    @Test func theSameShapeAfterAFormatLineIsHeld() throws {
        let s = Sandbox()
        let p = folders(s, 1)
        let dir = try #require(s.engine().run(s.plan([s.item(p[0])]), mode: .remove).holdingFolder)
        try append(dir, #"{"n":"0","t":"freeing"}"#)
        let r = try Receipt.read(cleanFolder: dir)
        #expect(r.entries.map(\.heldName) == ["0"] && r.freedEntries == nil)
        #expect(try #require(s.engine().recover()).map(\.found) == [.held])
        #expect(s.engine().putBack(cleanFolder: dir, mode: .remove).items.map(\.status) == [.putBack])
        #expect(contents(p[0] + "/blob")?.count == 10)
    }

    /// A PR 82 free whose delete failed closed it with `held`, and PR 83's recovery closed an open `freeing` with `held`:
    /// before a format line, neither says the item is whole. Possibly hollow; a later `held` from a swap is not.
    @Test func aHeldLineAfterAFreeingWithoutFormatIsNotWhole() throws {
        let s = Sandbox()
        let p = folders(s, 2)
        let dir = try #require(s.engine().run(s.plan(p.map { s.item($0) }), mode: .remove).holdingFolder)
        try asWrittenBeforeTheFormatLine(dir)
        try append(dir, #"{"n":"0","t":"freeing"}"#)
        try append(dir, #"{"n":"0","t":"held"}"#)
        let r = try Receipt.read(cleanFolder: dir)
        #expect(r.entries.map(\.heldName) == ["1"] && r.freedEntries?.map(\.mayBeHollow) == [true])
        #expect(s.engine().recover() == [])
        let free = s.engine().freeNow(cleanFolder: dir, mode: .remove)
        #expect(free.items.map(\.path) == [p[0], p[1]] && free.items.map(\.status) == [.freed, .freed])
    }

    /// Another object under the held name of a possibly hollow item (a swap): it is not what may be hollow. It is never
    /// deleted, it is marked swapped, held, and can be put back.
    @Test func anotherObjectUnderAPossiblyHollowNameIsNeverFreed() throws {
        let s = Sandbox()
        let p = folders(s, 1)
        let dir = try #require(s.engine().run(s.plan([s.item(p[0])]), mode: .remove).holdingFolder)
        try asWrittenBeforeTheFormatLine(dir)
        try append(dir, #"{"n":"0","t":"freeing"}"#)
        #expect(rename(dir + "/items/0", s.tmp.path + "/aside") == 0)
        #expect(mkdir(dir + "/items/0", 0o700) == 0)
        let y = lstatItem(dir + "/items/0")!.st_ino
        let free = s.engine().freeNow(cleanFolder: dir, mode: .remove)
        #expect(free.items.map { $0.reasons.map(\.code) } == [["notChosen"]])
        #expect(lstatItem(dir + "/items/0")?.st_ino == y)
        #expect(try Receipt.read(cleanFolder: dir).entries.map(\.swapped) == [true])
    }

    // MARK: receipts of PR 83

    /// A receipt exactly as PR 83's build wrote it (no format line): one item freed; one whose delete began and could not
    /// finish (`notDeleted`, under its second name); one named and killed under its second name; a held one. The begun
    /// ones are finished, never put back; the held one goes back.
    @Test func aReceiptWrittenByPR83IsReadRecoveredAndFreed() throws {
        let s = Sandbox()
        let p = folders(s, 4)
        let dir = s.holding + "/2026-12-07T160000Z-0a1b2c3f"
        try FileManager.default.createDirectory(atPath: dir + "/items", withIntermediateDirectories: true)
        try """
        {
          "cleanId" : "2026-12-07T160000Z-0a1b2c3f",
          "createdAt" : "2026-12-07T16:00:00Z",
          "entries" : [

          ],
          "freed" : false,
          "keepUntil" : "2026-12-14T16:00:00Z",
          "planId" : "0B0E2C7A-0000-4000-8000-000000000083",
          "schemaVersion" : 2
        }
        """.write(toFile: dir + "/" + Receipt.fileName, atomically: false, encoding: .utf8)
        let parent = lstatItem(s.caches)!
        func idJSON(_ id: ItemIdentity) -> String {
            #"{"device":\#(id.device),"inode":\#(id.inode),"mtimeNanos":\#(id.mtimeNanos),"size":\#(id.size),"type":"\#(id.type.rawValue)"}"#
        }
        var log = ""
        for (i, path) in p.enumerated() {
            let id = ItemIdentity.read(path)!
            log += #"{"entry":{"allocated":4096,"heldName":"\#(i)","identity":\#(idJSON(id)),"originalPath":"\#(path)","parentDevice":\#(parent.st_dev),"parentInode":\#(parent.st_ino),"putBack":false,"ruleId":"user-caches"},"n":"\#(i)","t":"intent"}"# + "\n"
        }
        for i in 0..<4 { #expect(rename(p[i], dir + "/items/\(i)") == 0); log += #"{"n":"\#(i)","t":"held"}"# + "\n" }
        log += #"{"n":"0","t":"freeing"}"# + "\n" + #"{"n":"1","t":"freeing"}"# + "\n" + #"{"n":"2","t":"freeing"}"# + "\n"
        for i in 0..<3 { #expect(rename(dir + "/items/\(i)", dir + "/items/\(i)-deleting") == 0) }
        try FileManager.default.removeItem(atPath: dir + "/items/0-deleting")
        log += #"{"n":"0","t":"gone"}"# + "\n"
        #expect(unlink(dir + "/items/1-deleting/blob") == 0)
        log += #"{"n":"1","t":"notDeleted"}"# + "\n"
        try log.write(toFile: dir + "/" + Receipt.logFileName, atomically: false, encoding: .utf8)

        let e = s.engine()
        let r = try e.receipt(cleanFolder: dir)
        #expect(r.entries.map(\.heldName) == ["3"] && r.freedEntries?.map(\.heldName) == ["0", "1", "2"])
        #expect(r.freedEntries?.map(\.freeing) == [nil, true, true] && r.freedEntries?.map(\.mayBeHollow) == [nil, nil, nil])
        #expect(try #require(e.recover()) == [RemovalEngine.Recovery(cleanFolder: dir, heldName: "2", found: .freed)])
        let back = e.putBack(cleanFolder: dir, mode: .remove)
        #expect(back.items.map(\.path) == [p[3]] && back.items.map(\.status) == [.putBack])
        #expect(!exists(p[1]) && !exists(p[2]))
        #expect(e.finishDeletes(cleanFolder: dir).items.map(\.path) == [p[1]])
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir + "/items").isEmpty)
    }

    /// A schema 1 receipt (no log) gets a log on its first change, and the format line starts it.
    @Test func aReceiptWithoutALogGetsTheFormatLineFirst() throws {
        let s = Sandbox()
        let p = folders(s, 1)
        let dir = try #require(s.engine().run(s.plan([s.item(p[0])]), mode: .remove).holdingFolder)
        // Fold the log into the header as a schema 1 build kept it.
        var r = try Receipt.read(cleanFolder: dir)
        r.schemaVersion = 1
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        try enc.encode(r).write(to: URL(fileURLWithPath: dir + "/" + Receipt.fileName))
        unlink(dir + "/" + Receipt.logFileName)
        #expect(s.engine().putBack(cleanFolder: dir, mode: .remove).items.map(\.status) == [.putBack])
        #expect(try rawLines(dir).map(\.t) == [.format, .backIntent, .back])
    }
}
