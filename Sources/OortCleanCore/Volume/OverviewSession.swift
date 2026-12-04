// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation

/// The Overview's sizes while a scan runs: the named parts found so far, biggest first.
public struct OverviewProgress: Sendable {
    public var seconds: Double
    public var entries: Int
    /// Bytes named so far. Hard links and clones are added at the end.
    public var namedSoFar: Int64
    /// The same parts as the first band of the finished Overview, with their running sizes, biggest first.
    public var parts: [OverviewPart]
    public var volume: VolumeFacts
}

public enum OverviewUpdate: Sendable {
    public enum Source: String, Sendable {
        /// A walk of the whole volume.
        case fullScan
        /// The saved index brought up to date from the file-system event history at launch.
        case replay
        /// A change on disk while the app runs.
        case liveChange
    }
    /// The Overview saved by the last run, shown at once while a fresh one is made.
    case saved(Overview, scannedAt: Date)
    /// A full scan is running. At most `progressInterval` apart.
    case progress(OverviewProgress)
    /// A fresh Overview.
    case ready(Overview, Source)
    case failed(String)
}

/// Produces the Overview for the app: first the saved one, then a fresh one, then changes while the app runs.
/// All work runs off the main thread; each value is ready to show as it is. Read-only on the disk; it writes only
/// its own index under Application Support. Stop it with `cancel()`.
public final class OverviewSession: @unchecked Sendable {
    public let home: String
    public let store: IndexStore?
    public var threads = ScanOptions().threads
    public var progressInterval = 0.1
    /// Keep a file-system event stream open while the session lives, and send `.ready(_, .liveChange)`.
    public var watchChanges = true
    /// Seconds the event stream gathers changes before one update. The first change after a quiet spell comes at
    /// once. Each update costs tens of milliseconds of one core, so a busy disk is not followed every second.
    public var liveLatency = 3.0
    /// Fewest seconds between two saves of the index after live changes.
    public var saveInterval = 60.0
    /// Facts to use instead of the home folder's real volume. Tests set it so a scan stays in their folder.
    public var volumeOverride: VolumeFacts?
    /// More folders not to enter, on top of the protected ones. The benchmark leaves out its generated tree.
    public var extraAvoid: [String] = []

    // Each work item drains its own autorelease pool. Without it, Foundation's temporary buffers from a save
    // stayed until the thread's pool drained: about 11 MB more per save, measured.
    private let work = DispatchQueue(label: "oortclean.overview", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private let cancellation = ScanCancellation()
    private let lock = NSLock()
    private var watcher: FileEvents.Watcher?
    private var continuation: AsyncStream<OverviewUpdate>.Continuation?
    private var state: ScanState?
    private var lastSave = 0.0

    public init(home: String, store: IndexStore?) {
        self.home = home
        self.store = store
    }

    /// The stream of updates. Call once per session.
    public func updates(forceFullScan: Bool = false) -> AsyncStream<OverviewUpdate> {
        AsyncStream(bufferingPolicy: .unbounded) { cont in
            lock.lock(); continuation = cont; lock.unlock()
            cont.onTermination = { [weak self] _ in self?.cancel() }
            work.async { [self] in
                run(forceFullScan: forceFullScan) { cont.yield($0) }
                if !watchChanges || cancellation.isCancelled { cont.finish() }
            }
        }
    }

    /// Stops the scan and the event stream, and ends the stream of updates.
    public func cancel() {
        cancellation.cancel()
        lock.lock()
        let w = watcher, c = continuation
        watcher = nil; continuation = nil
        lock.unlock()
        w?.stop()
        c?.finish()
    }

    private func overviewName(_ root: String, _ opts: ScanOptions) -> String {
        "overview-" + (store?.fileName(root: root, options: opts).replacingOccurrences(of: ".ocindex", with: "") ?? "")
    }

    private func run(forceFullScan: Bool, _ yield: @escaping @Sendable (OverviewUpdate) -> Void) {
        let volume: VolumeFacts
        if let v = volumeOverride { volume = v } else {
            do { volume = try VolumeFacts.read(path: home) } catch { yield(.failed("\(error)")); return }
        }
        let setup = OverviewReader.scanSetup(home: home, volume: volume, threads: threads)
        let root = setup.root
        var opts = setup.options
        opts.avoid += extraAvoid.map { root == "/" || $0.hasPrefix(root + "/") ? $0 : root + $0 }
        let saveOpts = opts
        let homeInScan = root == "/" || home.hasPrefix(root + "/") ? home : root + home

        // 1. The last result, at once.
        if let store, let saved = store.loadJSON(SavedOverview.self, name: overviewName(root, saveOpts)), saved.root == root {
            yield(.saved(saved.overview, scannedAt: Date(timeIntervalSince1970: saved.scannedAt)))
        }
        if cancellation.isCancelled { return }

        // 2. The saved index brought up to date from the event history, or a full scan.
        var result: ScanResult?
        var source = OverviewUpdate.Source.replay
        var saved = store?.load(root: root, options: saveOpts)
        if !forceFullScan, let s = saved {
            let r = FileEvents.replay(root: root, since: s.eventId, historyId: s.historyId, device: s.device)
            if !r.mustRescan {
                // Handed over, not copied: the update then changes the one copy in place.
                result = Scanner(options: opts).update(saved.take()!, changed: r.changed, recursive: r.recursive, cancellation: cancellation)
            }
        }
        if result == nil {
            source = .fullScan
            let chain = Self.chain(root: root, home: homeInScan)
            opts.watch = chain + [homeInScan + "/Library"]
            opts.progressInterval = progressInterval
            opts.onProgress = { p in
                yield(.progress(OverviewProgress(seconds: p.seconds, entries: p.entries, namedSoFar: p.allocatedSoFar,
                                                 parts: Self.parts(p, chain: chain, root: root, home: homeInScan), volume: volume)))
            }
            result = Scanner(options: opts).scan(root, prior: saved, cancellation: cancellation)
        }
        guard let scan = result, !cancellation.isCancelled else { return }
        let ov = OverviewReader.build(home: home, volume: volume, scan: scan)
        yield(.ready(ov, source))
        state = scan.state
        save(scan.state, ov, root: root, opts: saveOpts, force: true)

        // 3. Changes while the app runs.
        guard watchChanges, let st = state else { return }
        let live = saveOpts
        let w = FileEvents.Watcher(root: root, since: st.eventId, latency: liveLatency) { [weak self] events in
            guard let self else { return }
            self.work.async {
                guard !self.cancellation.isCancelled, self.state != nil else { return }
                let r: ScanResult
                if events.mustRescan {
                    r = Scanner(options: live).scan(root, prior: self.state, cancellation: self.cancellation)
                } else {
                    if events.changed.isEmpty && events.recursive.isEmpty { return }
                    // Handed over, not copied. If the update is cancelled the session is ending anyway.
                    r = Scanner(options: live).update(self.state.take()!, changed: events.changed, recursive: events.recursive,
                                                      cancellation: self.cancellation)
                }
                guard !self.cancellation.isCancelled, r.state != nil else { return }
                self.state = r.state
                let o = OverviewReader.build(home: self.home, volume: self.volumeOverride ?? (try? VolumeFacts.read(path: self.home)) ?? volume, scan: r)
                yield(.ready(o, .liveChange))
                self.save(r.state, o, root: root, opts: saveOpts, force: false)
            }
        }
        lock.lock()
        if cancellation.isCancelled { lock.unlock(); w?.stop(); return }
        watcher = w
        lock.unlock()
    }

    private func save(_ s: ScanState?, _ ov: Overview, root: String, opts: ScanOptions, force: Bool) {
        guard let store, let s else { return }
        let now = monotonicSeconds()
        if !force && now - lastSave < saveInterval { return }
        lastSave = now
        try? store.save(s, options: opts)
        try? store.saveJSON(SavedOverview(root: root, scannedAt: s.scannedAt, overview: ov), name: overviewName(root, opts))
    }

    struct SavedOverview: Codable {
        var root: String
        var scannedAt: Double
        var overview: Overview
    }

    /// The folders from the scan root down to the home folder.
    static func chain(root: String, home: String) -> [String] {
        guard isSameOrUnder(home, root) else { return [root] }
        var out = [root]
        var cur = root
        let rest = home == root ? "" : String(home.dropFirst(root == "/" ? 1 : root.count + 1))
        for part in rest.split(separator: "/") {
            cur = cur == "/" ? "/" + part : cur + "/" + part
            out.append(cur)
        }
        return out
    }

    /// The first band's parts from a progress report, as `OverviewBuilder` names them: the root's folders, the
    /// home folder's siblings, the home folder's folders, and the folders in its Library.
    static func parts(_ p: ScanProgress, chain: [String], root: String, home: String) -> [OverviewPart] {
        var out: [OverviewPart] = []
        let watched = Dictionary(uniqueKeysWithValues: p.watched.map { ($0.watchIndex, $0) })
        let library = home + "/Library"
        for (i, folder) in (chain + [library]).enumerated() {
            guard let w = watched[i] else { continue }
            let skip = i + 1 < chain.count ? chain[i + 1] : (i == chain.count - 1 ? library : nil)
            for c in w.children where !c.notRead {
                let path = folder == "/" ? "/" + c.name : folder + "/" + c.name
                if path == skip { continue }
                out.append(OverviewPart(path: path, bytes: c.allocated, dealtWith: OverviewBuilder.dealtWith(path, root: root, home: home),
                                        partlyRefused: false))
            }
        }
        out.sort { ($0.bytes ?? 0) > ($1.bytes ?? 0) }
        return out
    }
}
