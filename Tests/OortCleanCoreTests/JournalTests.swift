// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The journal of cleans (SPEC section 10): one record per clean, free and put-back, written as the engine works, so
// a run that dies midway still says what it did; capped by size and age, oldest first; never a path the person keeps
// out; never written by a dry run; its folder never removed. Temporary folders only.

import Darwin
import Foundation
import Testing
@testable import OortCleanCore
import OortCleanMCP

extension Sandbox {
    var journalFolder: String { tmp.path + "/support/Journal" }

    func journal(_ edit: (inout CleanJournal) -> Void = { _ in }) -> CleanJournal {
        var j = CleanJournal(folder: journalFolder, info: JournalInfo(app: "test", version: "1.0.0 (1)", build: "abc123"))
        j.logsSummary = false
        edit(&j)
        return j
    }

    func engine(journal: CleanJournal, lists: PersonalListsStore = .memory(), live: LiveStateChecking? = FakeLiveState()) -> RemovalEngine {
        var e = env(live: live)
        e.journal = journal
        e.personal = lists
        return try! RemovalEngine(e)
    }

    func journalText() -> String {
        JournalReader.files(folder: journalFolder).map { (try? String(contentsOfFile: $0, encoding: .utf8)) ?? "" }.joined()
    }
}

@Suite struct JournalTests {
    /// A clean with an item freed, one skipped (it changed after the scan), one put back because it could not be
    /// deleted, and one that failed to move (it is locked). Every line is JSON; the start says who and what; each item
    /// has its rule, path, bytes, outcome and reasons; the end has the totals per rule and the free space.
    @Test func aCleanIsWrittenWithEveryOutcome() throws {
        let s = Sandbox()
        s.tmp.write("home/Library/Caches/com.example.a/x.bin", bytes: 200_000)
        s.tmp.write("home/Library/Caches/com.example.b/y.bin", bytes: 1000)
        let locked = s.tmp.write("home/Library/Caches/com.example.c/locked.bin", bytes: 1000)
        let stuck = s.tmp.mkdirs("home/Library/Caches/com.example.d")
        #expect(chflags(locked, UInt32(UF_IMMUTABLE)) == 0)
        #expect(chflags(stuck, UInt32(UF_IMMUTABLE)) == 0)
        defer {
            chflags(locked, 0); chflags(stuck, 0)
            if let en = FileManager.default.enumerator(atPath: s.holding) {
                while let rel = en.nextObject() as? String { chflags(s.holding + "/" + rel, 0) }
            }
        }
        var changed = s.item(s.caches + "/com.example.b")
        changed.identity.mtimeNanos -= 1_000_000_000
        let e = s.engine(journal: s.journal())
        let rep = e.runAndFree(s.plan([s.item(s.caches + "/com.example.a"), changed, s.item(s.caches + "/com.example.c"), s.item(stuck)]))
        #expect(rep.items.map(\.status) == [.freed, .skipped, .putBack, .failed])

        let lines = JournalReader.files(folder: s.journalFolder).flatMap { JournalReader.lines(file: $0) }
        let raw = s.journalText().split(separator: "\n")
        #expect(raw.count == lines.count, "every line parses")
        let start = try #require(lines.first)
        #expect(start["type"] as? String == "start" && start["operation"] as? String == "clean" && start["origin"] as? String == "junk")
        #expect(start["mode"] as? String == "real" && start["v"] as? Int == 1)
        #expect(start["app"] as? String == "test" && start["version"] as? String == "1.0.0 (1)" && start["build"] as? String == "abc123")
        #expect(start["plannedItems"] as? Int == 4 && start["freeBefore"] != nil)
        let end = try #require(lines.last)
        #expect(end["type"] as? String == "end" && end["freeAfter"] != nil)
        let totals = try #require(end["totals"] as? [String: [String: [String: Int]]])
        #expect(totals["user-caches"]?["freed"]?["items"] == 1 && totals["user-caches"]?["failed"]?["items"] == 1)
        #expect(Set(lines.compactMap { $0["run"] as? String }).count == 1)

        let run = try #require(JournalReader.runs(folder: s.journalFolder, limit: 5, items: true).first)
        #expect(run.finished)
        #expect(run.items?.map(\.outcome) == ["freed", "skipped", "putBack", "failed"])
        #expect(run.items?.map(\.path) == rep.items.map { Optional($0.path) })
        #expect(run.items?[1].reasons?.map(\.code) == ["changed"])
        #expect(run.items?[3].reasons?.map(\.code) == ["moveFailed"])
        #expect(run.items?[0].bytes == rep.items[0].allocated)
        #expect(run.problems.count == 2)
    }

    /// The four outcomes a person meets, each seen once: freed, held (a clean that keeps), put back and skipped, and
    /// failed. Read back through the reader as the MCP tool reads them.
    @Test func freedHeldPutBackSkippedAndFailedAllReadBack() throws {
        let s = Sandbox()
        s.tmp.write("home/Library/Caches/com.example.a/x.bin", bytes: 50_000)
        s.tmp.write("home/Library/Caches/com.example.b/x.bin", bytes: 50_000)
        let locked = s.tmp.write("home/Library/Caches/com.example.c/locked.bin", bytes: 1000)
        s.tmp.write("home/Library/Caches/com.example.d/x.bin", bytes: 1000)
        #expect(chflags(locked, UInt32(UF_IMMUTABLE)) == 0)
        defer {
            chflags(locked, 0)
            if let en = FileManager.default.enumerator(atPath: s.holding) {
                while let rel = en.nextObject() as? String { chflags(s.holding + "/" + rel, 0) }
            }
        }
        let e = s.engine(journal: s.journal())
        // A clean that frees: a freed, c put back because it could not be deleted, d skipped (open in a process).
        let dOpen = s.engine(journal: s.journal(), live: FakeLiveState(openPaths: [s.caches + "/com.example.d"]))
        let rep = dOpen.runAndFree(s.plan([s.item(s.caches + "/com.example.a"), s.item(s.caches + "/com.example.c"),
                                           s.item(s.caches + "/com.example.d")]))
        #expect(rep.items.map(\.status) == [.freed, .putBack, .skipped])
        // A clean that holds (the Settings switch on): b held. Then a free of a missing clean folder fails.
        let held = e.run(s.plan([s.item(s.caches + "/com.example.b")]), mode: .remove)
        #expect(held.items.map(\.status) == [.moved])
        let bad = e.freeNow(cleanFolder: s.holding + "/nothing-here", mode: .remove)
        #expect(bad.items.map(\.status) == [.failed])
        // Put back what was held.
        let back = e.putBack(cleanFolder: try #require(held.holdingFolder), mode: .remove)
        #expect(back.items.map(\.status) == [.putBack])

        let runs = JournalReader.runs(folder: s.journalFolder, limit: 10, items: true)
        #expect(runs.map(\.operation) == ["putBack", "free", "clean", "clean"])
        #expect(runs.allSatisfy { $0.finished && $0.mode == "real" && $0.origin == "junk" })
        #expect(runs[3].items?.map(\.outcome) == ["freed", "putBack", "skipped"])
        #expect(runs[3].items?[1].reasons?.map(\.code).contains("notFreedPutBack") == true)
        #expect(runs[3].items?[2].reasons?.map(\.code) == ["open"])
        #expect(runs[3].problems.count == 1)
        #expect(runs[2].items?.map(\.outcome) == ["held"])
        #expect(runs[1].items?.map(\.outcome) == ["failed"])
        #expect(runs[0].items?.map(\.outcome) == ["putBack"])
        #expect(runs[3].rules["user-caches"]?["freed"]?.items == 1)
        // Without items, the problems still show.
        let short = JournalReader.runs(folder: s.journalFolder, limit: 1, items: false)
        #expect(short.count == 1 && short[0].items == nil)
    }

    /// A dry run changes nothing and writes nothing.
    @Test func aDryRunWritesNothing() {
        let s = Sandbox()
        s.tmp.write("home/Library/Caches/com.example.a/x.bin", bytes: 1000)
        let e = s.engine(journal: s.journal())
        _ = e.run(s.plan([s.item(s.caches + "/com.example.a")]), mode: .dryRun)
        _ = e.putBack(cleanFolder: s.holding + "/x", mode: .dryRun)
        _ = e.freeNow(cleanFolder: s.holding + "/x", mode: .dryRun)
        #expect(!exists(s.journalFolder))
    }

    /// An item on the person's keep list is written without its path, and the keep entry is not written either.
    @Test func aKeptItemLeavesNoPath() throws {
        let s = Sandbox()
        let secret = s.tmp.write("home/Library/Caches/com.example.secret/x.bin", bytes: 1000)
        s.tmp.write("home/Library/Caches/com.example.a/x.bin", bytes: 1000)
        let lists = PersonalListsStore.memory(try PersonalLists(keep: [(secret as NSString).deletingLastPathComponent]))
        let e = s.engine(journal: s.journal(), lists: lists)
        let rep = e.runAndFree(s.plan([s.item(s.caches + "/com.example.secret"), s.item(s.caches + "/com.example.a")]))
        #expect(rep.items.map(\.status) == [.skipped, .freed])
        #expect(reasons(rep, 0) == ["keptByYou"])
        let text = s.journalText()
        #expect(!text.contains("com.example.secret"))
        #expect(text.contains("com.example.a"))
        let run = try #require(JournalReader.runs(folder: s.journalFolder, limit: 1, items: true).first)
        #expect(run.items?[0].path == nil && run.items?[0].reasons?.first?.data == nil)
    }

    /// The journal's folder is never an item, nor anything inside it or holding it, whatever rule names it.
    @Test func theJournalFolderIsNeverRemoved() {
        let s = Sandbox()
        s.tmp.write("home/Library/Caches/oort-journal/journal.jsonl", bytes: 100)
        var j = s.journal()
        j.folder = s.caches + "/oort-journal"
        let e = s.engine(journal: j)
        let rep = e.runAndFree(s.plan([s.item(s.caches + "/oort-journal")]))
        #expect(rep.items.map(\.status) == [.skipped])
        #expect(reasons(rep, 0) == ["journal"])
        #expect(exists(s.caches + "/oort-journal/journal.jsonl"))
    }

    /// The process dies midway: the lines written so far are whole, the run has no end, and each item says what was
    /// done. A line cut in two by the death is left out, and the next run starts on a line of its own.
    @Test func aRunThatDiesMidwayStillSaysWhatItDid() throws {
        let s = Sandbox()
        let j = s.journal()
        do {
            let run = try #require(j.begin(operation: "clean", origin: "junk", plannedItems: 3, plannedCommands: 0))
            run.item(0, ItemOutcome(ruleId: "user-caches", path: "/x/a", status: .moved, reasons: [], allocated: 10))
            run.item(0, ItemOutcome(ruleId: "user-caches", path: "/x/a", status: .freed, reasons: [], allocated: 10))
            run.item(1, ItemOutcome(ruleId: "user-caches", path: "/x/b", status: .moved, reasons: [], allocated: 20))
            // No finish: the process died here. Half a line follows, as a write cut short would leave.
        }
        let fd = open(s.journalFolder + "/" + CleanJournal.currentName, O_WRONLY | O_APPEND)
        _ = "{\"run\":\"half".withCString { write(fd, $0, strlen($0)) }
        close(fd)
        let dead = try #require(JournalReader.runs(folder: s.journalFolder, limit: 1, items: true).first)
        #expect(!dead.finished && dead.endedAt == nil)
        #expect(dead.items?.map(\.outcome) == ["freed", "held"])
        #expect(dead.outcomes["freed"]?.bytes == 10 && dead.outcomes["held"]?.bytes == 20)

        let next = try #require(j.begin(operation: "free", origin: "junk", plannedItems: nil, plannedCommands: 0))
        next.finish(nil)
        let runs = JournalReader.runs(folder: s.journalFolder, limit: 5, items: false)
        #expect(runs.map(\.operation) == ["free", "clean"], "\(s.journalText())")
        #expect(runs[0].finished && !runs[1].finished)
    }

    /// The current file is set aside when full; set-aside files go oldest first past the size cap, and past the age
    /// cap; the current file stays.
    @Test func theJournalRotatesOldestFirst() throws {
        let s = Sandbox()
        var clock = Date()
        func j() -> CleanJournal {
            let t = clock
            return s.journal { $0.maxFileBytes = 1500; $0.maxTotalBytes = 5000; $0.maxAge = 30 * 86_400; $0.now = { t } }
        }
        for k in 0..<12 {
            clock += 60
            let run = try #require(j().begin(operation: "clean", origin: "junk", plannedItems: 2, plannedCommands: 0))
            for i in 0..<4 {
                run.item(i, ItemOutcome(ruleId: "user-caches", path: "/x/run\(k)/item\(i)", status: .freed, reasons: [], allocated: 1))
            }
            run.finish(nil)
        }
        let files = JournalReader.files(folder: s.journalFolder)
        let sizes = files.map { Int64((try? FileManager.default.attributesOfItem(atPath: $0)[.size] as? Int) ?? 0) }
        #expect(files.last?.hasSuffix(CleanJournal.currentName) == true)
        #expect(files.count >= 2)
        // Over the cap only by the current file, which is never deleted.
        #expect(sizes.dropLast().reduce(0, +) <= 5000)
        // The oldest runs went, the newest are kept.
        let text = s.journalText()
        #expect(!text.contains("/x/run0/") && text.contains("/x/run11/"))
        let runs = JournalReader.runs(folder: s.journalFolder, limit: 50, items: false)
        #expect(runs.first.map { JournalReader.runs(folder: s.journalFolder, limit: 1, items: true)[0].items?.first?.path == "/x/run11/item0" && $0.finished } == true)

        // Age: every set-aside file made long ago goes at the next start.
        for f in files.dropLast() {
            try FileManager.default.setAttributes([.modificationDate: clock.addingTimeInterval(-40 * 86_400)], ofItemAtPath: f)
        }
        _ = try #require(j().begin(operation: "free", origin: "junk", plannedItems: nil, plannedCommands: 0))?.finish(nil)
        let left = JournalReader.files(folder: s.journalFolder)
        #expect(left.count <= 2)
        #expect(runs.count >= 1)
    }

    /// One run never writes more item lines than its cap; the rest are counted in the totals.
    @Test func aHugeRunListsAtMostItsCap() throws {
        let s = Sandbox()
        let j = s.journal { $0.maxItemLinesPerRun = 10 }
        let run = try #require(j.begin(operation: "clean", origin: "junk", plannedItems: 25, plannedCommands: 0))
        let items = (0..<25).map { ItemOutcome(ruleId: "user-caches", path: "/x/\($0)", status: .freed, reasons: [], allocated: 2) }
        for (i, o) in items.enumerated() { run.item(i, o) }
        run.finish(RemovalReport(mode: .remove, planId: "p", items: items, commands: [], holdingFolder: nil, receiptPath: nil,
                                 availableBefore: nil, availableAfter: nil))
        let r = try #require(JournalReader.runs(folder: s.journalFolder, limit: 1, items: true).first)
        #expect(r.items?.count == 10 && r.itemsNotListed == 15)
        #expect(r.outcomes["freed"] == JournalCount(items: 25, bytes: 50))
    }

    /// An owner's command is written with its exit status.
    @Test func commandsAreWrittenWithTheirExitStatus() throws {
        let s = Sandbox()
        let j = s.journal()
        let run = try #require(j.begin(operation: "clean", origin: "junk", plannedItems: 0, plannedCommands: 1))
        let c = CommandOutcome(ruleId: "npm-cache", executable: "/usr/local/bin/npm", arguments: ["cache", "clean", "--force"],
                               status: .failed, reasons: [Finding("toolFailed", "The tool exited with status 3.")], exitStatus: 3)
        run.command(c)
        run.finish(RemovalReport(mode: .remove, planId: "p", items: [], commands: [c], holdingFolder: nil, receiptPath: nil,
                                 availableBefore: nil, availableAfter: nil))
        let r = try #require(JournalReader.runs(folder: s.journalFolder, limit: 1, items: false).first)
        #expect(r.commands.count == 1)
        #expect(r.commands[0].exitStatus == 3 && r.commands[0].outcome == "failed" && r.commands[0].arguments == ["cache", "clean", "--force"])
        #expect(r.rules["npm-cache"]?["command-failed"]?.items == 1)
    }

    /// Tune up's tasks are written as runs of their own, each tool with its exit status.
    @Test func aTuneUpTaskIsWritten() throws {
        let s = Sandbox()
        let r = RecordingRunner()
        r.answer = { c in CommandResult(status: c.arguments.last == "/" ? 0 : 1, stdout: "", stderr: "broken") }
        let out = TuneUpRunner(runner: r, journal: s.journal()).run(.verifyDisk)
        guard case .failed = out else { Issue.record("expected a failure"); return }
        let run = try #require(JournalReader.runs(folder: s.journalFolder, limit: 1, items: false).first)
        #expect(run.operation == "tune-up" && run.origin == "tune-up" && run.task == "verify-disk" && run.finished)
        #expect(run.commands.map(\.exitStatus) == [0, 1])
        #expect(run.commands.map(\.outcome) == ["ran", "failed"])
    }
}
