// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The services of dummy mode: every call the screens make, answered from the made-up disk with the delays a real
// Mac takes (docs/PERFORMANCE.md). This folder never names the core's scanner, rule matcher, removal engine, Overview
// session, file manager or process runner; a test reads these files to prove it (Tests/OortCleanDevTests).

import Foundation
import OortCleanCore
import OortCleanUI

/// How long dummy steps take.
public enum DummyTiming: String, CaseIterable, Sendable, Identifiable {
    /// The delays measured on real Macs.
    case realistic
    /// No delay at all.
    case instant
    /// Three times the measured delays.
    case slow
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .realistic: "Realistic"
        case .instant: "Instant"
        case .slow: "Slow (x3)"
        }
    }
    var factor: Double {
        switch self {
        case .realistic: 1
        case .instant: 0
        case .slow: 3
        }
    }
}

/// The dummy's clock. The timing can change while the app runs.
public final class DummyClock: @unchecked Sendable {
    private let lock = NSLock()
    private var _timing: DummyTiming
    public init(_ t: DummyTiming = .realistic) { _timing = t }
    public var timing: DummyTiming {
        get { lock.lock(); defer { lock.unlock() }; return _timing }
        set { lock.lock(); _timing = newValue; lock.unlock() }
    }

    /// Waits as long as the step takes. Called only off the main thread, the way the real work runs.
    func wait(_ seconds: Double) {
        let s = seconds * timing.factor
        if s > 0 { Thread.sleep(forTimeInterval: s) }
    }

    func pause(_ seconds: Double) async {
        let s = seconds * timing.factor
        if s > 0 { try? await Task.sleep(for: .seconds(s)) }
    }
}

/// The removal engine of dummy mode: it moves, puts back and frees leaves of the made-up disk.
public final class DummyEngine: CleanEngine, @unchecked Sendable {
    let disk: DummyDisk
    init(_ disk: DummyDisk) { self.disk = disk }

    public func run(_ plan: CleanPlan, mode: RemovalMode) -> RemovalReport {
        disk.clock.wait(disk.seconds(cleaning: plan.items.count + plan.commands.count * 8))
        return disk.clean(plan)
    }
    public func cleanFolders() -> [String] { disk.cleanFolders() }
    public func receipt(cleanFolder: String) throws -> Receipt { try disk.receipt(cleanFolder) }
    public func putBack(cleanFolder: String, only: Set<String>?, mode: RemovalMode) -> RemovalReport {
        disk.clock.wait(disk.seconds(puttingBack: only?.count ?? disk.heldCount(cleanFolder)))
        return disk.putBack(cleanFolder, only: only)
    }
    public func freeNow(cleanFolder: String, mode: RemovalMode) -> RemovalReport {
        disk.clock.wait(disk.seconds(freeing: disk.heldBytes(cleanFolder)))
        return disk.freeNow(cleanFolder)
    }
    /// The made-up disk's deletes always finish: nothing to try again.
    public func finishDeletes(cleanFolder: String) -> RemovalReport {
        Make.report(planId: cleanFolder, items: [], holding: cleanFolder, before: disk.available, after: disk.available)
    }
    /// As the real engine: moved, then deleted, and the clean leaves nothing held.
    public func runAndFree(_ plan: CleanPlan) -> RemovalReport {
        disk.clock.wait(disk.seconds(cleaning: plan.items.count + plan.commands.count * 8))
        var r = disk.clean(plan)
        guard let f = r.holdingFolder else { return r }
        disk.clock.wait(disk.seconds(freeing: disk.heldBytes(f)))
        let free = disk.freeNow(f)
        disk.forget(f)
        for i in r.items.indices where r.items[i].status == .moved { r.items[i].status = .freed }
        r.holdingFolder = nil
        r.availableAfter = free.availableAfter
        return r
    }
}

/// The Overview session of dummy mode: the saved Map at once, a fresh Overview about 65 ms later, or a first-ever
/// scan streaming biggest first over about 3 s; then a fresh Overview after every change to the made-up disk.
public final class DummySession: OverviewSource, @unchecked Sendable {
    let disk: DummyDisk
    /// The saved Overview only, and nothing read (a launch with "Scan when oort clean opens" off).
    let savedOnly: Bool
    /// Follow changes on the dummy disk after the result, as `OverviewSession.watchChanges`. Off, as in the app
    /// since 2026-12-07: the session ends with its result.
    public var watchChanges = false
    private let lock = NSLock()
    private var tasks: [Task<Void, Never>] = []
    private var listener: Int?

    init(_ disk: DummyDisk, savedOnly: Bool = false) { self.disk = disk; self.savedOnly = savedOnly }

    public func updates(forceFullScan: Bool) -> AsyncStream<OverviewUpdate> {
        let disk = self.disk, follow = watchChanges
        let (stream, cont) = AsyncStream<OverviewUpdate>.makeStream(bufferingPolicy: .unbounded)
        if savedOnly && !forceFullScan {
            // What the last scan saved, at once, and nothing more: no read until the person presses Scan.
            let t = Task.detached(priority: .userInitiated) {
                if disk.hasSavedScan {
                    await disk.clock.pause(0.015)
                    let (saved, sf) = disk.overview(saved: true)
                    cont.yield(.saved(saved, scannedAt: disk.savedScanAt, summary: sf.encoded()))
                }
                cont.finish()
            }
            cont.onTermination = { _ in t.cancel() }
            lock.lock(); tasks.append(t); lock.unlock()
            return stream
        }
        // Changes to the disk arrive while the app runs, the first at once, the rest at most every 3 s in a real app.
        let changes = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let id = disk.listen { changes.continuation.yield() }
        let t = Task.detached(priority: .userInitiated) {
            if !forceFullScan && disk.hasSavedScan {
                // docs/PERFORMANCE.md: the saved Overview in about 15 ms, the replayed fresh one in about 65 ms.
                await disk.clock.pause(0.015)
                let (saved, sf) = disk.overview(saved: true)
                cont.yield(.saved(saved, scannedAt: disk.savedScanAt, summary: sf.encoded()))
                await disk.clock.pause(0.05)
                let (o, f) = disk.overview()
                cont.yield(.ready(o, .replay, summary: f.encoded()))
            } else {
                // A first-ever scan: the first partial sizes after about 45 ms, then six a second, the rate the app takes
                // a walk's sizes at, done after about 3 s.
                await disk.clock.pause(0.045)
                let step = 1.0 / 6
                let steps = Int((2.9 / step).rounded())
                for i in 0..<steps where !Task.isCancelled {
                    cont.yield(.progress(disk.progress(Double(i + 1) / Double(steps + 1), seconds: 0.045 + Double(i) * step)))
                    await disk.clock.pause(step)
                }
                let (o, f) = disk.overview()
                cont.yield(.ready(o, .fullScan, summary: f.encoded()))
            }
            disk.markScanned()
            // Only when asked: the app follows no change after its result (2026-12-07).
            if follow {
                for await _ in changes.stream {
                    if Task.isCancelled { break }
                    await disk.clock.pause(0.4)
                    let (o, f) = disk.overview()
                    cont.yield(.ready(o, .liveChange, summary: f.encoded()))
                }
            }
            disk.stopListening(id)
            cont.finish()
        }
        cont.onTermination = { _ in t.cancel(); disk.stopListening(id); changes.continuation.finish() }
        lock.lock(); tasks.append(t); listener = id; lock.unlock()
        return stream
    }

    public func cancel() {
        lock.lock(); let t = tasks; tasks = []; let id = listener; lock.unlock()
        t.forEach { $0.cancel() }
        if let id { disk.stopListening(id) }
    }
}

extension DummyDisk {
    /// The services of dummy mode. Every closure answers from this disk; none reaches a file, a process or the network.
    public func services(onNotice: (@Sendable (String) -> Void)? = nil) -> Services {
        let disk = self
        let engine = DummyEngine(disk)
        var s = Services(
            home: Self.home, rules: Make.rules(),
            overview: { disk.clock.wait(2.9); return disk.overview().0 },
            junkReport: {
                // The guest runs: Junk's rules take about 1.5 s on a whole home folder.
                disk.clock.wait(1.5)
                return disk.junkReport()
            },
            privateSizes: { paths in
                // About 0.12 s for a whole read's items, asked at once or rule by rule.
                disk.clock.wait(min(0.12, 0.004 * Double(paths.count)))
                var out: [String: Int64?] = [:]
                for p in paths { out[p] = disk.contains(p) ? disk.bytes(under: p) : nil }
                return out
            },
            engine: { _ in engine },
            now: { Date() },
            openSettings: { url in
                disk.notice("Dummy mode. Would open System Settings: \(url.absoluteString)")
                // The person turns on full access there after a believable while, when the scenario says so.
                if url == Services.fullDiskAccessURL, let after = disk.scenario.access?.grantAfter {
                    Task.detached { await disk.clock.pause(after); disk.grantFullAccess() }
                }
            },
            overviewWithFolders: { disk.clock.wait(2.9); let (o, f) = disk.overview(); return (o, f) },
            freeSpace: { disk.available },
            session: { savedOnly in DummySession(disk, savedOnly: savedOnly) })
        s.capacity = { disk.scenario.capacity }
        // The same read, rule by rule, in the same 1.5 s.
        s.junkReading = { event in disk.junkReport(onEvent: event, wait: { disk.clock.wait(1.5 * $0) }) }
        // Junk's last read, kept by this disk as the app keeps it in its index folder.
        s.savedJunk = { disk.savedJunk() }
        s.saveJunk = { disk.keepJunk($0) }
        s.toolRuns = { disk.toolRuns() }
        s.saveToolRuns = { disk.keepToolRuns($0) }
        s.fullDiskAccess = { disk.fullAccessNow }
        s.access = .memory()
        s.relaunch = { disk.notice("Dummy mode. Would quit oort clean and open it again.") }
        s.filesStorePath = nil
        s.filesRead = { roots, options in
            // About a second for the folders of the person's own files, streaming the largest files as it goes.
            let final = disk.filesIndex(roots, at: Date())
            if let report = options.onProgress {
                let all = final.files.indices.map { (path: final.path(file: $0), record: final.files[$0]) }.sorted { $0.record.allocated > $1.record.allocated }
                for i in 1...8 {
                    disk.clock.wait(0.1)
                    let shown = Array(all.prefix(max(1, all.count * i / 8)))
                    report(FilesProgress(seconds: Double(i) * 0.1, filesSeen: shown.count * 140, bytesSoFar: shown.reduce(0) { $0 + $1.record.allocated },
                                         largest: shown, finished: false))
                }
            } else {
                disk.clock.wait(0.8)
            }
            return final
        }
        s.filesEngine = { _, _ in engine }
        s.findDuplicates = { idx, _ in
            // Not measured: set to feel like comparing a few large files.
            disk.clock.wait(0.9)
            return disk.duplicates(idx)
        }
        s.homeFolders = { disk.homeFolders }
        s.canOpenFolder = { p in
            // Desktop, Documents and Downloads, asked one by one: macOS's question waits for the person's answer.
            if let plan = disk.scenario.access, let name = AccessModel.folders.first(where: { DummyDisk.home + "/" + $0 == p }) {
                disk.clock.wait(plan.answerSeconds)
                return disk.answer(name)
            }
            disk.clock.wait(0.05)
            return !disk.scenario.unreadable.contains(p)
        }
        s.flags = .memory()
        s.denyList = nil
        s.isCloudFolder = { _ in false }
        s.lastOpened = { _ in nil }
        s.offerCounter = MemoryOfferCounter()
        s.oortAppURL = { nil }
        // A made-up Mac has Safari and Firefox, so Junk's Review shows their history rows, and its own sample apps, so
        // a cache row names its app. Nothing is looked up.
        s.appURL = { id in
            if let u = ["com.apple.Safari": URL(fileURLWithPath: "/Applications/Safari.app"),
                        "org.mozilla.firefox": URL(fileURLWithPath: "/Applications/Firefox.app")][id] { return u }
            return disk.scenario.apps.first { $0.bundleId == id }
                .flatMap { a in a.parts.first { $0.evidence == .appBundle } }.map { URL(fileURLWithPath: $0.path) }
        }
        s.openURL = { url in disk.notice("Dummy mode. Would open \(url.absoluteString)") }
        s.appsReport = {
            // Not measured: about the time of Junk's rules, which read the same Library folders.
            disk.clock.wait(1.2)
            return disk.appsReport()
        }
        s.appsEngine = { _ in engine }
        s.reveal = { p in disk.notice("Dummy mode. Would show \(p) in the Finder.") }
        disk.onNotice = onNotice
        return s
    }
}
