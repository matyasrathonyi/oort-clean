// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation
import Testing
@testable import OortCleanCore

@Suite struct IndexAndUpdateTests {
    func makeTree(_ t: TempDir) -> String {
        let root = t.mkdirs("tree")
        for i in 0..<300 { t.write("tree/d\(i % 5)/e\(i % 3)/f\(i).bin", bytes: (i * 733) % 30_000) }
        link(root + "/d0/e0/f0.bin", root + "/d1/hard.bin")
        t.write("tree/big.bin", bytes: 1 << 20, byte: 9)
        clonefile(root + "/big.bin", root + "/d2/clone.bin", 0)
        return root
    }

    /// Every total and every folder's subtree size, in a form two scans can be compared by.
    func fingerprint(_ r: ScanResult) -> (ScanTotals, [String: Int64]) {
        let idx = r.index!
        var sizes: [String: Int64] = [:]
        for i in 0..<idx.count { sizes[idx.path(i)] = idx.totalAllocated[i] }
        return (r.totals, sizes)
    }

    @Test func savedIndexLoadsTheSameAndRejectsDamage() throws {
        let t = TempDir()
        let root = makeTree(t)
        let r = Scanner().scan(root)
        let store = IndexStore(directory: t.path + "/store")
        try store.save(r.state!, options: ScanOptions())
        let back = try #require(store.load(root: root, options: ScanOptions()))
        // Nothing changed, so an update with no changes gives the same result as the scan.
        let again = Scanner().update(back, changed: [])
        #expect(fingerprint(again).0 == r.totals)
        #expect(fingerprint(again).1 == fingerprint(r).1)
        // A saved state for other options is not used.
        var other = ScanOptions(); other.avoid = [root + "/d0"]
        #expect(store.load(root: root, options: other) == nil)
        // One flipped byte anywhere fails the checksum.
        let file = store.path(root: root, options: ScanOptions())
        var data = try Data(contentsOf: URL(fileURLWithPath: file))
        data[data.count - 7] ^= 0x40
        try data.write(to: URL(fileURLWithPath: file))
        #expect(store.load(root: root, options: ScanOptions()) == nil)
        // A different format version is ignored.
        var v = IndexStore.encode(r.state!)
        v[4] = 99
        #expect(IndexStore.decode(v) == nil)
        store.removeAll()
        #expect(store.load(root: root, options: ScanOptions()) == nil)
    }

    @Test func updateEqualsAFullScan() {
        let t = TempDir()
        let root = makeTree(t)
        let before = Scanner().scan(root)
        // Changes: new files, a removed file, a grown file, a removed folder, a new folder tree, a new hard link.
        t.write("tree/d0/e1/new.bin", bytes: 50_000)
        unlink(root + "/d3/e0/f3.bin")
        t.write("tree/d4/e2/f14.bin", bytes: 90_000)
        try? FileManager.default.removeItem(atPath: root + "/d2/e1")
        t.write("tree/d1/fresh/a/b/c.bin", bytes: 12_345)
        link(root + "/d0/e0/f15.bin", root + "/d4/hard2.bin")
        let changed = [root + "/d0/e1", root + "/d3/e0", root + "/d4/e2", root + "/d2", root + "/d1", root + "/d4", root + "/d0/e0"]
        let updated = Scanner().update(before.state!, changed: changed)
        let full = Scanner().scan(root)
        #expect(fingerprint(updated).0 == full.totals)
        #expect(fingerprint(updated).1 == fingerprint(full).1)
        // A recursive rescan of one folder gives the same too.
        let rec = Scanner().update(before.state!, changed: [root + "/d0/e1", root + "/d3/e0", root + "/d4/e2", root + "/d4", root + "/d0/e0"],
                                   recursive: [root + "/d1", root + "/d2"])
        #expect(fingerprint(rec).0 == full.totals)
    }

    @Test func updateNeverReadsInsideAnAvoidedFolder() {
        let t = TempDir()
        let home = t.mkdirs("h")
        t.write("h/Documents/a.bin", bytes: 10_000)
        t.write("h/Notes/b.bin", bytes: 10_000)
        var o = ScanOptions()
        o.avoid = ProtectedPlaces.toAvoid(home: home, fullDiskAccess: false)
        let first = Scanner(options: o).scan(home)
        t.write("h/Documents/inner/c.bin", bytes: 10_000)
        let r = Scanner(options: o).update(first.state!, changed: [home + "/Documents", home + "/Documents/inner"])
        #expect(r.totals.files == 1)
        #expect(r.totals.avoidedFolders == 1)
        let idx = r.index!
        #expect(idx.id(of: home + "/Documents/inner", children: idx.childLists()) == nil)
    }

    @Test func eventReplayFindsTheChanges() throws {
        let t = TempDir()
        let root = makeTree(t)
        let first = Scanner().scan(root)
        let state = try #require(first.state)
        #expect(state.eventId > 0 && state.historyId != nil)
        t.write("tree/d2/e2/later.bin", bytes: 70_000)
        unlink(root + "/d1/e1/f1.bin")
        let full = Scanner().scan(root)
        // Events reach the history a moment after the change. Replay until they are there, at most 10 s.
        var ok = false
        let deadline = monotonicSeconds() + 10
        while !ok && monotonicSeconds() < deadline {
            let r = FileEvents.replay(root: root, since: state.eventId, historyId: state.historyId, device: state.device)
            #expect(!r.mustRescan)
            let u = Scanner().update(state, changed: r.changed, recursive: r.recursive)
            ok = u.totals == full.totals
        }
        #expect(ok)
        // A replay against another history id asks for a full scan.
        #expect(FileEvents.replay(root: root, since: state.eventId, historyId: "other", device: state.device).mustRescan)
    }

    @Test func eventPathsOnTheDataVolumeMapUnderTheRoot() {
        #expect(FileEvents.inScan("/Users/me/x/", root: "/System/Volumes/Data") == "/System/Volumes/Data/Users/me/x")
        #expect(FileEvents.inScan("/System/Volumes/Data/Users/me", root: "/System/Volumes/Data") == "/System/Volumes/Data/Users/me")
        #expect(FileEvents.inScan("/", root: "/System/Volumes/Data") == "/System/Volumes/Data")
        #expect(FileEvents.inScan("/a/b", root: "/") == "/a/b")
    }

    @Test func progressReportsRunningSizesAndEndsAtTheTotal() {
        let t = TempDir()
        let root = makeTree(t)
        final class Box: @unchecked Sendable { let lock = NSLock(); var reports: [ScanProgress] = [] }
        let box = Box()
        var o = ScanOptions()
        o.watch = [root]
        o.progressInterval = 0
        o.onProgress = { p in box.lock.lock(); box.reports.append(p); box.lock.unlock() }
        let r = Scanner(options: o).scan(root)
        let last = try! #require(box.reports.last)
        #expect(last.finished)
        #expect(box.reports.count >= 2)
        // Hard links and clones are added at the end, so the running figure never passes the total.
        #expect(box.reports.allSatisfy { $0.allocatedSoFar <= r.totals.allocated })
        let kids = last.watched.first { $0.watchIndex == 0 }!.children
        let idx = r.index!
        let d3 = idx.id(of: root + "/d3", children: idx.childLists())!
        #expect(kids.first { $0.name == "d3" }?.allocated == idx.totalAllocated[d3])
    }

    @Test func sessionShowsTheSavedOverviewThenAFreshOne() async throws {
        let t = TempDir()
        let home = t.path + "/vol/Users/me"
        t.write("vol/Users/me/Notes/a.bin", bytes: 40_000)
        t.write("vol/Users/me/Documents/private.bin", bytes: 40_000)
        t.write("vol/Applications/X.app/x", bytes: 40_000)
        let volume = VolumeFacts(mountPoint: t.path + "/vol", fileSystem: "apfs", device: 1, totalCapacity: 1 << 30,
                                 available: 1 << 29, availableForImportantUsage: nil, availableForOpportunisticUsage: nil,
                                 volumeUsed: 1 << 20)
        let store = IndexStore(directory: t.path + "/store")
        func run() async -> [String] {
            let s = OverviewSession(home: home, store: store)
            s.watchChanges = false
            s.volumeOverride = volume
            var kinds: [String] = []
            for await u in s.updates() {
                switch u {
                case .saved: kinds.append("saved")
                case .progress: if kinds.last != "progress" { kinds.append("progress") }
                case .ready(let o, let src, _):
                    kinds.append("ready-\(src.rawValue)")
                    // The avoided folder is named and not read.
                    if !ProtectedPlaces.fullDiskAccessGranted() { #expect(!o.bands[0].parts.contains { $0.path.hasSuffix("/Documents") }) }
                case .failed(let e): kinds.append("failed \(e)")
                }
            }
            return kinds
        }
        #expect(await run() == ["progress", "ready-fullScan"])
        #expect(await run() == ["saved", "ready-replay"])
        let names = try FileManager.default.contentsOfDirectory(atPath: store.directory)
        let index = try #require(names.first { $0.hasSuffix(".ocindex") })
        #expect(names.contains { $0.hasSuffix(".json") })
        let mode = try FileManager.default.attributesOfItem(atPath: store.directory + "/" + index)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func sessionHandsBackTheSummaryOfItsOwnScanOnly() async throws {
        let t = TempDir()
        let home = t.path + "/vol/Users/me"
        t.write("vol/Users/me/Notes/a.bin", bytes: 40_000)
        let volume = VolumeFacts(mountPoint: t.path + "/vol", fileSystem: "apfs", device: 1, totalCapacity: 1 << 30,
                                 available: 1 << 29, availableForImportantUsage: nil, availableForOpportunisticUsage: nil,
                                 volumeUsed: 1 << 20)
        let store = IndexStore(directory: t.path + "/store")
        func run() async -> (saved: Data??, ready: Data?) {
            let s = OverviewSession(home: home, store: store)
            s.watchChanges = false
            s.volumeOverride = volume
            // The summary names the number of folders, so a test can tell it came from an index.
            s.summarize = { idx in Data("folders=\(idx.count)".utf8) }
            var saved: Data?? = nil, ready: Data?
            for await u in s.updates() {
                if case .saved(_, _, let d) = u { saved = .some(d) }
                if case .ready(_, _, let d) = u { ready = d }
            }
            return (saved, ready)
        }
        let first = await run()
        #expect(first.saved == nil)
        let made = try #require(first.ready)
        #expect(String(decoding: made, as: UTF8.self).hasPrefix("folders="))
        let second = await run()
        #expect(second.saved == .some(made))
        // A summary saved with another scan is not handed back with this Overview.
        let names = try FileManager.default.contentsOfDirectory(atPath: store.directory)
        let bin = try #require(names.first { $0.hasSuffix(".bin") })
        var stale = try Data(contentsOf: URL(fileURLWithPath: store.directory + "/" + bin))
        stale[0] ^= 0xFF
        try stale.write(to: URL(fileURLWithPath: store.directory + "/" + bin))
        let s = OverviewSession(home: home, store: store)
        s.watchChanges = false
        s.volumeOverride = volume
        s.summarize = { _ in nil }
        for await u in s.updates() {
            if case .saved(_, _, let d) = u { #expect(d == nil) }
        }
    }

    @Test func keptPrivateSizesAreReadAgainWhenASharingFileGoes() throws {
        let t = TempDir()
        let mb = 1 << 20
        let a = t.write("v/a/disk.img", bytes: 32 * mb, byte: 7)
        t.mkdirs("v/b"); t.mkdirs("v/c")
        // Two families of partial copies. With two, a stale private size changes the total (with one family the
        // shared part hides it).
        func partialCopy(_ from: String, _ to: String) throws {
            #expect(clonefile(from, to, 0) == 0)
            let fh = try #require(FileHandle(forWritingAtPath: to))
            try fh.seek(toOffset: UInt64(4 * mb)); fh.write(Data(repeating: 9, count: mb)); try fh.synchronize(); try fh.close()
        }
        let b = t.path + "/v/b/disk.img"
        try partialCopy(a, b)
        let x = t.write("v/c/x.img", bytes: 32 * mb, byte: 5)
        try partialCopy(x, t.path + "/v/c/y.img")
        let root = t.path + "/v"
        let first = Scanner().scan(root)
        // Nothing changed: the kept sizes give the same totals.
        let again = Scanner().scan(root, prior: first.state)
        #expect(again.totals == first.totals)
        // The copy goes. The original now holds all its blocks alone, and its kept private size is stale.
        unlink(b)
        let fresh = Scanner().scan(root)
        #expect(fresh.totals.allocated > first.totals.allocated)  // the original's own blocks are now named
        #expect(Scanner().scan(root, prior: first.state).totals == fresh.totals)
        #expect(Scanner().update(first.state!, changed: [root + "/v/b", t.path + "/v/b"]).totals == fresh.totals)
        // Saved and loaded, the sizes are kept the same way.
        let store = IndexStore(directory: t.path + "/store")
        try store.save(first.state!, options: ScanOptions())
        let loaded = try #require(store.load(root: root, options: ScanOptions()))
        #expect(Scanner().scan(root, prior: loaded).totals == fresh.totals)
    }

    /// The app's session (the owner, 2026-12-07): it ends with its result and follows no change, so an idle app
    /// after a finished scan reads, sorts and writes nothing while other programs write files.
    @Test func aSessionEndsWithItsResultAndFollowsNoChange() async throws {
        let t = TempDir()
        let home = t.path + "/vol/Users/me"
        t.write("vol/Users/me/Notes/a.bin", bytes: 40_000)
        let volume = VolumeFacts(mountPoint: t.path + "/vol", fileSystem: "apfs", device: 1, totalCapacity: 1 << 30,
                                 available: 1 << 29, availableForImportantUsage: nil, availableForOpportunisticUsage: nil,
                                 volumeUsed: 1 << 20)
        let s = OverviewSession(home: home, store: IndexStore(directory: t.path + "/store"))
        s.volumeOverride = volume
        #expect(!s.watchChanges)
        // Cancelled only if the stream did not end by itself in 20 s.
        let timeout = Task { () -> Bool in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            if Task.isCancelled { return false }
            s.cancel(); return true
        }
        var ready = 0
        for await u in s.updates(forceFullScan: true) {
            if case .ready = u {
                ready += 1
                // Another program writes while the result is handed over.
                t.write("vol/Users/me/Notes/b.bin", bytes: 200_000)
            }
        }
        timeout.cancel()
        let timedOut = await timeout.value
        #expect(ready == 1 && !timedOut)
        // Nothing follows: more writes, and the saved index is not written again.
        let store = t.path + "/store"
        func stamps() -> [String: Date] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: store)) ?? []
            return Dictionary(uniqueKeysWithValues: names.map { n in
                (n, ((try? FileManager.default.attributesOfItem(atPath: store + "/" + n))?[.modificationDate] as? Date) ?? .distantPast)
            })
        }
        let before = stamps()
        #expect(!before.isEmpty)
        t.write("vol/Users/me/Notes/c.bin", bytes: 300_000)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        #expect(stamps() == before)
    }

    @Test func sessionSeesAChangeWhileItRuns() async throws {
        let t = TempDir()
        let home = t.path + "/vol/Users/me"
        t.write("vol/Users/me/Notes/a.bin", bytes: 40_000)
        let volume = VolumeFacts(mountPoint: t.path + "/vol", fileSystem: "apfs", device: 1, totalCapacity: 1 << 30,
                                 available: 1 << 29, availableForImportantUsage: nil, availableForOpportunisticUsage: nil,
                                 volumeUsed: 1 << 20)
        let s = OverviewSession(home: home, store: IndexStore(directory: t.path + "/store"))
        s.volumeOverride = volume
        s.watchChanges = true // the follow still works when asked for; the app never asks (2026-12-07)
        // Ends the test if no change arrives in 20 s.
        let timeout = Task { try await Task.sleep(nanoseconds: 20_000_000_000); s.cancel() }
        defer { timeout.cancel() }
        var before: Int64 = 0
        var after: Int64?
        for await u in s.updates() {
            guard case .ready(let o, let src, _) = u else { continue }
            if src == .fullScan {
                before = o.named
                t.write("vol/Users/me/Notes/b.bin", bytes: 200_000)
            } else if src == .liveChange, o.named > before {
                after = o.named
                s.cancel()
                break
            }
        }
        #expect(after != nil)
    }
}
