// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The person's Scan as they wait for it (docs/PERFORMANCE.md, "The scan's motion"): from the press to Junk's result and
// to the Overview's fresh Map, through the app's own models, headless, with the Map rebuilt whenever its inputs change,
// as the window's `.task(id: mapInputs)` does. Reads this Mac read-only; writes only in a temporary support folder.
// Never removes.
//
//   oortclean-shots --scan-bench <junk|full> [--runs N]
//
// junk: Junk's read alone (the rules and what each item frees). full: the Overview's walk of the whole disk with Junk
// beside it, as "Scan again" starts them. One JSON line per run: wall seconds to each result, the process's CPU seconds
// over the run, how many times the Map was rebuilt, the main thread's longest stall, and the CPU the process used in the
// two seconds after the last result (an idle app uses none).

import AppKit
import Darwin
import OortCleanCore
import OortCleanUI

@MainActor enum ScanBench {
    static func cpu() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
        return s(u.ru_utime) + s(u.ru_stime)
    }

    static func run(_ args: [String]) async {
        let scenario = args.dropFirst().first ?? "junk"
        let runs = args.firstIndex(of: "--runs").flatMap { args.indices.contains($0 + 1) ? Int(args[$0 + 1]) : nil } ?? 3
        for i in 0...runs {
            let support = (NSTemporaryDirectory() as NSString).appendingPathComponent("oortclean-scan-bench-" + UUID().uuidString)
            try? FileManager.default.createDirectory(atPath: support, withIntermediateDirectories: true)
            let s = sealed(try! Services.live(home: NSHomeDirectory(), support: support, preferences: .memory, openSettings: { _ in }))
            let m = AppModel(services: s)
            final class Flag: @unchecked Sendable { var on = true }
            let running = Flag()
            var worstStall = 0.0, rebuilds = 0
            let ticker = Task { @MainActor in
                var inputs: AnyHashable?
                while running.on {
                    let t = monotonicSeconds()
                    try? await Task.sleep(for: .milliseconds(5))
                    worstStall = max(worstStall, monotonicSeconds() - t - 0.005)
                    // What `AppModel.mapInputs` is made of, from outside the module.
                    let now = AnyHashable([AnyHashable(m.overview.revision), AnyHashable(m.overview.scannedAt), AnyHashable(m.junk.ticked),
                                           AnyHashable(m.junk.phase == .ready), AnyHashable(m.junk.held.count)])
                    if now != inputs { inputs = now; rebuilds += 1; await m.refreshMap() }
                }
            }
            let load = AppsPageBench.loadAverage()
            let c0 = cpu(), t0 = monotonicSeconds()
            var junkAt: Double?, overviewAt: Double?
            switch scenario {
            case "full":
                let o = m.overview
                let walk = Task { await o.scan() }
                let junk = Task { await m.junk.scan() }
                await junk.value
                junkAt = monotonicSeconds() - t0
                await walk.value
                overviewAt = monotonicSeconds() - t0
            default:
                await m.junk.scan()
                junkAt = monotonicSeconds() - t0
            }
            // Whatever the Map does with the last result, it does now.
            try? await Task.sleep(for: .milliseconds(200))
            let c1 = cpu(), t1 = monotonicSeconds()
            try? await Task.sleep(for: .seconds(2))
            let idle = cpu() - c1
            running.on = false
            _ = await ticker.value
            m.overview.stop()
            try? FileManager.default.removeItem(atPath: support)
            // The first run warms the caches and is not counted.
            guard i > 0 else { continue }
            let line: [String: Any] = [
                "scenario": scenario, "run": i, "junk": AppsPageBench.r3(junkAt ?? 0), "overview": AppsPageBench.r3(overviewAt ?? 0),
                "cpu": AppsPageBench.r3(c1 - c0), "wall": AppsPageBench.r3(t1 - t0), "mapRebuilds": rebuilds,
                "worstMainStall": AppsPageBench.r3(worstStall), "idleCpuAfter2s": AppsPageBench.r3(idle),
                "canGo": m.junk.total, "found": m.junk.found, "load1": AppsPageBench.r3(load),
            ]
            let d = try! JSONSerialization.data(withJSONObject: line, options: [.sortedKeys])
            print(String(decoding: d, as: UTF8.self))
        }
    }
}
