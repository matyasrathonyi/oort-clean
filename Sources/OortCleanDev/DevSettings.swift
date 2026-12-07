// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The Dev build's switches: mode, scenario, timing, motion, appearance and jumps to a state. Only the Dev build links
// this module (docs/DEV.md).

import AppKit
import Observation
import OortCleanCore
import OortCleanUI
import os
import SwiftUI

let devLog = Logger(subsystem: "com.oortdrive.clean.dev", category: "dev")

/// Where the app's services come from.
public enum DevMode: String, Sendable {
    /// The made-up disk. Nothing on this Mac is read, moved or deleted.
    case dummy
    /// This Mac's real files, through the same engine and undo as the released app.
    case real
}

/// How the window looks, for this app only.
public enum DevAppearance: String, CaseIterable, Identifiable, Sendable {
    case system, light, dark
    public var id: String { rawValue }
}

/// Reduce Motion for this app only.
public enum DevReduceMotion: String, CaseIterable, Identifiable, Sendable {
    case system, on, off
    public var id: String { rawValue }
}

/// A state the dev window can jump to, in dummy mode.
public enum DevJump: String, CaseIterable, Identifiable, Sendable {
    case freed, kept, filesReview, recentlyRemoved, oortOffer
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .freed: "Result"
        case .kept: "Kept 7 days"
        case .filesReview: "Files review"
        case .recentlyRemoved: "Recently removed"
        case .oortOffer: "oort offer"
        }
    }
}

@MainActor @Observable
public final class DevSettings {
    public private(set) var mode: DevMode
    public private(set) var scenario: DummyScenario.Kind
    public var timing: DummyTiming = .realistic { didSet { disk?.clock.timing = timing } }
    /// 1, 0.5, 0.25 or 0.1: how fast every spring and fade runs.
    public var animationSpeed: Double = 1 { didSet { Motion.slowdown = 1 / max(0.01, animationSpeed) } }
    public var showFrames = false { didSet { installFrameReport() } }
    public private(set) var lastFrame: MapFrameReport?
    public var appearance: DevAppearance = .system { didSet { applyAppearance() } }
    public var reduceMotion: DevReduceMotion = .system
    /// The touch experiment of macOS 27 (a press from contact, a peek, larger areas for a finger, the lift running
    /// the action). Off by default, as in the released app, where a finger reaches controls only through the click
    /// AppKit emulates. Unconfirmed on a touchscreen; on draws the window again with it.
    public var touchGestures = false {
        didSet {
            guard touchGestures != oldValue else { return }
            TouchInput.gestures = touchGestures
            devLog.log("touch gestures \(self.touchGestures ? "on" : "off", privacy: .public)")
            reload()
        }
    }
    /// What the app last saw of an input and drew for it.
    public let input = InputLog.shared
    @ObservationIgnored private var clickMonitor: Any?
    /// The last thing dummy mode did instead of something real.
    public private(set) var notice: String?
    public private(set) var busy = false
    public private(set) var disk: DummyDisk?
    public private(set) weak var model: AppModel?

    /// Set by the app: builds a new model from services and shows it in the main window.
    public var install: ((Services) -> AppModel?)?
    /// Set by the app: opens a new copy and quits this one, for the app's own "Open again" after Full Disk Access.
    public var relaunch: (@Sendable () -> Void)?

    public init(launch: DevLaunch) {
        mode = launch.mode
        scenario = launch.scenario
        InputLog.shared.recording = true
        clickMonitor = InputLog.shared.monitorClicks()
        devLog.log("launch mode \(launch.mode.rawValue, privacy: .public), scenario \(launch.scenario.rawValue, privacy: .public)")
    }

    // MARK: services

    /// The services for the current mode. Real mode returns nil: the app makes its usual live services.
    public func services() -> Services? {
        // Dummy mode never writes this Mac's ~/Library: a write there is refused and logged (RealHomeGuard).
        RealHomeGuard.mode = mode == .dummy ? .refuse : .off
        guard mode == .dummy else { return nil }
        let d = DummyDisk(DummyScenario.make(scenario), clock: DummyClock(timing))
        disk = d
        return d.services(onNotice: { [weak self] s in Task { @MainActor in self?.show(s) } })
    }

    /// Called by the app once the model for the current services exists.
    public func attach(_ m: AppModel) {
        model = m
        if mode == .dummy, let d = disk {
            m.files.offerEnabled = true
            m.files.openPanel = { at in d.chooseFolder(at: at) }
        }
        watchMaps(m)
    }

    private func show(_ s: String) {
        notice = s
        devLog.log("\(s, privacy: .public)")
    }

    private func reload() {
        lastTrees = [:]
        notice = nil
        let s: Services
        if let d = services() {
            s = d
        } else {
            do {
                var live = try Services.live(openSettings: { url in Task { @MainActor in NSWorkspace.shared.open(url) } })
                live.relaunch = relaunch ?? {}
                s = live
            } catch {
                notice = "The rules could not be loaded: \(error)"
                return
            }
        }
        _ = install?(s)
    }

    // MARK: switches

    /// Switching to Real asks first, every time. Real never starts by itself.
    public func setMode(_ m: DevMode) {
        guard m != mode else { return }
        if m == .real {
            let a = NSAlert()
            a.messageText = "Switch to Real?"
            a.informativeText = "Real mode acts on this Mac's actual files: it scans this Mac, and a clean moves real items. It uses the same safe engine and undo as the released app, nothing more."
            a.addButton(withTitle: "Stay in Dummy")
            a.addButton(withTitle: "Switch to Real")
            guard a.runModal() == .alertSecondButtonReturn else { return }
        }
        mode = m
        DevLaunch.saveMode(m)
        devLog.log("mode \(m.rawValue, privacy: .public)")
        reload()
    }

    public func setScenario(_ k: DummyScenario.Kind) {
        scenario = k
        devLog.log("scenario \(k.rawValue, privacy: .public)")
        if mode == .dummy { reload() }
    }

    /// Puts the made-up disk back to the scenario's start and launches the window's content again.
    public func reset() {
        guard mode == .dummy else { return }
        devLog.log("reset")
        reload()
    }

    /// Plays the last press again as a press of zero length, the way a tap on a touchscreen arrives: the same press
    /// and the same action. Dummy mode only, so a replayed press can never act on real files.
    public func replayLastPress() {
        guard mode == .dummy, let r = InputLog.shared.replay else { return }
        devLog.log("replay last press as zero length")
        r()
    }

    public func resetDetailLevel() {
        guard let m = model else { return }
        m.overview.detail = false
        m.junk.detail = false
        m.files.detail = false
    }

    private func applyAppearance() {
        switch appearance {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    private func installFrameReport() {
        MapFrameReport.onTransition = showFrames ? { [weak self] r in self?.lastFrame = r } : nil
    }

    // MARK: jumps

    /// Jumps straight to a state, with no delays on the way. Dummy mode only.
    public func jump(_ j: DevJump) async {
        guard mode == .dummy, let m = model, let d = disk, !busy else { return }
        busy = true
        let was = d.clock.timing
        d.clock.timing = .instant
        defer { d.clock.timing = was; busy = false }
        switch j {
        case .freed:
            // A clean as the Settings switch says: freed at once unless removed things are kept.
            if await ready(m) { await m.junk.clean(from: m.tab) }
        case .kept:
            // The Settings switch's path: the clean holds what it removed for 7 days. The switch is as it was after.
            if await ready(m) { await keeping(m) { await m.junk.clean(from: m.tab) } }
        case .filesReview:
            m.tab = .files
            await m.files.appear()
            if m.files.index == nil || m.files.rows.isEmpty { await m.files.choose(DummyDisk.home + "/Downloads") }
            m.files.cancel()
            m.files.selection = Set(m.files.rows.prefix(3))
            m.files.askToRemove()
        case .recentlyRemoved:
            m.tab = .junk
            if m.junk.held.isEmpty, await ready(m) {
                await keeping(m) { await m.junk.clean(from: .junk) }
                await m.junk.done()
            }
            m.junk.detail = true
        case .oortOffer:
            m.tab = .files
            await m.files.appear()
            if m.files.index == nil || m.files.rows.isEmpty {
                await m.files.choose(DummyDisk.home + "/Downloads")
            }
            m.files.closeOffer()
            m.files.selection = Set(m.files.rows.prefix(2))
            if let o = m.files.selectionOffer { m.files.showOffer(o) }
        }
    }

    /// Junk read and something ticked, with no clean shown. False when nothing can go.
    private func ready(_ m: AppModel) async -> Bool {
        if m.tab != .overview && m.tab != .junk { m.tab = .overview }
        m.junk.cancel()
        if m.junk.phase != .ready { await m.junk.scan() }
        if !m.junk.canClean {
            show("Nothing is ticked in this scenario. Tick an item in Junk, or pick another scenario.")
            return false
        }
        return true
    }

    /// Runs `body` with "Keep removed things for 7 days" on, then sets the switch back.
    private func keeping(_ m: AppModel, _ body: () async -> Void) async {
        let was = m.keepsRemoved
        m.keepsRemoved = true
        await body()
        m.keepsRemoved = was
    }

    // MARK: the last animation

    /// Each Map's tree before its last change, so the change can be played again.
    private var lastTrees: [ObjectIdentifier: (MapNode, MapArrival)] = [:]
    private var replaying = false

    private func watchMaps(_ m: AppModel) {
        for map in [m.map, m.files.map] { watch(map) }
    }

    private func watch(_ map: MapModel) {
        withObservationTracking { _ = map.tree } onChange: { [weak self, weak map] in
            // Called just before the tree changes: the tree read here is the old one.
            MainActor.assumeIsolated {
                guard let self, let map else { return }
                if !self.replaying, let t = map.tree { self.lastTrees[ObjectIdentifier(map)] = (t, map.arrival) }
                Task { @MainActor in self.watch(map) }
            }
        }
    }

    /// Plays the last change of the Map on screen again: the tree before it, then the tree now.
    public func rerunLastAnimation() async {
        guard let m = model else { return }
        let map = m.tab == .files ? m.files.map : m.map
        guard let (before, _) = lastTrees[ObjectIdentifier(map)], let now = map.tree else {
            show("No Map change to play again yet.")
            return
        }
        let arrival = map.arrival
        replaying = true
        map.set(before, arrival: .instant)
        try? await Task.sleep(for: .milliseconds(80))
        map.set(now, arrival: arrival == .instant ? .reflow : arrival)
        replaying = false
    }
}

/// What the launch asked for. The app starts in the mode its launch flag says (`--dummy` or `--real`; the dev script
/// always passes one). A launch with no flag (a system "Quit & Reopen", the Dock, Finder) comes back in the mode last
/// chosen in the dev window, so a relaunch after granting Full Disk Access in Real mode stays in Real; dummy when none
/// was ever chosen.
public struct DevLaunch: Sendable {
    public var mode: DevMode
    public var scenario: DummyScenario.Kind
    static let modeKey = "OortCleanDevMode"

    public init(arguments: [String] = CommandLine.arguments, saved: DevMode? = DevLaunch.savedMode()) {
        if arguments.contains("--real") { mode = .real }
        else if arguments.contains("--dummy") { mode = .dummy }
        else { mode = saved ?? .dummy }
        if let i = arguments.firstIndex(of: "--scenario"), i + 1 < arguments.count, let k = DummyScenario.Kind(rawValue: arguments[i + 1]) {
            scenario = k
        } else {
            scenario = .typical256
        }
    }

    /// The mode last chosen in the dev window, if any.
    public static func savedMode() -> DevMode? {
        UserDefaults.standard.string(forKey: modeKey).flatMap(DevMode.init(rawValue:))
    }

    static func saveMode(_ m: DevMode) {
        UserDefaults.standard.set(m.rawValue, forKey: modeKey)
    }

    /// `--dev-self-check`: prints what this launch would run on, without a window, and exits. The dev script runs it
    /// before it launches the app.
    @MainActor public static func selfCheckIfAsked(arguments: [String] = CommandLine.arguments) {
        guard arguments.contains("--dev-self-check") else { return }
        let launch = DevLaunch(arguments: arguments)
        var lines = ["mode: \(launch.mode.rawValue)", "scenario: \(launch.scenario.rawValue)",
                     "bundle id: \(Bundle.main.bundleIdentifier ?? "none")", "support folder: \(AppSupport.folderName)"]
        var ok = Bundle.main.bundleIdentifier == "com.oortdrive.clean.dev" && AppSupport.folderName == "oort clean Dev"
        if launch.mode == .dummy {
            let s = DummyDisk(DummyScenario.make(launch.scenario)).services()
            let engine = try? s.engine(true), files = try? s.filesEngine([], true), session = s.session?()
            lines.append("engine: \(engine.map { String(describing: type(of: $0)) } ?? "none")")
            lines.append("files engine: \(files.map { String(describing: type(of: $0)) } ?? "none")")
            lines.append("session: \(session.map { String(describing: type(of: $0)) } ?? "none")")
            lines.append("home: \(s.home)")
            let real = engine is RemovalEngine || files is RemovalEngine || session is OverviewSession
            ok = ok && engine is DummyEngine && files is DummyEngine && session is DummySession && !real
            lines.append("real engine or session reachable: \(real ? "yes" : "no")")
            session?.cancel()
        }
        lines.append(ok ? "self-check: ok" : "self-check: FAILED")
        print(lines.joined(separator: "\n"))
        exit(ok ? 0 : 1)
    }
}
