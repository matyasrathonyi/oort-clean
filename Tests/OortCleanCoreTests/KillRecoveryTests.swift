// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// By hand only, never in a normal test run: real cleans, put-backs and frees in a temporary folder, in a child process
// that is killed (SIGKILL) at one step of one item, or at a random instant. After each kill this process runs recovery
// on the same folder and checks, against the files themselves, that no item was lost, that nothing is in a holding
// folder its receipt does not list, and that nothing was freed without being listed; then it puts the held clean
// back whole, or frees it (docs/PERFORMANCE.md, "The receipt's log").
//
//   OORTCLEAN_KILL_TEST=<dir> [OORTCLEAN_KILL_PER_KIND=30] [OORTCLEAN_KILL_ITEMS=40] [OORTCLEAN_KILL_ONLY=timed]
//
// OORTCLEAN_KILL_ONLY runs only the kinds whose step is that name.
//
// <dir> must be under the temporary folder. Each run gets its own folder inside it, deleted when the run passes and
// kept when it fails. The results are in <dir>/kill-results.txt.

import Darwin
import Foundation
import Testing
@testable import OortCleanCore

/// One kind of kill: where it stops the child, and what the child runs.
struct KillKind: Sendable {
    /// A step name of `RemovalEnvironment.testStep`, or "timed" for a random instant.
    var step: String
    /// free: a clean that frees (`runAndFree`); hold: a clean that holds (`run`); putBack: a put-back of a held clean.
    var mode: String
    /// The phase it stands for, for the report.
    var phase: String
}

let killKinds: [KillKind] = [
    .init(step: "beforeCheck", mode: "free", phase: "before an item's check (later items may be named ahead)"),
    .init(step: "beforeIntent", mode: "free", phase: "before the intents are written"),
    .init(step: "afterIntent", mode: "free", phase: "between intent and move"),
    .init(step: "afterRename", mode: "free", phase: "during the move (renamed, not yet checked)"),
    .init(step: "afterVerify", mode: "free", phase: "between move and outcome"),
    .init(step: "afterOutcome", mode: "free", phase: "after the outcome"),
    .init(step: "free.afterItem", mode: "free", phase: "while freeing"),
    .init(step: "afterIntent", mode: "hold", phase: "between intent and move, holding"),
    .init(step: "afterRename", mode: "hold", phase: "during the move, holding"),
    .init(step: "afterVerify", mode: "hold", phase: "between move and outcome, holding"),
    .init(step: "putBack.afterIntent", mode: "putBack", phase: "put-back, between intent and move"),
    .init(step: "putBack.afterRename", mode: "putBack", phase: "put-back, between move and outcome"),
    .init(step: "timed", mode: "free", phase: "a random instant of a clean that frees"),
    .init(step: "timed", mode: "hold", phase: "a random instant of a clean that holds"),
]

/// A run's fake home and what it held before the child started.
final class KillRun {
    let home: BenchHome
    let dir: String
    struct Item { var path: String; var inode: UInt64; var content: Data; var folder: Bool }
    var items: [Item] = []

    init?(dir: String) {
        self.dir = dir
        mkdir(dir, 0o700)
        setenv("OORTCLEAN_KILL_RUN_DIR", dir, 1)
        guard let h = BenchHome("OORTCLEAN_KILL_RUN_DIR") else { return nil }
        home = h
    }

    /// `n` items: folders with one file, and plain files, each with bytes of its own.
    func make(_ n: Int, run: Int) {
        for i in 0..<n {
            let content = Data(String(repeating: "run \(run) item \(i);", count: 40 + i).utf8)
            let folder = i % 4 != 3
            let p = home.caches + "/com.example.k\(i)" + (folder ? "" : ".cache")
            if folder {
                try? FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: true)
                FileManager.default.createFile(atPath: p + "/blob", contents: content)
            } else {
                FileManager.default.createFile(atPath: p, contents: content)
            }
            items.append(Item(path: p, inode: lstatItem(p)!.st_ino, content: content, folder: folder))
        }
    }

    func engine(step: (@Sendable (String) -> Void)? = nil) -> RemovalEngine {
        var e = RemovalEnvironment(allowedRoots: [home.caches], holdingRoot: home.holding, home: home.home,
                                   rules: try! RuleLoader.loadBundled(), denyList: try! DenyList.loadBundled(),
                                   liveState: FakeLiveState(), runner: FakeRunner())
        e.personal = .memory()
        e.journal = CleanJournal(folder: home.journalFolder, info: JournalInfo(app: "kill", version: "0", build: "kill"))
        e.testStep = step
        return try! RemovalEngine(e)
    }

    func plan() -> CleanPlan {
        let paths = ((try? FileManager.default.contentsOfDirectory(atPath: home.caches)) ?? []).sorted().map { home.caches + "/" + $0 }
        return home.plan(paths.map { home.item($0) })
    }

    func content(at p: String, folder: Bool) -> Data? { FileManager.default.contents(atPath: folder ? p + "/blob" : p) }

    /// Paths the journal says were freed.
    func journalFreed() -> Set<String> {
        var pathByRunAndPlace: [String: String] = [:]
        var freed = Set<String>()
        for f in JournalReader.files(folder: home.journalFolder) {
            for line in (try? String(contentsOfFile: f, encoding: .utf8))?.split(separator: "\n") ?? [] {
                guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                      o["type"] as? String == "item", let run = o["run"] as? String, let i = o["i"] as? Int else { continue }
                let key = run + "#\(i)"
                if let p = o["path"] as? String { pathByRunAndPlace[key] = p }
                if o["outcome"] as? String == "freed", let p = pathByRunAndPlace[key] { freed.insert(p) }
            }
        }
        return freed
    }

    /// Paths a receipt in the holding folder lists as held (moved, not put back), read as the app reads it.
    func listedAsHeld() -> Set<String> {
        var out = Set<String>()
        for d in (try? FileManager.default.contentsOfDirectory(atPath: home.holding)) ?? [] {
            guard let r = try? Receipt.read(cleanFolder: home.holding + "/" + d) else { continue }
            for en in r.entries where !en.putBack { out.insert(en.originalPath) }
        }
        return out
    }

    /// The invariants after recovery. Empty: all hold.
    func check(_ e: RemovalEngine, mayFree: Bool) -> [String] {
        var bad: [String] = []
        var heldAt: [String: [(folder: String, name: String)]] = [:]
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: home.holding)) ?? []).filter { !$0.hasPrefix(".") }
        for n in names {
            let f = home.holding + "/" + n
            let present = Set((try? FileManager.default.contentsOfDirectory(atPath: f + "/" + Receipt.itemsFolder)) ?? [])
            guard lstatItem(f + "/" + Receipt.fileName) != nil else {
                if !present.isEmpty { bad.append("\(n): items without a receipt: \(present.sorted())") }
                continue
            }
            guard let r = try? e.receipt(cleanFolder: f) else { bad.append("\(n): receipt unreadable"); continue }
            let listed = Set(r.entries.filter { !$0.putBack }.map(\.heldName))
            let unlisted = present.subtracting(listed)
            if !unlisted.isEmpty { bad.append("\(n): held but not listed: \(unlisted.sorted())") }
            for en in r.entries where !en.putBack && present.contains(en.heldName) {
                heldAt[en.originalPath, default: []].append((f, en.heldName))
            }
        }
        let freedInJournal = journalFreed()
        let listed = listedAsHeld()
        for it in items {
            var places = 0
            if let st = lstatItem(it.path), st.st_ino == it.inode {
                if content(at: it.path, folder: it.folder) == it.content { places += 1 } else { bad.append("\(it.path): changed in place") }
            }
            for h in heldAt[it.path] ?? [] {
                let p = h.folder + "/" + Receipt.itemsFolder + "/" + h.name
                if lstatItem(p)?.st_ino == it.inode, content(at: p, folder: it.folder) == it.content { places += 1 }
                else { bad.append("\(it.path): held as \(h.name) but not the same item") }
            }
            if places > 1 { bad.append("\(it.path): in \(places) places") }
            if places == 0 {
                if !mayFree { bad.append("\(it.path): lost") }
                else if !listed.contains(it.path) && !freedInJournal.contains(it.path) { bad.append("\(it.path): freed without being listed") }
            }
        }
        return bad
    }

    /// Puts every held clean back whole. Empty: every item not freed is at its place, the same, and nothing is held.
    func putBackAll(_ e: RemovalEngine) -> [String] {
        var bad: [String] = []
        for f in e.cleanFolders() {
            let rep = e.putBack(cleanFolder: f, mode: .remove)
            for o in rep.items where o.status != .putBack {
                // An item already freed before the kill is listed and gone: nothing to put back.
                if o.reasons.map(\.code) == ["heldMissing"] || Set(o.reasons.map(\.code)) == ["heldMissing", "destinationExists"] { continue }
                if o.reasons.map(\.code) == ["alreadyFreed"] { continue }
                bad.append("put back \(o.path): \(o.status) \(o.reasons.map(\.code))")
            }
            let left = (try? FileManager.default.contentsOfDirectory(atPath: f + "/" + Receipt.itemsFolder)) ?? []
            if !left.isEmpty { bad.append("\(f): still holds \(left.sorted()) after the put-back") }
        }
        return bad
    }

    /// Frees every held clean. Empty: each was freed, and its items folder is empty.
    func freeAll(_ e: RemovalEngine) -> [String] {
        var bad: [String] = []
        for f in e.cleanFolders() {
            let rep = e.freeNow(cleanFolder: f, mode: .remove)
            for o in rep.items where o.status != .freed { bad.append("free \(o.path): \(o.status) \(o.reasons.map(\.code))") }
            let left = (try? FileManager.default.contentsOfDirectory(atPath: f + "/" + Receipt.itemsFolder)) ?? []
            if !left.isEmpty { bad.append("\(f): still holds \(left.sorted()) after the free") }
            if let r = try? e.receipt(cleanFolder: f), !r.freed, !r.entries.allSatisfy(\.putBack) { bad.append("\(f): not marked freed") }
        }
        return bad
    }
}

/// Counts step names and kills this process, with no chance to clean up, at the `at`th time `step` is reached.
final class StepKiller: @unchecked Sendable {
    let step: String
    let at: Int
    var n = 0
    let lock = NSLock()
    init(step: String, at: Int) { self.step = step; self.at = at }
    func reached(_ name: String) {
        guard name == step else { return }
        lock.lock(); n += 1; let k = n; lock.unlock()
        // A signal to itself is delivered on the way out of the kernel, not inside `kill`: this thread waits for it,
        // so nothing after the step runs.
        if k == at { kill(getpid(), SIGKILL); while true { pause() } }
    }
}

@Suite(.serialized) struct KillRecoveryByHand {
    static let env = ProcessInfo.processInfo.environment

    /// The child: runs one clean, put-back or free in the run folder, killed at its step or by the parent.
    @Test(.enabled(if: env["OORTCLEAN_KILL_CHILD"] != nil))
    func child() throws {
        let env = Self.env
        let run = try #require(KillRun(dir: env["OORTCLEAN_KILL_CHILD"]!))
        let step = env["OORTCLEAN_KILL_STEP"] ?? "timed"
        let killer = StepKiller(step: step, at: Int(env["OORTCLEAN_KILL_AT"] ?? "") ?? 1)
        var hook: (@Sendable (String) -> Void)? = nil
        if step != "timed" { hook = { @Sendable name in killer.reached(name) } }
        let e = run.engine(step: hook)
        let plan = run.plan()
        let folders = e.cleanFolders()
        if step == "timed" {
            // Tell the parent the work starts now: it waits for this on a FIFO, then kills at its chosen instant.
            let fd = open(run.dir + "/go", O_WRONLY)
            _ = write(fd, "g", 1)
            close(fd)
        }
        switch env["OORTCLEAN_KILL_MODE"] {
        case "free": _ = e.runAndFree(plan)
        case "hold": _ = e.run(plan, mode: .remove)
        default: for f in folders { _ = e.putBack(cleanFolder: f, mode: .remove) }
        }
        try "done".write(toFile: run.dir + "/child-done", atomically: false, encoding: .utf8)
    }

    @Test(.enabled(if: env["OORTCLEAN_KILL_TEST"] != nil))
    func killAtEveryStep() throws {
        let env = Self.env
        let rootEnv = try #require(env["OORTCLEAN_KILL_TEST"])
        let root = try #require(resolvedPath(rootEnv))
        let perKind = Int(env["OORTCLEAN_KILL_PER_KIND"] ?? "") ?? 30
        let n = Int(env["OORTCLEAN_KILL_ITEMS"] ?? "") ?? 40
        var args = ProcessInfo.processInfo.arguments
        if let k = args.firstIndex(of: "--filter"), k + 1 < args.count { args[k + 1] = "KillRecoveryByHand/child" }
        else { args += ["--filter", "KillRecoveryByHand/child"] }

        // How long a clean of n items takes here, for the random instants.
        let calib = try #require(KillRun(dir: root + "/calibrate"))
        calib.make(n, run: -1)
        var t0 = Date()
        let calDir = try #require(calib.engine().run(calib.plan(), mode: .remove).holdingFolder)
        let holdSpan = max(0.02, Date().timeIntervalSince(t0) * 1.2)
        t0 = Date()
        _ = calib.engine().freeNow(cleanFolder: calDir, mode: .remove)
        let freeSpan = holdSpan + max(0.01, Date().timeIntervalSince(t0) * 1.2)
        try? FileManager.default.removeItem(atPath: root + "/calibrate")

        var results: [String] = ["kill test: \(perKind) runs per kind, \(n) items a run, random instants within \(String(format: "%.3f", holdSpan)) s (holding) and \(String(format: "%.3f", freeSpan)) s (freeing)"]
        var failures = 0
        var byPhase: [String: (runs: Int, killed: Int, failed: Int, recovered: [String: Int])] = [:]
        var rng = SystemRandomNumberGenerator()
        var run = 0
        for kind in killKinds where env["OORTCLEAN_KILL_ONLY"].map({ $0 == kind.step }) ?? true {
            for j in 0..<perKind {
                run += 1
                let dir = root + "/run-\(run)"
                let r = try #require(KillRun(dir: dir))
                r.make(n, run: run)
                if kind.mode == "putBack" {
                    // A held clean, made here, for the child to put back.
                    let rep = r.engine().run(r.plan(), mode: .remove)
                    #expect(rep.items.allSatisfy { $0.status == .moved })
                }
                // Intents go 32 at a time, so a clean of n items writes them ceil(n / 32) times.
                let at = kind.step == "timed" ? 0 : kind.step == "beforeIntent" ? (j % ((n + 31) / 32)) + 1 : (j % n) + 1
                var cenv = env
                cenv["OORTCLEAN_KILL_TEST"] = nil
                cenv["OORTCLEAN_KILL_CHILD"] = dir
                cenv["OORTCLEAN_KILL_STEP"] = kind.step
                cenv["OORTCLEAN_KILL_AT"] = String(at)
                cenv["OORTCLEAN_KILL_MODE"] = kind.mode
                let p = Process()
                p.executableURL = URL(fileURLWithPath: args[0])
                p.arguments = Array(args.dropFirst())
                p.environment = cenv
                p.standardOutput = FileHandle(forWritingAtPath: "/dev/null")
                p.standardError = FileHandle(forWritingAtPath: "/dev/null")
                var delay = 0.0
                if kind.step == "timed" { mkfifo(dir + "/go", 0o600) }
                try p.run()
                if kind.step == "timed" {
                    // Blocks until the child opens its end and writes: the clean starts then.
                    let fd = open(dir + "/go", O_RDONLY)
                    var b: UInt8 = 0
                    _ = read(fd, &b, 1)
                    close(fd)
                    delay = Double.random(in: 0...(kind.mode == "free" ? freeSpan : holdSpan), using: &rng)
                    usleep(useconds_t(delay * 1_000_000))
                    kill(p.processIdentifier, SIGKILL)
                }
                p.waitUntilExit()
                let killed = p.terminationReason == .uncaughtSignal && p.terminationStatus == SIGKILL
                // Relaunch: a new engine on the same folder closes what the kill left open, then the checks.
                let e = r.engine()
                let found = e.recover() ?? []
                var bad = r.check(e, mayFree: kind.mode == "free")
                let then = run % 2 == 0 ? "putBack" : "free"
                if bad.isEmpty { bad += then == "putBack" ? r.putBackAll(e) : r.freeAll(e) }
                if bad.isEmpty, then == "putBack" {
                    // After the put-back every item not freed is at its place, the same.
                    bad += r.check(e, mayFree: kind.mode == "free")
                    let freed = r.journalFreed().union(r.listedAsHeld())
                    for it in r.items where lstatItem(it.path)?.st_ino != it.inode && !freed.contains(it.path) {
                        bad.append("\(it.path): not back after the put-back")
                    }
                }
                let rec = found.map(\.found.rawValue)
                var ph = byPhase[kind.phase, default: (0, 0, 0, [:])]
                ph.runs += 1
                if killed { ph.killed += 1 }
                if !bad.isEmpty { ph.failed += 1 }
                for x in rec { ph.recovered[x, default: 0] += 1 }
                byPhase[kind.phase] = ph
                results.append("run \(run) \(kind.mode) \(kind.step) at \(at)\(kind.step == "timed" ? String(format: " after %.4f s", delay) : "") "
                               + "killed \(killed) recovered \(rec) then \(then): " + (bad.isEmpty ? "ok" : "FAIL " + bad.joined(separator: "; ")))
                if bad.isEmpty { try? FileManager.default.removeItem(atPath: dir) } else { failures += 1 }
            }
        }
        results.append("")
        for k in killKinds.map(\.phase) {
            guard let ph = byPhase[k] else { continue }
            results.append("\(k): \(ph.runs) runs, \(ph.killed) killed, \(ph.failed) failed, recovery found \(ph.recovered.sorted { $0.key < $1.key })")
        }
        results.append("total: \(run) runs, \(failures) failed")
        let out = results.joined(separator: "\n")
        try out.write(toFile: root + "/kill-results.txt", atomically: true, encoding: .utf8)
        print(results.suffix(killKinds.count + 2).joined(separator: "\n"))
        #expect(failures == 0)
    }
}
