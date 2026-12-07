// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// `oortclean bench`: repeats the scans the app makes and prints the median and range. Read-only.

import Darwin
import Foundation
import OortCleanCore

struct BenchStats: Encodable {
    let target: String
    let root: String
    let runs: Int
    /// Wall seconds of each measured run, in order.
    let seconds: [Double]
    let median: Double
    let min: Double
    let max: Double
    /// Process CPU seconds per run, median.
    let userMedian: Double
    let systemMedian: Double
    let entries: Int
    let folders: Int
    let allocated: Int64
    /// du's figure: hard links once, clones each on their own.
    let allocatedClonesSeparately: Int64
    /// True when every run found the same entries and bytes.
    let stable: Bool
    let loadBefore: [Double]
}

struct BenchOutput: Encodable {
    let machine: String
    let cores: String
    let os: String
    let threads: Int
    let peakFootprintMB: Double
    let targets: [BenchStats]
    var feel: [TimingStats] = []
}

func loadAverages() -> [Double] {
    var l = [Double](repeating: 0, count: 3)
    getloadavg(&l, 3)
    return l
}

func cpuTimes() -> (Double, Double) {
    var u = rusage()
    getrusage(RUSAGE_SELF, &u)
    func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
    return (s(u.ru_utime), s(u.ru_stime))
}

/// The most memory this process has used, as Activity Monitor's Memory column counts it.
func peakFootprintBytes() -> UInt64 {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return kr == KERN_SUCCESS ? UInt64(info.ledger_phys_footprint_peak) : 0
}

func sysctlString(_ name: String) -> String {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "" }
    var buf = [CChar](repeating: 0, count: size)
    guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return "" }
    return String(cString: buf)
}

func sysctlInt(_ name: String) -> Int {
    var v: Int32 = 0
    var size = MemoryLayout<Int32>.size
    return sysctlbyname(name, &v, &size, nil, 0) == 0 ? Int(v) : 0
}

func median(_ xs: [Double]) -> Double {
    let s = xs.sorted()
    if s.isEmpty { return 0 }
    return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
}

/// Runs nothing, so the benchmark times the scan and the arithmetic, not tmutil.
struct NoCommands: CommandRunner {
    struct Skipped: Error {}
    func run(executable: String, arguments: [String], environment: [String: String]) throws -> CommandResult { throw Skipped() }
}

/// One target: a name, a root, and how to scan it once.
struct BenchTarget {
    let name: String
    let root: String
    let run: () -> ScanResult
}

func benchTargets(names: [String], tree: String?, home: String, threads: Int) -> [BenchTarget] {
    var out: [BenchTarget] = []
    for n in names {
        switch n {
        case "synth":
            guard let tree else { continue }
            var o = ScanOptions(); o.threads = threads
            out.append(BenchTarget(name: n, root: tree) { Scanner(options: o).scan(tree) })
        case "applications":
            var o = ScanOptions(); o.threads = threads
            out.append(BenchTarget(name: n, root: "/Applications") { Scanner(options: o).scan("/Applications") })
        case "home":
            // The home folder as the app scans it: the folders macOS guards with a prompt are not entered.
            var o = ScanOptions(); o.threads = threads
            o.avoid = ProtectedPlaces.toAvoid(home: home) + (tree.map { [$0] } ?? [])
            out.append(BenchTarget(name: n, root: home) { Scanner(options: o).scan(home) })
        case "home-again", "overview-again":
            // A full scan again with the earlier scan's state at hand: unchanged large files keep their private
            // size. The app does this when the event history cannot be used.
            let isHome = n == "home-again"
            guard let volume = try? VolumeFacts.read(path: home) else { continue }
            let setup = OverviewReader.scanSetup(home: home, volume: volume, threads: threads)
            let root = isHome ? home : setup.root
            var o = setup.options
            if isHome { o.avoid = ProtectedPlaces.toAvoid(home: home) }
            if let tree { o.avoid.append(root == "/" || tree.hasPrefix(root + "/") ? tree : root + tree) }
            let opts = o
            final class Prior: @unchecked Sendable { var state: ScanState? }
            let prior = Prior()
            out.append(BenchTarget(name: n, root: root) {
                let r = Scanner(options: opts).scan(root, prior: prior.state)
                prior.state = r.state
                return r
            })
        case "overview":
            // The whole volume and the four bands, as the app's Overview reads them.
            guard let volume = try? VolumeFacts.read(path: home) else { continue }
            let setup = OverviewReader.scanSetup(home: home, volume: volume, threads: threads)
            let root = setup.root
            var o = setup.options
            // The generated tree is not part of the Mac the app sees.
            if let tree { o.avoid.append(root == "/" || tree.hasPrefix(root + "/") ? tree : root + tree) }
            out.append(BenchTarget(name: n, root: root) {
                let r = Scanner(options: o).scan(root)
                let t0 = monotonicSeconds()
                _ = OverviewBuilder.build(volume: volume, snapshots: SnapshotList.read(mountPoint: root, runner: NoCommands(), home: home),
                                          scan: r, home: home)
                var timed = r
                timed.seconds += monotonicSeconds() - t0
                return timed
            })
        default:
            fail("unknown bench target \(n)")
        }
    }
    return out
}

@MainActor func runBench(runs: Int, tree: String?, only: [String], json: Bool, threads: Int, home: String, storeDir: String?) -> BenchOutput {
    let feelParts = only.contains("feel") ? ["first-scan", "launch"] : only.filter { $0 == "first-scan" || $0 == "launch" }
    let feel = feelParts.isEmpty ? [] : runFeelBench(runs: runs, home: home, threads: threads, avoidTree: tree, parts: feelParts, storeDir: storeDir)
    if !json {
        for f in feel {
            print(String(format: "%@ %@: median %.1f %@ (range %.1f to %.1f)", f.target as NSString, f.metric as NSString, f.median,
                         f.unit as NSString, f.min, f.max))
        }
    }
    var feelAll = feel
    if only.contains("apps") {
        let t = runAppsBench(runs: runs, tree: tree, home: home)
        if !json {
            for f in t {
                print(String(format: "%@ %@: median %.3f %@ (range %.3f to %.3f)", f.target as NSString, f.metric as NSString, f.median,
                             f.unit as NSString, f.min, f.max))
            }
        }
        feelAll += t
    }
    var stats: [BenchStats] = []
    for target in benchTargets(names: only.filter { !["feel", "first-scan", "launch", "apps"].contains($0) }, tree: tree, home: home, threads: threads) {
        _ = target.run()  // warm-up, not counted
        var secs: [Double] = [], users: [Double] = [], syss: [Double] = [], loads: [Double] = []
        var last: ScanResult?
        var stable = true
        for _ in 0..<runs {
            loads.append(loadAverages()[0])
            let (u0, s0) = cpuTimes()
            let r = target.run()
            let (u1, s1) = cpuTimes()
            secs.append(r.seconds); users.append(u1 - u0); syss.append(s1 - s0)
            if let l = last, l.totals.entries != r.totals.entries || l.totals.allocated != r.totals.allocated { stable = false }
            last = r
        }
        guard let r = last else { continue }
        let s = BenchStats(target: target.name, root: target.root, runs: runs, seconds: secs, median: median(secs),
                           min: secs.min() ?? 0, max: secs.max() ?? 0, userMedian: median(users), systemMedian: median(syss),
                           entries: r.totals.entries, folders: r.totals.folders, allocated: r.totals.allocated,
                           allocatedClonesSeparately: r.totals.allocatedClonesSeparately, stable: stable, loadBefore: loads)
        stats.append(s)
        if !json {
            print(String(format: "%@ median %.3f s (range %.3f to %.3f), user %.2f s, sys %.2f s, %d entries, %@, %@, load %.1f to %.1f",
                         target.name.padding(toLength: 13, withPad: " ", startingAt: 0) as NSString, s.median, s.min, s.max, s.userMedian, s.systemMedian, s.entries,
                         ByteCountFormatter.string(fromByteCount: s.allocated, countStyle: .file) as NSString,
                         (stable ? "stable" : "changed during runs") as NSString, loads.min() ?? 0, loads.max() ?? 0))
        }
    }
    let os = ProcessInfo.processInfo.operatingSystemVersion
    let out = BenchOutput(machine: sysctlString("hw.model"),
                          cores: "\(sysctlInt("hw.perflevel0.physicalcpu")) \(sysctlString("hw.perflevel0.name")) + \(sysctlInt("hw.perflevel1.physicalcpu")) \(sysctlString("hw.perflevel1.name"))",
                          os: "macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)", threads: threads,
                          peakFootprintMB: Double(peakFootprintBytes()) / 1_048_576, targets: stats, feel: feelAll)
    if !json {
        print(String(format: "%@, %@, %@, %d threads, peak memory %.1f MB", out.machine as NSString, out.cores as NSString,
                     out.os as NSString, threads, out.peakFootprintMB))
    }
    return out
}

// MARK: the Apps tab

/// The Apps tab's whole read (`AppsReader.read`): the first in this process, then `runs` more. With `tree`, the apps in
/// `tree/Applications` with `tree/home` as the home folder, no app counted as running and Launch Services not asked;
/// else this Mac's app folders as the app reads them. Prints the app count and total so a change shows.
func runAppsBench(runs: Int, tree: String?, home: String) -> [TimingStats] {
    guard let rules = try? AppRuleLoader.loadBundled() else { return [] }
    var reader: AppsReader
    if let tree {
        reader = AppsReader(rules: rules, home: tree + "/home", fullDiskAccess: false, running: (ids: [], executables: []))
        reader.appFoldersOverride = [tree + "/Applications"]
    } else {
        reader = LaunchServicesLookup.reader(rules: rules, home: home, fullDiskAccess: ProtectedPlaces.fullDiskAccessGranted())
    }
    var first = 0.0, again: [Double] = []
    var counts = Set<String>()
    var last: AppsReport?
    for i in 0...max(1, runs) {
        let t0 = monotonicSeconds()
        let r = reader.read()
        last = r
        let dt = monotonicSeconds() - t0
        if i == 0 { first = dt } else { again.append(dt) }
        counts.insert("\(r.apps.count) apps, \(r.apps.reduce(0) { $0 + $1.trueSize }) bytes, \(r.leftovers.count) leftovers")
    }
    // `--dump FILE`: the last report in a fixed order, timing taken out, to compare two builds' reads.
    if let i = CommandLine.arguments.firstIndex(of: "--dump"), i + 1 < CommandLine.arguments.count, var r = last {
        r.seconds = 0
        r.apps.sort { $0.bundle.path < $1.bundle.path }
        r.leftovers.sort { $0.bundleId < $1.bundleId }
        for k in r.leftovers.indices { r.leftovers[k].parts.sort { $0.path < $1.path } }
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .prettyPrinted]
        try? e.encode(r).write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
    }
    FileHandle.standardError.write(Data(("apps: " + counts.sorted().joined(separator: " | ") + (counts.count == 1 ? ", stable" : ", changed during runs") + "\n").utf8))
    var out = [timing("apps", "first read in this process", "s", [first]), timing("apps", "read again", "s", again)]
    // The app keeps folder sizes between reads (`AppSizeCache`): a read with an empty cache, then reads that use it.
    if CommandLine.arguments.contains("--no-cache") { return out }
    let cache = AppSizeCache()
    reader.sizeCache = cache
    var kept: [Double] = []
    var line = ""
    for i in 0...max(1, runs) {
        let t0 = monotonicSeconds()
        let r = reader.read()
        let dt = monotonicSeconds() - t0
        if i > 0 { kept.append(dt) }
        line = "\(r.apps.count) apps, \(r.apps.reduce(0) { $0 + $1.trueSize }) bytes; \(cache.lastKept) folder sizes kept, \(cache.lastWalked) walked (\(cache.lastReason))"
    }
    FileHandle.standardError.write(Data(("apps with kept sizes: " + line + "\n").utf8))
    out.append(timing("apps", "read again, sizes kept", "s", kept))
    return out
}

// MARK: how fast it feels

struct TimingStats: Encodable {
    let target: String
    let metric: String
    let unit: String
    let values: [Double]
    let median: Double
    let min: Double
    let max: Double
}

func timing(_ target: String, _ metric: String, _ unit: String, _ v: [Double]) -> TimingStats {
    TimingStats(target: target, metric: metric, unit: unit, values: v, median: median(v), min: v.min() ?? 0, max: v.max() ?? 0)
}

/// A store in a temporary folder of this run, removed at the end, so the benchmark never touches the app's own.
func benchStore() -> IndexStore {
    IndexStore(directory: NSTemporaryDirectory() + "oortclean-bench-\(getpid())")
}

/// Runs one session to its end on the main thread's run loop, as the app would, and records when each kind of
/// update arrived and how long the main thread spent on each. A 120 Hz timer on the main thread records how late
/// it fired, which is what a dropped frame would be.
@MainActor final class SessionProbe {
    var firstSaved: Double?, firstProgress: Double?, ready: Double?
    var readySource = ""
    var progressCount = 0
    var handlerMax = 0.0
    var timerLateMax = 0.0
    var timerTicks = 0
    var shown: Overview?
    var shownParts: [OverviewPart] = []
    var done = false

    func run(_ session: OverviewSession, force: Bool) {
        let t0 = monotonicSeconds()
        let period = 1.0 / 120
        var expected = monotonicSeconds() + period
        let timer = Timer(timeInterval: period, repeats: true) { _ in
            MainActor.assumeIsolated {
                let now = monotonicSeconds()
                self.timerLateMax = Swift.max(self.timerLateMax, now - expected)
                self.timerTicks += 1
                expected = now + period
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        let stream = session.updates(forceFullScan: force)
        Task { @MainActor in
            for await u in stream {
                let h0 = monotonicSeconds()
                // What the interface does with each value: keep it for the next frame.
                switch u {
                case .saved(let o, _, _): if firstSaved == nil { firstSaved = h0 - t0 }; shown = o
                case .progress(let p): if firstProgress == nil { firstProgress = h0 - t0 }; progressCount += 1; shownParts = p.parts
                case .ready(let o, let src, _): ready = h0 - t0; readySource = src.rawValue; shown = o
                case .failed: ready = h0 - t0; readySource = "failed"
                }
                handlerMax = Swift.max(handlerMax, monotonicSeconds() - h0)
            }
            done = true
        }
        while !done { _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05)) }
        timer.invalidate()
    }
}

@MainActor func runFeelBench(runs: Int, home: String, threads: Int, avoidTree: String?, parts: [String], storeDir: String?) -> [TimingStats] {
    let store = storeDir.map { IndexStore(directory: $0) } ?? benchStore()
    defer { if storeDir == nil { store.removeAll(); rmdir(store.directory) } }
    func session() -> OverviewSession {
        let s = OverviewSession(home: home, store: store)
        s.watchChanges = false
        s.threads = threads
        if let avoidTree { s.extraAvoid = [avoidTree] }
        return s
    }
    var out: [TimingStats] = []
    if parts.contains("first-scan") {
    // A first-ever scan: no saved index. Time to the first partial result and to the full one.
    var firstPartial: [Double] = [], fullReady: [Double] = [], updates: [Double] = []
    var handler: [Double] = [], late: [Double] = []
    for _ in 0..<runs {
        store.removeAll()
        let p = SessionProbe()
        p.run(session(), force: true)
        firstPartial.append((p.firstProgress ?? .nan) * 1000); fullReady.append((p.ready ?? .nan) * 1000)
        updates.append(Double(p.progressCount)); handler.append(p.handlerMax * 1000); late.append(p.timerLateMax * 1000)
    }
    out += [timing("first-scan", "first partial result", "ms", firstPartial), timing("first-scan", "full result", "ms", fullReady),
            timing("first-scan", "partial updates", "count", updates),
            timing("first-scan", "longest main-thread handler", "ms", handler), timing("first-scan", "120 Hz timer, latest firing", "ms", late)]
    }
    guard parts.contains("launch") else { return out }
    // Make the saved index once if there is none. Not timed.
    if (try? FileManager.default.contentsOfDirectory(atPath: store.directory))?.contains(where: { $0.hasSuffix(".ocindex") }) != true {
        SessionProbe().run(session(), force: true)
    }
    var handler: [Double] = [], late: [Double] = []
    // A launch with a saved index: time to the saved Overview, and to the fresh one from the event history.
    var saved: [Double] = [], replay: [Double] = []
    var source = ""
    for _ in 0..<runs {
        let p = SessionProbe()
        p.run(session(), force: false)
        saved.append((p.firstSaved ?? .nan) * 1000); replay.append((p.ready ?? .nan) * 1000)
        handler.append(p.handlerMax * 1000); late.append(p.timerLateMax * 1000); source = p.readySource
    }
    out += [timing("launch", "saved Overview shown", "ms", saved), timing("launch", "fresh Overview (\(source))", "ms", replay),
            timing("launch", "longest main-thread handler", "ms", handler), timing("launch", "120 Hz timer, latest firing", "ms", late)]
    if let st = try? FileManager.default.contentsOfDirectory(atPath: store.directory) {
        let bytes = st.reduce(0) { $0 + ((try? FileManager.default.attributesOfItem(atPath: store.directory + "/" + $1)[.size] as? Int) ?? 0) }
        out.append(timing("launch", "saved index and Overview on disk", "MB", [Double(bytes) / 1_048_576]))
    }
    return out
}
