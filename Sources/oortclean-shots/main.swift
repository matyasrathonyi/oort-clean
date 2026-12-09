// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// oortclean-shots: draws each screen off screen to PNG, for review. It opens no window and takes no focus.
// Overview and Junk use read-only data from this Mac, with every personal file and folder name replaced by sample
// names before drawing. The steps of a clean are drawn from a real clean inside a temporary folder this tool makes
// and removes; nothing outside it is moved.
//
// usage: oortclean-shots <output folder> [--scale N] [--menu-panel-only] [--leftovers-only] [--map-only] [--press-films-only] [--clean-films-only]
//        oortclean-shots --bench [sizes...]     frame times of the Map's animations, as a Markdown table
//        oortclean-shots --hover-bench [blocks]  the hover sweep alone
//        oortclean-shots <output folder> --hover-only   hover on every picture, light and dark, and a pointer film
//        oortclean-shots <output folder> --align-only [--only <state>] [--sizes min,default]   marks beside text, measured
//        oortclean-shots --align-compare <before> <after>   the same marks on earlier renders
//        oortclean-shots <output folder> --fold-only [--scale 2]   the used space no scan could add up, with and without access
//        oortclean-shots <output folder> --snapshots-only   Junk, Overview and System Data while a local snapshot holds part of Junk

import AppKit
import Darwin
import Foundation
import OortCleanCore
import OortCleanDev
import OortCleanUI
import SwiftUI

// This tool never writes this Mac's ~/Library: a write there stops it with the path (RealHomeGuard). Its services
// keep their preferences in memory and their own files in a temporary folder (`renderSupport`).
RealHomeGuard.mode = .fatal
let renderSupport = (NSTemporaryDirectory() as NSString).appendingPathComponent("oortclean-shots-support-" + UUID().uuidString)
try? FileManager.default.createDirectory(atPath: renderSupport, withIntermediateDirectories: true)
atexit { try? FileManager.default.removeItem(atPath: renderSupport) }

var args = Array(CommandLine.arguments.dropFirst())
if args.first == "--bench" {
    // Synthetic trees only; reads nothing from the disk.
    let sizes = args.dropFirst().compactMap { Int($0) }
    print(MapBench.table(MapBench.run(sizes: sizes.isEmpty ? [200, 2_000, 20_000] : sizes)))
    print("")
    print(await MainActor.run { StageBench.run(blocks: 12) })
    print("")
    print(await MainActor.run { HoverBench.table(HoverBench.run(blocks: 2_000)) })
    exit(0)
}
if args.first == "--hover-bench" {
    // The hover sweep alone; synthetic tree, reads nothing from the disk.
    let n = Int(args.dropFirst().first ?? "") ?? 2_000
    print(await MainActor.run { HoverBench.table(HoverBench.run(blocks: n)) })
    exit(0)
}
if args.first == "--apps-bench" {
    // 300 synthetic apps; reads nothing from the disk. Main-thread time to lay out the grid, and to lay out and draw
    // a whole frame of it off screen.
    let n = Int(args.dropFirst().first ?? "") ?? 300
    print(await MainActor.run { AppsBench.run(apps: n) })
    exit(0)
}
if args.first == "--apps-page-bench" {
    // The Apps page from the person's press to the first tile and to the full list (AppsPageBench.swift). Reads this
    // Mac read-only; writes only in a temporary support folder.
    try forbidCloudDownloads()
    raiseOpenFileLimit()
    await AppsPageBench.run(args)
    exit(0)
}
if args.first == "--scan-bench" {
    // The person's Scan, from the press to each result, with its CPU (ScanBench.swift). Reads this Mac read-only;
    // writes only in a temporary support folder.
    try forbidCloudDownloads()
    raiseOpenFileLimit()
    await ScanBench.run(args)
    exit(0)
}
if args.first == "--list-bench" {
    // Synthetic reads of 10,000 and 100,000 files in Largest's list; reads nothing from the disk, shows no window.
    print("| Rows | First display (ms) | Scroll step median (ms) | p99 (ms) | worst (ms) | Jump to the end (ms) |")
    print("|---:|---:|---:|---:|---:|---:|")
    let pictures = args.dropFirst().first
    for n in [10_000, 100_000] { print(await MainActor.run { FilesBench.list(files: n, picture: pictures.map { "\($0)/list-\(n).png" }) }) }
    exit(0)
}
if args.first == "--files-bench" {
    // Synthetic read of 100,000 files; reads nothing from the disk.
    print(await MainActor.run { FilesBench.run() })
    exit(0)
}
if args.first == "--launch" || args.first == "--launch-prepare", args.count > 1 {
    // Launch to the first Map frame without a window: the saved Overview and Map are read from a store in the
    // folder given (made by `--launch-prepare` with a read-only scan of this Mac), turned into the tree, laid out,
    // put on layers and committed. Writes only inside that folder.
    let store = IndexStore(directory: args[1])
    let home = NSHomeDirectory()
    let s = OverviewSession(home: home, store: store)
    s.watchChanges = false
    s.summarize = { idx in MapFolders.read(index: idx, home: home, holdingFolder: nil).encoded() }
    let prepare = args.first == "--launch-prepare"
    for await u in s.updates() {
        guard case .saved(let o, _, let d) = u, !prepare else { continue }
        let tree = MapAdapter.tree(overview: o, folders: d.flatMap(MapFolders.init(decoding:)), facts: MapFacts())
        await MainActor.run {
            let b = CGRect(x: 0, y: 0, width: 672, height: 420)
            let l = MapLayoutEngine.layout(root: tree, focus: tree.id, bounds: b)
            let labels = MapLabels.images(for: l, dark: false, scale: 2)
            let a = MapAnimator(); a.apply(l, snap: true)
            let layers = MapLayers()
            layers.sync(a.blocks, labels: labels, dark: false, scale: 2, hovered: nil, keyFocus: nil, reorder: true, atRest: true)
            CATransaction.flush()
            print(String(format: "first map frame offscreen: %.1f ms after process start, %d blocks", processMs(), l.blocks.count))
        }
        s.cancel()
        break
    }
    exit(0)
}

func processMs() -> Double {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
    sysctl(&mib, 4, &info, &size, nil, 0)
    let st = info.kp_proc.p_un.__p_starttime
    var now = timeval(); gettimeofday(&now, nil)
    return Double(now.tv_sec - st.tv_sec) * 1000 + Double(now.tv_usec - st.tv_usec) / 1000
}

guard let outDir = args.first else {
    FileHandle.standardError.write(Data("usage: oortclean-shots <output folder> [--scale N]\n".utf8))
    exit(2)
}
var scale: CGFloat = 1.5
if let i = args.firstIndex(of: "--scale"), i + 1 < args.count, let v = Double(args[i + 1]) { scale = v }
try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
try forbidCloudDownloads()
raiseOpenFileLimit()
Fonts.register()
// The app's own icon for the pictures that show it (the first-launch row picture), as the built app has it from its
// bundle. This tool has no bundle, so macOS would give it a generic icon.
if let icon = NSImage(contentsOfFile: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("../../icons/app/AppIcon.icns").standardizedFileURL.path) {
    NSApplication.shared.applicationIconImage = icon
}
print("Funnel Display registered: \(Fonts.displayAvailable)")
if args.contains("--scan-film-only") {
    // A whole scan from the press to the result, frame by frame (ScanFilmShots.swift). Reads nothing of this Mac.
    await ScanFilmShots.run(outDir: outDir, dark: !args.contains("--light"))
    exit(0)
}
if args.contains("--live-films-only") {
    // Page changes as the app plays them, in a window on this Mac's screen (LiveFilmShots.swift). Dummy Macs only.
    let only = args.firstIndex(of: "--only").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
    let dark = !args.contains("--light"), rm = args.contains("--reduce-motion")
    Task { @MainActor in
        FrameRecorder.presentation = !args.contains("--read-back")
        LiveFilmShots.stallOnly = args.contains("--stall-only")
        let slow = args.firstIndex(of: "--slow").flatMap { args.indices.contains($0 + 1) ? Double(args[$0 + 1]) : nil } ?? 4
        await LiveFilmShots.run(outDir: outDir, dark: dark, only: only, reduceMotion: rm, slow: slow)
        exit(0)
    }
    NSApplication.shared.run()
}
if args.contains("--detail-icon-only") {
    // The Apps detail line with three invented icons hovered, light and dark (DetailIconShots.swift). Dummy Macs only.
    await DetailIconShots.run(write: { writePNG($0, $1) })
    exit(0)
}
if args.contains("--apps-fill-only") {
    // The Apps tiles with 1, 4, 12 and 60 synthetic apps, none, still reading, and a read that failed, at the window
    // pass's sizes. Dummy Macs only: nothing on this Mac is read.
    await appsFillPass()
    exit(0)
}
if args.contains("--app-tiles-only") {
    // The Apps grid with 36 apps of mixed names at three window sizes, offscreen and hosted (AppTileShots.swift).
    // Dummy Macs only: nothing on this Mac is read.
    await appTilesPass { writePNG($0, $1) }
    exit(0)
}
if args.contains("--window-pass") {
    // Dummy Macs only: nothing on this Mac is read.
    await windowPass()
    exit(0)
}
if args.contains("--icons-only") {
    // The icon library's contact sheet; reads nothing from the disk.
    for s in iconSheets() { render(s.view, s.name, dark: s.dark, scale: 1) }
    exit(0)
}
if args.contains("--menu-panel-only") {
    // The menu bar part's panel, from sample readings; reads nothing from the disk.
    renderMenuPanel(outDir)
    exit(0)
}
if args.contains("--tune-up-only") {
    // Dummy Macs only: nothing on this Mac is read or run. The Overview's Details with the Tune up control, Tune up at
    // rest, and Tune up after runs (done, failed, running), light and dark, at 800x520, 960x640 and 1440x900.
    await tuneUpPass()
    exit(0)
}
if args.contains("--browsers-only") {
    // Dummy Macs only: nothing on this Mac is read. Junk with the browser cache groups of rules.json added to a
    // typical dummy Mac, light and dark, simple and with Review; then the same with Chrome running.
    await browsersPass()
    exit(0)
}
if args.contains("--history-only") {
    // Dummy Macs only: Junk with Chrome's and Edge's history added, unticked: the Review with the history group open
    // and the rows that open Safari and Firefox, then the list shown first once history is ticked. Light and dark,
    // at 800x520, 960x640 and 1440x900.
    await historyPass()
    exit(0)
}
if args.contains("--reminder-only") {
    // Dummy Macs only: Junk as the low-disk reminder's "Clean junk" opens it (`AppModel.arrive(.junkReady)`), light
    // and dark, at 800x520, 960x640 and 1440x900.
    await reminderPass()
    exit(0)
}
if args.contains("--snapshots-only") {
    // Dummy Macs only: items a local snapshot holds (SPEC section 4), in Junk, its review, a rule's rows, the exact
    // list, the done state, the Overview and System Data, light and dark, at 800x520, 960x640 and 1440x900.
    await snapshotsPass()
    exit(0)
}
if args.contains("--settings-only") {
    // Dummy Macs only: nothing on this Mac is read. Settings at three sizes, light and dark, scrolled to each section.
    await settingsPass()
    exit(0)
}
if args.contains("--hover-only") {
    // Dummy Macs only: nothing on this Mac is read. A block pointed at on every picture, and a pointer crossing three.
    await hoverPass()
    exit(0)
}
if args.contains("--align-compare"), let i = args.firstIndex(of: "--align-compare"), i + 2 < args.count {
    // `--align-compare <before folder> <after folder>`: the marks of the after renders measured on both sets.
    await MainActor.run { AlignShots.compare(before: args[i + 1], after: args[i + 2]) }
    exit(0)
}
if args.contains("--align-panel") {
    await MainActor.run { AlignPanel.run(outDir) }
    exit(0)
}
if args.contains("--align-only") {
    // Dummy Macs only. Every state at 2x with every mark beside text measured (docs/DESIGN.md section 11).
    // `--only <word>` keeps the states whose name starts with it; `--sizes min,default` keeps those window sizes.
    let only = args.firstIndex(of: "--only").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
    let sizes = args.firstIndex(of: "--sizes").flatMap { args.indices.contains($0 + 1) ? Set(args[$0 + 1].split(separator: ",").map(String.init)) : nil }
    await AlignShots.run(outDir, only: only, sizeTags: sizes)
    exit(0)
}
if args.contains("--rows-only") {
    // Dummy Macs only. Every list with ticks, light and dark, with the first tickable row hovered, the second focused
    // by the keyboard and the third pressed: the renderer cannot hover, focus or press, so those are drawn as stills.
    await rowsPass()
    exit(0)
}
if args.contains("--dev-panel-only") {
    // The Dev window's panel, hosted in a window that is never shown: Dummy and Real, light and dark, at its default
    // size and at the height a 1280 by 800 screen leaves it. Nothing is loaded or scanned.
    for mode in ["--dummy", "--real"] {
        let dev = DevSettings(launch: DevLaunch(arguments: ["shots", mode], saved: nil))
        for dark in [false, true] {
            // 800 less the menu bar (25), a Dock (70), the margin (12 each side) and the title bar (28).
            let short: CGFloat = 641
            let heights: [(CGFloat, String)] = [(DevWindowController.defaultSize.height, "default"), (short, "1280x800"), (1300, "whole")]
            for (h, tag) in heights {
                let size = CGSize(width: DevWindowController.defaultSize.width, height: h)
                let w = NSWindow(contentRect: NSRect(origin: CGPoint(x: -10000, y: -10000), size: size), styleMask: [.borderless],
                                 backing: .buffered, defer: true)
                w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let host = WindowShell.host(DevPanel(dev: dev))
                host.frame = NSRect(origin: .zero, size: size)
                w.contentView = host
                host.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(150))
                host.layoutSubtreeIfNeeded()
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
                host.cacheDisplay(in: host.bounds, to: rep)
                let name = "dev-panel-\(mode.dropFirst(2))-\(tag)-\(dark ? "dark" : "light")"
                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: outDir + "/" + name + ".png"))
                    print("\(name): \(rep.pixelsWide)x\(rep.pixelsHigh)")
                }
            }
        }
    }
    exit(0)
}
if args.contains("--press-films-only") {
    // A zero-length press, as a tap on a touchscreen gives, on a button, a pile block, a sidebar row and a Map
    // block. Dummy Macs and sample trees only: nothing on this Mac is read.
    let disk = DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant))
    let s = disk.services()
    let (o, f) = try s.overviewWithFolders?() ?? (try s.overview(), nil)
    let m = AppModel(overview: OverviewModel(services: s, overview: o, folders: f), junk: JunkModel(services: s), tab: .junk)
    await m.junk.scan()
    for dark in [false, true] {
        let sfx = dark ? "dark" : "light"
        writePressFilm(PressFilm.buttons(dark: dark), "film-press-button-\(sfx)")
        writePressFilm(PressFilm.pileBlock(dark: dark), "film-press-pile-block-\(sfx)")
        writePressFilm(PressFilm.sidebarRow(m, dark: dark), "film-press-sidebar-row-\(sfx)")
        writePressFilm(PressFilm.mapBlock(dark: dark), "film-press-map-block-\(sfx)")
        // A zero-length press followed by what its action starts, as the app now plays it: the press-in first, the
        // action at `PressTiming.actionDelay`, then the transition while the press comes back.
        writePressFilm(PressFilm.mapBlockThenZoom(dark: dark), "film-tap-then-zoom-map-block-\(sfx)")
        await tapThenFollowFilms(dark: dark)
    }
    exit(0)
}

/// Whole-window films of a tap on a sidebar row, a pile block and an Apps tile, each followed by what it opens. The
/// press is drawn on the one control tapped (`PressStill.target`); the action runs at `PressTiming.actionDelay`.
@MainActor func tapThenFollowFilms(dark: Bool) async {
    let sfx = dark ? "dark" : "light"
    let delay = Int(PressTiming.actionDelay * 1000)
    func still(_ ms: Int, _ target: String) -> PressStill { PressStill.zeroLength(t: Double(ms) / 1000, target: target) }
    func shot(_ v: AnyView, _ s: PressStill) -> CGImage? {
        frame(AnyView(v.environment(\.pressStill, s).environment(\.appIcons, SampleAppIcons.source)))
    }
    func label(_ ms: Int, _ after: String) -> String { ms < delay ? "\(ms) ms press-in" : ms == delay ? "\(ms) ms \(after) starts" : "\(ms) ms \(after)" }
    // The sidebar's Junk row, then the tab change.
    if let m = try? await dummyApp(.typical256) {
        m.tab = .overview
        let target = "tab-\(Tab.junk.rawValue)"
        var frames: [(CGImage?, String)] = []
        for ms in PressFilm.followTimes {
            if ms >= delay { m.tab = .junk }
            let v = ms < delay ? StageFilm.window(m, dark: dark) : StageFilm.window(m, t: Double(ms - delay) / 1000, tabFrom: .overview, dark: dark)
            frames.append((shot(v, still(ms, target)), label(ms, "tab change")))
        }
        strip(frames, "film-tap-then-tab-change-\(sfx)", dark: dark)
    }
    // The largest pile block, then its rule's review under the pile.
    if let m = try? await dummyApp(.typical256), let g = m.junk.report?.groups.filter({ !$0.items.isEmpty })
        .max(by: { m.junk.foundBytes($0) < m.junk.foundBytes($1) }) {
        m.junk.detail = false
        let target = "pile-\(g.ruleId)"
        var frames: [(CGImage?, String)] = []
        for ms in PressFilm.followTimes {
            if ms >= delay { m.junk.openRule = g.ruleId }
            let v = ms < delay ? StageFilm.window(m, dark: dark) : StageFilm.window(m, junkFrom: .pile, t: Double(ms - delay) / 1000, dark: dark)
            frames.append((shot(v, still(ms, target)), label(ms, "the rule opens")))
        }
        strip(frames, "film-tap-then-rule-pile-block-\(sfx)", dark: dark)
    }
    // The first Apps tile, then the app's page. The page comes in with SwiftUI's reveal (a 240 ms glide), which an
    // offscreen renderer cannot stop midway: the frames after the action show the page as it rests.
    if let m = try? await dummyApp(.typical256) {
        m.tab = .apps
        await m.apps.appear()
        if let a = m.apps.apps.first {
            let target = "app-\(a.bundle.path)"
            var frames: [(CGImage?, String)] = []
            for ms in PressFilm.followTimes where ms <= delay + 40 {
                if ms >= delay, m.apps.openApp == nil { await m.apps.openPage(a) }
                frames.append((shot(StageFilm.window(m, dark: dark), still(ms, target)), label(ms, "the page")))
            }
            strip(frames, "film-tap-then-page-apps-tile-\(sfx)", dark: dark)
        }
    }
}

func writePressFilm(_ cg: CGImage, _ name: String) {
    let rep = NSBitmapImageRep(cgImage: cg)
    guard let png = rep.representation(using: .png, properties: [:]) else { return }
    let path = outDir + "/" + name + ".png"
    try? png.write(to: URL(fileURLWithPath: path))
    print("\(path): \(cg.width)x\(cg.height), \(png.count / 1024) KB")
}

if args.contains("--clean-films-only") {
    // Dummy Macs only: nothing on this Mac is read.
    for dark in [false, true] { await cleanFilms(dark: dark) }
    exit(0)
}

// MARK: the first-launch choice (SPEC section 8), from fixed answers: nothing is read or opened

@MainActor func accessServices(_ record: AccessRecord) throws -> Services {
    var s = Services(home: "/Users/sample", rules: try RuleLoader.loadBundled(), overview: { throw CocoaError(.featureUnsupported) },
                     junkReport: { throw CocoaError(.featureUnsupported) }, privateSizes: { _ in [:] }, engine: { _ in nil },
                     openSettings: { _ in })
    s.fullDiskAccess = { false }
    s.canOpenFolder = { _ in false }
    s.access = .memory(record)
    s.flags = .memory()
    return s
}

@MainActor func renderAccess() async throws {
    for dark in [false, true] {
        let sfx = dark ? "dark" : "light"
        let first = AccessModel(services: try accessServices(AccessRecord()))
        render(AccessView(model: first).drawnOffscreen(), "access-choice-\(sfx)", dark: dark, height: 660)
        first.pollSeconds = 0.01
        first.hintSeconds = 60
        first.chooseFull()
        render(AccessView(model: first).drawnOffscreen(), "access-waiting-\(sfx)", dark: dark, height: 660)
        first.hintSeconds = 0.02
        first.chooseFull()
        for _ in 0..<300 where !first.relaunchHint { try await Task.sleep(for: .milliseconds(10)) }
        render(AccessView(model: first).drawnOffscreen(), "access-relaunch-\(sfx)", dark: dark, height: 660)
        first.back()
        // Opened again from the Map, after Documents was refused.
        let again = AccessModel(services: try accessServices(AccessRecord(choice: .folders, answers: [
            "Desktop": .allowed, "Documents": .refused, "Downloads": .allowed])))
        again.reopen()
        render(AccessView(model: again).drawnOffscreen(), "access-again-\(sfx)", dark: dark, height: 660)
    }
}
if args.contains("--access-only") {
    try await renderAccess()
    exit(0)
}

// MARK: the Overview's line offering oort (SPEC section 7), in dummy mode: a Mac filled by its own files with little
// junk shows it; a nearly full Mac with a lot of junk and a developer's Mac do not. Touches no file.

if args.contains("--offer-only") {
    for dark in [false, true] {
        let sfx = dark ? "dark" : "light"
        for (k, name) in [(DummyScenario.Kind.ownFiles, "overview-offer"), (.developer, "overview-no-offer"),
                         (.typical256, "overview-no-offer-junk")] {
            let disk = DummyDisk(DummyScenario.make(k), clock: DummyClock(.instant))
            let s = disk.services()
            let (o, f) = try s.overviewWithFolders!()
            let m = AppModel(overview: OverviewModel(services: s, overview: o, folders: f), junk: JunkModel(services: s), tab: .overview)
            m.overview.detail = false
            await m.junk.scan()
            await m.refreshMap()
            print("\(name): line \(m.ownFilesOffer.map { Format.bytes($0) } ?? "none")")
            render(window(m), "\(name)-\(sfx)", dark: dark, height: 660)
        }
    }
    exit(0)
}

// MARK: "What is in System Data", in dummy mode: the state of the Overview the hatched block opens, with nothing
// pressed and with a block pressed, on three dummy Macs. Touches no file.

if args.contains("--system-data-only") {
    for dark in [false, true] {
        let sfx = dark ? "dark" : "light"
        for (k, name) in [(DummyScenario.Kind.systemSnapshots, "snapshots"), (.systemUpdate, "update"),
                         (.systemUnexplained, "unexplained")] {
            let disk = DummyDisk(DummyScenario.make(k), clock: DummyClock(.instant))
            let s = disk.services()
            let (o, f) = try s.overviewWithFolders!()
            let m = AppModel(overview: OverviewModel(services: s, overview: o, folders: f), junk: JunkModel(services: s), tab: .overview)
            m.overview.detail = false
            await m.junk.scan()
            await m.refreshMap()
            if k == .systemSnapshots { render(window(m), "system-data-map-\(sfx)", dark: dark, height: 660) }
            m.systemData.open()
            if let r = o.systemData {
                print("\(name): total \(Format.bytes(r.total)), adds up \(r.addsUp), blocks \(SystemDataModel.blocks(r).map { "\($0.title) \(Format.bytes($0.bytes))" })")
            }
            render(window(m), "system-data-\(name)-\(sfx)", dark: dark, height: 660)
            let pick: String = switch k {
            case .systemUpdate: "macosUpdates"
            default: SystemDataModel.unexplainedID
            }
            m.systemData.press(pick)
            render(window(m), "system-data-\(name)-pressed-\(sfx)", dark: dark, height: 660)
        }
    }
    exit(0)
}

// MARK: the Map from sample trees: filmstrips of each transition

func writePNG(_ cg: CGImage, _ name: String) {
    let rep = NSBitmapImageRep(cgImage: cg)
    guard let png = rep.representation(using: .png, properties: [:]) else { return }
    let path = outDir + "/" + name + ".png"
    try? png.write(to: URL(fileURLWithPath: path))
    print("\(path): \(cg.width)x\(cg.height), \(png.count / 1024) KB")
}

let film = CGSize(width: 400, height: 220)
let mac = MapSamples.mac()
let root = MapAdapter.rootID
let dev = MapSamples.groupID(.developer)
writePNG(MapFilm.strip(from: (mac, root), to: (mac, dev), times: [0, 40, 80, 120, 180, 300], size: film, dark: false, scale: 1.5),
         "map-zoom-light")
writePNG(MapFilm.strip(from: (mac, root), to: (MapSamples.mac(cleaned: true), root), times: [0, 40, 80, 120, 180, 300], size: film,
                       dark: false, scale: 1.5), "map-clean-light")
writePNG(MapFilm.strip(from: (mac, root), to: (mac, dev), times: [0, 50, 100, 150, 200, 300], size: film, dark: false,
                       reduceMotion: true, scale: 1.5), "map-reduce-motion-light")
writePNG(MapFilm.strip(from: (MapSamples.partial(mac, fraction: 0.34), root), to: (mac, root), times: [0, 40, 80, 120, 180, 300],
                       size: film, dark: true, scale: 1.5), "map-scan-dark")

if args.contains("--map-only") { exit(0) }

// MARK: sample names

/// Replaces personal names in paths with sample names. The same name always maps to the same sample.
final class Sampler {
    let realHome: String
    let sampleHome = "/Users/sample"
    var map: [String: String] = [:]
    var counters: [String: Int] = [:]
    static let keep: Set<String> = [
        "Applications", "Library", "System", "Users", "private", "var", "db", "folders", "log", "usr", "opt", "cores",
        "Volumes", "Data", "Documents", "Desktop", "Downloads", "Pictures", "Movies", "Music", "Public", "Developer",
        "Caches", "Application Support", "Containers", "Group Containers", "Mail", "Messages", "Safari", "Biome",
        "Trial", "Metadata", ".Trash", "Mobile Documents", "CloudStorage", "Xcode", "DerivedData", "Logs",
        ".Spotlight-V100", "Preferences", "Fonts", "Keychains", "Saved Application State", "WebKit", "HTTPStorages",
        "Cookies", "iOS DeviceSupport", "CoreSimulator", "node_modules", "target", ".build", ".venv", "Pods",
        "Homebrew", "Accounts", "Calendars", "Photos", "Daemon Containers", "Autosave Information", "Shortcuts",
        "Assistants", "Audio", "Compositions", "Favorites", "Frameworks", "Input Methods", "Keyboard Layouts",
        "LaunchAgents", "Passes", "PersonalizationPortrait", "Printers", "Sounds", "Spelling", "Suggestions",
        "Translation", "IdentityServices", "Sharing", "Staging", "Trash", "sw", "Recents",
        "AddressBook", "CallHistoryDB", "Photos Library.photoslibrary", "Reminders", "TV", "iTunes", "com.apple.TCC",
    ]
    static let topLevel = ["Projects", "Virtual machines", "Archive", "Work", "Notes", "Media", "Tools", "Backups",
                           "Scratch", "Courses", "Photos export", "Sketches", "Writing", "Games", "Old Mac"]
    static let apps = ["com.example.browser", "com.example.editor", "com.example.music", "com.example.chat",
                       "com.example.notes", "com.example.photos", "com.example.mail", "com.example.maps",
                       "com.example.video", "com.example.design", "com.example.terminal", "com.example.reader"]

    init(realHome: String) { self.realHome = realHome }

    func next(_ kind: String) -> Int { counters[kind, default: 0] += 1; return counters[kind]! }

    func name(_ n: String, parent: String, depth: Int) -> String {
        if Self.keep.contains(n) { return n }
        if let m = map[parent + "/" + n] { return m }
        let s: String
        switch parent {
        case "Caches", "Application Support", "Containers", "Group Containers", "Logs", "Preferences":
            let i = next("app")
            s = i <= Self.apps.count ? Self.apps[i - 1] : "com.example.app\(i)"
        case "DerivedData":
            s = "SampleApp\(next("dd"))-" + String("abcdefghijklmnopqrstuvwxyzab".shuffled().prefix(28))
        case "Downloads":
            let ext = (n as NSString).pathExtension
            s = "Installer \(next("dl"))" + (ext.isEmpty ? "" : "." + ext)
        default:
            if depth <= 1 {
                let i = next("top")
                s = i <= Self.topLevel.count ? Self.topLevel[i - 1] : "Folder \(i)"
            } else {
                s = "sample-\(next("any"))"
            }
        }
        map[parent + "/" + n] = s
        return s
    }

    func path(_ p: String) -> String {
        var prefix = ""
        var rest = p
        for root in ["/System/Volumes/Data" + realHome, realHome] where p == root || p.hasPrefix(root + "/") {
            prefix = (root == realHome ? "" : "/System/Volumes/Data") + sampleHome
            rest = String(p.dropFirst(root.count))
            break
        }
        if prefix.isEmpty {
            // Outside the home folder: keep the system's own names, replace the rest.
            var out: [String] = []
            var parent = ""
            for (d, c) in p.split(separator: "/").map(String.init).enumerated() {
                let n = (d < 3 && ["System", "Volumes", "Data"].contains(c)) || Self.keep.contains(c) ? c : name(c, parent: parent, depth: 9)
                out.append(n); parent = c
            }
            return "/" + out.joined(separator: "/")
        }
        var out: [String] = []
        var parent = "~"
        for (d, c) in rest.split(separator: "/").map(String.init).enumerated() {
            out.append(name(c, parent: parent, depth: d + 1))
            parent = c
        }
        return prefix + (out.isEmpty ? "" : "/" + out.joined(separator: "/"))
    }

    func findings(_ f: [Finding]) -> [Finding] {
        f.map { var g = $0; g.data = g.data.isEmpty ? [] : ["Sample App"]; return g }
    }
}

// MARK: drawing

@MainActor func render<V: View>(_ view: V, _ name: String, dark: Bool, height: CGFloat? = nil, scale: CGFloat = scale,
                                top: CGFloat? = nil, width: CGFloat = 1000) {
    let sized = view
        .environment(\.colorScheme, dark ? .dark : .light)
        .frame(width: width, height: height)
    let r = ImageRenderer(content: sized)
    r.scale = scale
    r.proposedSize = ProposedViewSize(width: width, height: height)
    guard var cg = r.cgImage else { print("could not draw \(name)"); return }
    // The top of a tall page, as the window shows it when it opens.
    if let top, CGFloat(cg.height) > top * scale, let c = cg.cropping(to: CGRect(x: 0, y: 0, width: cg.width, height: Int(top * scale))) { cg = c }
    let rep = NSBitmapImageRep(cgImage: cg)
    guard let png = rep.representation(using: .png, properties: [:]) else { return }
    let path = outDir + "/" + name + ".png"
    try? png.write(to: URL(fileURLWithPath: path))
    print("\(path): \(cg.width)x\(cg.height), \(png.count / 1024) KB")
}

@MainActor func window(_ model: AppModel) -> some View {
    RootView(model: model).drawnOffscreen()
}

let realHome = NSHomeDirectory()
let sampler = Sampler(realHome: realHome)
let noop: @Sendable (URL) -> Void = { _ in }

/// Every Services the renderer uses goes through here: nothing it chooses or ticks is written on this
/// Mac. The stores that `Services.live` points at the app's preferences and at the support folder under ~/Library
/// (access, keep lists, flags, the offer counter) become stores in memory, seeded with
/// what they read.
func sealed(_ s: Services) -> Services {
    var s = s
    s.flags = .memory()
    s.access = .memory(s.access.load())
    s.personalLists = .memory((try? s.personalLists.load()) ?? PersonalLists())
    s.shareReadFolders = { _ in }
    s.offerCounter = MemoryOfferCounter()
    return s
}

// MARK: Apps, from sample app bundles in a temporary home folder

/// launchd for the renders: answers from memory, never starts launchctl.
final class StillControl: BackgroundControlling, @unchecked Sendable {
    var off: Set<String> = []
    func disabledLabels() -> Set<String>? { off }
    func turnOff(path: String, label: String) throws { off.insert(label) }
    func turnOn(path: String, label: String) throws { off.remove(label) }
    func stop(path: String, label: String) throws {}
}

/// A sample icon: a white continuous square with a graphite symbol. Stands in for third-party icons, which are not
/// committed to this public repository.
@MainActor func sampleIcon(_ symbol: String) -> NSImage {
    let side: CGFloat = 128
    let img = NSImage(size: NSSize(width: side, height: side))
    img.lockFocus()
    let inset: CGFloat = 12
    let rect = NSRect(x: inset, y: inset, width: side - 2 * inset, height: side - 2 * inset)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.addPath(Path(roundedRect: rect, cornerRadius: 24, style: .continuous).cgPath)
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.setStrokeColor(NSColor(srgbRed: 0x86 / 255, green: 0x86 / 255, blue: 0x8B / 255, alpha: 0.6).cgColor)
    ctx.setLineWidth(2)
    ctx.drawPath(using: .fillStroke)
    if let s = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 46, weight: .medium)) {
        let tinted = NSImage(size: s.size, flipped: false) { r in
            s.draw(in: r)
            NSColor(srgbRed: 0x5F / 255, green: 0x6A / 255, blue: 0x78 / 255, alpha: 1).set()
            r.fill(using: .sourceAtop)
            return true
        }
        tinted.draw(in: NSRect(x: (side - s.size.width) / 2, y: (side - s.size.height) / 2, width: s.size.width, height: s.size.height))
    }
    img.unlockFocus()
    return img
}

if args.contains("--not-deleted-only") {
    // Real cleans in a temporary home folder only (NotDeletedShots.swift).
    // The keep list stays the one the engines read (already in memory with `.memory`), so a kept item stays held.
    await NotDeletedShots.run(make: { h in
        let live = try Services.live(home: h, preferences: .memory, openSettings: noop)
        var s = sealed(live); s.personalLists = live.personalLists; return s
    },
                              render: { v, name, dark in render(v, name, dark: dark, height: Size.window.height, width: Size.window.width) })
    exit(0)
}
if args.contains("--fold-only") {
    // Dummy Macs: the used space no scan could add up, with and without Full Disk Access. Nothing on this Mac is read.
    try await FoldShots.run { v, name, size, dark in render(v, name, dark: dark, height: size.height, scale: scale, width: size.width) }
    exit(0)
}

if args.contains("--apps-page-only") {
    // The Apps grid at 12, 40 and 120 apps, filling, and from an earlier run (AppsPageShots.swift). Dummy Macs only.
    await AppsPageShots.run(scale: scale) { cg, name in writePNG(cg, name) }
    exit(0)
}
if args.contains("--leftovers-only") {
    // Dummy Macs with sample leftovers: nothing on this Mac is read.
    await LeftoverShots.run { v, name, size, dark in render(v, name, dark: dark, height: size.height, scale: 1, width: size.width) }
    exit(0)
}
if args.contains("--apps-only") || args.contains("--background-only") {
    let backgroundOnly = args.contains("--background-only")
    // Made first, then resolved: realpath only resolves a folder that exists, and the receipts hold resolved paths.
    let atmp0 = (NSTemporaryDirectory() as NSString).appendingPathComponent("oortclean-apps-shots-" + UUID().uuidString)
    try FileManager.default.createDirectory(atPath: atmp0 + "/home/Applications", withIntermediateDirectories: true)
    let atmp = resolved(atmp0)
    let ah = atmp + "/home"
    func put(_ rel: String, mb: Double) {
        let p = ah + "/" + rel
        try! FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: p, contents: Data(repeating: 0x5A, count: Int(mb * 1_048_576)))
    }
    func plist(_ rel: String, _ o: [String: Any]) {
        let p = ah + "/" + rel
        try! FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try! PropertyListSerialization.data(fromPropertyList: o, format: .xml, options: 0).write(to: URL(fileURLWithPath: p))
    }
    func app(_ name: String, _ id: String, mb: Double, version: String = "2.4") {
        let p = "Applications/" + name + ".app"
        put(p + "/Contents/MacOS/" + name, mb: mb)
        plist(p + "/Contents/Info.plist", ["CFBundleIdentifier": id, "CFBundleName": name, "CFBundleExecutable": name,
                                          "CFBundleShortVersionString": version])
    }
    // name, identifier, app size, data size, symbol
    let samples: [(String, String, Double, Double, String)] = [
        ("Studio Pro", "com.sample.studiopro", 62, 24, "waveform"), ("Photo Lab", "com.sample.photolab", 38, 20, "camera.aperture"),
        ("Code Editor", "com.sample.codeeditor", 30, 9, "chevron.left.forwardslash.chevron.right"),
        ("Video Cutter", "com.sample.videocutter", 26, 3, "film"), ("Studio Sync", "com.sample.studiosync", 12, 2, "arrow.triangle.2.circlepath"),
        ("Music Player", "com.sample.musicplayer", 16, 6, "music.note"), ("Chat", "com.sample.chat", 14, 5, "bubble.left.and.bubble.right"),
        ("Maps Offline", "com.sample.maps", 9, 8, "map"), ("Mail Client", "com.sample.mail", 8, 3, "envelope"),
        ("Notes", "com.sample.notes", 4, 1.5, "note.text"), ("Recorder", "com.sample.recorder", 3, 0.6, "mic"),
        ("Terminal Plus", "com.sample.terminal", 2.4, 0.4, "terminal"), ("Weather", "com.sample.weather", 1.6, 0.3, "cloud.sun"),
        ("Timer", "com.sample.timer", 0.9, 0.1, "timer"), ("Calculator X", "com.sample.calc", 0.7, 0.05, "plus.forwardslash.minus"),
        ("Sketch Pad", "com.sample.sketch", 0.5, 0.1, "pencil.tip"), ("Clipboard", "com.sample.clipboard", 0.3, 0.05, "doc.on.clipboard"),
        ("Color Picker", "com.sample.colors", 0.2, 0.02, "eyedropper"),
    ]
    func seedApps() {
        for (n, id, mb, data, _) in samples {
            app(n, id, mb: mb)
            put("Library/Caches/\(id)/cache.db", mb: data * 0.5)
            put("Library/Application Support/\(id)/store.db", mb: data * 0.4)
            plist("Library/Preferences/\(id).plist", ["NSWindow Frame main": "0 0 900 600"])
            put("Library/Saved Application State/\(id).savedState/windows.plist", mb: 0.01)
            put("Library/Containers/\(id)/Data/Library/x.db", mb: data * 0.1)
            plist("Library/Containers/\(id)/" + ContainerMetadata.fileName, ["MCMMetadataIdentifier": id])
        }
        // A shared group container of the two Studio apps, and a folder that only shares a name.
        put("Library/Group Containers/SAMPLE.studio/shared.db", mb: 5)
        put("Library/Application Support/Code Editor/workspace.json", mb: 1)
        put("Documents/Code Editor/project.txt", mb: 0.2)
        put(".codeeditor/settings.json", mb: 0.01)
        // Leftovers of two removed apps.
        put("Library/Saved Application State/net.oldgames.quest.savedState/w.plist", mb: 0.01)
        put("Library/Application Support/net.oldgames.quest/saves.db", mb: 7)
        put("Library/Caches/net.oldgames.quest/shaders.bin", mb: 3)
        plist("Library/Preferences/org.trialsoft.editor.plist", ["NSWindow Frame main": "0 0 900 600"])
        put("Library/Caches/org.trialsoft.editor/c.bin", mb: 1.2)
    }
    seedApps()
    /// What runs in the background, in the temporary home and a temporary stand-in for the Mac's /Library.
    let sysRoot = atmp + "/system"
    func seedBackground() {
        let sample = ah + "/Applications"
        plist("Library/LaunchAgents/com.sample.studiopro.agent.plist",
              ["Label": "com.sample.studiopro.agent", "Program": sample + "/Studio Pro.app/Contents/MacOS/Studio Pro", "RunAtLoad": true])
        // Left by a removed app: its program is gone.
        plist("Library/LaunchAgents/net.oldgames.quest.updater.plist",
              ["Label": "net.oldgames.quest.updater", "AssociatedBundleIdentifiers": ["net.oldgames.quest"],
               "ProgramArguments": [atmp + "/gone/Quest Updater", "--check"], "RunAtLoad": true])
        plist("Library/LaunchAgents/com.sample.nightly-backup.plist",
              ["Label": "com.sample.nightly-backup", "ProgramArguments": ["/bin/sh", "-c", "exit 0"], "StartInterval": 86_400])
        func sys(_ rel: String, _ o: [String: Any]) {
            let p = sysRoot + "/" + rel
            try! FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try! PropertyListSerialization.data(fromPropertyList: o, format: .xml, options: 0).write(to: URL(fileURLWithPath: p))
        }
        sys("Library/LaunchDaemons/com.sample.studiosync.helper.plist",
            ["Label": "com.sample.studiosync.helper", "Program": sample + "/Studio Sync.app/Contents/MacOS/Studio Sync", "RunAtLoad": true])
        sys("Library/LaunchAgents/com.apple.sample.helper.plist", ["Label": "com.apple.sample.helper", "Program": "/usr/libexec/PlistBuddy", "RunAtLoad": true])
        let login = "Applications/Studio Sync.app/Contents/Library/LoginItems/Studio Sync Helper.app"
        put(login + "/Contents/MacOS/Studio Sync Helper", mb: 0.2)
        plist(login + "/Contents/Info.plist", ["CFBundleIdentifier": "com.sample.studiosync.login", "CFBundleName": "Studio Sync Helper",
                                              "CFBundleExecutable": "Studio Sync Helper"])
        plist("Applications/Chat.app/Contents/Library/LaunchAgents/com.sample.chat.notifier.plist",
              ["Label": "com.sample.chat.notifier", "BundleProgram": "Contents/MacOS/Chat", "RunAtLoad": true])
    }
    seedBackground()
    let appRules = try AppRuleLoader.loadBundled()
    let symbols = Dictionary(uniqueKeysWithValues: samples.map { ($0.0, $0.4) })
    let icons = AppIconSource { b in sampleIcon(symbols[b.name] ?? "app") }
    func services(fda: Bool) -> Services {
        var s = sealed(try! Services.live(home: ah, preferences: .memory, openSettings: noop))
        s.flags = .memory()
        let rules = s.rules, deny = s.denyList!
        let reader: @Sendable () -> AppsReader = {
            var r = AppsReader(rules: appRules, home: ah, fullDiskAccess: fda,
                               running: (ids: ["com.sample.musicplayer"], executables: []))
            r.appFoldersOverride = [ah + "/Applications"]
            r.signer = { p in p.contains("Studio") ? (team: "SAMPLE", groups: ["SAMPLE.studio"]) : (team: "SAMPLE", groups: []) }
            return r
        }
        s.appsReport = { reader().read() }
        // The first read of a run reads through `appsReading`: it reads the sample apps too, not the live reader's
        // (2026-12-08: the live one read this Mac's /Applications and knew no sample app was running).
        s.appsReading = { progress in reader().read(progress: progress) }
        // Only the temporary home: /Applications is never a root here.
        s.appsEngine = { create in
            let holding = EngineConfiguration.holdingFolder(home: ah)
            if create { try EngineConfiguration.makeHoldingFolder(home: ah) }
            else if !FileManager.default.fileExists(atPath: holding) { return nil }
            return try RemovalEngine(AppsRemoval.environment(home: ah, rules: rules, appRules: appRules, denyList: deny,
                                                            liveState: ProcessSnapshot.take(), holding: holding, homeOnly: true))
        }
        s.lastOpened = { _ in nil }
        let still = StillControl()
        s.backgroundControl = still
        s.backgroundReport = { apps in
            var r = BackgroundReader(home: ah, rules: appRules, apps: apps)
            r.disabledLabels = still.disabledLabels()
            r.systemRoot = sysRoot
            r.signer = { p in
                if p.hasPrefix("/usr/") { return CodeSigner(teamId: nil, name: "Apple", apple: true) }
                return p.hasPrefix(ah + "/Applications/") ? CodeSigner(teamId: "SAMPLE1234", name: "Sample Software Ltd", apple: false) : nil
            }
            return r.read()
        }
        return s
    }
    func appsWindow(_ m: AppModel) -> some View { window(m).environment(\.appIcons, icons) }
    for dark in [false, true] {
        let sfx = dark ? "dark" : "light"
        seedApps()
        seedBackground()
        // What runs in the background, at the smallest window, the default and a large one.
        for size in [Size.windowMin, Size.window, CGSize(width: 1440, height: 900)] {
            let tag = "\(Int(size.width))x\(Int(size.height))-\(sfx)"
            let bm = AppModel(services: services(fda: true))
            bm.tab = .apps
            await bm.apps.scan()
            render(appsWindow(bm), "apps-simple-\(tag)", dark: dark, height: size.height, width: size.width)
            await bm.apps.openBackground()
            render(appsWindow(bm), "apps-background-\(tag)", dark: dark, height: size.height, width: size.width)
            bm.apps.backgroundHovered = bm.apps.backgroundItems.first { $0.label == "com.sample.nightly-backup" }?.path
            render(appsWindow(bm).environment(\.stillHover, bm.apps.backgroundHovered), "apps-background-hover-\(tag)", dark: dark, height: size.height, width: size.width)
            bm.apps.backgroundHovered = nil
            bm.apps.backgroundItemOpen = bm.apps.background?.leftovers.first?.path
            render(appsWindow(bm), "apps-background-leftover-\(tag)", dark: dark, height: size.height, width: size.width)
            bm.apps.backgroundItemOpen = bm.apps.backgroundItems.first { $0.label == "com.apple.sample.helper" }?.path
            render(appsWindow(bm), "apps-background-alone-\(tag)", dark: dark, height: size.height, width: size.width)
            if let mine = bm.apps.backgroundItems.first(where: { $0.label == "com.sample.nightly-backup" }) {
                bm.apps.backgroundItemOpen = mine.path
                render(appsWindow(bm), "apps-background-turnoff-\(tag)", dark: dark, height: size.height, width: size.width)
                // The program's mark pointed at: its command on the page's quiet line.
                render(appsWindow(bm).environment(\.stillHover, "background-mark-program"), "apps-background-item-hover-\(tag)", dark: dark, height: size.height, width: size.width)
                await bm.apps.act(mine)
                render(appsWindow(bm), "apps-background-turnon-\(tag)", dark: dark, height: size.height, width: size.width)
                if let now = bm.apps.backgroundItems.first(where: { $0.label == "com.sample.nightly-backup" }) { await bm.apps.act(now) }
            }
            bm.apps.backgroundItemOpen = bm.apps.backgroundItems.first { $0.label == "com.sample.studiosync.helper" }?.path
            render(appsWindow(bm), "apps-background-everyuser-\(tag)", dark: dark, height: size.height, width: size.width)
            if let left = bm.apps.background?.leftovers.first {
                bm.apps.backgroundItemOpen = left.path
                await bm.apps.act(left)
                render(appsWindow(bm), "apps-background-review-\(tag)", dark: dark, height: size.height, width: size.width)
                bm.apps.cancel()
            }
            bm.apps.closeBackground()
            if let studio = bm.apps.apps.first(where: { $0.bundle.name == "Studio Pro" }) {
                await bm.apps.openPage(studio)
                render(appsWindow(bm), "apps-page-line-\(tag)", dark: dark, height: size.height, width: size.width)
                bm.apps.closePage()
            }
            bm.apps.leftoversOpen = true
            render(appsWindow(bm), "apps-leftovers-agent-\(tag)", dark: dark, height: size.height, width: size.width)
        }
        if backgroundOnly { continue }
        let m = AppModel(services: services(fda: true))
        m.tab = .apps
        await m.apps.scan()
        render(appsWindow(m), "apps-simple-\(sfx)", dark: dark, height: 660)
        let wordsNote = m.apps.report.map { "\($0.apps.count) apps, \($0.leftovers.count) leftovers" } ?? ""
        print("apps: \(wordsNote)")
        if let studio = m.apps.apps.first(where: { $0.bundle.name == "Studio Pro" }) {
            await m.apps.openPage(studio)
            render(appsWindow(m), "apps-page-\(sfx)", dark: dark, height: 900)
            m.apps.closePage()
        }
        if let music = m.apps.apps.first(where: { $0.bundle.name == "Music Player" }) {
            await m.apps.openPage(music)
            render(appsWindow(m), "apps-running-\(sfx)", dark: dark, height: 760)
            m.apps.closePage()
        }
        if let code = m.apps.apps.first(where: { $0.bundle.name == "Code Editor" }) {
            await m.apps.openPage(code)
            render(appsWindow(m), "apps-hint-\(sfx)", dark: dark, height: 760)
            // Held first (Settings' "Keep removed things for 7 days"), so moved, freed and after are three states.
            m.keepsRemoved = true
            m.apps.askToRemoveApp()
            render(appsWindow(m), "apps-review-\(sfx)", dark: dark, height: 660)
            await m.apps.confirmClean()
            render(appsWindow(m), "apps-moved-\(sfx)", dark: dark, height: 660)
            await m.apps.freeNowAfterClean()
            render(appsWindow(m), "apps-freed-\(sfx)", dark: dark, height: 660)
            await m.apps.done()
            render(appsWindow(m), "apps-after-\(sfx)", dark: dark, height: 660)
            print("still there after removing Code Editor: Documents \(FileManager.default.fileExists(atPath: ah + "/Documents/Code Editor/project.txt")), dot-folder \(FileManager.default.fileExists(atPath: ah + "/.codeeditor/settings.json")), name folder \(FileManager.default.fileExists(atPath: ah + "/Library/Application Support/Code Editor/workspace.json"))")
        }
        // Leftovers, as a state of the pane, with two ticked by the person.
        let lm = AppModel(services: services(fda: true))
        lm.tab = .apps
        await lm.apps.scan()
        for l in lm.apps.leftovers where l.bundleId.hasSuffix("quest") { for p in l.parts { lm.apps.toggleLeftover(p) } }
        lm.apps.leftoversOpen = true
        render(appsWindow(lm), "apps-leftovers-\(sfx)", dark: dark, height: 760)
        // Details without Full Disk Access: search and sort, what was not looked at.
        let dm = AppModel(services: services(fda: false))
        dm.tab = .apps
        dm.apps.detail = true
        await dm.apps.scan()
        dm.apps.sort = .name
        render(appsWindow(dm), "apps-details-\(sfx)", dark: dark, height: 1200, top: 900)
        try? FileManager.default.removeItem(atPath: ah + "/Library/Application Support/oort clean")
        try? FileManager.default.removeItem(atPath: ah + "/Applications")
        try? FileManager.default.removeItem(atPath: ah + "/Library")
    }
    try? FileManager.default.removeItem(atPath: atmp)
    print("removed \(atmp)")
    exit(0)
}

// MARK: Files, from synthetic files with sample names in a temporary home folder

if args.contains("--files-only") {
    let ftmp = (NSTemporaryDirectory() as NSString).appendingPathComponent("oortclean-files-shots-" + UUID().uuidString)
    let fhome = ftmp + "/home"
    func put(_ rel: String, mb: Int, daysOld: Double = 3) {
        let p = fhome + "/" + rel
        try! FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: p, contents: Data(repeating: 0x5A, count: mb << 20))
        try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-daysOld * 86_400)], ofItemAtPath: p)
    }
    put("Movies/Trip to the coast.mov", mb: 48, daysOld: 500); put("Movies/Birthday 2021.mp4", mb: 34, daysOld: 1200)
    put("Movies/Exports/Short cut v3.mov", mb: 22, daysOld: 40); put("Movies/Exports/Short cut v2.mov", mb: 20, daysOld: 400)
    put("Documents/Archive/Projects 2019.zip", mb: 26, daysOld: 1500); put("Documents/Archive/Scans.zip", mb: 9, daysOld: 900)
    put("Documents/Thesis draft.pdf", mb: 4, daysOld: 20); put("Documents/Studio/Album cover.psd", mb: 14, daysOld: 300)
    put("Documents/Studio/Poster final.psd", mb: 8, daysOld: 60); put("Documents/Taxes 2022.pdf", mb: 2, daysOld: 700)
    put("Downloads/Sample OS installer.dmg", mb: 30, daysOld: 220); put("Downloads/Design kit.zip", mb: 11, daysOld: 90)
    put("Downloads/Camera firmware.zip", mb: 5, daysOld: 800); put("Downloads/Slides.key", mb: 6, daysOld: 10)
    // Copies for Duplicates: every sample file has the same bytes, so files of one size are copies. One is a clone.
    put("Downloads/Trip to the coast (1).mov", mb: 48, daysOld: 30); put("Documents/Archive/Scans copy.zip", mb: 9, daysOld: 100)
    _ = clonefile(fhome + "/Movies/Exports/Short cut v3.mov", fhome + "/Documents/Short cut v3.mov", 0)
    for f in ["Movies", "Documents", "Downloads"] { try? FileManager.default.createDirectory(atPath: fhome + "/" + f, withIntermediateDirectories: true) }
    final class Access: @unchecked Sendable { var full = true }
    let access = Access()
    let fs = { () -> Services in
        var s = sealed(try! Services.live(home: resolved(fhome), preferences: .memory, openSettings: noop))
        // Nothing the renders choose is remembered on this Mac.
        s.flags = .memory()
        // The app's own counter (shown once per launch), kept in memory.
        final class Counts: @unchecked Sendable { var v: [String: Int] = [:] }
        let counts = Counts()
        s.offerCounter = LocalOfferCounter(read: { counts.v[$0] ?? 0 }, write: { counts.v[$0] = $1 })
        s.filesStorePath = resolved(ftmp) + "/files.ocfiles"
        s.fullDiskAccess = { access.full }
        s.oortAppURL = { nil }
        s.openURL = noop
        return s
    }()
    for dark in [false, true] {
        let sfx = dark ? "dark" : "light"
        // Without Full Disk Access, Documents and Downloads are folders macOS guards: not looked at, named.
        access.full = false
        let refused = AppModel(services: fs)
        await refused.openLensAndWait(.largest)
        render(window(refused), "overview-largest-no-access-\(sfx)", dark: dark, height: 660)
        access.full = true
        unlink(resolved(ftmp) + "/files.ocfiles")
        let m = AppModel(services: fs)
        m.openLens(.largest)
        render(window(m), "overview-largest-reading-\(sfx)", dark: dark, height: 660)
        await m.openLensAndWait(.largest)
        render(window(m), "overview-largest-\(sfx)", dark: dark, height: 660)
        // Duplicates, as a view of Details: found, one copy ticked, its review. Nothing is removed here.
        await m.openLensAndWait(.duplicates)
        render(window(m), "overview-duplicates-\(sfx)", dark: dark, height: 900)
        if let g = m.files.dupes?.report?.groups.first, let c = g.copies.last { m.files.toggleDuplicate(c.path) }
        render(window(m), "overview-duplicates-ticked-\(sfx)", dark: dark, height: 900)
        m.files.askToRemoveDuplicates()
        render(window(m), "overview-duplicates-review-\(sfx)", dark: dark, height: 660)
        m.files.cancel()
        await m.openLensAndWait(.old)
        render(window(m), "overview-old-\(sfx)", dark: dark, height: 900)
        await m.openLensAndWait(.largest)
        let idx = m.files.index!
        let pick = ["Trip to the coast.mov", "Projects 2019.zip", "Short cut v2.mov"].compactMap { n in idx.files.firstIndex { $0.name == n }.map(Int32.init) }
        m.files.selection = Set(pick)
        try? await Task.sleep(for: .milliseconds(200))
        render(window(m), "overview-selection-\(sfx)", dark: dark, height: 900)
        if let o = m.files.selectionOffer { m.files.showOffer(o) }
        render(window(m), "overview-offer-\(sfx)", dark: dark, height: 660)
        m.files.closeOffer()
        m.files.askToRemove()
        render(window(m), "overview-files-review-\(sfx)", dark: dark, height: 660)
        await m.files.confirmClean()
        render(window(m), "overview-files-keep-or-free-\(sfx)", dark: dark, height: 660)
        await m.files.freeNowAfterClean()
        render(window(m), "overview-files-freed-\(sfx)", dark: dark, height: 660)
        m.openSettings()
        render(window(m), "settings-\(sfx)", dark: dark, height: 660)
        m.closeSettings()
        // Put the moved files back in place for the next round.
        put("Movies/Trip to the coast.mov", mb: 48, daysOld: 500); put("Movies/Exports/Short cut v2.mov", mb: 20, daysOld: 400)
        put("Documents/Archive/Projects 2019.zip", mb: 26, daysOld: 1500)
    }
    try? FileManager.default.removeItem(atPath: ftmp)
    print("removed \(ftmp)")
    exit(0)
}

// MARK: Overview and Junk from this Mac, read-only

let live = sealed(try Services.live(home: realHome, support: renderSupport, preferences: .memory, openSettings: noop))
let t0 = monotonicSeconds()
var (ov, realFolders) = try live.overviewWithFolders!()
print(String(format: "overview read in %.2f s, %d folders kept for the Map", monotonicSeconds() - t0, realFolders?.count ?? 0))
let folders = realFolders?.renamed({ sampler.path($0) }, home: sampler.sampleHome)
for b in ov.bands.indices {
    for p in ov.bands[b].parts.indices { ov.bands[b].parts[p].path = sampler.path(ov.bands[b].parts[p].path) }
}
ov.scanRoot = sampler.path(ov.scanRoot)

let t1 = monotonicSeconds()
var report = try live.junkReport()
let realSizes = live.privateSizes(report.groups.flatMap { $0.items.filter { $0.blockers.isEmpty }.map(\.path) })
print(String(format: "junk read in %.2f s", monotonicSeconds() - t1))
var sizes: [String: Int64?] = [:]
for (k, v) in realSizes { sizes[sampler.path(k)] = v }
report.home = sampler.sampleHome
for g in report.groups.indices {
    for i in report.groups[g].items.indices {
        report.groups[g].items[i].path = sampler.path(report.groups[g].items[i].path)
        report.groups[g].items[i].blockers = sampler.findings(report.groups[g].items[i].blockers)
        report.groups[g].items[i].cautions = sampler.findings(report.groups[g].items[i].cautions)
        if report.groups[g].items[i].ownerBundleId != nil { report.groups[g].items[i].ownerBundleId = "com.example.app" }
    }
    report.groups[g].refused = []
    if report.groups[g].command != nil { report.groups[g].command!.blockers = sampler.findings(report.groups[g].command!.blockers) }
}

var sample = live
sample.home = sampler.sampleHome
// The drawn models never remove: their engine is refused.
sample.engine = { _ in nil }
// Nothing the renders open is remembered on this Mac.
sample.flags = .memory()

for dark in [false, true] {
    let suffix = dark ? "dark" : "light"
    let m = AppModel(overview: OverviewModel(services: sample, overview: ov, folders: folders), junk: JunkModel(services: sample), tab: .overview)
    m.junk.apply(report, privateSizes: sizes)
    await m.refreshMap()
    // The window as it opens (simple first): the Map, the free space, one sentence and the Clean button.
    m.overview.detail = false
    render(window(m), "overview-\(suffix)", dark: dark, height: 660)
    // After "Details": the legend, the bands, the remainder and Full Disk Access below the Map.
    m.overview.detail = true
    render(window(m), "overview-details-\(suffix)", dark: dark, height: 660)
    m.overview.detail = false
    if dark, let tree = m.map.tree, let files = tree.children.first(where: { $0.kind == .yourFiles }) ?? tree.children.first {
        // Zoomed into a group, with its largest block pointed at: the outline and the detail line.
        m.map.zoom(to: files.id)
        let l = MapLayoutEngine.layout(root: tree, focus: files.id, bounds: CGRect(x: 0, y: 0, width: 672, height: 420))
        if let b = l.blocks.first(where: { $0.level == 1 }) {
            m.map.hover = MapHover(b)
        }
        render(window(m), "map-zoomed-dark", dark: true, height: 660)
        m.map.hover = nil
        m.map.zoom(to: tree.id)
    }
    if let g = report.groups.first(where: { $0.ruleId == "user-caches" && !$0.items.isEmpty }) { m.junk.expanded.insert(g.ruleId) }
    m.tab = .junk
    // As it opens: the figure, one sentence, the tiles and the Clean button. After "Review": every item.
    m.junk.detail = false
    render(window(m), "junk-\(suffix)", dark: dark, height: 660)
    m.junk.detail = true
    render(window(m), "junk-review-\(suffix)", dark: dark, height: 660)
    m.junk.detail = false
}
// MARK: the stage: filmstrips of the pile arriving, a clean as a scene, a tab change and the sidebar

/// One frame of the window, drawn at scale 1.
@MainActor func frame(_ v: AnyView) -> CGImage? {
    let r = ImageRenderer(content: v.frame(width: 1000, height: 660))
    r.scale = 1
    r.proposedSize = ProposedViewSize(width: 1000, height: 660)
    return r.cgImage
}

/// Frames at half size, four to a row, each with its caption; `crop` keeps only part of each frame.
@MainActor func strip(_ frames: [(CGImage?, String)], _ name: String, dark: Bool, crop: CGRect = CGRect(x: 0, y: 0, width: 1000, height: 660)) {
    let k: CGFloat = 0.5, gap: CGFloat = 12, cap: CGFloat = 26
    let fw = crop.width * k, fh = crop.height * k
    let cols = min(frames.count, crop.width < 500 ? 6 : 4), rows = (frames.count + cols - 1) / cols
    let total = CGSize(width: CGFloat(cols) * fw + CGFloat(cols - 1) * gap, height: CGFloat(rows) * (fh + cap + gap))
    let ctx = MapBench.context(total, scale: 2)
    ctx.setFillColor(MapTones.color(dark ? 0x1E1E1E : 0xFFFFFF)); ctx.fill(CGRect(origin: .zero, size: total))
    for (i, (v, caption)) in frames.enumerated() {
        guard let img = v, let c = img.cropping(to: crop) else { continue }
        let x = CGFloat(i % cols) * (fw + gap), y = CGFloat(i / cols) * (fh + cap + gap)
        ctx.saveGState()
        ctx.translateBy(x: x, y: y + fh); ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        ctx.draw(c, in: CGRect(x: 0, y: 0, width: fw, height: fh))
        ctx.restoreGState()
        MapFilm.caption(ctx, caption, at: CGPoint(x: x, y: y + fh + 18), dark: dark)
    }
    writePNG(ctx.makeImage()!, name)
}

@MainActor func stageFilms() async {
    let gb: Int64 = 1_000_000_000
    for dark in [false, true] {
        let sfx = dark ? "dark" : "light"
        let m = AppModel(overview: OverviewModel(services: sample, overview: ov, folders: folders), junk: JunkModel(services: sample), tab: .junk)
        m.junk.apply(report, privateSizes: sizes)
        await m.refreshMap()
        m.junk.detail = false
        // The pile arriving: a first appearance, biggest first.
        strip([0, 20, 40, 80, 120, 200, 320].map { ms in
            (frame(StageFilm.window(m, junkFrom: .nothing, t: Double(ms) / 1000, dark: dark)), "\(ms) ms")
        }, "film-pile-arrive-\(sfx)", dark: dark)
        // A tab change, Overview to Junk: the selection slides, the new stage rises 12 pt as the old one fades.
        let tabTimes = [0, 30, 60, 100, 160, 240]
        strip(tabTimes.map { ms in (frame(StageFilm.window(m, t: Double(ms) / 1000, tabFrom: .overview, dark: dark)), "\(ms) ms") },
              "film-tab-change-\(sfx)", dark: dark)
        strip(tabTimes.map { ms in (frame(StageFilm.window(m, t: Double(ms) / 1000, tabFrom: .overview, dark: dark)), "\(ms) ms") },
              "film-sidebar-\(sfx)", dark: dark, crop: CGRect(x: 0, y: 0, width: 240, height: 240))
        await cleanFilms(dark: dark)
        m.junk.step = .none
        // A rule's review, opened by pressing its block.
        if let g = report.groups.first(where: { !$0.items.isEmpty }) {
            m.junk.openRule = g.ruleId
            render(StageFilm.window(m, dark: dark), "junk-rule-\(sfx)", dark: dark, height: 660)
            m.junk.openRule = nil
        }
    }
}
/// A dummy Mac with its Overview, Map and Junk read, on the Junk tab. Nothing on this Mac is read or written.
@MainActor func dummyApp(_ k: DummyScenario.Kind) async throws -> AppModel {
    let disk = DummyDisk(DummyScenario.make(k), clock: DummyClock(.instant))
    let s = disk.services()
    let (o, f) = try s.overviewWithFolders?() ?? (try s.overview(), nil)
    let m = AppModel(overview: OverviewModel(services: s, overview: o, folders: f), junk: JunkModel(services: s), tab: .junk)
    await m.junk.scan()
    m.junk.tickedCommands = []
    await m.junk.loadHeld()
    await m.refreshMap()
    return m
}

/// A clean as a scene, each film one dummy Mac from start to end, so every figure is one chain: the plan, what
/// moved, what the disk gained and the sidebar. Big gain: a nearly full 256 GB Mac. Small gain: a 2 TB Mac with
/// little junk, where the gain is a thin block and its figure stands in a callout.
/// The default clean (the owner, 2026-12-05): the pile, one press, the ticked blocks leave into the disk, the slice
/// opens, the figure. Then the person's own files' review, the Settings switch, and the flow with the switch on. At
/// 960 by 640, the window's opening size. Dummy Macs only.
@MainActor func freeFlow(dark: Bool) async {
    let sfx = dark ? "dark" : "light"
    let w: CGFloat = 960, h: CGFloat = 640
    guard let m = try? await dummyApp(.typical256) else { print("no dummy"); return }
    render(StageFilm.window(m, dark: dark), "free-1-pile-\(sfx)", dark: dark, height: h, scale: 1, width: w)
    m.junk.origin = .junk
    var frames: [(CGImage?, String)] = [(frame(StageFilm.window(m, dark: dark)), "pile")]
    m.junk.step = .cleaning
    for ms in [60, 150, 300] {
        frames.append((frame(StageFilm.window(m, junkFrom: .pile, t: Double(ms) / 1000, progress: 0, dark: dark)), "freeing \(ms) ms"))
    }
    render(StageFilm.window(m, junkFrom: .pile, t: 0.15, progress: 0, dark: dark), "free-2-freeing-\(sfx)", dark: dark, height: h, scale: 1, width: w)
    m.junk.step = .none
    await m.junk.clean(from: .junk)
    guard case .freed(let fr) = m.junk.step else { print("not freed: \(m.junk.step)"); return }
    print("free flow: gained \(Format.bytes(fr.gained ?? 0)), free \(Format.bytes(fr.freeBefore ?? 0)) to \(Format.bytes(fr.freeAfter ?? 0))")
    for p in [0.3, 0.7, 1.0] {
        frames.append((frame(StageFilm.window(m, junkFrom: .freeing, t: 0.3, progress: p, dark: dark)), "freed \(Int(p * Motion.roll * 1250)) ms"))
    }
    strip(frames, "film-free-\(sfx)", dark: dark)
    render(StageFilm.window(m, junkFrom: .freeing, t: 1, progress: 1, dark: dark), "free-3-freed-\(sfx)", dark: dark, height: h, scale: 1, width: w)
    // The Overview never shows Junk's clean: its own page, with the sidebar's figure changed.
    m.tab = .overview
    render(StageFilm.window(m, dark: dark), "free-4-overview-after-junk-\(sfx)", dark: dark, height: h, scale: 1, width: w)
    // A person's own files: the review, with the sentence that this cannot be undone.
    m.select(.overview)
    await m.openLensAndWait(.largest)
    m.files.selection = Set(m.files.rows.prefix(2))
    m.files.askToRemove()
    render(StageFilm.window(m, dark: dark), "free-5-files-review-\(sfx)", dark: dark, height: h, scale: 1, width: w)
    m.files.cancel()
    m.closeLens()
    m.overview.detail = false
    // Settings, with the switch off.
    m.openSettings()
    render(StageFilm.window(m, dark: dark), "free-6-settings-\(sfx)", dark: dark, height: h, scale: 1, width: w)
    m.closeSettings()
    // The switch on: the clean holds what it removed, says so, and offers Put back and Free now quietly.
    guard let k = try? await dummyApp(.typical256) else { return }
    k.keepsRemoved = true
    await k.junk.clean(from: .junk)
    render(StageFilm.window(k, junkFrom: .folding, t: 1, progress: 1, dark: dark), "free-7-kept-\(sfx)", dark: dark, height: h, scale: 1, width: w)
    await k.junk.done()
    k.junk.detail = true
    render(StageFilm.window(k, dark: dark), "free-8-recently-removed-\(sfx)", dark: dark, height: h, scale: 1, width: w)
}

if args.contains("--free-flow-only") {
    for dark in [false, true] { await freeFlow(dark: dark) }
    exit(0)
}

@MainActor func cleanFilms(dark: Bool) async {
    let sfx = dark ? "dark" : "light"
    for (label, kind) in [("big", DummyScenario.Kind.typical256), ("small", .big2TB)] {
        guard let m = try? await dummyApp(kind) else { print("no dummy \(kind)"); continue }
        // The film of the held path: the Settings switch on.
        m.keepsRemoved = true
        var frames: [(CGImage?, String)] = []
        var moved: [(CGImage?, String)] = [], freeing: [(CGImage?, String)] = []
        frames.append((frame(StageFilm.window(m, dark: dark)), "pile"))
        render(StageFilm.window(m, dark: dark), "stage-pile-\(label)-\(sfx)", dark: dark, height: 660)
        m.junk.askToClean()
        guard case .confirming(let plan) = m.junk.step else { print("no plan for \(kind)"); continue }
        frames.append((frame(StageFilm.window(m, junkFrom: .pile, t: 0.08, dark: dark)), "review 80 ms"))
        frames.append((frame(StageFilm.window(m, junkFrom: .pile, t: 0.3, dark: dark)), "review 300 ms"))
        // While the clean runs: the ticked blocks slide together into one held block in the pile's place.
        m.junk.step = .cleaning
        for ms in [40, 90, 150, 300] {
            let f = (frame(StageFilm.window(m, junkFrom: .review, t: Double(ms) / 1000, dark: dark)), "moving \(ms) ms")
            frames.append(f); moved.append(f)
        }
        m.junk.step = .confirming(plan)
        await m.junk.confirmClean()
        guard case .cleaned(let o) = m.junk.step else { print("not moved: \(m.junk.step)"); continue }
        print("\(label): plan \(Format.bytes(m.junk.bytes(of: plan))), moved \(Format.bytes(o.movedBytes)), junk now \(Format.bytes(m.junk.total))")
        let movedFrame = (frame(StageFilm.window(m, junkFrom: .folding, t: 1, progress: 1, dark: dark)), "moved")
        frames.append(movedFrame); moved.append(movedFrame)
        render(StageFilm.window(m, junkFrom: .folding, t: 1, progress: 1, dark: dark), "stage-moved-\(label)-\(sfx)", dark: dark, height: 660)
        let cleaned = m.junk.step
        // Freeing: the held block shrinks into its place on the disk while the disk takes the frame.
        StageFilm.freeing(m.junk, bytes: o.movedBytes)
        for ms in [40, 100, 180, 300] {
            let f = (frame(StageFilm.window(m, junkFrom: .held, t: Double(ms) / 1000, progress: 0, dark: dark)), "freeing \(ms) ms")
            frames.append(f); freeing.append(f)
        }
        m.junk.step = cleaned
        await m.junk.freeNowAfterClean()
        guard case .freed(let fr) = m.junk.step else { print("not freed: \(m.junk.step)"); continue }
        print("\(label): gained \(Format.bytes(fr.gained ?? 0)), free \(Format.bytes(fr.freeBefore ?? 0)) to \(Format.bytes(fr.freeAfter ?? 0))")
        for p in [0.15, 0.35, 0.6, 1.0] {
            let f = (frame(StageFilm.window(m, junkFrom: .freeing, t: 0.3, progress: p, dark: dark)), "freed \(Int(p * Motion.roll * 1250)) ms")
            frames.append(f); freeing.append(f)
        }
        strip(frames, "film-clean-\(label)-\(sfx)", dark: dark)
        strip(moved, "film-moved-\(label)-\(sfx)", dark: dark)
        strip(freeing, "film-freeing-\(label)-\(sfx)", dark: dark)
        render(StageFilm.window(m, junkFrom: .freeing, t: 1, progress: 1, dark: dark), "stage-freed-\(label)-\(sfx)", dark: dark, height: 660)
        // The same result on the Overview: the Map, with the disk picture under it.
        m.tab = .overview
        render(StageFilm.window(m, progress: 1, dark: dark), "overview-freed-\(label)-\(sfx)", dark: dark, height: 660)
        m.tab = .junk
        // The window's smallest size and a wide window: the picture scales, the buttons stay at the corners.
        for (w, h, tag) in [(Size.windowMin.width, Size.windowMin.height, "min"), (1600, 1000, "1600")] as [(CGFloat, CGFloat, String)] {
            render(StageFilm.window(m, junkFrom: .freeing, t: 1, progress: 1, dark: dark), "size-\(tag)-freed-\(label)-\(sfx)",
                   dark: dark, height: h, scale: 1, width: w)
        }
        guard label == "big", let again = try? await dummyApp(kind) else { continue }
        for (w, h, tag) in [(Size.windowMin.width, Size.windowMin.height, "min"), (1600, 1000, "1600")] as [(CGFloat, CGFloat, String)] {
            again.junk.step = .none
            render(StageFilm.window(again, dark: dark), "size-\(tag)-pile-\(sfx)", dark: dark, height: h, scale: 1, width: w)
            again.junk.askToClean()
            render(StageFilm.window(again, junkFrom: .pile, t: 1, dark: dark), "size-\(tag)-review-\(sfx)", dark: dark, height: h, scale: 1, width: w)
            if case .confirming(let p) = again.junk.step {
                again.junk.step = .cleaning
                render(StageFilm.window(again, junkFrom: .review, t: 1, dark: dark), "size-\(tag)-moved-\(sfx)", dark: dark, height: h, scale: 1, width: w)
                again.junk.step = .confirming(p)
                again.junk.cancel()
            }
            again.tab = .overview
            render(StageFilm.window(again, dark: dark), "size-\(tag)-overview-\(sfx)", dark: dark, height: h, scale: 1, width: w)
            again.tab = .junk
        }
    }
}

/// The disk picture of a clean's result, case by case (docs/DESIGN.md section 5, round 4): a gain that is a large part
/// of the disk, a middling one, a tiny one, nothing freed, and a partial clean; light and dark, at the window's least,
/// opening and a wide size. Each case is one dummy Mac with its result set from fixed figures, except the partial clean,
/// which runs the dummy's own clean. Dummy Macs only: nothing on this Mac is read or removed.
@MainActor func diskCases(dark: Bool) async {
    let sfx = dark ? "dark" : "light"
    let cases: [(String, DummyScenario.Kind, Int64?)] = [
        ("large", .typical256, 12_450_000_000), ("middle", .developer, 16_510_000_000), ("tiny", .big2TB, 410_000_000),
        ("zero", .developer, 0), ("partial", .skippedAndFailed, nil)]
    for (name, kind, gain) in cases {
        guard let m = try? await dummyApp(kind) else { print("no dummy \(kind)"); continue }
        let free = m.overview.overview?.volume.available ?? 0
        m.junk.origin = .junk
        var frames: [(CGImage?, String)] = [(frame(StageFilm.window(m, dark: dark)), "pile")]
        m.junk.step = .cleaning
        for ms in [60, 150] {
            frames.append((frame(StageFilm.window(m, junkFrom: .pile, t: Double(ms) / 1000, progress: 0, dark: dark)), "freeing \(ms) ms"))
        }
        if let gain {
            // What a clean takes leaves the report at once (`JunkModel.dropMoved`): nothing ticked stays behind it, so the
            // sidebar and the Clean button drop as in the app.
            m.junk.ticked = []
            m.junk.tickedCommands = []
            m.junk.step = .freed(FreeOutcome(freedItems: gain > 0 ? 42 : 0, failed: [], expected: gain, gained: gain,
                                             freeBefore: free, freeAfter: free + gain))
        } else {
            m.junk.step = .none
            await m.junk.clean(from: .junk)
        }
        guard case .freed(let fr) = m.junk.step else { print("\(name): not freed: \(m.junk.step)"); continue }
        print("\(name): gained \(Format.bytes(fr.gained ?? 0)) on \(Format.bytes(m.overview.overview?.volume.totalCapacity ?? 0)), free \(Format.bytes(fr.freeBefore ?? 0)) to \(Format.bytes(fr.freeAfter ?? 0))")
        for p in [0.2, 0.45, 0.7, 1.0] {
            frames.append((frame(StageFilm.window(m, junkFrom: .freeing, t: 0.3, progress: p, dark: dark)), "freed \(Int(p * Motion.roll * 1250)) ms"))
        }
        strip(frames, "film-disk-\(name)-\(sfx)", dark: dark)
        for (w, h) in [(800, 520), (960, 640), (1600, 1000)] as [(CGFloat, CGFloat)] {
            render(StageFilm.window(m, junkFrom: .freeing, t: 1, progress: 1, dark: dark), "disk-\(name)-\(Int(w))-\(sfx)",
                   dark: dark, height: h, scale: 1, width: w)
        }
        // The small form: the Overview's own clean, the band under the Map.
        m.junk.origin = .overview
        m.tab = .overview
        for (w, h) in [(800, 520), (960, 640), (1600, 1000)] as [(CGFloat, CGFloat)] {
            render(StageFilm.window(m, progress: 1, dark: dark), "disk-\(name)-overview-\(Int(w))-\(sfx)", dark: dark, height: h, scale: 1, width: w)
        }
    }
}
if args.contains("--disk-cases-only") {
    for dark in [false, true] { await diskCases(dark: dark) }
    exit(0)
}

await stageFilms()
if args.contains("--stage-only") { exit(0) }

// MARK: a clean as states of the Overview's pane: review, the rule 8 question, and the freeing moment

@MainActor func pane(_ m: AppModel, progress: Double?, dark: Bool) -> CGImage? {
    let r = ImageRenderer(content: PaneFilm.view(m, progress: progress, dark: dark).frame(width: 1000, height: 660))
    r.scale = 1
    r.proposedSize = ProposedViewSize(width: 1000, height: 660)
    return r.cgImage
}

@MainActor func paneStrips() {
    let gb: Int64 = 1_000_000_000
    let before = ov.volume.available
    // The sample Map holds 38 GB for undo; the figures match it.
    let outcome = FreeOutcome(freedItems: 214, failed: [], expected: 38 * gb, gained: 38 * gb,
                              freeBefore: before, freeAfter: before + 38 * gb,
                              removed: [RemovedItem(path: "/Users/sample/Library/Caches/com.example.browser", bytes: 800_000_000),
                                        RemovedItem(path: "/Users/sample/Library/Developer/Xcode/DerivedData/SampleApp-abc", bytes: 440_000_000)])
    let held = MapSamples.mac(cleaned: true), freed = MapSamples.mac(cleaned: true, freed: true)
    let times = [0, 60, 120, 200, 300, 420]
    for dark in [false, true] {
        do {
            let m = AppModel(overview: OverviewModel(services: sample, overview: ov), junk: JunkModel(services: sample), tab: .overview)
            m.map.set(held)
            m.junk.origin = .overview
            m.junk.step = .freed(outcome)
            let size = PaneFilm.mapSize(step: m.junk.step)
            let a = MapAnimator()
            a.freeingExit = .emptyThenClose
            let bounds = CGRect(origin: .zero, size: size)
            let first = MapLayoutEngine.layout(root: held, focus: held.id, bounds: bounds)
            a.apply(first, snap: true); a.finish()
            a.apply(MapLayoutEngine.layout(root: freed, focus: freed.id, bounds: bounds, previousOrder: first.order))
            let fw: CGFloat = 500, fh: CGFloat = 330, gap: CGFloat = 12, cap: CGFloat = 26
            let total = CGSize(width: CGFloat(times.count) * fw + CGFloat(times.count - 1) * gap, height: fh + cap)
            let ctx = MapBench.context(total, scale: 1)
            ctx.setFillColor(MapTones.color(dark ? 0x1E1E1E : 0xFFFFFF)); ctx.fill(CGRect(origin: .zero, size: total))
            var now = 0
            for (i, t) in times.enumerated() {
                while now < t { a.step(1.0 / 120); now += 1000 / 120 }
                let p = min(1, Double(t) / (Motion.roll * 1250))
                m.map.still = a.blocks
                guard let img = pane(m, progress: p, dark: dark) else { continue }
                ctx.saveGState()
                ctx.translateBy(x: CGFloat(i) * (fw + gap), y: fh); ctx.scaleBy(x: 1, y: -1)
                ctx.interpolationQuality = .high
                ctx.draw(img, in: CGRect(x: 0, y: 0, width: fw, height: fh))
                ctx.restoreGState()
                MapFilm.caption(ctx, "\(t) ms", at: CGPoint(x: CGFloat(i) * (fw + gap), y: fh + 18), dark: dark)
            }
            writePNG(ctx.makeImage()!, "pane-freeing-\(dark ? "dark" : "light")")
        }
    }
    // The states before: the review of the exact list, and the rule 8 question with the held block on the Map.
    let m = AppModel(overview: OverviewModel(services: sample, overview: ov), junk: JunkModel(services: sample), tab: .overview)
    m.map.set(MapSamples.mac())
    let id = ItemIdentity(device: 1, inode: 1, type: .directory, size: 0, mtimeNanos: 0)
    let samples: [(String, String, Int64)] = [
        ("user-caches", "/Users/sample/Library/Caches/com.example.browser", 21_000_000_000),
        ("xcode-derived-data", "/Users/sample/Library/Developer/Xcode/DerivedData/SampleApp-abc", 15_400_000_000),
        ("user-caches", "/Users/sample/Library/Caches/com.example.music", 1_600_000_000),
    ]
    let plan = CleanPlan(rulesVersion: "sample", denyListVersion: "sample", home: "/Users/sample",
                         items: samples.map { PlanItem(ruleId: $0.0, path: $0.1, identity: id, allocated: $0.2) }, commands: [])
    m.junk.origin = .overview
    m.junk.step = .confirming(plan)
    if let img = pane(m, progress: 1, dark: false) { writePNG(img, "pane-review-light") }
    m.map.set(held)
    let moved = samples.compactMap { s -> ItemOutcome? in
        let json = #"{"ruleId":"\#(s.0)","path":"\#(s.1)","status":"moved","reasons":[],"allocated":\#(s.2)}"#
        return try? JSONDecoder().decode(ItemOutcome.self, from: Data(json.utf8))
    }
    m.junk.step = .cleaned(CleanOutcome(moved: moved, notMoved: [], commands: [], movedBytes: 38 * gb, cleanFolder: nil, gained: 0))
    if let img = pane(m, progress: 1, dark: false) { writePNG(img, "pane-moved-light") }
}
paneStrips()
if args.contains("--panes-only") { exit(0) }

// MARK: the steps of a clean, in a temporary folder

let tmp = (NSTemporaryDirectory() as NSString).appendingPathComponent("oortclean-shots-" + UUID().uuidString)
let home = tmp + "/home"
func write(_ rel: String, mb: Int) {
    let p = home + "/" + rel
    try! FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: p, contents: Data(repeating: 0x5A, count: mb << 20))
}
func seed() {
    write("Library/Caches/com.example.browser/cache.db", mb: 24)
    write("Library/Caches/com.example.music/artwork.bin", mb: 12)
    write("Library/Caches/com.example.editor/index.bin", mb: 6)
    write("Library/Developer/Xcode/DerivedData/SampleApp-abcdefghijklmnop/Build/out.o", mb: 40)
}
seed()

var sandbox = sealed(try Services.live(home: resolved(home), preferences: .memory, openSettings: noop))
sandbox.flags = .memory()
for dark in [false, true] {
    let suffix = dark ? "dark" : "light"
    // The default: one press frees the space. Then the Settings switch on: the clean holds what it removed.
    for keep in [false, true] {
        seed()
        let m = AppModel(overview: OverviewModel(services: sandbox, overview: ov), junk: JunkModel(services: sandbox), tab: .junk)
        m.keepsRemoved = keep
        await m.junk.scan()
        // Owner commands act on the whole Mac. They are refused here anyway; untick them so the card shows none.
        m.junk.tickedCommands = []
        await m.junk.clean(from: .junk)
        render(window(m), (keep ? "clean-kept-" : "clean-freed-") + suffix, dark: dark, height: 660)
        if keep {
            await m.junk.done()
            m.junk.detail = true
            render(window(m), "recently-removed-\(suffix)", dark: dark)
            if let h = m.junk.held.first { await m.junk.freeNow(h.folder) }
            m.keepsRemoved = false
        }
    }
}

try? FileManager.default.removeItem(atPath: tmp)
print("removed \(tmp)")

func resolved(_ p: String) -> String {
    var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
    return realpath(p, &buf) != nil ? String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) : p
}

// MARK: the window pass: every state at the least size, the default, a large and a short wide window

/// Every tab and every step of a clean (StageStates.swift), as the window draws it at each size, light and dark: one
/// PNG per state, size and theme, and one sheet per state with the four sizes, light above dark. Dummy Macs only.
@MainActor func windowPass() async {
    let sizes: [(CGFloat, CGFloat, String)] = [(Size.windowMin.width, Size.windowMin.height, "min"), (Size.window.width, Size.window.height, "default"),
                                               (1600, 1000, "large"), (1400, 560, "short")]
    // `--only <word>`: only the states whose name starts with it ("junk", "overview largest"); a word ending in "$" names
    // one state exactly ("overview$").
    let only = args.firstIndex(of: "--only").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
    func picked(_ name: String) -> Bool {
        guard let only else { return true }
        return only.hasSuffix("$") ? name == String(only.dropLast()) : name.hasPrefix(only)
    }
    for st in StageStates.all where picked(st.name) {
        let slug = st.name.replacingOccurrences(of: " ", with: "-")
        var cells: [(CGImage, String)] = []
        for dark in [false, true] {
            for (w, h, tag) in sizes {
                let m = await st.model()
                let view = AppRoot(model: m).drawnOffscreen().environment(\.appIcons, SampleAppIcons.source)
                    .environment(\.colorScheme, dark ? .dark : .light).frame(width: w, height: h)
                let r = ImageRenderer(content: view)
                // `--scale N` draws the pass at that scale (2: as a retina screen shows it); 1 otherwise.
                r.scale = args.contains("--scale") ? scale : 1
                r.proposedSize = ProposedViewSize(width: w, height: h)
                guard let cg = r.cgImage else { print("could not draw \(slug) \(tag)"); continue }
                writePNG(cg, "\(slug)-\(tag)-\(dark ? "dark" : "light")")
                cells.append((cg, "\(tag) \(Int(w))x\(Int(h))\(dark ? " dark" : "")"))
            }
        }
        sheet(cells, columns: sizes.count, "sheet-\(slug)")
    }
}

@MainActor func appsFillPass() async {
    let sizes: [(CGFloat, CGFloat, String)] = [(Size.windowMin.width, Size.windowMin.height, "min"), (Size.window.width, Size.window.height, "default"),
                                               (1600, 1000, "large"), (1400, 560, "short")]
    for dark in [false, true] {
        for (w, h, tag) in sizes {
            // Each state asks for its scan as the person's Scan does (AppsStillStates.swift, checked by AppsPageTests).
            for c in await AppsStillStates.all() {
                let view = AppRoot(model: c.model).drawnOffscreen().environment(\.appIcons, SampleAppIcons.source)
                    .environment(\.colorScheme, dark ? .dark : .light).frame(width: w, height: h)
                let r = ImageRenderer(content: view)
                r.scale = 1
                r.proposedSize = ProposedViewSize(width: w, height: h)
                if let cg = r.cgImage { writePNG(cg, "\(c.name)-\(tag)-\(dark ? "dark" : "light")") } else { print("could not draw \(c.name) \(tag)") }
                c.release()
            }
        }
    }
}

@MainActor func tuneUpPass() async {
    let sizes: [(CGFloat, CGFloat)] = [(800, 520), (960, 640), (1440, 900)]
    for name in ["overview details", "tune up", "tune up after runs"] {
        guard let st = StageStates.all.first(where: { $0.name == name }) else { continue }
        let slug = name.replacingOccurrences(of: " ", with: "-")
        var cells: [(CGImage, String)] = []
        for dark in [false, true] {
            for (w, h) in sizes {
                let m = await st.model()
                let view = AppRoot(model: m).drawnOffscreen().environment(\.appIcons, SampleAppIcons.source)
                    .environment(\.colorScheme, dark ? .dark : .light).frame(width: w, height: h)
                let r = ImageRenderer(content: view)
                r.scale = 1
                r.proposedSize = ProposedViewSize(width: w, height: h)
                guard let cg = r.cgImage else { print("could not draw \(slug)"); continue }
                let tag = "\(Int(w))x\(Int(h))-\(dark ? "dark" : "light")"
                writePNG(cg, "\(slug)-\(tag)")
                cells.append((cg, tag))
            }
        }
        sheet(cells, columns: sizes.count, "sheet-\(slug)")
    }
}

@MainActor func settingsPass() async {
    let sizes: [(CGFloat, CGFloat)] = [(800, 520), (960, 640), (1600, 1000)]
    guard let st = StageStates.all.first(where: { $0.name == "settings" }) else { return }
    // Each section scrolled to the top; two states of Cleaning: Junk's rules open, and something held; Never touch
    // with entries, the longest real kind of path among them; Access with a refused folder and with every one refused.
    var shots: [(String, SettingsSection?, Bool, StageState, @MainActor (AppModel) async -> Void)] =
        SettingsSection.allCases.map { s in (s.rawValue, s == .cleaning ? nil : s, false, st, { _ in }) }
    shots.append(("cleaning-rules", .cleaning, true, st, { _ in }))
    shots.append(("cleaning-held", nil, false, st, { m in
        m.keepsRemoved = true
        m.settings.setAskBeforeClean(true)
        await m.junk.scan()
        m.junk.askToClean(); await m.junk.confirmClean(); await m.junk.done()
        await m.settings.readHeld()
    }))
    shots.append(("never-lists", .never, false, st, { m in
        let h = DummyDisk.home
        for p in ["/.ssh", "/Documents/Taxes 2025",
                  "/Library/Application Support/Photo Restoration Studio Professional/Projects/Archive of every restored print"] {
            m.settings.lists.addKeep(h + p)
        }
        m.settings.lists.addSkip(h + "/Movies/Film Edit Libraries")
    }))
    func refused(_ kind: DummyScenario.Kind) -> StageState {
        StageState(name: "settings", kind: kind) { m in
            m.access.chooseFolders(); _ = await m.access.askRemaining(); await m.junk.scan(); m.openSettings()
        }
    }
    shots.append(("access-one-refused", .access, false, refused(.accessOneRefused), { _ in }))
    shots.append(("access-all-refused", .access, false, refused(.accessAllRefused), { _ in }))
    var cells: [(CGImage, String)] = []
    for dark in [false, true] {
        for (w, h) in sizes {
            for (name, section, rulesOpen, state, setup) in shots {
                let m = await state.model()
                await setup(m)
                let view = AppRoot(model: m).drawnOffscreen().environment(\.appIcons, SampleAppIcons.source)
                    .environment(\.settingsScrolledTo, section).environment(\.settingsRulesOpen, rulesOpen)
                    .environment(\.colorScheme, dark ? .dark : .light).frame(width: w, height: h)
                let r = ImageRenderer(content: view)
                r.scale = 1
                r.proposedSize = ProposedViewSize(width: w, height: h)
                guard let cg = r.cgImage else { print("could not draw settings \(name)"); continue }
                writePNG(cg, "settings-\(name)-\(Int(w))x\(Int(h))-\(dark ? "dark" : "light")")
                if w == 960 { cells.append((cg, "\(name)\(dark ? ", dark" : "")")) }
            }
        }
    }
    sheet(cells, columns: 4, "sheet-settings", k: 0.4)
    // A switch row with the pointer on it, at 2x, light and dark: the switch's room inside the hover plate (DESIGN.md
    // section 10). A row with a clause under its name and a row of one line, each as the window and cut to the row.
    let hovered: [(String, SettingsSection?, String)] = [("switch-hover-two-lines", nil, "settings-keep"),
                                                         ("switch-hover-one-line", .scanning, "settings-scan-open")]
    for (name, section, id) in hovered {
        for dark in [false, true] {
            let m = await st.model()
            let probe = StageProbe()
            let (w, h) = (Size.window.width, Size.window.height)
            let view = AppRoot(model: m).drawnOffscreen().environment(\.appIcons, SampleAppIcons.source)
                .environment(\.settingsScrolledTo, section).environment(\.stageProbe, probe)
                .environment(\.rowStill, RowStill(hover: id)).environment(\.colorScheme, dark ? .dark : .light)
                .frame(width: w, height: h)
            let r = ImageRenderer(content: view)
            r.scale = 2
            r.proposedSize = ProposedViewSize(width: w, height: h)
            guard let cg = r.cgImage else { print("could not draw settings \(name)"); continue }
            let tag = "\(name)-\(dark ? "dark" : "light")"
            writePNG(cg, "settings-\(tag)")
            if let plate = probe.targets[id] {
                let cut = plate.insetBy(dx: -Space.m, dy: -Space.m)
                if let c = cg.cropping(to: CGRect(x: cut.minX * 2, y: cut.minY * 2, width: cut.width * 2, height: cut.height * 2)) {
                    writePNG(c, "settings-\(tag)-row")
                }
            } else {
                print("no row \(id) in settings \(name)")
            }
        }
    }
}

@MainActor func rowsPass() async {
    var cells: [(CGImage, String)] = []
    for st in StageStates.tickLists {
        let slug = st.name.replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: ",", with: "")
        for dark in [false, true] {
            let m = await st.model()
            // The rows as drawn, top to bottom, from a first pass with a probe.
            let probe = StageProbe()
            let (w, h) = (Size.window.width, Size.window.height)
            func draw(_ still: RowStill?) -> CGImage? {
                let view = AppRoot(model: m).drawnOffscreen().environment(\.appIcons, SampleAppIcons.source)
                    .environment(\.stageProbe, probe).environment(\.rowStill, still)
                    .environment(\.colorScheme, dark ? .dark : .light).frame(width: w, height: h)
                let r = ImageRenderer(content: view)
                r.scale = 1
                r.proposedSize = ProposedViewSize(width: w, height: h)
                return r.cgImage
            }
            _ = draw(nil)
            let ids = probe.rows.filter(\.value.enabled).sorted { $0.value.frame.minY < $1.value.frame.minY }.map(\.key)
            let still = RowStill(hover: ids.first, focus: ids.dropFirst().first, pressed: ids.dropFirst(2).first, amount: 1)
            guard let cg = draw(still) else { print("could not draw \(slug)"); continue }
            writePNG(cg, "rows-\(slug)-\(dark ? "dark" : "light")")
            cells.append((cg, "\(st.name)\(dark ? ", dark" : "")"))
        }
    }
    sheet(cells, columns: 2, "sheet-rows", k: 0.6)
}

/// Images of any sizes in a grid, each scaled by `k`, with a caption under each.
@MainActor func sheet(_ cells: [(CGImage, String)], columns: Int, _ name: String, k: CGFloat = 0.4) {
    guard !cells.isEmpty else { return }
    let gap: CGFloat = 16, cap: CGFloat = 26
    let rows = (cells.count + columns - 1) / columns
    var colW = [CGFloat](repeating: 0, count: columns), rowH = [CGFloat](repeating: 0, count: rows)
    for (i, c) in cells.enumerated() {
        colW[i % columns] = max(colW[i % columns], CGFloat(c.0.width) * k)
        rowH[i / columns] = max(rowH[i / columns], CGFloat(c.0.height) * k)
    }
    let total = CGSize(width: colW.reduce(0, +) + gap * CGFloat(columns - 1), height: rowH.reduce(0) { $0 + $1 + cap + gap })
    let ctx = MapBench.context(total, scale: 1)
    ctx.setFillColor(MapTones.color(0x808080)); ctx.fill(CGRect(origin: .zero, size: total))
    for (i, c) in cells.enumerated() {
        let x = colW.prefix(i % columns).reduce(0, +) + gap * CGFloat(i % columns)
        let y = rowH.prefix(i / columns).reduce(0) { $0 + $1 + cap + gap }
        let w = CGFloat(c.0.width) * k, h = CGFloat(c.0.height) * k
        ctx.saveGState()
        ctx.translateBy(x: x, y: y + h); ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        ctx.draw(c.0, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.restoreGState()
        MapFilm.caption(ctx, c.1, at: CGPoint(x: x, y: y + h + 18), dark: true)
    }
    writePNG(ctx.makeImage()!, name)
}

// MARK: hover

/// One picture with a block pointed at: the state, and what to point at in it (returns the id the outline is drawn
/// on). `room` is the picture's size from a first pass.
@MainActor struct HoverCase {
    var name: String
    var state: String
    var point: (AppModel, CGSize) -> String?
}

/// A labelled block one level inside a top block of a Map laid out in `room`, the kind of block the pointer finds.
@MainActor func nestedBlock(_ map: MapModel, room: CGSize) -> PlacedBlock? {
    guard let tree = map.tree else { return nil }
    let l = MapLayoutEngine.layout(root: tree, focus: map.focus, bounds: CGRect(origin: .zero, size: room))
    let labels = MapLabels.images(for: l, dark: false, scale: 2)
    return l.blocks.filter { $0.level == 2 && labels[$0.id] != nil }.max { $0.rect.width * $0.rect.height < $1.rect.width * $1.rect.height }
        ?? l.blocks.first { $0.level == 1 }
}

@MainActor func hoverPass() async {
    let sizes: [(CGFloat, CGFloat, String)] = [(Size.windowMin.width, Size.windowMin.height, "min"), (Size.window.width, Size.window.height, "default"),
                                               (1600, 1000, "large")]
    // The Map's own size inside the picture: the picture less the detail line and its gap.
    func mapRoom(_ picture: CGSize) -> CGSize { CGSize(width: picture.width, height: picture.height - 28 - Space.m) }
    let cases: [HoverCase] = [
        HoverCase(name: "map-nested", state: "overview") { (m: AppModel, room: CGSize) -> String? in
            guard let b = nestedBlock(m.map, room: mapRoom(room)) else { return nil }
            m.map.hover = MapHover(b); return nil
        },
        HoverCase(name: "map-none", state: "overview") { (_: AppModel, _: CGSize) -> String? in nil },
        HoverCase(name: "pile-block", state: "junk pile") { (m: AppModel, _: CGSize) -> String? in
            let id = HoverStills.firstPileRule(m.junk); m.junk.hovered = id; return id
        },
        HoverCase(name: "apps-first", state: "apps") { (m: AppModel, _: CGSize) -> String? in
            let id = m.apps.shown.first?.bundle.path; m.apps.hovered = id; return id
        },
        HoverCase(name: "apps-last", state: "apps") { (m: AppModel, _: CGSize) -> String? in
            let id = m.apps.shown.last?.bundle.path; m.apps.hovered = id; return id
        },
        HoverCase(name: "system-data-block", state: "system data") { (m: AppModel, _: CGSize) -> String? in
            let blocks: [SystemDataModel.Block] = m.overview.overview?.systemData.map { SystemDataModel.blocks($0) } ?? []
            let id = blocks.first?.id; m.systemData.hovered = id; return id
        },
        HoverCase(name: "largest-map", state: "overview largest") { (m: AppModel, room: CGSize) -> String? in
            guard let b = nestedBlock(m.files.map, room: mapRoom(room)) else { return nil }
            m.files.map.hover = MapHover(b); return nil
        },
    ]
    for c in cases {
        guard let st = StageStates.all.first(where: { $0.name == c.state }) else { print("no state \(c.state)"); continue }
        var cells: [(CGImage, String)] = []
        for dark in [false, true] {
            for (w, h, tag) in sizes {
                let m = await st.model()
                let probe = StageProbe()
                func draw(_ still: String?) -> CGImage? {
                    let view = AppRoot(model: m).drawnOffscreen().environment(\.appIcons, SampleAppIcons.source)
                        .environment(\.stageProbe, probe).environment(\.stillHover, still)
                        .environment(\.colorScheme, dark ? .dark : .light).frame(width: w, height: h)
                    let r = ImageRenderer(content: view)
                    r.scale = 2
                    r.proposedSize = ProposedViewSize(width: w, height: h)
                    return r.cgImage
                }
                _ = draw(nil)
                let room = probe.frames[.picture]?.size ?? CGSize(width: w - 300, height: h - 200)
                let still = c.point(m, room)
                guard let cg = draw(still) else { print("could not draw \(c.name) \(tag)"); continue }
                writePNG(cg, "hover-\(c.name)-\(tag)-\(dark ? "dark" : "light")")
                cells.append((cg, "\(tag) \(Int(w))x\(Int(h))\(dark ? " dark" : "")"))
            }
        }
        sheet(cells, columns: sizes.count, "sheet-hover-\(c.name)", k: 0.25)
    }
    // The line alone: a long name, a block with no sentence, and nothing pointed at, at the stage's widths of the
    // three window sizes.
    let chip = Tone(Category.fill(.developer, step: 1, dark: false), Category.fill(.developer, step: 1, dark: true))
    let infos: [(DetailInfo?, String)] = [
        (DetailInfo(id: "a", name: "Xcode", kind: "Developer and tools", sentence: "Build leftovers are in Junk.", size: "8.7 GB", chip: chip), "short name, sentence"),
        (DetailInfo(id: "b", name: "~/Library/Developer/CoreSimulator/Devices/5C1F8E2A-6B3D-4A47-9E0C-2F1D7A9B4C33/data/Containers/Bundle/Application",
                    kind: "Developer and tools", sentence: "Build leftovers are in Junk.", size: "1.24 GB", chip: chip), "long name"),
        (DetailInfo(id: "c", name: "Movies", kind: "Folder", sentence: nil, size: "120.4 GB",
                    chip: Tone(Category.fill(.yourFiles, step: 1, dark: false), Category.fill(.yourFiles, step: 1, dark: true))), "no sentence"),
        (DetailInfo(id: "d", name: UnaddedSpace.needsAccess, kind: UnaddedSpace.needsAccess, sentence: UnaddedSpace.needsAccessHover,
                    size: "31.2 GB", chip: Tone(Category.fill(.notVisible, step: 1, dark: false), Category.fill(.notVisible, step: 1, dark: true)), hatched: true), "hatched"),
        (nil, "nothing pointed at"),
    ]
    var lines: [(CGImage, String)] = []
    for dark in [false, true] {
        for (info, label) in infos {
            for width: CGFloat in [Size.windowMin.width - Size.pane - 2 * Space.xxl, Size.window.width - Size.pane - 2 * Space.xxl, 1600 - Size.pane - 2 * Space.xxl] {
                let v = HoverStills.line(info, hint: nil, width: width)
                    .padding(Space.s).background(Palette.windowGround).environment(\.colorScheme, dark ? .dark : .light)
                let r = ImageRenderer(content: v)
                r.scale = 2
                if let cg = r.cgImage { lines.append((cg, "\(Int(width)) pt, \(label)\(dark ? ", dark" : "")")) }
            }
        }
    }
    sheet(Array(lines.prefix(lines.count / 2)), columns: 3, "sheet-hover-line-light", k: 0.6)
    sheet(Array(lines.suffix(lines.count / 2)), columns: 3, "sheet-hover-line-dark", k: 0.6)
    await pointerFilm(dark: false)
    await pointerFilm(dark: true)
}

/// A pointer crossing three blocks of the Map at the window's default size: each block outlined in turn, with the
/// line cross-fading (100 ms on the ease-out curve) and its figure not rolling. Each frame is the window with the
/// block before and the block after, laid over each other by how far the cross-fade is, which is what an opacity
/// cross-fade draws; the pointer is drawn on top.
@MainActor func pointerFilm(dark: Bool) async {
    guard let st = StageStates.all.first(where: { $0.name == "overview" }) else { return }
    let (w, h) = (Size.window.width, Size.window.height)
    let m = await st.model()
    let probe = StageProbe()
    func draw() -> CGImage? {
        let view = AppRoot(model: m).drawnOffscreen().environment(\.stageProbe, probe)
            .environment(\.colorScheme, dark ? .dark : .light).frame(width: w, height: h)
        let r = ImageRenderer(content: view)
        r.scale = 2
        r.proposedSize = ProposedViewSize(width: w, height: h)
        return r.cgImage
    }
    _ = draw()
    guard let picture = probe.frames[.picture], let tree = m.map.tree else { return }
    let room = CGSize(width: picture.width, height: picture.height - 28 - Space.m)
    let l = MapLayoutEngine.layout(root: tree, focus: tree.id, bounds: CGRect(origin: .zero, size: room))
    let labels = MapLabels.images(for: l, dark: dark, scale: 2)
    // The pointer moves left to right across the Map's upper part; the blocks it lights up are the ones the Map's own
    // rule finds (`MapHit.target`), and the pointer is drawn where each one begins.
    let a = MapAnimator()
    a.apply(l, snap: true)
    a.finish()
    let y = room.height * 0.3
    var path: [PlacedBlock] = []
    var at: [CGPoint] = []
    for x in stride(from: 4.0, through: room.width - 4, by: 2) {
        let p = CGPoint(x: x, y: y)
        guard let t = MapHit.target(a.blocks, at: p, labelled: { labels[$0] != nil })?.block else { continue }
        // Three different blocks, the pointer where each one begins to light up.
        if !path.contains(where: { $0.id == t.id }) { path.append(t); at.append(CGPoint(x: x + 2, y: y)) }
        if path.count == 3 { break }
    }
    func shot(_ b: PlacedBlock) -> CGImage? { m.map.hover = MapHover(b); return draw() }
    let imgs = path.map(shot)
    func pointer(_ i: Int) -> CGPoint { CGPoint(x: picture.minX + at[i].x, y: picture.minY + at[i].y) }
    func blend(_ a: CGImage?, _ b: CGImage?, _ t: Double, at p: CGPoint) -> CGImage? {
        guard let a, let b else { return nil }
        let ctx = CGContext(data: nil, width: a.width, height: a.height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let full = CGRect(x: 0, y: 0, width: a.width, height: a.height)
        ctx.draw(a, in: full)
        ctx.setAlpha(t); ctx.draw(b, in: full); ctx.setAlpha(1)
        // The pointer: an arrow in the window's coordinates (y down), drawn at 2x.
        let k: CGFloat = 2
        let o = CGPoint(x: p.x * k, y: CGFloat(a.height) - p.y * k)
        let arrow = [(0.0, 0.0), (0.0, -17.0), (4.0, -13.0), (7.0, -20.0), (9.5, -19.0), (6.5, -12.0), (12.0, -12.0)]
        ctx.beginPath()
        for (i, (x, yy)) in arrow.enumerated() {
            let q = CGPoint(x: o.x + x * k, y: o.y + yy * k)
            if i == 0 { ctx.move(to: q) } else { ctx.addLine(to: q) }
        }
        ctx.closePath()
        ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.setStrokeColor(CGColor(gray: 1, alpha: 1)); ctx.setLineWidth(1.5 * k)
        ctx.drawPath(using: .fillStroke)
        return ctx.makeImage()
    }
    var frames: [(CGImage?, String)] = []
    let times: [Double] = [0, 25, 50, 100]
    for i in 0..<3 {
        let p = pointer(i)
        if i == 0 { frames.append((blend(imgs[0], imgs[0], 0, at: p), "on block 1")); continue }
        for ms in times {
            let t = HoverStills.crossfade(atMs: ms)
            frames.append((blend(imgs[i - 1], imgs[i], t, at: p), ms == 0 ? "onto block \(i + 1), 0 ms" : "\(Int(ms)) ms, \(Int((t * 100).rounded())) %"))
        }
    }
    // The Map and its line, cropped from each frame.
    let crop = CGRect(x: picture.minX * 2, y: picture.minY * 2, width: picture.width * 2, height: picture.height * 2)
    let k: CGFloat = 0.5, gap: CGFloat = 12, cap: CGFloat = 26
    let fw = crop.width / 2 * k * 1.4, fh = crop.height / 2 * k * 1.4
    let cols = 3, rows = (frames.count + cols - 1) / cols
    let total = CGSize(width: CGFloat(cols) * fw + CGFloat(cols - 1) * gap, height: CGFloat(rows) * (fh + cap + gap))
    let ctx = MapBench.context(total, scale: 2)
    ctx.setFillColor(MapTones.color(dark ? 0x1E1E1E : 0xFFFFFF)); ctx.fill(CGRect(origin: .zero, size: total))
    for (i, (img, caption)) in frames.enumerated() {
        guard let img, let c = img.cropping(to: crop) else { continue }
        let x = CGFloat(i % cols) * (fw + gap), yy = CGFloat(i / cols) * (fh + cap + gap)
        ctx.saveGState()
        ctx.translateBy(x: x, y: yy + fh); ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        ctx.draw(c, in: CGRect(x: 0, y: 0, width: fw, height: fh))
        ctx.restoreGState()
        MapFilm.caption(ctx, caption, at: CGPoint(x: x, y: yy + fh + 18), dark: dark)
    }
    writePNG(ctx.makeImage()!, "film-hover-three-blocks-\(dark ? "dark" : "light")")
}

// MARK: browser caches in Junk (docs/RULES.md, "Browser caches")

@MainActor func browsersPass() async {
    guard let m = try? await dummyApp(.typical256), var report = m.junk.report, let rules = try? RuleLoader.loadBundled() else {
        print("no dummy Mac"); return
    }
    let home = report.home
    // Sizes in GB per browser: a large Chrome cache, a middling Firefox one, and small ones that become chips.
    let sizes: [(String, [(String, Double)])] = [
        ("chrome-cache", [("Library/Caches/Google/Chrome/Default/Cache", 1.3), ("Library/Caches/Google/Chrome/Default/Code Cache", 0.31),
                          ("Library/Caches/Google/Chrome/Profile 1/Cache", 0.22)]),
        ("firefox-cache", [("Library/Caches/Firefox/Profiles/x.default-release/cache2", 0.64),
                           ("Library/Caches/Firefox/Profiles/x.default-release/startupCache", 0.01)]),
        ("edge-cache", [("Library/Caches/Microsoft Edge/Default/Cache", 0.18)]),
        ("brave-cache", [("Library/Caches/BraveSoftware/Brave-Browser/Default/Cache", 0.07)]),
        ("vivaldi-cache", [("Library/Caches/Vivaldi/Default/Cache", 0.03)]),
        ("orion-cache", [("Library/Caches/com.kagi.kagimacOS/WebKit/NetworkCache", 0.012)]),
    ]
    func item(_ rule: String, _ rel: String, _ gb: Double, running: Bool) -> JunkItem {
        let bytes = Int64(gb * 1_000_000_000)
        let json = #"{"ruleId":"\#(rule)","path":"\#(home)/\#(rel)","identity":{"device":1,"inode":\#(abs(rel.hashValue % 100000)),"type":"directory","size":0,"mtimeNanos":0},"allocated":\#(bytes),"blockers":[],"cautions":[],"ticked":true}"#
        var i = try! JSONDecoder().decode(JunkItem.self, from: Data(json.utf8))
        if running {
            i.ticked = false
            i.blockers = [Finding("ownerRunning", "Quit Chrome to clean this.", data: ["com.google.Chrome"])]
        }
        return i
    }
    for chromeRunning in [false, true] {
        var r = report
        let at = r.groups.firstIndex { $0.ruleId == "user-caches" } ?? r.groups.count
        var added: [JunkGroup] = []
        for (id, list) in sizes {
            guard let rule = rules.rule(id) else { continue }
            let items = list.map { item(id, $0.0, $0.1, running: chromeRunning && id == "chrome-cache") }
            let total = items.reduce(Int64(0)) { $0 + $1.allocated }
            guard var g = r.groups.first else { continue }
            g.ruleId = id; g.group = rule.group; g.title = rule.title; g.what = rule.what; g.whyItRebuilds = rule.whyItRebuilds
            g.mustBeClosed = rule.mustBeClosed.map(\.name); g.tickedByDefault = rule.tickedByDefault; g.items = items
            g.command = nil; g.allocated = total; g.tickedAllocated = items.filter(\.ticked).reduce(0) { $0 + $1.allocated }
            g.refused = []; g.keptByYou = nil; g.notLookedAt = nil; g.afterwards = rule.afterwards
            added.append(g)
        }
        // With Chrome open, the browser groups alone, so Chrome's rows are in view.
        if chromeRunning { r.groups = added } else { r.groups.insert(contentsOf: added, at: at) }
        m.junk.apply(r, privateSizes: [:])
        m.junk.tickedCommands = []
        let name = chromeRunning ? "junk-browsers-chrome-open" : "junk-browsers"
        for dark in [false, true] {
            let suffix = dark ? "dark" : "light"
            m.junk.detail = false
            m.junk.expanded = []
            render(window(m), "\(name)-\(suffix)", dark: dark, height: 660)
            m.junk.detail = true
            m.junk.expanded = ["chrome-cache"]
            render(window(m), "\(name)-review-\(suffix)", dark: dark, height: 660)
        }
    }
    report = m.junk.report ?? report
    print("browser groups: \(report.groups.filter { $0.ruleId.hasSuffix("-cache") && $0.group.hasSuffix(" cache") }.map(\.group))")
}

/// Browser history in Junk (docs/RULES.md, "Browser history"), on a dummy Mac: Chrome's history in two profiles and
/// Edge's, unticked, in the group "Browser history" with the rows for Safari and Firefox; then the list a clean shows
/// first once the person ticked Chrome's history.
@MainActor func historyPass() async {
    let sizes: [(CGFloat, CGFloat)] = [(800, 520), (960, 640), (1440, 900)]
    guard let rules = try? RuleLoader.loadBundled() else { print("no rules"); return }
    let files: [(String, [(String, Int64)])] = [
        ("chrome-history", [("Library/Application Support/Google/Chrome/Default/History", 48_300_000),
                            ("Library/Application Support/Google/Chrome/Default/History-journal", 0),
                            ("Library/Application Support/Google/Chrome/Profile 1/History", 6_100_000)]),
        ("edge-history", [("Library/Application Support/Microsoft Edge/Default/History", 2_900_000)]),
    ]
    for state in ["review", "list"] {
        var cells: [(CGImage, String)] = []
        for dark in [false, true] {
            for (w, h) in sizes {
                guard let m = try? await dummyApp(.typical256), var r = m.junk.report else { print("no dummy Mac"); return }
                var added: [JunkGroup] = []
                for (id, list) in files {
                    guard let rule = rules.rule(id), var g = r.groups.first else { continue }
                    let items = list.map { rel, bytes -> JunkItem in
                        let json = #"{"ruleId":"\#(id)","path":"\#(r.home)/\#(rel)","identity":{"device":1,"inode":\#(abs(rel.hashValue % 100000)),"type":"file","size":\#(bytes),"mtimeNanos":0},"allocated":\#(bytes),"blockers":[],"cautions":[],"ticked":false}"#
                        return try! JSONDecoder().decode(JunkItem.self, from: Data(json.utf8))
                    }
                    g.ruleId = id; g.group = rule.group; g.title = rule.title; g.what = rule.what; g.whyItRebuilds = rule.whyItRebuilds
                    g.mustBeClosed = rule.mustBeClosed.map(\.name); g.tickedByDefault = false; g.items = items; g.command = nil
                    g.allocated = items.reduce(0) { $0 + $1.allocated }; g.tickedAllocated = 0; g.refused = []
                    g.keptByYou = nil; g.notLookedAt = nil; g.afterwards = rule.afterwards; g.ownData = true
                    added.append(g)
                }
                r.groups = added + r.groups
                m.junk.apply(r, privateSizes: [:])
                m.junk.tickedCommands = []
                if state == "review" {
                    m.junk.detail = true
                    m.junk.expanded = ["chrome-history"]
                } else {
                    if let g = m.junk.report?.groups.first(where: { $0.ruleId == "chrome-history" }) { m.junk.toggleGroup(g) }
                    await m.junk.clean(from: .junk)
                }
                let view = AppRoot(model: m).drawnOffscreen().environment(\.appIcons, SampleAppIcons.source)
                    .environment(\.colorScheme, dark ? .dark : .light).frame(width: w, height: h)
                let rr = ImageRenderer(content: view)
                rr.scale = 1
                rr.proposedSize = ProposedViewSize(width: w, height: h)
                guard let cg = rr.cgImage else { print("could not draw history \(state)"); continue }
                let tag = "\(Int(w))x\(Int(h))-\(dark ? "dark" : "light")"
                writePNG(cg, "junk-history-\(state)-\(tag)")
                cells.append((cg, tag))
            }
        }
        sheet(cells, columns: sizes.count, "sheet-junk-history-\(state)")
    }
}

/// Junk ready from the low-disk reminder's "Clean junk": the sentence says the disk is nearly full, only what rebuilds
/// by itself is ticked, and the Clean button has focus. Nothing is cleaned.
@MainActor func reminderPass() async {
    let sizes: [(CGFloat, CGFloat)] = [(800, 520), (960, 640), (1440, 900)]
    var cells: [(CGImage, String)] = []
    for dark in [false, true] {
        for (w, h) in sizes {
            guard let m = try? await dummyApp(.typical256) else { print("no dummy Mac"); return }
            m.tab = .overview
            m.arrive(.junkReady)
            let view = AppRoot(model: m).drawnOffscreen().environment(\.appIcons, SampleAppIcons.source)
                .environment(\.colorScheme, dark ? .dark : .light).frame(width: w, height: h)
            let rr = ImageRenderer(content: view)
            rr.scale = 1
            rr.proposedSize = ProposedViewSize(width: w, height: h)
            guard let cg = rr.cgImage else { print("could not draw junk ready"); continue }
            let tag = "\(Int(w))x\(Int(h))-\(dark ? "dark" : "light")"
            writePNG(cg, "junk-ready-\(tag)")
            cells.append((cg, tag))
        }
    }
    sheet(cells, columns: sizes.count, "sheet-junk-ready")
}

/// A dummy Mac where a local snapshot holds part of Junk: every item of the largest ticked rule is held whole, and
/// one item of the next is held in part. With `other`, a snapshot another app made holds that one item instead, and
/// one more item of that rule whole. The readings stand for a snapshot; nothing on this Mac is read.
@MainActor func snapshotApp(other: Bool = false) async throws -> AppModel {
    let m = try await dummyApp(.typical256)
    guard let r = m.junk.baseReport else { return m }
    let ticked = r.groups.filter { g in g.items.contains { $0.ticked } }.sorted { m.junk.foundBytes($0) > m.junk.foundBytes($1) }
    var sizes: [String: Int64?] = m.junk.privateBytes.mapValues { Optional($0) }
    var held: [String: Int64] = [:], byOther: [String: Int64] = [:]
    for (k, g) in ticked.prefix(2).enumerated() {
        for (j, i) in g.items.enumerated() {
            let f = m.junk.frees(i)
            if k == 0 { sizes[i.path] = 0; held[i.path] = f }
            else if j == 0 && other { sizes[i.path] = f / 3; byOther[i.path] = f - f / 3 }
            else if j == 0 { sizes[i.path] = f / 3; held[i.path] = f - f / 3 }
            else if j == 1 && other { sizes[i.path] = 0; byOther[i.path] = f }
        }
    }
    m.junk.apply(r, privateSizes: sizes, heldBySnapshots: held, heldByOtherSnapshots: byOther)
    m.junk.tickedCommands = []
    await m.refreshMap()
    return m
}

/// The dummy Mac whose System Data is mostly local snapshots, with 4.29 GB of large files' blocks a snapshot also
/// holds (the figure a test guest gave, docs/SYSTEM-DATA.md).
@MainActor func snapshotSystemDataApp() async throws -> AppModel {
    let disk = DummyDisk(DummyScenario.make(.systemSnapshots), clock: DummyClock(.instant))
    let s = disk.services()
    var (o, f) = try s.overviewWithFolders!()
    if var r = o.systemData, let i = r.causes.firstIndex(where: { $0.id == SystemDataCatalog.snapshotsId }) {
        r.largeFilesSharedNotCounted = 4_290_000_000
        r.causes[i].yourFilesBlocksUpTo = 4_290_000_000
        o.systemData = r
    }
    let m = AppModel(overview: OverviewModel(services: s, overview: o, folders: f), junk: JunkModel(services: s), tab: .overview)
    await m.junk.scan()
    await m.refreshMap()
    return m
}

@MainActor func snapshotsPass() async {
    let sizes: [(CGFloat, CGFloat)] = [(800, 520), (960, 640), (1440, 900)]
    var cells: [(CGImage, String)] = []
    // "other-...": a snapshot another app made holds two items of the second rule (SPEC section 4); "done-list": the
    // done state with "See what was removed" open.
    for state in ["junk", "review", "rule", "list", "done", "done-list", "overview", "system-data", "other-rule", "other-list", "other-done-list"] {
        for dark in [false, true] {
            for (w, h) in sizes {
                let other = state.hasPrefix("other-")
                guard let m = try? await (state == "system-data" ? snapshotSystemDataApp() : snapshotApp(other: other)) else { print("no dummy Mac"); return }
                m.junk.detail = false
                m.overview.detail = false
                switch state {
                case "review": m.junk.detail = true
                case "rule":
                    let held = m.junk.report?.groups.first { g in g.items.contains { m.junk.later($0) > 0 } }
                    m.junk.openRule = held?.ruleId
                case "other-rule":
                    let held = m.junk.report?.groups.first { g in g.items.contains { m.junk.heldByOtherSnapshots[$0.path] != nil } }
                    m.junk.openRule = held?.ruleId
                case "list": m.junk.askToClean()
                case "other-list":
                    // The person ticks the items another app's snapshot holds, which are not ticked by default.
                    for g in m.junk.report?.groups ?? [] { for i in g.items where m.junk.heldByOtherSnapshots[i.path] != nil && m.junk.canTick(i) && !m.junk.isTicked(i) { m.junk.toggle(i) } }
                    m.junk.askToClean()
                case "done", "done-list", "other-done-list":
                    if other { for g in m.junk.report?.groups ?? [] { for i in g.items where m.junk.heldByOtherSnapshots[i.path] != nil && m.junk.canTick(i) && !m.junk.isTicked(i) { m.junk.toggle(i) } } }
                    await m.junk.clean()
                    // The dummy disk gives back what it removes; a real disk gains nothing for what a snapshot
                    // holds. The render shows the real case: the disk gained what the list freed at once, so what
                    // the snapshots hold is still to come.
                    if case .freed(var o) = m.junk.step {
                        o.gained = o.expected
                        o.later = o.removed.reduce(0) { $0 + $1.later }
                        if let b = o.freeBefore { o.freeAfter = b + o.expected }
                        m.junk.step = .freed(o)
                    }
                case "overview": m.tab = .overview
                case "system-data":
                    m.tab = .overview
                    m.systemData.open()
                    m.systemData.press(SystemDataModel.unexplainedID)
                default: break
                }
                let view = AppRoot(model: m).drawnOffscreen().environment(\.appIcons, SampleAppIcons.source)
                    .environment(\.colorScheme, dark ? .dark : .light).frame(width: w, height: h)
                let rr = ImageRenderer(content: state.hasSuffix("done-list") ? AnyView(view.showingCleanList()) : AnyView(view))
                rr.scale = 1
                rr.proposedSize = ProposedViewSize(width: w, height: h)
                guard let cg = rr.cgImage else { print("could not draw \(state)"); continue }
                let tag = "\(state)-\(Int(w))x\(Int(h))-\(dark ? "dark" : "light")"
                writePNG(cg, "snapshots-\(tag)")
                cells.append((cg, tag))
                if w == 960 && !dark {
                    print("\(state): total \(Format.bytes(m.junk.total)), now \(Format.bytes(m.junk.totalNow)), later \(Format.bytes(m.junk.totalLater)); line: \(m.junk.totalSplitLine ?? "-")")
                }
            }
        }
    }
    sheet(cells, columns: sizes.count * 2, "sheet-snapshots")
}
