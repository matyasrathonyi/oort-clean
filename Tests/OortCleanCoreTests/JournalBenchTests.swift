// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// By hand only, never in a normal test run: real cleans in a temporary folder the caller made, to measure what the
// journal costs and to watch it after a clean and after a process killed midway (docs/PERFORMANCE.md, "The journal
// of cleans"). Each is off unless its environment variable names a folder under the temporary folder:
//
//   OORTCLEAN_JOURNAL_BENCH=<dir> [OORTCLEAN_JOURNAL_BENCH_ITEMS=10000]  a clean of N items with and without the journal
//   OORTCLEAN_JOURNAL_SCENARIO=<dir>    a clean with freed, put back, skipped and failed items, then one that holds
//   OORTCLEAN_JOURNAL_KILL=<dir> [OORTCLEAN_JOURNAL_KILL_AFTER=300]  a clean of 2,000 items whose process is killed
//                                       (SIGKILL) while it checks item N
//
// The folder is a fake home: `<dir>/home`, with the journal where the app keeps it
// (`<dir>/home/Library/Application Support/oort clean/Journal`), so `oortclean mcp --home <dir>/home` reads it.
// The folder is left for reading; the caller deletes it.

import Darwin
import Foundation
import Testing
@testable import OortCleanCore

/// A fake home in a folder the caller made under the temporary folder. Nothing outside it is touched.
final class BenchHome {
    let root: String
    let home: String
    let caches: String
    let holding: String
    let journalFolder: String

    init?(_ variable: String) {
        guard let d = ProcessInfo.processInfo.environment[variable], let r = resolvedPath(d),
              let tmp = resolvedPath(NSTemporaryDirectory()), r.hasPrefix(tmp) || r.hasPrefix("/private/tmp/") else { return nil }
        root = r
        home = r + "/home"
        caches = home + "/Library/Caches"
        holding = home + "/Library/Application Support/oort clean/Held"
        journalFolder = CleanJournal.folder(home: home)
        for p in [caches, holding] { try? FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: true) }
    }

    func items(_ n: Int, prefix: String) -> [PlanItem] {
        (0..<n).map { i in
            let dir = caches + "/com.example.\(prefix).\(i)"
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: dir + "/blob", contents: Data(repeating: 0x61, count: 4096))
            return item(dir)
        }
    }

    /// The folder as a plan names it, with the size of the one file it holds (the app's plan takes sizes from its scan).
    func item(_ p: String) -> PlanItem {
        let st = lstatItem(p)!
        let inside = lstatItem(p + "/blob").map { Int64($0.st_blocks) * 512 } ?? 0
        return PlanItem(ruleId: "user-caches", path: p, identity: ItemIdentity(st), allocated: inside)
    }

    func engine(journal: Bool, live: LiveStateChecking = FakeLiveState()) -> RemovalEngine {
        var e = RemovalEnvironment(allowedRoots: [caches], holdingRoot: holding, home: home, rules: try! RuleLoader.loadBundled(),
                                   denyList: try! DenyList.loadBundled(), liveState: live, runner: FakeRunner())
        e.personal = .memory()
        if journal { e.journal = CleanJournal(folder: journalFolder, info: JournalInfo(app: "bench", version: "0.1.0 (1)", build: "bench")) }
        return try! RemovalEngine(e)
    }

    func plan(_ items: [PlanItem]) -> CleanPlan {
        CleanPlan(rulesVersion: "bench", denyListVersion: "bench", home: home, items: items, commands: [])
    }

    func bytes(_ p: String) -> Int64 {
        JournalReader.files(folder: p).reduce(0) { $0 + Int64((try? FileManager.default.attributesOfItem(atPath: $1)[.size] as? Int) ?? 0) }
    }
}

/// Live state that kills its own process, with no chance to clean up, when it is asked about item N.
struct KillingLiveState: LiveStateChecking {
    let after: Int
    let counter = Counter()
    final class Counter: @unchecked Sendable { var n = 0; let lock = NSLock() }
    func runningMatches(bundleIds: [String], processNames: [String]) -> [String]? { [] }
    func openHolders(of path: String) -> [String]? {
        counter.lock.lock(); counter.n += 1; let n = counter.n; counter.lock.unlock()
        if n > after { kill(getpid(), SIGKILL) }
        return []
    }
}

@Suite(.serialized) struct JournalByHand {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["OORTCLEAN_JOURNAL_BENCH"] != nil))
    func benchmark() throws {
        let h = try #require(BenchHome("OORTCLEAN_JOURNAL_BENCH"))
        let n = Int(ProcessInfo.processInfo.environment["OORTCLEAN_JOURNAL_BENCH_ITEMS"] ?? "") ?? 10_000
        var lines: [String] = []
        for (k, journal) in [false, true, false, true].enumerated() {
            let items = h.items(n, prefix: "r\(k)")
            let e = h.engine(journal: journal)
            let t0 = Date()
            let rep = e.runAndFree(h.plan(items))
            let s = Date().timeIntervalSince(t0)
            #expect(rep.items.allSatisfy { $0.status == .freed })
            lines.append(String(format: "run %d, journal %@: %d items in %.2f s; journal %lld bytes", k, journal ? "on" : "off", n, s, h.bytes(h.journalFolder)))
        }
        let out = lines.joined(separator: "\n")
        print(out)
        try out.write(toFile: h.root + "/bench.txt", atomically: true, encoding: .utf8)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OORTCLEAN_JOURNAL_SCENARIO"] != nil))
    func scenario() throws {
        let h = try #require(BenchHome("OORTCLEAN_JOURNAL_SCENARIO"))
        let fresh = h.items(3, prefix: "fresh")
        var changed = h.items(1, prefix: "changed")[0]
        changed.identity.mtimeNanos -= 1_000_000_000
        let open = h.items(1, prefix: "open")[0]
        let lockedItem = h.items(1, prefix: "locked")[0]
        let lockedFile = lockedItem.path + "/blob"
        let stuck = h.items(1, prefix: "stuck")[0]
        chflags(lockedFile, UInt32(UF_IMMUTABLE))
        chflags(stuck.path, UInt32(UF_IMMUTABLE))
        let e = h.engine(journal: true, live: FakeLiveState(openPaths: [open.path]))
        let rep = e.runAndFree(h.plan(fresh + [changed, open, lockedItem, stuck]))
        chflags(lockedFile, 0)
        chflags(stuck.path, 0)
        // A second clean with the Settings switch on: it holds.
        let held = h.engine(journal: true).run(h.plan(h.items(2, prefix: "held")), mode: .remove)
        let out = (rep.items + held.items).map { "\($0.status.rawValue) \(($0.path as NSString).lastPathComponent) \($0.reasons.map(\.code))" }
        print(out.joined(separator: "\n"))
        try out.joined(separator: "\n").write(toFile: h.root + "/scenario.txt", atomically: true, encoding: .utf8)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OORTCLEAN_JOURNAL_KILL"] != nil))
    func killedMidway() throws {
        let h = try #require(BenchHome("OORTCLEAN_JOURNAL_KILL"))
        let after = Int(ProcessInfo.processInfo.environment["OORTCLEAN_JOURNAL_KILL_AFTER"] ?? "") ?? 300
        let items = h.items(2000, prefix: "kill")
        _ = h.engine(journal: true, live: KillingLiveState(after: after)).runAndFree(h.plan(items))
        Issue.record("the process was not killed")
    }
}
