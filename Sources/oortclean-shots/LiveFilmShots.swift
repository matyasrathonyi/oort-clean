// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Films of page changes as the app plays them (docs/DESIGN.md section 4, "Films of the app playing"): the window is
// hosted on a screen, the model is changed the way a press changes it, and SwiftUI animates it on its own clock, so
// every crossfade, height change and transition is in the film, not only the stage's blocks that `ScanFilm` plans.
// Each frame is the window's content read back while it plays, with the moment it was read; `ffmpeg` joins them.
// A second run of the same change, with no frames read, measures the main thread: the longest time it was busy
// without a break, and the display's frames that came late. Dummy Macs only: nothing of this Mac is read, and a clean
// runs only on the dummy disk.
//
//   oortclean-shots <folder> --live-films-only [--only <film>] [--light] [--reduce-motion]
//
// Opens a window on the screen of the Mac it runs on: run it on a server Mac or in a VM guest, never on a
// development Mac.

import AppKit
import OortCleanCore
import OortCleanDev
import OortCleanUI
import QuartzCore
import SwiftUI

@MainActor enum LiveFilmShots {
    /// One change to film: how to make the page, then the presses, each with the seconds it plays.
    struct Film {
        var name: String
        var prepare: (AppModel) async -> Void
        var steps: [(label: String, hold: Double, press: (AppModel) -> Void)]
        /// The clean frees nothing: the tool ran and the disk gained nothing (the owner's case, 2026-12-08).
        var zeroGain = false
    }

    static func films() -> [Film] {
        let clean: (AppModel) -> Void = { m in Task { await m.junk.clean(from: .junk) } }
        let done: (AppModel) -> Void = { m in Task { await m.junk.done() } }
        func glide(_ m: AppModel, _ f: @escaping () -> Void) { withAnimation(Motion.reveal(reduceMotion: false)) { f() } }
        let tab: (Place) -> (AppModel) -> Void = { p in { m in
            withAnimation(Motion.curve(Motion.glide)) {
                switch p {
                case .tab(let t): m.select(t)
                case .settings: m.openSettings()
                }
            }
        } }
        return [
            Film(name: "clean-zero", prepare: { m in await junkReady(m, onlyTool: true) },
                 steps: [("clean", 3.2, clean), ("done", 6.5, done)], zeroGain: true),
            Film(name: "clean-real", prepare: { m in await junkReady(m, onlyTool: false) },
                 steps: [("clean", 4.0, clean), ("done", 6.5, done)]),
            Film(name: "sidebar", prepare: { m in await junkReady(m, onlyTool: false); m.select(.overview) },
                 steps: [("junk", 1.0, tab(.tab(.junk))), ("apps", 1.0, tab(.tab(.apps))), ("settings", 1.0, tab(.settings)),
                         ("overview", 1.2, tab(.tab(.overview)))]),
            Film(name: "review", prepare: { m in await junkReady(m, onlyTool: false) },
                 steps: [("open", 1.2, { m in glide(m) { m.junk.detail = true } }), ("close", 1.2, { m in glide(m) { m.junk.detail = false } })]),
            Film(name: "details", prepare: { m in await junkReady(m, onlyTool: false); m.select(.overview) },
                 steps: [("open", 1.4, { m in glide(m) { m.overview.detail = true } }),
                         ("close", 1.4, { m in glide(m) { m.closeLens(); m.overview.detail = false } })]),
        ]
    }

    /// The dummy Mac read, Junk shown at its pile. `onlyTool`: nothing on the pile ticked, one tool's own cleanup ticked.
    static func junkReady(_ m: AppModel, onlyTool: Bool) async {
        await m.start()
        await m.scan()
        for _ in 0..<200 where m.overview.isScanning { try? await Task.sleep(for: .milliseconds(20)) }
        // Read in this run, as after a Scan: a read saved by an earlier run is read again before a clean (SPEC
        // section 2), which is another change than the one filmed.
        if m.junk.savedAt != nil { await m.junk.scan() }
        await m.refreshMap()
        m.select(.junk)
        guard onlyTool else { return }
        // Every tool that can run, as on the owner's Mac, so the sentence names two and takes two lines.
        let tools = (m.junk.report?.groups ?? []).filter { $0.command?.blockers.isEmpty == true }.map(\.ruleId)
        m.junk.ticked = []
        m.junk.tickedCommands = Set(tools)
    }

    /// `slow`: the frames are read with every animation that many times slower (`Motion.slowdown`), so reading a frame
    /// back, which takes longer than a display frame, still sees each moment; their times are told in the film's time.
    /// The engine's own work is not slowed. The main thread is measured at normal speed.
    /// Only the run that measures the main thread (`--stall-only`), for a profiler to sample.
    nonisolated(unsafe) static var stallOnly = false

    static func run(outDir: String, dark: Bool, only: String?, reduceMotion: Bool, slow: Double) async {
        NSApplication.shared.setActivationPolicy(.accessory)
        for film in films() where only == nil || film.name == only {
            let tag = "\(film.name)-\(dark ? "dark" : "light")\(reduceMotion ? "-rm" : "")"
            if !stallOnly {
                await play(film, folder: outDir + "/" + tag, dark: dark, capture: true, reduceMotion: reduceMotion, slow: slow)
            }
            await play(film, folder: outDir + "/" + tag, dark: dark, capture: false, reduceMotion: reduceMotion, slow: 1)
        }
    }

    /// What the page is doing now, for the film's notes: the clean's step, Junk's read, the shown place.
    static func state(_ m: AppModel) -> String {
        let step: String = switch m.junk.step {
        case .none: "none"
        case .confirming: "confirming"
        case .cleaning: "cleaning"
        case .cleaned: "cleaned"
        case .freeing: "freeing"
        case .freed: "freed"
        case .failed: "failed"
        }
        return "step \(step), junk \(m.junk.phase == .scanning ? "scanning" : m.junk.phase == .ready ? "ready" : "other"), \(m.place)"
    }

    /// One run of a film: with `capture`, every frame read back into `folder`; without, the main thread measured.
    static func play(_ film: Film, folder: String, dark: Bool, capture: Bool, reduceMotion: Bool, slow: Double) async {
        var scenario = DummyScenario.make(.typical256)
        scenario.savedMap = true
        let disk = DummyDisk(scenario, clock: DummyClock(.realistic))
        var s = disk.services()
        if film.zeroGain {
            let make = s.engine
            s.engine = { create in try make(create).map { FlatGainEngine(base: $0) } }
        }
        let app = AppModel(services: s)
        await film.prepare(app)

        let w = NSWindow(contentRect: NSRect(origin: .zero, size: Size.window),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        w.isReleasedWhenClosed = false
        let host = WindowShell.host(AppRoot(model: app).environment(\._accessibilityReduceMotion, reduceMotion))
        w.contentView = host
        w.setContentSize(Size.window)
        // Where the pointer is not, so no block is drawn pointed at.
        if let screen = NSScreen.main {
            let v = screen.visibleFrame, p = NSEvent.mouseLocation
            let x = p.x < v.midX ? v.maxX - Size.window.width - 40 : v.minX + 40
            let y = p.y < v.midY ? v.maxY - Size.window.height - 60 : v.minY + 40
            w.setFrameOrigin(NSPoint(x: x, y: y))
        }
        w.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(1200))

        if capture {
            try? FileManager.default.removeItem(atPath: folder + "/raw")
            try? FileManager.default.createDirectory(atPath: folder + "/raw", withIntermediateDirectories: true)
        }
        Motion.slowdown = slow
        defer { Motion.slowdown = 1 }
        let recorder = capture ? FrameRecorder(host: host, folder: folder + "/raw", slow: slow, state: { state(app) }) : nil
        let meter = capture ? nil : StallMeter(view: host)
        let t0 = CACurrentMediaTime()
        recorder?.start(t0)
        meter?.start(t0)
        var marks: [(String, Double)] = []
        try? await Task.sleep(for: .milliseconds(300))
        for step in film.steps {
            marks.append((step.label, (CACurrentMediaTime() - t0) / slow))
            step.press(app)
            try? await Task.sleep(for: .seconds(step.hold * slow))
        }
        recorder?.stop()
        meter?.stop()
        w.orderOut(nil)
        w.close()
        if let recorder {
            recorder.finish(marks: marks)
            print("\(folder): \(recorder.count) frames read")
        }
        if let meter { meter.report(marks: marks, to: folder + "/stalls.txt", name: (folder as NSString).lastPathComponent) }
    }
}

/// A clean whose tools ran and gave the disk nothing: the disk's free space after is what it was before.
final class FlatGainEngine: CleanEngine, @unchecked Sendable {
    let base: any CleanEngine
    init(base: any CleanEngine) { self.base = base }
    func run(_ plan: CleanPlan, mode: RemovalMode) -> RemovalReport { base.run(plan, mode: mode) }
    func cleanFolders() -> [String] { base.cleanFolders() }
    func receipt(cleanFolder: String) throws -> Receipt { try base.receipt(cleanFolder: cleanFolder) }
    func putBack(cleanFolder: String, only: Set<String>?, mode: RemovalMode) -> RemovalReport { base.putBack(cleanFolder: cleanFolder, only: only, mode: mode) }
    func freeNow(cleanFolder: String, mode: RemovalMode) -> RemovalReport { base.freeNow(cleanFolder: cleanFolder, mode: mode) }
    func runAndFree(_ plan: CleanPlan) -> RemovalReport {
        var r = base.runAndFree(plan)
        r.availableAfter = r.availableBefore
        return r
    }
    func finishDeletes(cleanFolder: String) -> RemovalReport { base.finishDeletes(cleanFolder: cleanFolder) }
}

/// Reads the window's content back on every display frame while it plays, and writes each as a PNG off the main
/// thread, named by its index, with the moment it was read in `frames.tsv`.
@MainActor final class FrameRecorder: NSObject {
    let host: NSView
    let folder: String
    private var link: CADisplayLink?
    private var t0 = 0.0
    private var times: [Double] = []
    private var states: [(Double, String)] = []
    /// Moments when Core Animation played animations of its own in the window, and how many.
    private var animated: [(Double, Int)] = []
    /// Read the frames from the window server (the default), or by drawing the view again (`--read-back`), which
    /// misses some of SwiftUI's fades: it drew a tab change's old page whole until it went.
    nonisolated(unsafe) static var presentation = true

    /// The window server's picture of one window (`CGWindowListCreateImage`, bound by its symbol: the SDK no longer
    /// declares it for Swift). Only this tool's own window, so no permission is asked.
    static func windowImage(_ id: CGWindowID) -> CGImage? {
        // kCGWindowListOptionIncludingWindow, kCGWindowImageBoundsIgnoreFraming | kCGWindowImageBestResolution.
        windowListImage(.null, 1 << 3, id, (1 << 0) | (1 << 3))?.takeRetainedValue()
    }

    static func animations(_ l: CALayer?) -> Int {
        guard let l else { return 0 }
        return (l.animationKeys()?.count ?? 0) + (l.sublayers ?? []).reduce(0) { $0 + animations($1) }
    }
    let slow: Double
    let state: () -> String
    private let queue = DispatchQueue(label: "film-writer")
    private let group = DispatchGroup()
    var count: Int { times.count }

    init(host: NSView, folder: String, slow: Double, state: @escaping () -> String) {
        self.host = host; self.folder = folder; self.slow = slow; self.state = state
    }

    func start(_ t0: Double) {
        self.t0 = t0
        let l = host.displayLink(target: self, selector: #selector(tick))
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc func tick(_ l: CADisplayLink) {
        let t = (CACurrentMediaTime() - t0) / slow
        let now = state()
        if states.last?.1 != now { states.append((t, now)) }
        // At 2x, whatever the screen's scale.
        let b = host.bounds
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(b.width * 2), pixelsHigh: Int(b.height * 2),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = b.size
        if Self.presentation, let wid = host.window?.windowNumber, let image = Self.windowImage(CGWindowID(wid)) {
            // What the window server composited for this window: what the screen shows, whatever draws it. A process
            // may read its own windows without the screen recording permission.
            if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
                // The context is in points (the rep's size); the content view fills the window (full size content).
                let frame = host.window?.frame.size ?? b.size
                ctx.cgContext.interpolationQuality = .high
                ctx.cgContext.draw(image, in: CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
            }
        } else {
            host.cacheDisplay(in: b, to: rep)
        }
        let n = Self.animations(host.layer)
        if n > 0 { animated.append((t, n)) }
        let i = times.count
        times.append(t)
        let path = folder + String(format: "/%05d.png", i)
        let box = Box(rep)
        group.enter()
        queue.async { [group] in
            if let png = box.rep.representation(using: .png, properties: [:]) { try? png.write(to: URL(fileURLWithPath: path)) }
            group.leave()
        }
    }

    func stop() { link?.invalidate(); link = nil }

    func finish(marks: [(String, Double)]) {
        group.wait()
        var tsv = "frame\tseconds\n"
        for (i, t) in times.enumerated() { tsv += String(format: "%05d\t%.4f\n", i, t) }
        for (l, t) in marks { tsv += String(format: "#press\t%@\t%.4f\n", l, t) }
        for (t, s) in states { tsv += String(format: "#state\t%@\t%.4f\n", s, t) }
        for (t, n) in animated { tsv += String(format: "#ca\t%d\t%.4f\n", n, t) }
        try? tsv.write(toFile: folder + "/frames.tsv", atomically: true, encoding: .utf8)
    }

    private final class Box: @unchecked Sendable { let rep: NSBitmapImageRep; init(_ r: NSBitmapImageRep) { rep = r } }
}

/// The main thread while a change plays: each stretch it was busy without going back to wait for events, and the
/// display's frames, each with the time since the one before.
@MainActor final class StallMeter: NSObject {
    let view: NSView
    private var observer: CFRunLoopObserver?
    private var link: CADisplayLink?
    private var t0 = 0.0
    private var busySince: Double?
    private(set) var busy: [(start: Double, length: Double)] = []
    private(set) var frames: [Double] = []

    init(view: NSView) { self.view = view }

    func start(_ t0: Double) {
        self.t0 = t0
        let o = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue,
                                                   true, 0) { [weak self] _, act in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = CACurrentMediaTime() - self.t0
                if act == .afterWaiting { self.busySince = now }
                else if let b = self.busySince { self.busy.append((b, now - b)); self.busySince = nil }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), o, .commonModes)
        observer = o
        let l = view.displayLink(target: self, selector: #selector(tick))
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc func tick(_ l: CADisplayLink) { frames.append(CACurrentMediaTime() - t0) }

    func stop() {
        if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        observer = nil
        link?.invalidate(); link = nil
    }

    /// For each press, from the press to the next: the longest busy stretch and where it began, and the frames that
    /// came more than 1.5 intervals after the one before.
    func report(marks: [(String, Double)], to path: String, name: String) {
        let intervals = zip(frames.dropFirst(), frames).map { $0 - $1 }.sorted()
        let interval = intervals.isEmpty ? 1.0 / 60 : intervals[intervals.count / 2]
        var out = "\(name): display interval \(String(format: "%.2f", interval * 1000)) ms\n"
        for (k, m) in marks.enumerated() {
            let end = k + 1 < marks.count ? marks[k + 1].1 : (frames.last ?? m.1)
            let window = busy.filter { $0.start >= m.1 - 0.05 && $0.start < end }
            let worst = window.max { $0.length < $1.length }
            let inFrames = zip(frames.dropFirst(), frames).filter { $0.0 >= m.1 && $0.0 < end }
            let late = inFrames.filter { $0.0 - $0.1 > 1.5 * interval }
            let longest = inFrames.map { $0.0 - $0.1 }.max() ?? 0
            out += String(format: "%@: longest busy %.1f ms at +%.0f ms; %d of %d frames late, longest gap %.1f ms\n",
                          m.0, (worst?.length ?? 0) * 1000, ((worst?.start ?? m.1) - m.1) * 1000, late.count, inFrames.count, longest * 1000)
            for b in window.sorted(by: { $0.length > $1.length }).prefix(5) where b.length > 0.008 {
                out += String(format: "    busy %.1f ms at +%.0f ms\n", b.length * 1000, (b.start - m.1) * 1000)
            }
        }
        print(out, terminator: "")
        try? out.write(toFile: path, atomically: true, encoding: .utf8)
    }
}

@_silgen_name("CGWindowListCreateImage")
private func windowListImage(_ rect: CGRect, _ list: UInt32, _ window: UInt32, _ options: UInt32) -> Unmanaged<CGImage>?
