// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// A hostile review of the receipt's log (PR 78) found six faults. Each test here failed before its fix:
// - an object swapped in during a move, held in its place, was freed by a later free (SPEC section 3 rule 7);
// - a kill inside a delete left a hollow folder offered for put-back;
// - a stretch of NUL bytes in the middle of a log, as a power loss can leave, made the whole receipt unreadable;
// - a held name read from the log was used as a path component without a check.
// The MCP's bound is tested in `MCPTests`, the kill test in `KillRecoveryTests`.

import Darwin
import Foundation
import Testing
@testable import OortCleanCore

@Suite struct ReceiptReviewTests {
    final class Box: @unchecked Sendable { var n = 0; var y: UInt64 = 0; var swapAt = 2; var takePlace = true }

    func folders(_ s: Sandbox, _ n: Int, prefix: String = "r") -> [String] {
        (0..<n).map { i in
            s.tmp.write("home/Library/Caches/com.example.\(prefix)\(i)/blob", bytes: 10 + i, byte: UInt8(i + 1))
            return s.caches + "/com.example.\(prefix)\(i)"
        }
    }

    /// An engine whose hook swaps the `box.swapAt`th item for a new object Y after its intent is written, and puts a
    /// third object Z at its place right after the rename (when `takePlace`), so Y cannot go back.
    func swappingEnv(_ s: Sandbox, _ box: Box, paths: [String], journal: CleanJournal? = nil) -> RemovalEnvironment {
        var env = s.env()
        env.journal = journal
        let aside = s.tmp.path + "/aside"
        env.testStep = { name in
            if name == "afterIntent" { box.n += 1 }
            guard box.n == box.swapAt else { return }
            let p = paths[box.swapAt - 1]
            if name == "afterIntent" {
                rename(p, aside); mkdir(p, 0o700)
                FileManager.default.createFile(atPath: p + "/fresh", contents: Data("Y".utf8))
                box.y = lstatItem(p)!.st_ino
            } else if name == "afterRename", box.takePlace {
                mkdir(p, 0o700)
                FileManager.default.createFile(atPath: p + "/taken", contents: Data("Z".utf8))
            }
        }
        return env
    }

    func rawLines(_ dir: String) throws -> [ReceiptLogLine] { try Receipt.lines(contents(dir + "/" + Receipt.logFileName)!) }

    // MARK: finding 1, the swapped object

    @Test func aSwappedObjectHeldInItsPlaceIsNeverFreedOnlyPutBack() throws {
        let s = Sandbox()
        let p = folders(s, 2)
        let box = Box()
        let journal = CleanJournal(folder: s.tmp.path + "/journal", info: JournalInfo(app: "t", version: "0", build: "t"))
        let e = try RemovalEngine(swappingEnv(s, box, paths: p, journal: journal))
        let rep = e.run(s.plan(p.map { s.item($0) }), mode: .remove)
        #expect(rep.items.map(\.status) == [.moved, .failed])
        let dir = try #require(rep.holdingFolder)
        // Durable: the held line of Y carries the mark, and every reader sees it.
        #expect(try rawLines(dir).last == ReceiptLogLine(t: .held, n: "1", identity: ItemIdentity.read(dir + "/items/1"), swap: true))
        let r = try e.receipt(cleanFolder: dir)
        #expect(r.entries.map(\.heldName) == ["0", "1"] && r.entries[1].identity.inode == box.y && r.entries[1].swapped == true)

        // "Free now" frees the rest of the clean and leaves Y.
        let free = s.engine().freeNow(cleanFolder: dir, mode: .remove)
        #expect(free.items.map(\.status) == [.freed, .skipped])
        #expect(free.items[1].reasons == [RemovalEngine.notChosen])
        #expect(lstatItem(dir + "/items/1")?.st_ino == box.y, "the swapped-in object was freed")
        #expect(!exists(dir + "/items/0"))
        let after = try e.receipt(cleanFolder: dir)
        #expect(!after.freed && after.entries.filter { !$0.putBack }.map(\.heldName) == ["1"] && after.freedEntries?.map(\.heldName) == ["0"])

        // A free with its whole journal, as the 7-day free at launch runs it: still never freed.
        var env = s.env()
        env.journal = journal
        let again = try RemovalEngine(env).freeNow(cleanFolder: dir, mode: .remove)
        #expect(again.items.map(\.status) == [.skipped] && lstatItem(dir + "/items/1")?.st_ino == box.y)
        // The journal says held for it, never freed.
        var outcomes: [String] = []
        for f in JournalReader.files(folder: s.tmp.path + "/journal") {
            var path: [String: String] = [:]
            for line in try String(contentsOfFile: f, encoding: .utf8).split(separator: "\n") {
                guard let o = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], o["type"] as? String == "item",
                      let run = o["run"] as? String, let i = o["i"] as? Int else { continue }
                if let x = o["path"] as? String { path[run + "\(i)"] = x }
                if path[run + "\(i)"] == p[1], let out = o["outcome"] as? String { outcomes.append(out) }
            }
        }
        #expect(!outcomes.isEmpty && !outcomes.contains("freed") && outcomes.allSatisfy { $0 == "held" }, "\(outcomes)")

        // Its place is taken: a put-back refuses and says so. Once the place is free, it goes back.
        let refused = e.putBack(cleanFolder: dir, mode: .remove)
        #expect(refused.items.map(\.status) == [.skipped] && reasons(refused).contains("destinationExists"))
        try FileManager.default.removeItem(atPath: p[1])
        #expect(e.putBack(cleanFolder: dir, mode: .remove).items.map(\.status) == [.putBack])
        #expect(lstatItem(p[1])?.st_ino == box.y)
    }

    @Test func aCleanThatFreesLeavesTheSwappedObjectHeld() throws {
        let s = Sandbox()
        let p = folders(s, 3)
        let box = Box()
        let e = try RemovalEngine(swappingEnv(s, box, paths: p))
        let rep = e.runAndFree(s.plan(p.map { s.item($0) }))
        #expect(rep.items.map(\.status) == [.freed, .failed, .freed])
        let dir = try #require(rep.holdingFolder)
        #expect(lstatItem(dir + "/items/1")?.st_ino == box.y)
        #expect(s.engine().freeNow(cleanFolder: dir, mode: .remove).items.map(\.status) == [.skipped])
        #expect(lstatItem(dir + "/items/1")?.st_ino == box.y)
    }

    /// Before any recovery writes it down: an open intent whose held name holds another inode reads as swapped, so a
    /// free that could not run recovery still leaves it.
    @Test func anOpenIntentOverAnotherInodeReadsAsSwapped() throws {
        let s = Sandbox()
        let p = folders(s, 2)
        let e = s.engine()
        let dir = try #require(e.run(s.plan([s.item(p[0])]), mode: .remove).holdingFolder)
        let x = lstatItem(p[1])!
        try ReceiptLogWriter(cleanFolder: dir).intent(ReceiptEntry(ruleId: "user-caches", originalPath: p[1], parentDevice: lstatItem(s.caches)!.st_dev,
                                                                   parentInode: lstatItem(s.caches)!.st_ino, heldName: "1", identity: ItemIdentity(x),
                                                                   allocated: 4096, putBack: false))
        #expect(rename(p[1], s.tmp.path + "/aside") == 0)
        s.tmp.write("home/Library/Caches/com.example.r1/other", bytes: 7, byte: 9)
        let y = lstatItem(p[1])!.st_ino
        #expect(rename(p[1], dir + "/items/1") == 0)
        s.tmp.write("home/Library/Caches/com.example.r1/newer", bytes: 3, byte: 2)
        let r = try e.receipt(cleanFolder: dir)
        #expect(r.entries.map(\.heldName) == ["0", "1"] && r.entries[1].swapped == true && r.entries[1].identity.inode == y)
        // The free itself, without the recovery a locked free runs first.
        #expect(e.freeHeld(cleanFolder: dir, mode: .remove).items.map(\.status) == [.freed, .skipped])
        #expect(lstatItem(dir + "/items/1")?.st_ino == y)
        // Recovery writes it down the same way.
        #expect(e.recover() == [RemovalEngine.Recovery(cleanFolder: dir, heldName: "1", found: .heldInItsPlace)])
        #expect(try rawLines(dir).contains(ReceiptLogLine(t: .held, n: "1", identity: ItemIdentity.read(dir + "/items/1"), swap: true)))
    }

    /// A free deletes only the object its entry records: a held line that lost its swap mark (a power loss, then a
    /// failed put-back wrote `held` again) cannot lead to a free of the swapped object.
    @Test func aFreeDeletesOnlyTheInodeItsEntryRecords() throws {
        let s = Sandbox()
        let p = folders(s, 2)
        let e = s.engine()
        let dir = try #require(e.run(s.plan([s.item(p[0])]), mode: .remove).holdingFolder)
        let w = try ReceiptLogWriter(cleanFolder: dir)
        try w.intent(ReceiptEntry(ruleId: "user-caches", originalPath: p[1], parentDevice: lstatItem(s.caches)!.st_dev,
                                  parentInode: lstatItem(s.caches)!.st_ino, heldName: "1", identity: ItemIdentity.read(p[1])!,
                                  allocated: 4096, putBack: false))
        #expect(rename(p[1], s.tmp.path + "/aside") == 0)
        s.tmp.write("home/Library/Caches/com.example.r1/other", bytes: 7, byte: 9)
        let y = lstatItem(p[1])!.st_ino
        #expect(rename(p[1], dir + "/items/1") == 0)
        try w.mark(.held, "1")
        #expect(try e.receipt(cleanFolder: dir).entries[1].swapped == nil)
        let free = e.freeNow(cleanFolder: dir, mode: .remove)
        #expect(free.items.map(\.status) == [.freed, .skipped] && free.items[1].reasons == [RemovalEngine.notChosen])
        #expect(lstatItem(dir + "/items/1")?.st_ino == y)
        #expect(try e.receipt(cleanFolder: dir).entries.first { $0.heldName == "1" }?.swapped == true)
    }

    // MARK: finding 3, a kill inside a delete

    @Test func aFreeNamesEachDeleteFirstAndClosesIt() throws {
        let s = Sandbox()
        let p = folders(s, 3)
        let e = s.engine()
        let dir = try #require(e.run(s.plan(p.map { s.item($0) }), mode: .remove).holdingFolder)
        let before = try rawLines(dir).count
        #expect(e.freeNow(cleanFolder: dir, mode: .remove).items.map(\.status) == [.freed, .freed, .freed])
        let kinds = try rawLines(dir).dropFirst(before).filter { $0.t != .format }.map { "\($0.t.rawValue) \($0.n ?? "")" }
        #expect(kinds == ["freeing 0", "freeing 1", "freeing 2", "gone 0", "gone 1", "gone 2", "freed "])
        let r = try e.receipt(cleanFolder: dir)
        #expect(r.freed && r.entries.isEmpty && r.freedEntries?.map(\.heldName) == ["0", "1", "2"])
    }

    /// Killed inside a delete: the folder is under its second name, its contents are gone. It is never offered for
    /// put-back, and recovery finishes it. (Since 2026-12-07 a delete begins with the rename to the second name.)
    @Test func aKillInsideADeleteIsFinishedByRecovery() throws {
        let s = Sandbox()
        let p = folders(s, 3)
        let e = s.engine()
        let dir = try #require(e.run(s.plan(p.map { s.item($0) }), mode: .remove).holdingFolder)
        let w = try ReceiptLogWriter(cleanFolder: dir)
        try w.mark(.freeing, "1"); try w.mark(.freeing, "2")
        #expect(rename(dir + "/items/1", dir + "/items/1-deleting") == 0)
        #expect(unlink(dir + "/items/1-deleting/blob") == 0)
        try FileManager.default.removeItem(atPath: dir + "/items/2")
        let r = try e.receipt(cleanFolder: dir)
        #expect(r.entries.map(\.heldName) == ["0"])
        #expect(r.freedEntries?.map(\.heldName) == ["1", "2"] && r.freedEntries?.map(\.freeing) == [true, nil])
        #expect(e.putBack(cleanFolder: dir, mode: .dryRun).items.map(\.path) == [p[0]])
        #expect(try #require(e.recover()).sorted { $0.heldName < $1.heldName }
                == [RemovalEngine.Recovery(cleanFolder: dir, heldName: "1", found: .freed),
                    RemovalEngine.Recovery(cleanFolder: dir, heldName: "2", found: .freed)])
        #expect(!exists(dir + "/items/1") && !exists(dir + "/items/1-deleting") && !exists(p[1]))
        #expect(try rawLines(dir).suffix(2).map(\.t) == [.gone, .gone])
        #expect(e.recover() == [])
        #expect(e.putBack(cleanFolder: dir, mode: .remove).items.map(\.status) == [.putBack])
        #expect(exists(p[0]))
    }

    /// The same, finished by the next free when recovery did not run.
    @Test func aKillInsideADeleteIsFinishedByTheNextFree() throws {
        let s = Sandbox()
        let p = folders(s, 2)
        let e = s.engine()
        let dir = try #require(e.run(s.plan(p.map { s.item($0) }), mode: .remove).holdingFolder)
        try ReceiptLogWriter(cleanFolder: dir).mark(.freeing, "0")
        #expect(rename(dir + "/items/0", dir + "/items/0-deleting") == 0)
        #expect(unlink(dir + "/items/0-deleting/blob") == 0)
        let free = e.freeHeld(cleanFolder: dir, mode: .remove)
        #expect(free.items.map(\.path) == [p[0], p[1]] && free.items.allSatisfy { $0.status == .freed })
        let r = try e.receipt(cleanFolder: dir)
        #expect(r.freed && r.entries.isEmpty)
    }

    // MARK: finding 4, NUL bytes from a power loss

    /// The reviewer's case: one line and its newline read back as NUL bytes.
    @Test func aHoleOfZerosMidLogIsSkipped() throws {
        let s = Sandbox()
        let p = folders(s, 3, prefix: "z")
        let e = s.engine()
        let dir = try #require(e.run(s.plan(p.map { s.item($0) }), mode: .remove).holdingFolder)
        let log = dir + "/" + Receipt.logFileName
        var d = contents(log)!
        let text = String(decoding: d, as: UTF8.self)
        let r = try #require(text.range(of: #"{"n":"0","t":"held"}"#))
        let a = text.utf8.distance(from: text.startIndex, to: r.lowerBound)
        let b = text.utf8.distance(from: text.startIndex, to: r.upperBound) + 1
        d.replaceSubrange(a..<b, with: Data(repeating: 0, count: b - a))
        try d.write(to: URL(fileURLWithPath: log))
        let back = e.putBack(cleanFolder: dir, mode: .remove)
        #expect(back.items.filter { $0.status == .putBack }.count == 3, "a hole in unsynced lines strands the clean")
    }

    /// A stretch of NULs from the middle of one line to the middle of the next, as a lost block leaves it.
    @Test func aHoleAcrossTwoLinesIsSkipped() throws {
        let s = Sandbox()
        let p = folders(s, 3, prefix: "z")
        let e = s.engine()
        let dir = try #require(e.run(s.plan(p.map { s.item($0) }), mode: .remove).holdingFolder)
        let log = dir + "/" + Receipt.logFileName
        var d = contents(log)!
        let nls = d.indices.filter { d[$0] == 0x0A }
        // After the format line and three intents, lines 5 and 6 are `held 0` and `held 1`: zero from inside the first
        // to inside the second.
        d.replaceSubrange((nls[3] + 5)..<(nls[5] - 5), with: Data(repeating: 0, count: nls[5] - nls[3] - 10))
        try d.write(to: URL(fileURLWithPath: log))
        #expect(try e.receipt(cleanFolder: dir).entries.map(\.putBack) == [false, false, false])
        #expect(e.freeNow(cleanFolder: dir, mode: .remove).items.map(\.status) == [.freed, .freed, .freed])
    }

    /// The swap mark itself lost in a hole: the open intent over another inode still reads as swapped.
    @Test func aHoleOverTheSwapLineStillLeavesTheSwappedObject() throws {
        let s = Sandbox()
        let p = folders(s, 2)
        let box = Box()
        let e = try RemovalEngine(swappingEnv(s, box, paths: p))
        let dir = try #require(e.run(s.plan(p.map { s.item($0) }), mode: .remove).holdingFolder)
        let log = dir + "/" + Receipt.logFileName
        var d = contents(log)!
        let nls = d.indices.filter { d[$0] == 0x0A }
        let start = nls[nls.count - 2] + 1
        d.replaceSubrange(start..<d.count, with: Data(repeating: 0, count: d.count - start))
        try d.write(to: URL(fileURLWithPath: log))
        #expect(try e.receipt(cleanFolder: dir).entries[1].swapped == true)
        #expect(s.engine().freeNow(cleanFolder: dir, mode: .remove).items.map(\.status) == [.freed, .skipped])
        #expect(lstatItem(dir + "/items/1")?.st_ino == box.y)
    }

    /// A line after a hole that names an item no remaining line introduced: that is not what a power loss leaves (the
    /// intent was synced), so the receipt is unreadable and nothing is freed.
    @Test func aHoleOverAnIntentWithALaterLineFreesNothing() throws {
        let s = Sandbox()
        let p = folders(s, 2)
        let e = s.engine()
        let dir = try #require(e.run(s.plan(p.map { s.item($0) }), mode: .remove).holdingFolder)
        let log = dir + "/" + Receipt.logFileName
        var d = contents(log)!
        // The first intent, after the format line.
        let nls = d.indices.filter { d[$0] == 0x0A }
        d.replaceSubrange((nls[0] + 1)..<nls[1], with: Data(repeating: 0, count: nls[1] - nls[0] - 1))
        try d.write(to: URL(fileURLWithPath: log))
        #expect(throws: (any Error).self) { try e.receipt(cleanFolder: dir) }
        #expect(e.freeNow(cleanFolder: dir, mode: .remove).items.map { $0.reasons.map(\.code) } == [["noReceipt"]])
        #expect(exists(dir + "/items/0") && exists(dir + "/items/1"))
    }

    /// Every way a hole can cover the lines of a clean with a held swap and a put-back: from the start of each line to
    /// its newline, with its newline, from inside it to inside the next, and from it to the end. For each, read
    /// before and after recovery, then ask a free what it would delete. Never an item the receipt does not list
    /// unless the hole covered a synced line, and then a free refuses the clean. Never a free of the swapped object or
    /// of anything but a chosen item still in its held place.
    @Test func noHoleCausesAnUnlistedItemOrAWrongFree() throws {
        let s = Sandbox()
        let p = folders(s, 4)
        let inode = Dictionary(uniqueKeysWithValues: p.map { ($0, lstatItem($0)!.st_ino) })
        let box = Box()
        box.swapAt = 3
        let e = try RemovalEngine(swappingEnv(s, box, paths: p))
        let dir = try #require(e.run(s.plan(p.map { s.item($0) }), mode: .remove).holdingFolder)
        #expect(e.putBack(cleanFolder: dir, only: ["1"], mode: .remove).items.map(\.status) == [.putBack])
        let log = dir + "/" + Receipt.logFileName
        let original = contents(log)!
        let lines = try Receipt.lines(original)
        #expect(lines.map(\.t) == [.format, .intent, .intent, .intent, .intent, .held, .held, .held, .held, .format, .backIntent, .back])
        var starts = [0]
        for (i, b) in original.enumerated() where b == 0x0A { starts.append(i + 1) }
        var readable = 0, unreadable = 0, failClosed = 0
        for i in 0..<lines.count {
            let end = starts[i + 1] - 1
            var holes: [Range<Int>] = [starts[i]..<end, starts[i]..<(end + 1), starts[i]..<original.count]
            if i + 1 < lines.count { holes.append((starts[i] + 3)..<(starts[i + 1] + 3)) }
            for hole in holes {
                for recover in [false, true] {
                    var d = original
                    d.replaceSubrange(hole, with: Data(repeating: 0, count: hole.count))
                    try d.write(to: URL(fileURLWithPath: log))
                    if recover { _ = e.recover() }
                    guard let r = try? e.receipt(cleanFolder: dir) else { unreadable += 1; continue }
                    readable += 1
                    let present = Set(try FileManager.default.contentsOfDirectory(atPath: dir + "/items"))
                    let listed = Set(r.entries.filter { !$0.putBack }.map(\.heldName) + (r.freedEntries ?? []).filter { $0.freeing == true }.map { Receipt.deletingName($0.heldName) })
                    let would = e.freeHeld(cleanFolder: dir, mode: .dryRun)
                    if !present.isSubset(of: listed) {
                        // Only a lost intent (a synced line) can leave an item unlisted; then nothing is freed.
                        let covered = (0..<lines.count).filter { starts[$0] < hole.upperBound && starts[$0 + 1] - 1 > hole.lowerBound }
                        #expect(covered.contains { lines[$0].t == .intent }, "unlisted \(present.subtracting(listed)) with hole \(hole) at line \(i)")
                        #expect(would.items.map { $0.reasons.map(\.code) } == [["unknownHeldItem"]])
                        failClosed += 1
                        continue
                    }
                    for o in would.items where o.status == .wouldFree {
                        #expect(o.path != p[2], "the swapped object would be freed, hole \(hole) at line \(i)")
                        let name = try #require(r.entries.first { $0.originalPath == o.path && !$0.putBack }?.heldName)
                        #expect(lstatItem(dir + "/items/" + name)?.st_ino == inode[o.path], "a free of another object, hole \(hole) at line \(i)")
                    }
                }
            }
        }
        try original.write(to: URL(fileURLWithPath: log))
        #expect(readable > 0)
        print("holes: \(readable) readable, \(unreadable) unreadable, \(failClosed) of the readable refused whole")
    }

    // MARK: finding 6, held names

    @Test func aHeldNameThatIsNotDigitsIsCorruption() throws {
        let s = Sandbox()
        let p = folders(s, 1)
        let e = s.engine()
        let dir = try #require(e.run(s.plan([s.item(p[0])]), mode: .remove).holdingFolder)
        let log = dir + "/" + Receipt.logFileName
        let original = contents(log)!
        for bad in ["../0", "0/..", "", "a", " 0", "0\u{0}", "-1", "1e3", String(repeating: "9", count: 21)] {
            var d = original
            let line = try JSONSerialization.data(withJSONObject: ["t": "back?", "n": bad])
            d.append(line); d.append(0x0A)
            try d.write(to: URL(fileURLWithPath: log))
            #expect(throws: (any Error).self, "\(bad)") { try e.receipt(cleanFolder: dir) }
        }
        // In an intent too, and in a header of an earlier build.
        var d = original
        d.append(Data(String(decoding: original, as: UTF8.self).split(separator: "\n").first { $0.contains(#""t":"intent""#) }!.replacingOccurrences(of: #""n":"0""#, with: #""n":"../x""#).utf8))
        d.append(0x0A)
        try d.write(to: URL(fileURLWithPath: log))
        #expect(throws: (any Error).self) { try e.receipt(cleanFolder: dir) }
        try original.write(to: URL(fileURLWithPath: log))
        #expect(throws: Never.self) { try e.receipt(cleanFolder: dir) }
        let header = try #require(Receipt.readFile(dir + "/" + Receipt.fileName, max: 1 << 20))
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        var old = try dec.decode(Receipt.self, from: header)
        old.schemaVersion = 1
        old.entries = [ReceiptEntry(ruleId: "user-caches", originalPath: p[0], parentDevice: 1, parentInode: 1, heldName: "../items",
                                    identity: ItemIdentity.read(dir + "/items/0")!, allocated: 1, putBack: false)]
        #expect(throws: (any Error).self) { try ReceiptFold(header: old) }
    }

    // MARK: receipts of earlier builds

    /// A receipt exactly as PR 78's build wrote it: a header with no entries and a log of intents, held lines, a
    /// put-back and a swap line without `swap`. Read, put back, freed.
    @Test func aReceiptWrittenByPR78IsReadPutBackAndFreed() throws {
        let s = Sandbox()
        let p = folders(s, 4)
        let dir = s.holding + "/2026-12-07T120000Z-0a1b2c3d"
        try FileManager.default.createDirectory(atPath: dir + "/items", withIntermediateDirectories: true)
        let header = """
        {
          "cleanId" : "2026-12-07T120000Z-0a1b2c3d",
          "createdAt" : "2026-12-07T12:00:00Z",
          "entries" : [

          ],
          "freed" : false,
          "keepUntil" : "2026-12-14T12:00:00Z",
          "planId" : "0B0E2C7A-0000-4000-8000-000000000002",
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
            let id = ItemIdentity.read(path)!
            ids.append(id)
            log += #"{"entry":{"allocated":4096,"heldName":"\#(i)","identity":\#(idJSON(id)),"originalPath":"\#(path)","parentDevice":\#(parent.st_dev),"parentInode":\#(parent.st_ino),"putBack":false,"ruleId":"user-caches"},"n":"\#(i)","t":"intent"}"# + "\n"
        }
        // 0, 1, 2 moved as checked; 3 was swapped for another object that could not go back.
        for i in 0..<3 { #expect(rename(p[i], dir + "/items/\(i)") == 0); log += #"{"n":"\#(i)","t":"held"}"# + "\n" }
        #expect(rename(p[3], s.tmp.path + "/aside") == 0)
        s.tmp.write("home/Library/Caches/com.example.r3/other", bytes: 5, byte: 7)
        #expect(rename(p[3], dir + "/items/3") == 0)
        s.tmp.write("home/Library/Caches/com.example.r3/taken", bytes: 5, byte: 8)
        let y = ItemIdentity.read(dir + "/items/3")!
        log += #"{"identity":\#(idJSON(y)),"n":"3","t":"held"}"# + "\n"
        // 1 was put back.
        #expect(rename(dir + "/items/1", p[1]) == 0)
        log += #"{"n":"1","t":"back?"}"# + "\n" + #"{"n":"1","t":"back"}"# + "\n"
        try log.write(toFile: dir + "/" + Receipt.logFileName, atomically: false, encoding: .utf8)

        let e = s.engine()
        let r = try e.receipt(cleanFolder: dir)
        #expect(r.schemaVersion == 2 && r.entries.map(\.putBack) == [false, true, false, false])
        #expect(r.entries.map(\.swapped) == [nil, nil, nil, true] && r.entries[3].identity == y)
        #expect(e.recover() == [])
        #expect(e.putBack(cleanFolder: dir, only: ["0"], mode: .remove).items.map(\.status) == [.putBack])
        #expect(lstatItem(p[0])?.st_ino == ids[0].inode)
        let free = e.freeNow(cleanFolder: dir, mode: .remove)
        #expect(free.items.map(\.path) == [p[2], p[3]] && free.items.map(\.status) == [.freed, .skipped])
        #expect(lstatItem(dir + "/items/3")?.st_ino == y.inode && !exists(dir + "/items/2"))
        let after = try e.receipt(cleanFolder: dir)
        #expect(!after.freed && after.entries.map(\.heldName) == ["0", "1", "3"] && after.freedEntries?.map(\.heldName) == ["2"])
    }

    /// A clean PR 78's build freed whole: a `freed` line and no line per item. Its entries read as before.
    @Test func aCleanFreedByPR78ReadsAsFreed() throws {
        let s = Sandbox()
        let p = folders(s, 2)
        let e = s.engine()
        let dir = try #require(e.run(s.plan(p.map { s.item($0) }), mode: .remove).holdingFolder)
        for i in 0..<2 { try FileManager.default.removeItem(atPath: dir + "/items/\(i)") }
        let fh = try #require(FileHandle(forWritingAtPath: dir + "/" + Receipt.logFileName))
        fh.seekToEndOfFile(); fh.write(Data(#"{"t":"freed"}"#.utf8 + [0x0A])); try fh.close()
        let r = try e.receipt(cleanFolder: dir)
        #expect(r.freed && r.entries.map(\.putBack) == [false, false] && r.freedEntries == nil)
        #expect(e.recover() == [])
        #expect(e.putBack(cleanFolder: dir, mode: .remove).items.map { $0.reasons.map(\.code) } == [["alreadyFreed"]])
    }
}
