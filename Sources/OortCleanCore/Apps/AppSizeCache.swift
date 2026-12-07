// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import CoreServices
import Darwin
import Foundation

/// The Apps tab's folder sizes from its last read, kept so the next read walks only what changed. A size is used
/// again only when all of this holds, else the folder is walked as if never read:
/// - the file-system event history of the volume is the same one (`FileEvents.historyId`), it was replayed from the
///   moment of the last read to now without a lost event, and it names no folder at or inside the path, nor a folder
///   above it that it lost track below;
/// - the path is the same folder: same device and inode;
/// - the places not entered are the same (Full Disk Access, the skip list);
/// - the walk found no hard-linked file with a name outside the folder and no large file sharing blocks: a write
///   through a name outside the folder, or the removal of a copy outside it, changes such a folder's figure without
///   an event inside it. A hard link whose every name is inside is written through a name inside.
/// Files are never kept: their size is one `lstat`. The moment saved is taken before the walks start, so a change
/// made during a walk is replayed next time.
public final class AppSizeCache: @unchecked Sendable {
    struct Entry: Codable, Equatable {
        var allocated: Int64
        var device: Int32
        var inode: UInt64
    }

    struct Saved: Codable, Equatable {
        var version = 1
        var historyId: String
        var device: Int32
        /// The event id taken before the read that saved this: every change since then is in the history.
        var eventId: UInt64
        var avoid: [String]
        var entries: [String: Entry]
    }

    /// Its file in the app's support folder.
    public static let fileName = "apps-sizes.json"

    /// Where it is kept between launches. Nil: in memory only.
    public let file: String?
    let lock = NSLock()
    var saved: Saved?
    var loaded = false
    /// Test hooks: the history's id and the replay, instead of the real ones.
    var historyIdOf: @Sendable (Int32) -> String? = { FileEvents.historyId(device: $0) }
    var currentEventId: @Sendable () -> UInt64 = { UInt64(FSEventsGetCurrentEventId()) }
    var replay: @Sendable (_ roots: [String], _ since: UInt64, _ historyId: String, _ device: Int32) -> EventReplay = {
        FileEvents.replay(roots: $0, since: $1, historyId: $2, device: $3, timeout: 3)
    }

    /// What the last `sizes` call did, for the benchmark and the tests.
    public private(set) var lastKept = 0, lastWalked = 0, lastReason = ""

    public init(file: String? = nil) { self.file = file }

    /// The folder sizes still valid, or none. `roots`: the folders whose history to replay.
    func valid(roots: [String], device: Int32, avoid: [String]) -> (kept: [String: Entry], historyId: String?, eventId: UInt64) {
        let now = currentEventId()
        guard let hid = historyIdOf(device) else { lastReason = "no event history"; return ([:], nil, now) }
        lock.lock(); defer { lock.unlock() }
        if !loaded, let file, let d = FileManager.default.contents(atPath: file) {
            saved = try? JSONDecoder().decode(Saved.self, from: d)
        }
        loaded = true
        guard let s = saved else { lastReason = "nothing kept"; return ([:], hid, now) }
        guard s.version == 1, s.historyId == hid, s.device == device, s.avoid == avoid, s.eventId > 0, s.eventId <= now else {
            lastReason = "kept for another history or other places"; return ([:], hid, now)
        }
        let r = replay(roots, s.eventId, hid, device)
        if r.mustRescan { lastReason = "history: " + r.reason; return ([:], hid, now) }
        // A folder that changed invalidates every kept path at or above it; a folder lost track of invalidates
        // every kept path above or below it.
        var gone = Set<String>()
        let keys = Set(s.entries.keys)
        for c in r.changed + r.recursive {
            var p = c
            while true {
                if keys.contains(p) { gone.insert(p) }
                if p == "/" || p.isEmpty { break }
                p = (p as NSString).deletingLastPathComponent
            }
        }
        if !r.recursive.isEmpty {
            let lost = Set(r.recursive)
            for k in keys where !gone.contains(k) {
                var p = (k as NSString).deletingLastPathComponent
                while true {
                    if lost.contains(p) { gone.insert(k); break }
                    if p == "/" || p.isEmpty { break }
                    p = (p as NSString).deletingLastPathComponent
                }
            }
        }
        var kept: [String: Entry] = [:]
        for (k, e) in s.entries where !gone.contains(k) { kept[k] = e }
        lastReason = "\(r.events) events, \(gone.count) changed"
        return (kept, hid, now)
    }

    /// Keeps this read's folder sizes, replacing what was kept, and writes them when kept in a file.
    func store(_ entries: [String: Entry], historyId: String?, device: Int32, eventId: UInt64, avoid: [String], kept: Int, walked: Int) {
        lock.lock(); defer { lock.unlock() }
        lastKept = kept; lastWalked = walked
        guard let historyId else { saved = nil; return }
        let s = Saved(historyId: historyId, device: device, eventId: eventId, avoid: avoid, entries: entries)
        saved = s
        guard let file else { return }
        try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: URL(fileURLWithPath: file), options: .atomic) }
    }

    /// Forgets everything kept, in memory and in the file.
    public func clear() {
        lock.lock(); defer { lock.unlock() }
        saved = nil; loaded = true
        if let file { unlink(file) }
    }
}
