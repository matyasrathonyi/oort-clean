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
// The checks read the files and each receipt's raw log, not only the receipt as a reader folds it: a reader closes an
// open move by itself, so a check through it alone passes with recovery turned off. After recovery no raw log may hold
// a move or delete it opened and did not close. The swap kinds put another object in an item's place after its intent
// is written (and, for two of them, a third object in its place after the rename): that object is never freed and the
// item the person chose stays where the swap put it. Since 2026-12-07 a delete begins with a rename to the item's second
// name: kinds stop after that rename, inside the delete, and after a delete that could not finish (a locked file in one
// item, mode `freeLocked`); `deletingSwap` puts another object under the second name and kills, and fails when
// recovery's delete does not compare the object's identity. Since 2026-12-07 (a third review) `freeLocked` also kills
// after the failed delete is closed and runs once without a kill, and every item is compared whole (every file of a
// folder, by name and bytes): a hollow item put back by the engine before the kill landed was not noticed before.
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
    /// free: a clean that frees (`runAndFree`); freeLocked: the same with a locked file in one folder; hold: a clean
    /// that holds (`run`); putBack: a put-back of a held clean.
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
    .init(step: "free.afterFreeing", mode: "free", phase: "while freeing, after the deletes are named"),
    .init(step: "free.beforeFolder", mode: "free", phase: "while freeing, inside a folder's delete"),
    .init(step: "swap", mode: "free", phase: "swapped after the intent, killed after the rename (its place free)"),
    .init(step: "swapTaken", mode: "free", phase: "swapped after the intent, its place taken, killed after the rename"),
    .init(step: "swapHeld", mode: "free", phase: "swapped after the intent, its place taken, killed at the next item"),
    .init(step: "free.afterRename", mode: "free", phase: "while freeing, after the rename to the second name"),
    .init(step: "free.inside", mode: "free", phase: "while freeing, inside a delete (one entry gone)"),
    .init(step: "free.afterFailed", mode: "freeLocked", phase: "while freeing, after a delete that could not finish"),
    .init(step: "free.afterItem", mode: "freeLocked", phase: "while freeing with a locked item, after an item is closed"),
    .init(step: "end", mode: "freeLocked", phase: "a clean with a locked item, not killed"),
    .init(step: "deletingSwap", mode: "free", phase: "another object under the second name, killed after the rename"),
    .init(step: "timed", mode: "free", phase: "a random instant of a clean that frees"),
    .init(step: "timed", mode: "hold", phase: "a random instant of a clean that holds"),
]

/// A run's fake home and what it held before the child started.
final class KillRun {
    let home: BenchHome
    let dir: String
    /// `tree`: every file of the item by its path inside it ("" for a plain file), with its bytes.
    struct Item { var path: String; var inode: UInt64; var tree: [String: Data]; var folder: Bool }
    var items: [Item] = []
    /// What a swap kind did, as the child wrote it before it was killed: the item, where the swap put it, and the
    /// inode of the object swapped in.
    struct Swap { var path: String; var aside: String; var y: UInt64; var taken: Bool }
    var swap: Swap? {
        guard let t = try? String(contentsOfFile: dir + "/swap.txt", encoding: .utf8) else { return nil }
        let f = t.split(separator: "\n").map(String.init)
        guard f.count == 4, let y = UInt64(f[2]) else { return nil }
        return Swap(path: f[0], aside: f[1], y: y, taken: f[3] == "taken")
    }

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
                // A second entry, so a kill inside a delete can leave part of a folder.
                FileManager.default.createFile(atPath: p + "/more", contents: Data("more".utf8))
            } else {
                FileManager.default.createFile(atPath: p, contents: content)
            }
            items.append(Item(path: p, inode: lstatItem(p)!.st_ino, tree: tree(at: p, folder: folder), folder: folder))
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

    /// Every file of an item, by its path inside it. A folder that lost any file reads as another tree.
    func tree(at p: String, folder: Bool) -> [String: Data] {
        guard folder else { return FileManager.default.contents(atPath: p).map { ["": $0] } ?? [:] }
        var out: [String: Data] = [:]
        for rel in (try? FileManager.default.subpathsOfDirectory(atPath: p)) ?? [] {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: p + "/" + rel, isDirectory: &isDir), !isDir.boolValue {
                out[rel] = FileManager.default.contents(atPath: p + "/" + rel) ?? Data()
            }
        }
        return out
    }

    /// The item with a locked file (`freeLocked`): its delete can never finish.
    var lockedPath: String? { try? String(contentsOfFile: dir + "/locked.txt", encoding: .utf8) }

    /// Puts a locked file in the folder item `k`.
    func lock(folder k: Int) {
        let folders = items.indices.filter { items[$0].folder }
        let i = folders[k % folders.count]
        let it = items[i]
        FileManager.default.createFile(atPath: it.path + "/locked", contents: Data("locked".utf8))
        items[i].tree = tree(at: it.path, folder: true)
        chflags(it.path + "/locked", UInt32(UF_IMMUTABLE))
        try? it.path.write(toFile: dir + "/locked.txt", atomically: false, encoding: .utf8)
    }

    /// Unlocks every locked file in the run's folder, wherever it is now, so the folder can be removed.
    static func unlockAll(_ dir: String) {
        guard let en = FileManager.default.enumerator(atPath: dir) else { return }
        while let rel = en.nextObject() as? String {
            if (rel as NSString).lastPathComponent == "locked" { chflags(dir + "/" + rel, 0) }
        }
    }

    /// Names in an items folder that a receipt lists as held, or as a delete that began (its second name).
    static func listedNames(_ r: Receipt) -> Set<String> {
        Set(r.entries.filter { !$0.putBack }.map(\.heldName)
            + (r.freedEntries ?? []).filter { $0.freeing == true }.map { Receipt.deletingName($0.heldName) })
    }

    /// Second names of the locked item's begun delete: allowed to stay, since that delete can never finish.
    func lockedLeft(_ f: String) -> Set<String> {
        guard let lp = lockedPath, let r = try? Receipt.read(cleanFolder: f) else { return [] }
        return Set((r.freedEntries ?? []).filter { $0.freeing == true && $0.originalPath == lp }.map { Receipt.deletingName($0.heldName) })
    }

    /// True when a raw log names the locked item's delete as begun: a `notDeleted` line, or its second name on the disk.
    func lockedDeleteBegan() -> Bool {
        guard let lp = lockedPath else { return false }
        for (f, lines) in rawLogs() {
            guard let n = lines.first(where: { $0.t == .intent && $0.entry?.originalPath == lp })?.n else { continue }
            if lines.contains(where: { $0.n == n && $0.t == .notDeleted }) || lstatItem(f + "/items/" + Receipt.deletingName(n)) != nil { return true }
        }
        return false
    }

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

    /// Each clean folder's raw log, as written: no reader closes anything.
    func rawLogs() -> [(folder: String, lines: [ReceiptLogLine])] {
        e(home.holding).compactMap { n in
            let f = home.holding + "/" + n
            guard let d = FileManager.default.contents(atPath: f + "/" + Receipt.logFileName) else { return nil }
            return (f, (try? Receipt.lines(d)) ?? [])
        }
    }

    func e(_ p: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: p)) ?? []).filter { !$0.hasPrefix(".") }.sorted() }

    /// Moves and deletes a raw log opened and did not close. Empty after recovery.
    func openInRawLogs() -> [String] {
        var bad: [String] = []
        for (f, lines) in rawLogs() {
            var last: [String: ReceiptLogLine.Kind] = [:]
            for l in lines { if let n = l.n { last[n] = l.t } }
            let open = last.filter { [.intent, .backIntent, .rehold, .freeing].contains($0.value) }.keys.sorted()
            if !open.isEmpty { bad.append("\((f as NSString).lastPathComponent): raw log leaves open \(open)") }
        }
        return bad
    }

    /// Paths whose delete a raw log names (`freeing`): the person chose to free them.
    func rawFreeing() -> Set<String> {
        var out = Set<String>()
        for (_, lines) in rawLogs() {
            var path: [String: String] = [:]
            for l in lines {
                if l.t == .intent, let n = l.n, let en = l.entry { path[n] = en.originalPath }
                if l.t == .freeing, let n = l.n, let p = path[n] { out.insert(p) }
            }
        }
        return out
    }

    /// The swapped-in object, after recovery: at its place (moved back, and only when nothing took the place), or held
    /// and marked in the raw log as not chosen. Never gone.
    func checkSwap() -> [String] {
        guard let sw = swap else { return [] }
        var bad: [String] = []
        if lstatItem(sw.aside)?.st_ino == nil { bad.append("swap: the chosen item is gone from where the swap put it") }
        let atPlace = lstatItem(sw.path)?.st_ino == sw.y
        var heldAs: [(String, String)] = []
        for f in e(home.holding) {
            for n in e(home.holding + "/" + f + "/" + Receipt.itemsFolder) where lstatItem(home.holding + "/" + f + "/items/" + n)?.st_ino == sw.y {
                heldAs.append((f, n))
            }
        }
        if atPlace == !heldAs.isEmpty { bad.append("swap: the swapped-in object is at its place \(atPlace) and held \(heldAs.count) times") }
        if atPlace && sw.taken { bad.append("swap: moved back over the object that took its place") }
        for (f, n) in heldAs {
            let lines = rawLogs().first { $0.folder == home.holding + "/" + f }?.lines.filter { $0.n == n } ?? []
            guard let last = lines.last, last.t == .held, last.swap == true, last.identity?.inode == sw.y else {
                bad.append("swap: held as \(n) without its mark in the raw log: \(lines.last.map { "\($0.t.rawValue)" } ?? "none")"); continue
            }
            guard let r = try? Receipt.read(cleanFolder: home.holding + "/" + f), r.entries.contains(where: { $0.heldName == n && $0.swapped == true && !$0.putBack }) else {
                bad.append("swap: held as \(n) and not listed as swapped"); continue
            }
        }
        return bad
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
            let listed = Self.listedNames(r)
            let unlisted = present.subtracting(listed)
            if !unlisted.isEmpty { bad.append("\(n): held but not listed: \(unlisted.sorted())") }
            for en in r.entries where !en.putBack && present.contains(en.heldName) && en.swapped != true {
                heldAt[en.originalPath, default: []].append((f, en.heldName))
            }
        }
        let freedInJournal = journalFreed()
        let listed = listedAsHeld()
        let chosenToFree = rawFreeing()
        let sw = swap
        for it in items {
            var places = 0
            // The item a swap took away is where the swap put it, untouched.
            let place = sw?.path == it.path ? sw!.aside : it.path
            if let st = lstatItem(place), st.st_ino == it.inode {
                if tree(at: place, folder: it.folder) == it.tree { places += 1 } else { bad.append("\(it.path): changed in place (hollow?)") }
            }
            for h in heldAt[it.path] ?? [] {
                let p = h.folder + "/" + Receipt.itemsFolder + "/" + h.name
                if lstatItem(p)?.st_ino == it.inode, tree(at: p, folder: it.folder) == it.tree { places += 1 }
                else { bad.append("\(it.path): held as \(h.name) but not the same item") }
            }
            if places > 1 { bad.append("\(it.path): in \(places) places") }
            if places == 0 {
                if !mayFree { bad.append("\(it.path): lost") }
                else if !listed.contains(it.path) && !freedInJournal.contains(it.path) && !chosenToFree.contains(it.path) {
                    bad.append("\(it.path): freed without being listed")
                }
            }
        }
        return bad + checkSwap()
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
                // The swapped-in object cannot go back while something else has its place: it stays held and says so.
                if let sw = swap, sw.taken, o.path == sw.path, o.reasons.contains(where: { $0.code == "destinationExists" }) { continue }
                bad.append("put back \(o.path): \(o.status) \(o.reasons.map(\.code))")
            }
            let locked = lockedLeft(f)
            let left = ((try? FileManager.default.contentsOfDirectory(atPath: f + "/" + Receipt.itemsFolder)) ?? []).filter {
                lstatItem(f + "/items/" + $0)?.st_ino != swap?.y && !locked.contains($0)
            }
            if !left.isEmpty { bad.append("\(f): still holds \(left.sorted()) after the put-back") }
        }
        return bad
    }

    /// Frees every held clean. Empty: each was freed, and its items folder is empty.
    func freeAll(_ e: RemovalEngine) -> [String] {
        var bad: [String] = []
        for f in e.cleanFolders() {
            let rep = e.freeNow(cleanFolder: f, mode: .remove)
            for o in rep.items where o.status != .freed {
                if o.path == swap?.path, o.reasons == [RemovalEngine.notChosen] { continue }
                // The locked item's delete can never finish: it says so and is not put back.
                if o.path == lockedPath, o.reasons.map(\.code) == ["freeFailed", "notDeleted"] { continue }
                bad.append("free \(o.path): \(o.status) \(o.reasons.map(\.code))")
            }
            let all = (try? FileManager.default.contentsOfDirectory(atPath: f + "/" + Receipt.itemsFolder)) ?? []
            let locked = lockedLeft(f)
            let left = all.filter { lstatItem(f + "/items/" + $0)?.st_ino != swap?.y && !locked.contains($0) }
            if !left.isEmpty { bad.append("\(f): still holds \(left.sorted()) after the free") }
            if left.count == all.count, let r = try? e.receipt(cleanFolder: f), !r.freed, !r.entries.allSatisfy(\.putBack) { bad.append("\(f): not marked freed") }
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

/// The swap kinds: at the `at`th intent's move, puts the item aside and another object Y in its place before the rename.
/// `swap` kills right after the rename; `swapTaken` first puts a third object at the place, then kills; `swapHeld` puts
/// the third object and kills at the next item's check, so the engine itself finds the swap and holds Y.
final class SwapKiller: @unchecked Sendable {
    let kind: String
    let at: Int
    let paths: [String]
    let dir: String
    var n = 0
    var swapped = false
    let lock = NSLock()
    init(kind: String, at: Int, paths: [String], dir: String) { self.kind = kind; self.at = at; self.paths = paths; self.dir = dir }
    func reached(_ name: String) {
        lock.lock(); defer { lock.unlock() }
        if name == "afterIntent" {
            n += 1
            guard n == at else { return }
            let p = paths[at - 1], aside = dir + "/aside"
            rename(p, aside)
            mkdir(p, 0o700)
            FileManager.default.createFile(atPath: p + "/fresh", contents: Data("swapped in".utf8))
            let y = lstatItem(p)!.st_ino
            try? [p, aside, String(y), kind == "swap" ? "free" : "taken"].joined(separator: "\n").write(toFile: dir + "/swap.txt", atomically: false, encoding: .utf8)
            swapped = true
        } else if name == "afterRename", swapped, n == at {
            if kind != "swap" {
                let p = paths[at - 1]
                mkdir(p, 0o700)
                FileManager.default.createFile(atPath: p + "/taken", contents: Data("took the place".utf8))
            }
            if kind != "swapHeld" { kill(getpid(), SIGKILL); while true { pause() } }
        } else if name == "beforeCheck", swapped, kind == "swapHeld" {
            kill(getpid(), SIGKILL); while true { pause() }
        }
    }
}

/// `deletingSwap`: at the `at`th rename of a held item to its second name, puts that item aside and another object Y
/// under the second name, then kills. Recovery must keep Y (held, marked swapped), never delete it.
final class DeletingSwapKiller: @unchecked Sendable {
    let at: Int
    let holding: String
    let dir: String
    var n = 0
    init(at: Int, holding: String, dir: String) { self.at = at; self.holding = holding; self.dir = dir }
    func reached(_ name: String) {
        guard name == "free.afterRename" else { return }
        n += 1
        guard n == at else { return }
        for c in (try? FileManager.default.contentsOfDirectory(atPath: holding)) ?? [] {
            let f = holding + "/" + c
            guard let r = try? Receipt.read(cleanFolder: f) else { continue }
            for e in r.freedEntries ?? [] where e.freeing == true {
                let second = f + "/items/" + Receipt.deletingName(e.heldName)
                let aside = dir + "/aside"
                guard rename(second, aside) == 0 else { continue }
                mkdir(second, 0o700)
                FileManager.default.createFile(atPath: second + "/fresh", contents: Data("swapped in".utf8))
                let y = lstatItem(second)!.st_ino
                try? [e.originalPath, aside, String(y), "free"].joined(separator: "\n").write(toFile: dir + "/swap.txt", atomically: false, encoding: .utf8)
                kill(getpid(), SIGKILL); while true { pause() }
            }
        }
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
        let plan = run.plan()
        if step == "deletingSwap" {
            let swapper = DeletingSwapKiller(at: killer.at, holding: run.home.holding, dir: run.dir)
            hook = { @Sendable name in swapper.reached(name) }
        } else if step.hasPrefix("swap") {
            let swapper = SwapKiller(kind: step, at: killer.at, paths: plan.items.map(\.path), dir: run.dir)
            hook = { @Sendable name in swapper.reached(name) }
        } else if step != "timed" {
            hook = { @Sendable name in killer.reached(name) }
        }
        let e = run.engine(step: hook)
        let folders = e.cleanFolders()
        if step == "timed" {
            // Tell the parent the work starts now: it waits for this on a FIFO, then kills at its chosen instant.
            let fd = open(run.dir + "/go", O_WRONLY)
            _ = write(fd, "g", 1)
            close(fd)
        }
        switch env["OORTCLEAN_KILL_MODE"] {
        case "free", "freeLocked": _ = e.runAndFree(plan)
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
                if kind.mode == "freeLocked" { r.lock(folder: j) }
                // Intents go 32 at a time, so a clean of n items writes them ceil(n / 32) times.
                let folders = (0..<n).filter { $0 % 4 != 3 }.count
                let at = switch kind.step {
                case "timed": 0
                case "beforeIntent", "free.afterFreeing": (j % ((n + 31) / 32)) + 1
                case "free.beforeFolder", "free.inside": (j % folders) + 1
                case "free.afterFailed": 1
                default: (j % n) + 1
                }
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
                let mayFree = kind.mode == "free" || kind.mode == "freeLocked"
                var bad = r.openInRawLogs() + r.check(e, mayFree: mayFree)
                // Once the locked item's delete began it is never listed as held, so it is never put back hollow. A kill
                // before it began leaves it held and whole (`check` compares every file).
                if let lp = r.lockedPath, r.lockedDeleteBegan(), r.listedAsHeld().contains(lp) { bad.append("\(lp): a begun delete is listed as held") }
                let then = run % 2 == 0 ? "putBack" : "free"
                if bad.isEmpty { bad += then == "putBack" ? r.putBackAll(e) : r.freeAll(e) }
                if bad.isEmpty, then == "putBack" {
                    // After the put-back every item not freed is at its place, the same.
                    bad += r.check(e, mayFree: mayFree)
                    let freed = r.journalFreed().union(r.listedAsHeld()).union(r.rawFreeing())
                    for it in r.items where lstatItem(it.path)?.st_ino != it.inode && !freed.contains(it.path) && it.path != r.swap?.path {
                        bad.append("\(it.path): not back after the put-back")
                    }
                }
                // A free never takes the swapped-in object.
                if bad.isEmpty, then == "free" { bad += r.checkSwap() }
                let rec = found.map(\.found.rawValue)
                var ph = byPhase[kind.phase, default: (0, 0, 0, [:])]
                ph.runs += 1
                if killed { ph.killed += 1 }
                if !bad.isEmpty { ph.failed += 1 }
                for x in rec { ph.recovered[x, default: 0] += 1 }
                byPhase[kind.phase] = ph
                results.append("run \(run) \(kind.mode) \(kind.step) at \(at)\(kind.step == "timed" ? String(format: " after %.4f s", delay) : "") "
                               + "killed \(killed) recovered \(rec) then \(then): " + (bad.isEmpty ? "ok" : "FAIL " + bad.joined(separator: "; ")))
                KillRun.unlockAll(dir)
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
