// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The receipt's log (SPEC section 3, rule 8; `ReceiptLog.swift`): every move into the holding folder is named on the
// disk before it starts, and a process killed at any step leaves a receipt the next start closes without guessing.
// These tests build each state a kill can leave by hand; `KillRecoveryByHand` kills a real process at each step.

import Darwin
import Foundation
import Testing
@testable import OortCleanCore

@Suite struct ReceiptLogTests {
    /// A sandbox with `n` folders in Caches, each with one file whose bytes say which folder it is.
    func folders(_ s: Sandbox, _ n: Int, prefix: String = "f") -> [String] {
        (0..<n).map { i in
            let p = s.caches + "/com.example.\(prefix)\(i)"
            s.tmp.write("home/Library/Caches/com.example.\(prefix)\(i)/blob", bytes: 100 + i, byte: UInt8(i % 250))
            return p
        }
    }

    func entry(_ s: Sandbox, _ path: String, held: String) -> ReceiptEntry {
        let p = lstatItem((path as NSString).deletingLastPathComponent)!
        return ReceiptEntry(ruleId: "user-caches", originalPath: path, parentDevice: p.st_dev, parentInode: p.st_ino,
                            heldName: held, identity: ItemIdentity.read(path)!, allocated: 4096, putBack: false)
    }

    @Test func aCleanWritesTheReceiptOnceAndAppendsTwoLinesAnItem() throws {
        let s = Sandbox()
        let paths = folders(s, 40)
        let e = s.engine()
        let rep = e.run(s.plan(paths.map { s.item($0) }), mode: .remove)
        #expect(rep.items.allSatisfy { $0.status == .moved })
        let dir = try #require(rep.holdingFolder)
        let head = try JSONSerialization.jsonObject(with: contents(dir + "/" + Receipt.fileName)!) as! [String: Any]
        #expect(head["schemaVersion"] as? Int == 2)
        #expect((head["entries"] as? [Any])?.isEmpty == true)
        let lines = try Receipt.lines(contents(dir + "/" + Receipt.logFileName)!).filter { $0.t != .format }
        // 32 named ahead with one sync, each closed as it moves; then the other 8.
        let i = ReceiptLogLine.Kind.intent, h = ReceiptLogLine.Kind.held
        #expect(lines.map(\.t) == Array(repeating: i, count: 32) + Array(repeating: h, count: 32)
                + Array(repeating: i, count: 8) + Array(repeating: h, count: 8))
        let r = try e.receipt(cleanFolder: dir)
        #expect(r.entries.map(\.originalPath) == paths)
        #expect(r.entries.allSatisfy { !$0.putBack })
        // Put back two, free the rest: both are lines, the header is never written again.
        let headBefore = lstatItem(dir + "/" + Receipt.fileName)!
        let back = e.putBack(cleanFolder: dir, only: ["3", "7"], mode: .remove)
        #expect(back.items.map(\.status) == [.putBack, .putBack])
        #expect(exists(paths[3]) && exists(paths[7]))
        let free = e.freeNow(cleanFolder: dir, mode: .remove)
        #expect(free.items.count == 38 && free.items.allSatisfy { $0.status == .freed })
        let after = try e.receipt(cleanFolder: dir)
        #expect(after.freed)
        #expect(after.entries.filter(\.putBack).map(\.heldName) == ["3", "7"])
        let headAfter = lstatItem(dir + "/" + Receipt.fileName)!
        #expect(headAfter.st_ino == headBefore.st_ino && headAfter.st_mtimespec.tv_nsec == headBefore.st_mtimespec.tv_nsec
                && headAfter.st_mtimespec.tv_sec == headBefore.st_mtimespec.tv_sec)
    }

    /// Killed after the intent and before the move: the item is in its place, the receipt does not list it, and the
    /// clean can be put back and freed.
    @Test func anIntentWithoutItsMoveLeavesTheItemOutOfTheReceipt() throws {
        let s = Sandbox()
        let paths = folders(s, 3)
        let e = s.engine()
        let dir = try #require(e.run(s.plan(paths.prefix(2).map { s.item($0) }), mode: .remove).holdingFolder)
        try ReceiptLogWriter(cleanFolder: dir).intent(entry(s, paths[2], held: "2"))
        // Read before anything closes it: the items folder answers.
        #expect(try e.receipt(cleanFolder: dir).entries.count == 2)
        let found = try #require(e.recover())
        #expect(found == [RemovalEngine.Recovery(cleanFolder: dir, heldName: "2", found: .notHeld)])
        #expect(try Receipt.lines(contents(dir + "/" + Receipt.logFileName)!).last == ReceiptLogLine(t: .out, n: "2"))
        #expect(e.recover() == [])
        #expect(exists(paths[2]))
        #expect(e.freeNow(cleanFolder: dir, mode: .remove).items.map(\.status) == [.freed, .freed])
    }

    /// Killed after the move and before its closing line: the item is held, listed, put back whole, and freeable.
    @Test func aMoveWithoutItsClosingLineIsHeldAndListed() throws {
        let s = Sandbox()
        let paths = folders(s, 3)
        let inode = lstatItem(paths[2])!.st_ino
        let e = s.engine()
        let dir = try #require(e.run(s.plan(paths.prefix(2).map { s.item($0) }), mode: .remove).holdingFolder)
        try ReceiptLogWriter(cleanFolder: dir).intent(entry(s, paths[2], held: "2"))
        #expect(rename(paths[2], dir + "/items/2") == 0)
        #expect(try e.receipt(cleanFolder: dir).entries.map(\.heldName) == ["0", "1", "2"])
        #expect(e.recover() == [RemovalEngine.Recovery(cleanFolder: dir, heldName: "2", found: .held)])
        let back = e.putBack(cleanFolder: dir, mode: .remove)
        #expect(back.items.map(\.status) == [.putBack, .putBack, .putBack])
        #expect(lstatItem(paths[2])?.st_ino == inode)
        #expect(contents(paths[2] + "/blob") == Data(repeating: 2, count: 102))
    }

    @Test func aMoveWithoutItsClosingLineCanBeFreed() throws {
        let s = Sandbox()
        let paths = folders(s, 2)
        let e = s.engine()
        let dir = try #require(e.run(s.plan([s.item(paths[0])]), mode: .remove).holdingFolder)
        try ReceiptLogWriter(cleanFolder: dir).intent(entry(s, paths[1], held: "1"))
        #expect(rename(paths[1], dir + "/items/1") == 0)
        let free = e.freeNow(cleanFolder: dir, mode: .remove)
        #expect(free.items.map(\.status) == [.freed, .freed])
        #expect(try e.receipt(cleanFolder: dir).freed)
    }

    /// Another object in the holding folder under the held name (swapped in the instant of the move): it goes back to
    /// the place it came from, and the receipt does not list it.
    @Test func anotherObjectUnderTheHeldNameGoesBack() throws {
        let s = Sandbox()
        let paths = folders(s, 2)
        let e = s.engine()
        let dir = try #require(e.run(s.plan([s.item(paths[0])]), mode: .remove).holdingFolder)
        let intended = entry(s, paths[1], held: "1")
        try ReceiptLogWriter(cleanFolder: dir).intent(intended)
        // The checked folder was swapped for another one just before the rename.
        #expect(rename(paths[1], s.tmp.path + "/aside") == 0)
        s.tmp.write("home/Library/Caches/com.example.f1/other", bytes: 7, byte: 1)
        let other = lstatItem(paths[1])!.st_ino
        #expect(rename(paths[1], dir + "/items/1") == 0)
        #expect(e.recover() == [RemovalEngine.Recovery(cleanFolder: dir, heldName: "1", found: .movedBack)])
        #expect(lstatItem(paths[1])?.st_ino == other)
        #expect(try e.receipt(cleanFolder: dir).entries.map(\.heldName) == ["0"])
    }

    /// The same, with its place taken: it stays held under its own identity, listed, so it can be put back once the
    /// place is free.
    @Test func anotherObjectWhosePlaceIsTakenStaysListed() throws {
        let s = Sandbox()
        let paths = folders(s, 2)
        let e = s.engine()
        let dir = try #require(e.run(s.plan([s.item(paths[0])]), mode: .remove).holdingFolder)
        try ReceiptLogWriter(cleanFolder: dir).intent(entry(s, paths[1], held: "1"))
        #expect(rename(paths[1], s.tmp.path + "/aside") == 0)
        s.tmp.write("home/Library/Caches/com.example.f1/other", bytes: 7, byte: 1)
        let other = lstatItem(paths[1])!.st_ino
        #expect(rename(paths[1], dir + "/items/1") == 0)
        s.tmp.write("home/Library/Caches/com.example.f1/newer", bytes: 3, byte: 2)
        #expect(e.recover() == [RemovalEngine.Recovery(cleanFolder: dir, heldName: "1", found: .heldInItsPlace)])
        let r = try e.receipt(cleanFolder: dir)
        #expect(r.entries.map(\.heldName) == ["0", "1"])
        #expect(r.entries[1].identity.inode == other)
        try FileManager.default.removeItem(atPath: paths[1])
        #expect(e.putBack(cleanFolder: dir, only: ["1"], mode: .remove).items.map(\.status) == [.putBack])
        #expect(lstatItem(paths[1])?.st_ino == other)
    }

    /// Killed in a put-back, after its first line: the items folder says whether it went back.
    @Test func aPutBackWithoutItsClosingLineIsAnsweredFromTheItemsFolder() throws {
        let s = Sandbox()
        let paths = folders(s, 2)
        let e = s.engine()
        let dir = try #require(e.run(s.plan(paths.map { s.item($0) }), mode: .remove).holdingFolder)
        let w = try ReceiptLogWriter(cleanFolder: dir)
        try w.mark(.backIntent, "0")
        #expect(rename(dir + "/items/0", paths[0]) == 0)
        #expect(try e.receipt(cleanFolder: dir).entries.map(\.putBack) == [true, false])
        try w.mark(.backIntent, "1")
        #expect(Set(try #require(e.recover()).map(\.found)) == [.notHeld, .held])
        #expect(try e.receipt(cleanFolder: dir).entries.map(\.putBack) == [true, false])
        #expect(e.freeNow(cleanFolder: dir, mode: .remove).items.map(\.status) == [.freed])
        #expect(exists(paths[0]))
    }

    /// An item named ahead that does not move gets `out`, and one on the keep list is never named.
    @Test func anItemNamedAheadThatDoesNotMoveIsClosedAndAKeptOneIsNeverNamed() throws {
        let s = Sandbox()
        let paths = folders(s, 4)
        var env = s.env()
        env.personal = .memory(try PersonalLists(keep: [paths[3]]))
        let e = try RemovalEngine(env)
        var changed = s.item(paths[1])
        changed.identity.mtimeNanos -= 1_000_000_000
        let rep = e.run(s.plan([s.item(paths[0]), changed, s.item(paths[2]), s.item(paths[3])]), mode: .remove)
        #expect(rep.items.map(\.status) == [.moved, .skipped, .moved, .skipped])
        let dir = try #require(rep.holdingFolder)
        let log = String(decoding: contents(dir + "/" + Receipt.logFileName)!, as: UTF8.self)
        let lines = try Receipt.lines(Data(log.utf8)).filter { $0.t != .format }
        #expect(lines.map { "\($0.t.rawValue) \($0.n ?? "")" } == ["intent 0", "intent 1", "intent 2", "held 0", "out 1", "held 2"])
        #expect(!log.contains("com.example.f3"))
        #expect(try e.receipt(cleanFolder: dir).entries.map(\.originalPath) == [paths[0], paths[2]])
    }

    /// A line cut short by a kill or a power loss: left out when read, and taken off before the next line.
    @Test func aLineCutShortIsLeftOut() throws {
        let s = Sandbox()
        let paths = folders(s, 2)
        let e = s.engine()
        let dir = try #require(e.run(s.plan([s.item(paths[0])]), mode: .remove).holdingFolder)
        let log = dir + "/" + Receipt.logFileName
        let fh = try #require(FileHandle(forWritingAtPath: log))
        fh.seekToEndOfFile()
        fh.write(Data(#"{"t":"intent","n":"1","entry":{"ruleId":"user-ca"#.utf8))
        try fh.close()
        #expect(try e.receipt(cleanFolder: dir).entries.count == 1)
        #expect(e.recover() == [])
        let r = e.run(s.plan([s.item(paths[1])]), mode: .remove)
        #expect(r.items.map(\.status) == [.moved])
        #expect(try e.receipt(cleanFolder: dir).entries.count == 1)
        // A new line after the cut one: the log still reads.
        try ReceiptLogWriter(cleanFolder: dir).mark(.backIntent, "0")
        #expect(String(decoding: contents(log)!, as: UTF8.self).components(separatedBy: "\n").filter { $0.isEmpty }.count == 1)
        #expect(try e.receipt(cleanFolder: dir).entries.count == 1)
    }

    /// A line in the middle that is not a line of the log makes the receipt unreadable: nothing is freed.
    @Test func aBrokenLineInTheMiddleFreesNothing() throws {
        let s = Sandbox()
        let paths = folders(s, 1)
        let e = s.engine()
        let dir = try #require(e.run(s.plan([s.item(paths[0])]), mode: .remove).holdingFolder)
        let log = dir + "/" + Receipt.logFileName
        var d = contents(log)!
        d.insert(contentsOf: Data("garbage\n".utf8), at: 0)
        try d.write(to: URL(fileURLWithPath: log))
        #expect(throws: (any Error).self) { try e.receipt(cleanFolder: dir) }
        #expect(e.freeNow(cleanFolder: dir, mode: .remove).items.map { $0.reasons.map(\.code) } == [["noReceipt"]])
        #expect(exists(dir + "/items/0"))
    }

    /// A receipt written by a build before the log (schema 1, every entry in `receipt.json`, pretty printed): read,
    /// put back in part, then freed; neither rewrites it.
    @Test func aReceiptFromAnEarlierBuildIsReadPutBackAndFreed() throws {
        let s = Sandbox()
        let paths = folders(s, 3)
        let inodes = paths.map { lstatItem($0)!.st_ino }
        let dir = s.holding + "/2026-12-06T101500Z-0a1b2c3d"
        try FileManager.default.createDirectory(atPath: dir + "/items", withIntermediateDirectories: true)
        var entries: [String] = []
        for (i, p) in paths.enumerated() {
            let e = entry(s, p, held: "\(i)")
            #expect(rename(p, dir + "/items/\(i)") == 0)
            entries.append("""
                {
                  "allocated" : 4096,
                  "heldName" : "\(i)",
                  "identity" : {
                    "device" : \(e.identity.device),
                    "inode" : \(e.identity.inode),
                    "mtimeNanos" : \(e.identity.mtimeNanos),
                    "size" : \(e.identity.size),
                    "type" : "\(e.identity.type.rawValue)"
                  },
                  "originalPath" : "\(p)",
                  "parentDevice" : \(e.parentDevice),
                  "parentInode" : \(e.parentInode),
                  "putBack" : \(i == 2 ? "true" : "false"),
                  "ruleId" : "user-caches"
                }
            """)
        }
        // The third was put back by the earlier build.
        #expect(rename(dir + "/items/2", paths[2]) == 0)
        let old = """
        {
          "cleanId" : "2026-12-06T101500Z-0a1b2c3d",
          "createdAt" : "2026-12-06T10:15:00Z",
          "entries" : [
        \(entries.joined(separator: ",\n"))
          ],
          "freed" : false,
          "keepUntil" : "2026-12-13T10:15:00Z",
          "planId" : "0B0E2C7A-0000-4000-8000-000000000001",
          "schemaVersion" : 1
        }
        """
        try old.write(toFile: dir + "/" + Receipt.fileName, atomically: false, encoding: .utf8)
        let e = s.engine()
        #expect(e.cleanFolders() == [dir])
        let r = try e.receipt(cleanFolder: dir)
        #expect(r.schemaVersion == 1 && r.entries.map(\.putBack) == [false, false, true])
        #expect(e.recover() == [])
        #expect(e.putBack(cleanFolder: dir, only: ["0"], mode: .remove).items.map(\.status) == [.putBack])
        #expect(lstatItem(paths[0])?.st_ino == inodes[0])
        #expect(try e.receipt(cleanFolder: dir).entries.map(\.putBack) == [true, false, true])
        #expect(e.freeNow(cleanFolder: dir, mode: .remove).items.map(\.status) == [.freed])
        let after = try e.receipt(cleanFolder: dir)
        // The entry freed now is in `freedEntries`; the two put back stay in `entries`.
        #expect(after.freed && after.entries.map(\.putBack) == [true, true] && after.freedEntries?.map(\.heldName) == ["1"])
        #expect(String(decoding: contents(dir + "/" + Receipt.fileName)!, as: UTF8.self) == old)
        #expect(lstatItem(paths[2])?.st_ino == inodes[2])
    }

    /// The step names the kill test stops at come in order, once an item, for a clean and a put-back.
    @Test func theStepsOfAMoveComeInOrder() throws {
        let s = Sandbox()
        let paths = folders(s, 2)
        final class Steps: @unchecked Sendable { var names: [String] = []; let lock = NSLock() }
        let steps = Steps()
        var env = s.env()
        env.testStep = { n in steps.lock.lock(); steps.names.append(n); steps.lock.unlock() }
        let e = try RemovalEngine(env)
        let dir = try #require(e.run(s.plan(paths.map { s.item($0) }), mode: .remove).holdingFolder)
        let move = ["afterIntent", "afterRename", "afterVerify", "afterOutcome"]
        #expect(steps.names == ["beforeCheck", "beforeIntent"] + move + ["beforeCheck"] + move)
        steps.names = []
        _ = e.putBack(cleanFolder: dir, only: ["0"], mode: .remove)
        _ = e.freeNow(cleanFolder: dir, mode: .remove)
        #expect(steps.names == ["putBack.afterIntent", "putBack.afterRename", "free.afterFreeing", "free.afterRename", "free.inside",
                                "free.beforeFolder", "free.afterItem"])
    }
}
