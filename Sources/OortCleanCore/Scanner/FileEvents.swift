// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import CoreServices
import Darwin
import Foundation

/// What changed under a scan root since a saved event id, from the file-system event history (FSEvents).
public struct EventReplay: Sendable {
    /// Folders whose own entries changed, in the scan's terms.
    public var changed: [String] = []
    /// Folders to walk again in full: the history says it lost track below them.
    public var recursive: [String] = []
    /// The history cannot be trusted (another volume, dropped events, wrapped ids, the root moved): scan again.
    public var mustRescan = false
    public var reason = ""
    public var events = 0
    public var seconds: Double = 0
}

public enum FileEvents {
    /// The id of this device's event history. It changes when the history is reset, and saved ids are then void.
    public static func historyId(device: Int32) -> String? {
        guard let u = FSEventsCopyUUIDForDevice(dev_t(device)) else { return nil }
        return CFUUIDCreateString(nil, u) as String
    }

    /// An event path in the scan's terms. A stream on the Data volume reports its folders by their firmlinked
    /// paths (`/Users/...`, `/private/var/...`), measured on macOS 27.2, so those are joined under the root.
    static func inScan(_ eventPath: String, root: String) -> String {
        var p = eventPath
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        if isSameOrUnder(p, root) { return p }
        if root == "/" { return p }
        return p == "/" ? root : root + p
    }

    /// Replays the history for `root` since `since` and waits for its end. Read-only.
    public static func replay(root: String, since: UInt64, historyId: String?, device: Int32, timeout: Double = 10) -> EventReplay {
        replay(root: root, streamPaths: [root], since: since, historyId: historyId, device: device, timeout: timeout)
    }

    /// The same for several folders at once, with event paths as the history gives them (`/` as the root).
    public static func replay(roots: [String], since: UInt64, historyId: String?, device: Int32, timeout: Double = 10) -> EventReplay {
        replay(root: "/", streamPaths: roots, since: since, historyId: historyId, device: device, timeout: timeout)
    }

    static func replay(root: String, streamPaths: [String], since: UInt64, historyId: String?, device: Int32, timeout: Double) -> EventReplay {
        let t0 = monotonicSeconds()
        var out = EventReplay()
        if since == 0 { out.mustRescan = true; out.reason = "no saved event id"; return out }
        if historyId == nil || historyId != Self.historyId(device: device) {
            out.mustRescan = true; out.reason = "the event history of this volume changed"; return out
        }
        let c = Collector(root: root)
        let done = DispatchSemaphore(value: 0)
        c.onHistoryDone = { done.signal() }
        guard let stream = c.makeStream(paths: streamPaths, since: since, latency: 0) else {
            out.mustRescan = true; out.reason = "could not open the event stream"; return out
        }
        let q = DispatchQueue(label: "oortclean.fsevents.replay", qos: .userInitiated)
        FSEventStreamSetDispatchQueue(stream, q)
        FSEventStreamStart(stream)
        let waited = done.wait(timeout: .now() + timeout)
        FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream)
        out = q.sync { c.result() }
        if waited == .timedOut { out.mustRescan = true; out.reason = "the event history did not end in \(Int(timeout)) s" }
        out.seconds = monotonicSeconds() - t0
        return out
    }

    /// Collects events into folder lists. Used on the stream's own queue only.
    final class Collector: @unchecked Sendable {
        let root: String
        var changed = Set<String>(), recursive = Set<String>()
        var mustRescan = false, reason = "", events = 0
        var onHistoryDone: (() -> Void)?
        var onBatch: (() -> Void)?

        init(root: String) { self.root = root }

        func makeStream(paths: [String], since: UInt64, latency: Double) -> FSEventStreamRef? {
            var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
            let cb: FSEventStreamCallback = { _, info, n, paths, flags, _ in
                let c = Unmanaged<Collector>.fromOpaque(info!).takeUnretainedValue()
                let arr = unsafeBitCast(paths, to: NSArray.self)
                var historyDone = false
                for i in 0..<n {
                    let f = flags[i]
                    if f & UInt32(kFSEventStreamEventFlagHistoryDone) != 0 { historyDone = true; continue }
                    c.add(arr[i] as? String ?? "/", f)
                }
                if historyDone { c.onHistoryDone?() } else { c.onBatch?() }
            }
            return FSEventStreamCreate(nil, cb, &ctx, paths as CFArray, since, latency,
                                       UInt32(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer))
        }

        func add(_ eventPath: String, _ f: UInt32) {
            events += 1
            let lost = UInt32(kFSEventStreamEventFlagUserDropped) | UInt32(kFSEventStreamEventFlagKernelDropped)
                | UInt32(kFSEventStreamEventFlagEventIdsWrapped) | UInt32(kFSEventStreamEventFlagRootChanged)
            if f & lost != 0 { mustRescan = true; reason = "the event history lost events (flags \(String(f, radix: 16)))"; return }
            let p = FileEvents.inScan(eventPath, root: root)
            guard isSameOrUnder(p, root) else { return }
            if f & UInt32(kFSEventStreamEventFlagMustScanSubDirs) != 0 {
                if p == root { mustRescan = true; reason = "the event history asks for a full scan" } else { recursive.insert(p) }
            } else {
                changed.insert(p)
            }
        }

        func result() -> EventReplay {
            EventReplay(changed: changed.sorted(), recursive: recursive.sorted(), mustRescan: mustRescan, reason: reason,
                        events: events, seconds: 0)
        }

        func take() -> EventReplay {
            defer { changed = []; recursive = []; mustRescan = false; reason = ""; events = 0 }
            return result()
        }
    }

    /// Watches a root while the app runs and hands over the folders that changed, at most once per `latency`
    /// seconds. Stops when released or on `stop()`. Runs in the app's own process: no helper, no daemon.
    public final class Watcher: @unchecked Sendable {
        private let q = DispatchQueue(label: "oortclean.fsevents.watch", qos: .utility)
        private var stream: FSEventStreamRef?
        private let collector: Collector

        public init?(root: String, since: UInt64, latency: Double = 1.0, handler: @escaping @Sendable (EventReplay) -> Void) {
            collector = Collector(root: root)
            let c = collector
            collector.onBatch = { [unowned c] in handler(c.take()) }
            collector.onHistoryDone = { [unowned c] in let r = c.take(); if r.events > 0 || r.mustRescan { handler(r) } }
            guard let s = collector.makeStream(paths: [root], since: since == 0 ? UInt64(kFSEventStreamEventIdSinceNow) : since,
                                               latency: latency) else { return nil }
            stream = s
            FSEventStreamSetDispatchQueue(s, q)
            FSEventStreamStart(s)
        }

        /// Do not call from the handler: it waits for the stream's queue.
        public func stop() {
            q.sync {
                guard let s = stream else { return }
                FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s)
                stream = nil
            }
        }

        deinit { stop() }
    }
}
