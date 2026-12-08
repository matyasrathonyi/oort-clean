// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The Apps page as the person waits for it, not the read alone (docs/PERFORMANCE.md, "The Apps page"). From the
// moment they ask (Scan pressed, or the Apps page asked to read again) to (a) the first app tile drawn and (b) the
// full list with its final sizes drawn, through the app's own models, headless. Reads this Mac's app folders and,
// for Scan, the whole disk, read-only; writes only in the renderer's temporary support folder. Never removes.
//
//   oortclean-shots --apps-page-bench <scan|alone|again|launch> [--tree PATH]
//   oortclean-shots --apps-page-bench breakdown [--tree PATH]
//
// One scenario per process, so every run starts with nothing kept in memory. Prints one JSON line.

import AppKit
import OortCleanCore
import OortCleanUI
import SwiftUI

@MainActor enum AppsPageBench {
    static func services(tree: String?, support: String) -> Services {
        var s = sealed(try! Services.live(home: NSHomeDirectory(), support: support, preferences: .memory, openSettings: { _ in }))
        if let tree, let rules = try? AppRuleLoader.loadBundled() {
            // The generated apps of `Benchmarks/speed/mkapps.py`, as `oortclean bench --only apps --tree` reads them.
            let cache = AppSizeCache()
            let reader: @Sendable () -> AppsReader = {
                var r = AppsReader(rules: rules, home: tree + "/home", fullDiskAccess: false, running: (ids: [], executables: []))
                r.appFoldersOverride = [tree + "/Applications"]
                r.sizeCache = cache
                return r
            }
            s.appsReport = { reader().read() }
            s.appsReading = { progress in reader().read(progress: progress) }
        }
        return s
    }

    /// Draws the window as the screen would show it now, at 2x, and returns how long that took on the main thread.
    static func draw(_ m: AppModel) -> Double {
        let t = monotonicSeconds()
        let v = RootView(model: m).drawnOffscreen().environment(\.colorScheme, .light)
            .frame(width: Size.window.width, height: Size.window.height)
        let r = ImageRenderer(content: v)
        r.scale = 2
        r.proposedSize = ProposedViewSize(width: Size.window.width, height: Size.window.height)
        _ = r.cgImage
        return monotonicSeconds() - t
    }

    static func run(_ args: [String]) async {
        let scenario = args.dropFirst().first ?? "scan"
        let tree = args.firstIndex(of: "--tree").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
        let support = (NSTemporaryDirectory() as NSString).appendingPathComponent("oortclean-apps-bench-" + UUID().uuidString)
        try? FileManager.default.createDirectory(atPath: support, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: support) }
        Fonts.register()
        let s = services(tree: tree, support: support)
        if scenario == "breakdown" { breakdown(s); return }

        var m = AppModel(services: s)
        m.tab = .apps
        if scenario == "again" || scenario == "launch" {
            // An earlier read: in this run (again), or by an earlier run of the app (launch).
            await m.apps.scan()
            if scenario == "launch" {
                // What the earlier run saved is written off the main thread: give it its moment, before the clock.
                try? await Task.sleep(for: .milliseconds(300))
                m = AppModel(services: s)
                m.tab = .apps
            }
        }
        // The main thread's longest stall while the person waits, and the Map rebuilt when the Overview changes, as
        // the window's `.task(id: mapInputs)` does.
        // The window is up before the press: its first draw (fonts, the view framework's own start) is not the wait.
        _ = draw(m)
        final class Flag: @unchecked Sendable { var on = true }
        var worstStall = 0.0
        let running = Flag()
        let ticker = Task { @MainActor in
            var revision = -1
            while running.on {
                let t = monotonicSeconds()
                try? await Task.sleep(for: .milliseconds(5))
                worstStall = max(worstStall, monotonicSeconds() - t - 0.005)
                if m.overview.revision != revision { revision = m.overview.revision; Task { await m.refreshMap() } }
            }
        }
        let load = loadAverage()
        let t0 = monotonicSeconds()
        let work: Task<Void, Never>
        switch scenario {
        case "alone", "again": work = Task { await m.apps.scan() }
        case "launch": work = Task { await launch(m) }
        default: work = Task { await m.scan() }
        }
        var firstData: Double?, firstDrawn: Double?, firstDraw = 0.0
        var finalData: Double?, finalDrawn: Double?, finalDraw = 0.0
        var tilesAtFirst = 0
        // The full list is this run's read: an earlier run's shown at launch is (a), not (b).
        func whole() -> Bool { (m.apps.phase == .ready && readThisRun(m)) || { if case .failed = m.apps.phase { return true }; return false }() }
        while finalDrawn == nil {
            // Both looked at before any draw, so a list that arrives whole is one moment for (a) and (b).
            let shown = !m.apps.shown.isEmpty, done = whole()
            if done {
                finalData = monotonicSeconds() - t0
                if firstData == nil { firstData = finalData; tilesAtFirst = m.apps.shown.count }
                finalDraw = draw(m)
                finalDrawn = monotonicSeconds() - t0
                if firstDrawn == nil { firstDrawn = finalDrawn; firstDraw = finalDraw }
                break
            }
            if firstData == nil, shown {
                firstData = monotonicSeconds() - t0
                tilesAtFirst = m.apps.shown.count
                firstDraw = draw(m)
                firstDrawn = monotonicSeconds() - t0
            }
            try? await Task.sleep(for: .milliseconds(2))
        }
        running.on = false
        _ = await ticker.value
        let overviewDone = !m.overview.isScanning
        work.cancel()
        let total = m.apps.total
        let line: [String: Any] = [
            "scenario": scenario, "tree": tree != nil, "apps": m.apps.apps.count, "tilesAtFirst": tilesAtFirst, "bytes": total,
            "firstData": r3(firstData ?? 0), "firstTile": r3(firstDrawn ?? 0), "firstDraw": r3(firstDraw),
            "finalData": r3(finalData ?? 0), "fullList": r3(finalDrawn ?? 0), "finalDraw": r3(finalDraw),
            "worstMainStall": r3(worstStall), "overviewDoneAtFull": overviewDone, "load1": r3(load),
        ]
        let d = try! JSONSerialization.data(withJSONObject: line, options: [.sortedKeys])
        print(String(decoding: d, as: UTF8.self))
    }

    /// A launch of the app with the result of an earlier run, then Scan pressed (`AppModel.start`, `scan`).
    static func launch(_ m: AppModel) async {
        showKept(m)
        await m.scan()
    }

    /// The stages of the read on their own, one after another, for the breakdown.
    static func breakdown(_ s: Services) {
        func time<T>(_ f: () throws -> T) rethrows -> (T, Double) { let t = monotonicSeconds(); let v = try f(); return (v, monotonicSeconds() - t) }
        let rules = try! AppRuleLoader.loadBundled()
        let folders = rules.appFolderPaths(home: NSHomeDirectory())
        let (paths, list) = time { AppBundleReader.list(folders: folders) }
        let (_, plists) = time { AppBundleReader.readAll(paths, signer: { _ in (team: nil, groups: []) }) }
        let (bundles, signed) = time { AppBundleReader.readAll(paths) }
        let (report, whole) = try! time { try s.appsReport() }
        let (_, again) = try! time { try s.appsReport() }
        let (_, opened) = time { for a in report.apps { _ = s.lastOpened(a.bundle.path) } }
        let (_, icons) = time { () -> Int in
            var n = 0
            for a in report.apps {
                let i = NSWorkspace.shared.icon(forFile: a.bundle.path)
                // Drawn once at a tile's size, as the first frame does.
                if let cg = i.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: AffineTransform(scale: 2)]) { n += cg.width }
            }
            return n
        }
        let line: [String: Any] = [
            "apps": report.apps.count, "bundlesHere": bundles.count, "listFolders": r3(list), "infoPlists": r3(plists),
            "infoPlistsAndSignatures": r3(signed), "wholeRead": r3(whole), "wholeReadAgain": r3(again),
            "lastOpenedAll": r3(opened), "iconsAll": r3(icons), "load1": r3(loadAverage()),
        ]
        let d = try! JSONSerialization.data(withJSONObject: line, options: [.sortedKeys])
        print(String(decoding: d, as: UTF8.self))
    }

    static func r3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }

    static func loadAverage() -> Double {
        var l = [Double](repeating: 0, count: 3)
        return getloadavg(&l, 3) > 0 ? l[0] : 0
    }
}

extension AppsPageBench {
    /// What a launch shows of an earlier run's Apps read before Scan is pressed: that read, with its age
    /// (`AppModel.start`).
    static func showKept(_ m: AppModel) { m.apps.showSaved() }

    /// The apps shown were read in this run, not saved by an earlier one.
    static func readThisRun(_ m: AppModel) -> Bool { m.apps.savedAt == nil }

    /// The page while the first read fills the grid: every app listed, a third of the sizes in, and what lets that
    /// read end (`AppsPageShots`).
    static func fillingModel(_ n: Int, services s: Services) async -> (AppModel, () -> Void) {
        var s = s
        let report = AppsBench.report(n, home: s.home)
        let gate = DispatchSemaphore(value: 0)
        let first = report.apps.enumerated().filter { $0.offset % 3 == 1 }.map(\.element)
        s.appsReading = { progress in
            progress(.listed(report.apps.map(\.bundle)))
            for a in first { progress(.sized(path: a.bundle.path, trueSize: a.trueSize)) }
            gate.wait()
            return report
        }
        let m = AppModel(services: s)
        m.tab = .apps
        Task { await m.apps.scan() }
        for _ in 0..<400 where !(m.apps.filling && m.apps.sizesIn.count == first.count) { try? await Task.sleep(for: .milliseconds(5)) }
        return (m, { gate.signal() })
    }

    /// The page at launch after an earlier run read the apps, two hours before.
    static func keptModel(_ n: Int, services s: Services) async -> AppModel {
        var s = s
        let report = AppsBench.report(n, home: s.home)
        let at = s.now().addingTimeInterval(-2 * 3600).timeIntervalSince1970
        s.savedApps = { SavedAppsRead(scannedAt: at, report: report) }
        let m = AppModel(services: s)
        m.tab = .apps
        showKept(m)
        return m
    }
}
