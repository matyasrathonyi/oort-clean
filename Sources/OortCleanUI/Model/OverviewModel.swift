// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation
import Observation
import OortCleanCore

@MainActor @Observable
public final class OverviewModel {
    public enum Phase {
        case idle, scanning, ready(Overview), failed(String)
    }

    public private(set) var phase: Phase = .idle
    /// The folders the Map shows, read with the last scan. Nil when the services read no scan index.
    public private(set) var folders: MapFolders?
    /// When the last scan finished. A clean after this changed the disk since the scan.
    public private(set) var scannedAt: Date?
    /// Set while the Overview shown is the one saved by an earlier run. The page says so quietly.
    public private(set) var savedAt: Date?
    /// A first-ever scan's running sizes, until the first full Overview.
    public private(set) var progress: OverviewProgress?
    /// True for the rest of a session that began with no saved Map, so its first scan streamed in. The offer of oort
    /// waits for a later launch (SPEC section 7).
    public private(set) var firstEverScan = false
    /// True from the start of a session until its first fresh Overview.
    public private(set) var updating = false
    /// Goes up with every update, so the Map is built again.
    public private(set) var revision = 0
    /// How the next Map should come in.
    public private(set) var arrival: MapArrival = .reflow
    private var session: (any OverviewSource)?
    private var early: AsyncStream<Received>?
    /// Whether the early session shows only what was saved (`begin(savedOnly:)`).
    private var earlySavedOnly = false
    /// Called with the saved Map's tree as soon as it is read, before any view asks for it.
    public var onSavedTree: ((MapNode) -> Void)?
    /// Called once when this session's first scan starts streaming because no Map was saved: a first launch.
    public var onFirstEverScan: (() -> Void)?
    let services: Services
    public var home: String { services.home }
    /// The detail level the person chose: the legend, the bands, the remainder and Full Disk Access. Remembered
    /// between launches (docs/DESIGN.md section 7).
    public var detail: Bool = false { didSet { if detail != oldValue { services.flags.save(Self.detailKey, detail) } } }
    static let detailKey = "OortCleanOverviewDetail"

    public init(services: Services) { self.services = services; detail = services.flags.load(Self.detailKey) }

    /// Sets a result directly. Used by tests and the offscreen renderer.
    public init(services: Services, overview: Overview, folders: MapFolders? = nil) {
        self.services = services
        self.folders = folders
        detail = services.flags.load(Self.detailKey)
        scannedAt = services.now()
        phase = .ready(overview)
    }

    public var overview: Overview? {
        if case .ready(let o) = phase { return o }
        return nil
    }

    public var isScanning: Bool {
        if updating { return true }
        if case .scanning = phase { return true }
        return false
    }

    /// How far a walk of the whole disk is, from 0 to 1: the bytes it has read out of the volume's used bytes, the
    /// quantity the Map's "Not read yet" outline shows shrinking (docs/DESIGN.md section 4, "A scan"). Zero while the
    /// saved index is brought up to date, which tells no sizes until it is done. Nil when nothing is read.
    public var walkFraction: Double? {
        guard isScanning else { return nil }
        guard let p = progress else { return 0 }
        let used = p.volume.volumeUsed ?? p.volume.containerUsed
        guard used > 0 else { return 0 }
        return min(1, max(0, Double(p.namedSoFar) / Double(used)))
    }

    /// Shows the saved Overview and Map at once when there are any, then the fresh ones, then changes while the
    /// app runs. Without a session in the services, one full read.
    /// Starts reading at once, before the window is built: the saved Overview and Map are read and turned into
    /// the Map's tree off the main thread while AppKit and SwiftUI set up. `start()` then takes them.
    /// `savedOnly`: the saved Overview and Map only, and nothing read of the disk (Settings' "Scan when oort clean
    /// opens" off, the default).
    public func begin(savedOnly: Bool = false) {
        guard early == nil, session == nil, let make = services.session else { return }
        let s = make(savedOnly)
        session = s
        earlySavedOnly = savedOnly
        LaunchMarks.mark("session started")
        early = Self.received(s.updates(forceFullScan: false), home: home, first: firstBox)
    }

    private let firstBox = FirstUpdate()

    /// Waits at most `timeout` seconds for the saved Overview and Map that `begin()` is reading, and shows them,
    /// so the window's first frame already has the Map. The read takes about 10 ms; building the window takes
    /// longer, so this rarely waits at all.
    public func takeSaved(timeout: Double) {
        guard let r = firstBox.wait(timeout), case .saved = r.update else { return }
        firstBox.consumed = true
        receive(r)
    }

    /// Shows the saved Overview and Map at once when there are any, then the fresh ones, then changes while the
    /// app runs. Without a session in the services, one full read. `savedOnly`: what was saved, and nothing read.
    public func start(forceFullScan: Bool = false, savedOnly: Bool = false) async {
        guard let make = services.session else { if !savedOnly { await scan() }; return }
        let updates: AsyncStream<Received>
        let s: any OverviewSource
        var skipFirst = false
        if let e = early, !forceFullScan, earlySavedOnly == savedOnly, let current = session {
            updates = e; s = current; early = nil
            skipFirst = firstBox.consumed
        } else {
            early = nil
            session?.cancel()
            s = make(savedOnly && !forceFullScan)
            session = s
            LaunchMarks.mark("session started")
            updates = Self.received(s.updates(forceFullScan: forceFullScan), home: home)
        }
        if !savedOnly {
            updating = true
            if overview == nil { phase = .scanning }
        }
        for await r in updates {
            guard session === s else { break }
            // The saved update was already shown by `takeSaved`.
            if skipFirst { skipFirst = false; continue }
            receive(r)
        }
        // The stream ended by itself (a launch that shows only what was saved, or no watching): nothing is updating.
        if session === s { updating = false }
    }

    /// What `start` sets before it takes the session's first update: the Map is updating. For the offscreen films of a
    /// scan (`ScanFilm`), which hand the updates over themselves.
    func filmStarts() {
        updating = true
        if overview == nil { phase = .scanning }
    }

    /// Decoding the saved folders, and the saved Map's tree, happen off the main thread; the main thread only
    /// assigns.
    static func received(_ stream: AsyncStream<OverviewUpdate>, home: String, first: FirstUpdate? = nil) -> AsyncStream<Received> {
        AsyncStream<Received>(bufferingPolicy: .unbounded) { cont in
            let t = Task.detached(priority: .userInitiated) {
                var n = 0
                for await u in stream {
                    var r = Received(u)
                    if case .saved(let o, _, _) = u { r.tree = MapAdapter.tree(overview: o, folders: r.folders, facts: MapFacts()) }
                    if n == 0 { first?.set(r) }
                    n += 1
                    cont.yield(r)
                }
                cont.finish()
            }
            cont.onTermination = { _ in t.cancel() }
        }
    }

    /// Stops the session and its file-system event stream.
    public func stop() { session?.cancel(); session = nil; early = nil; updating = false }

    /// The first update of an early session, handed to the main thread without waiting for its run loop.
    final class FirstUpdate: @unchecked Sendable {
        private let lock = NSLock()
        private let ready = DispatchSemaphore(value: 0)
        private var value: Received?
        /// Read and written on the main thread only.
        var consumed = false
        func set(_ r: Received) { lock.lock(); value = r; lock.unlock(); ready.signal() }
        func wait(_ timeout: Double) -> Received? {
            guard ready.wait(timeout: .now() + timeout) == .success else { return nil }
            lock.lock(); defer { lock.unlock() }
            return value
        }
    }

    struct Received: Sendable {
        var update: OverviewUpdate
        var folders: MapFolders?
        /// The saved Map's tree, made with the decoding. Nothing can go on it yet: Junk has not read the disk.
        var tree: MapNode?
        init(_ u: OverviewUpdate) {
            update = u
            switch u {
            case .saved(_, _, let d?), .ready(_, _, let d?): folders = MapFolders(decoding: d)
            default: folders = nil
            }
        }
    }

    func receive(_ r: Received) {
        revision += 1
        switch r.update {
        case .saved(let o, let at, _):
            LaunchMarks.mark("saved Overview and Map received")
            folders = r.folders
            scannedAt = at
            savedAt = at
            arrival = .instant
            phase = .ready(o)
            if let t = r.tree { onSavedTree?(t) }
        case .progress(let p):
            if overview == nil && !firstEverScan { firstEverScan = true; onFirstEverScan?() }
            arrival = progress == nil && overview == nil ? .biggestFirst : .reflow
            progress = p
        case .ready(let o, let source, _):
            // A fresh Overview without a summary keeps the folders it had, rather than losing the Map's depth.
            if let f = r.folders { folders = f }
            arrival = overview == nil && progress == nil ? .biggestFirst : .reflow
            _ = source
            scannedAt = services.now()
            savedAt = nil
            progress = nil
            updating = false
            phase = .ready(o)
            Self.returnFreedMemory()
        case .failed(let why):
            updating = false
            if overview == nil { phase = .failed(why) }
        }
    }

    /// A scan frees most of what it allocated, but the allocator keeps those pages dirty: about 18 MB of the app's
    /// footprint after a whole-volume scan, measured. This hands them back to the system.
    static func returnFreedMemory() {
        Task.detached(priority: .utility) { _ = malloc_zone_pressure_relief(nil, 0) }
    }

    public func scan() async {
        if services.session != nil { await start(forceFullScan: true); return }
        if isScanning { return }
        phase = .scanning
        let plain = services.overview, withFolders = services.overviewWithFolders
        let result = await Task.detached(priority: .userInitiated) { () -> Result<(Overview, MapFolders?), Error> in
            Result { try withFolders?() ?? (try plain(), nil) }
        }.value
        switch result {
        case .success(let (o, f)):
            folders = f
            scannedAt = services.now()
            phase = .ready(o)
        case .failure(let e): phase = .failed("\(e)")
        }
    }

    /// One bar for the whole volume: what was named, what was not, what other volumes use, and what is free.
    public struct BarPart: Identifiable, Equatable {
        public enum Kind: String { case named, remainder, otherVolumes, free }
        public var kind: Kind
        public var title: String
        public var bytes: Int64
        public var id: String { kind.rawValue }
    }

    public var barParts: [BarPart] {
        guard let o = overview else { return [] }
        let others = max(0, o.volume.containerUsed - o.used)
        return [
            BarPart(kind: .named, title: "Named by this scan", bytes: min(o.named, o.used)),
            BarPart(kind: .remainder, title: "Not named", bytes: o.remainder),
            BarPart(kind: .otherVolumes, title: "macOS and other volumes", bytes: others),
            BarPart(kind: .free, title: "Free", bytes: o.volume.available),
        ]
    }

    /// True when a part of the Full Disk Access band could not be read.
    public var fullDiskAccessWouldHelp: Bool {
        guard let band = overview?.bands.first(where: { $0.kind == .namedWithFullDiskAccess }) else { return false }
        return band.parts.contains { $0.bytes == nil }
    }

    public func openFullDiskAccessSettings() {
        services.openSettings(Services.fullDiskAccessURL)
    }
}
