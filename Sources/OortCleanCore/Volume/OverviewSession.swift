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

    public init(seconds: Double, entries: Int, namedSoFar: Int64, parts: [OverviewPart], volume: VolumeFacts) {
        self.seconds = seconds; self.entries = entries; self.namedSoFar = namedSoFar; self.parts = parts; self.volume = volume
    }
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
    /// The Overview saved by the last run, shown at once while a fresh one is made, with the summary saved with it
    /// (see `OverviewSession.summarize`). Never a basis for a removal.
    case saved(Overview, scannedAt: Date, summary: Data?)
    /// A full scan is running. At most `progressInterval` apart.
    case progress(OverviewProgress)
    /// A fresh Overview, with the summary made from its folder index.
    case ready(Overview, Source, summary: Data?)
    case failed(String)
}

/// Produces the Overview for the app: first the saved one, then a fresh one, then (only with `watchChanges`) changes
/// while the app runs.
/// All work runs off the main thread; each value is ready to show as it is. Read-only on the disk; it writes only
/// its own index under Application Support. Stop it with `cancel()`.
public final class OverviewSession: @unchecked Sendable {
    public let home: String
    public let store: IndexStore?
    public var threads = ScanOptions().threads
    public var progressInterval = 0.1
    /// The rate the app's page takes a walk's sizes at: about six times a second, so the Map is laid out again at most
    /// that often while the disk is read (docs/DESIGN.md section 4, "A scan").
    public static let pageInterval = 1.0 / 6
    /// Keep a file-system event stream open while the session lives, and send `.ready(_, .liveChange)`. Off by
    /// default, and the app never turns it on (the owner, 2026-12-07): each batch of changes redoes the whole disk's
    /// totals and the saved index, so on a Mac where other programs write all the time the app never rested. The app
    /// reads when the person presses Scan, and at launch only with "Scan when oort clean opens" on.
    public var watchChanges = false
    /// Settings' "Scan when oort clean opens" off (the default): a session that is not asked for a full scan shows the
    /// saved Overview, if there is one, and ends there. It reads nothing of the disk; with nothing saved it ends at
    /// once. Only the person's Scan reads (the owner, 2026-12-07).
    public var savedOnly = false
    private var endedOnSaved = false
    /// Settings' "Keep the saved Map": read at each load and save, so turning it off stops a running session's
    /// saves at once. Off: nothing is read back or saved.
    public var keepsSaved: @Sendable () -> Bool = { true }
    /// Seconds the event stream gathers changes before one update. The first change after a quiet spell comes at
    /// once. Each update costs tens of milliseconds of one core, so a busy disk is not followed every second.
    public var liveLatency = 3.0
    /// Fewest seconds between two saves of the index after live changes.
    public var saveInterval = 60.0
    /// Facts to use instead of the home folder's real volume. Tests set it so a scan stays in their folder.
    public var volumeOverride: VolumeFacts?
    /// Folders of `ProtectedPlaces.askable` the person allowed one by one (relative names). They are entered.
    public var allowedPlaces: [String] = []
    /// More folders not to enter, on top of the protected ones. The benchmark leaves out its generated tree.
    public var extraAvoid: [String] = []
    /// Made from each fresh scan's folder index while it is in memory, on the session's queue. It is saved next to
    /// the Overview and handed back with `.saved` at the next launch, so a caller can draw what it needs from the
    /// index (the app: the Map's folders) before any scan. The core does not read it. Nil: no summary.
    public var summarize: (@Sendable (FolderIndex) -> Data?)?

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
                if !watchChanges || cancellation.isCancelled || endedOnSaved { cont.finish() }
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
        let setup = OverviewReader.scanSetup(home: home, volume: volume, threads: threads, allowed: allowedPlaces)
        let root = setup.root
        var opts = setup.options
        opts.avoid += extraAvoid.map { root == "/" || $0.hasPrefix(root + "/") ? $0 : root + $0 }
        let saveOpts = opts
        let homeInScan = root == "/" || home.hasPrefix(root + "/") ? home : root + home

        // 1. The last result, at once.
        if let store, keepsSaved(), let saved = store.loadJSON(SavedOverview.self, name: overviewName(root, saveOpts)), saved.root == root {
            // The summary belongs to this Overview only when it was saved with the same scan.
            let summary = summarize == nil ? nil : store.loadData(name: summaryName(root, saveOpts))
                .flatMap { Self.unwrap($0, scannedAt: saved.scannedAt) }
            yield(.saved(saved.overview, scannedAt: Date(timeIntervalSince1970: saved.scannedAt), summary: summary))
        }
        if savedOnly && !forceFullScan { endedOnSaved = true; return }
        if cancellation.isCancelled { return }

        // 2. The saved index brought up to date from the event history, or a full scan.
        var result: ScanResult?
        var source = OverviewUpdate.Source.replay
        var saved = keepsSaved() ? store?.load(root: root, options: saveOpts) : nil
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
        let ov = OverviewReader.build(home: home, volume: volume, scan: scan, skipped: extraAvoid)
        let summary = scan.index.flatMap { summarize?($0) }
        yield(.ready(ov, source, summary: summary))
        state = scan.state
        save(scan.state, ov, summary, root: root, opts: saveOpts, force: true)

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
                let o = OverviewReader.build(home: self.home, volume: self.volumeOverride ?? (try? VolumeFacts.read(path: self.home)) ?? volume, scan: r,
                                            skipped: self.extraAvoid)
                let summary = r.index.flatMap { self.summarize?($0) }
                yield(.ready(o, .liveChange, summary: summary))
                self.save(r.state, o, summary, root: root, opts: saveOpts, force: false)
            }
        }
        lock.lock()
        if cancellation.isCancelled { lock.unlock(); w?.stop(); return }
        watcher = w
        lock.unlock()
    }

    private func save(_ s: ScanState?, _ ov: Overview, _ summary: Data?, root: String, opts: ScanOptions, force: Bool) {
        guard let store, let s, keepsSaved() else { return }
        let now = monotonicSeconds()
        if !force && now - lastSave < saveInterval { return }
        lastSave = now
        try? store.save(s, options: opts)
        // The summary first, stamped with its scan's time: an Overview is never paired with an older summary.
        if let summary { try? store.saveData(Self.wrap(summary, scannedAt: s.scannedAt), name: summaryName(root, opts)) }
        try? store.saveJSON(SavedOverview(root: root, scannedAt: s.scannedAt, overview: ov), name: overviewName(root, opts))
    }

    private func summaryName(_ root: String, _ opts: ScanOptions) -> String { "summary-" + overviewName(root, opts).dropFirst(9) }

    /// The scan's time in front of the summary's bytes.
    static func wrap(_ d: Data, scannedAt: Double) -> Data {
        var out = Data(count: 8)
        out.withUnsafeMutableBytes { $0.storeBytes(of: scannedAt.bitPattern.littleEndian, as: UInt64.self) }
        return out + d
    }

    static func unwrap(_ d: Data, scannedAt: Double) -> Data? {
        guard d.count >= 8 else { return nil }
        let bits = d.prefix(8).withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(as: UInt64.self)) }
        return Double(bitPattern: bits) == scannedAt ? Data(d.dropFirst(8)) : nil
    }

    public struct SavedOverview: Codable, Sendable {
        public var root: String
        public var scannedAt: Double
        public var overview: Overview
    }

    /// The newest Overview the app saved in an index folder, or nil. Reads only that folder's small JSON files.
    public static func latestSaved(indexFolder: String) -> SavedOverview? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: indexFolder) else { return nil }
        var best: SavedOverview?
        for n in names where n.hasPrefix("overview-") && n.hasSuffix(".json") {
            guard let d = AgentShare.readSmall(indexFolder + "/" + n, max: 8 << 20),
                  let v = try? JSONDecoder().decode(SavedOverview.self, from: d) else { continue }
            if best == nil || v.scannedAt > best!.scannedAt { best = v }
        }
        return best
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
