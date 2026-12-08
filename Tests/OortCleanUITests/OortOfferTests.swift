// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The Overview's line offering oort (SPEC section 7): it shows when the person's own files are the largest part of
// the disk and little can be cleaned, and not otherwise.

import Foundation
import OortCleanCore
@testable import OortCleanUI
import Testing

@Suite struct OortOfferLineTests {
    /// A tree as the adapter builds it: the root ("Whole disk") carries the system kind itself.
    func tree(own: Int64, apps: Int64, developer: Int64, system: Int64, hidden: Int64) -> MapNode {
        let groups = [
            MapNode(id: 1, name: "Your files", bytes: own, kind: .yourFiles),
            MapNode(id: 2, name: "Apps", bytes: apps, kind: .apps),
            MapNode(id: 3, name: "Developer", bytes: developer, kind: .developer),
            MapNode(id: 4, name: "System", bytes: system, kind: .system),
            MapNode(id: 5, name: UnaddedSpace.needsAccess, bytes: hidden, kind: .notVisible),
        ].filter { $0.bytes > 0 }
        return MapNode(id: MapAdapter.rootID, name: "Whole disk", bytes: groups.reduce(0) { $0 + $1.bytes }, kind: .system,
                       children: groups)
    }

    func line(_ t: MapNode, canGo: Int64 = 0) -> Int64? { OortOffer.ownFilesLine(in: t, canGo: canGo, used: t.bytes) }

    @Test func theLineShowsWhenOwnFilesAreTheLargestPart() {
        let t = tree(own: 300, apps: 40, developer: 10, system: 20, hidden: 60)
        #expect(line(t) == 300)
    }

    @Test func theLineStaysHiddenWhenAnotherPartIsLarger() {
        #expect(line(tree(own: 100, apps: 40, developer: 230, system: 20, hidden: 60)) == nil)
        #expect(line(tree(own: 100, apps: 40, developer: 10, system: 20, hidden: 160)) == nil)
        #expect(line(tree(own: 0, apps: 40, developer: 10, system: 20, hidden: 60)) == nil)
    }

    /// The cleaner helps first: with own files the largest part, the line shows only while what can go is under
    /// `littleJunkShare` of the used space.
    @Test func theLineStaysHiddenWhileMuchCanGo() {
        let t = tree(own: 600, apps: 100, developer: 100, system: 100, hidden: 100)  // 1000 used
        #expect(OortOffer.littleJunkShare == 0.05)
        #expect(line(t, canGo: 49) == 600)
        #expect(line(t, canGo: 50) == nil)
        #expect(line(t, canGo: 300) == nil)
        #expect(OortOffer.ownFilesLine(in: t, canGo: 0, used: 0) == nil)
    }
}

/// The same line with the real scanner, Overview builder and Map adapter, on a home inside a temporary folder.
@MainActor @Suite struct OortOfferLineRealEngineTests {
    /// Reads a temporary home as the app does and builds the app's models around it. `used` is what the volume says
    /// it holds; anything above the scanned files is the part no app can see.
    func app(_ t: TempHome, used: Int64, offer: Bool = true, readJunk: Bool = true) async throws -> AppModel {
        let scan = Scanner().scan(t.root)
        let total: Int64 = 1_000_000_000
        let volume = VolumeFacts(mountPoint: t.root, fileSystem: "apfs", device: 1, totalCapacity: total,
                                 available: total - used, availableForImportantUsage: nil,
                                 availableForOpportunisticUsage: nil, volumeUsed: used)
        let snaps = SnapshotList.read(mountPoint: t.root, runner: NoSnapshots(), home: t.home)
        let o = OverviewBuilder.build(volume: volume, snapshots: snaps, scan: scan, home: t.home)
        let folders = scan.index.map { MapFolders.read(index: $0, home: t.home, holdingFolder: nil) }
        var s = try services(t)
        // Past the first-launch choice, as on every launch after the first.
        s.access = .memory(AccessRecord(choice: .folders))
        let m = AppModel(overview: OverviewModel(services: s, overview: o, folders: folders), junk: JunkModel(services: s))
        m.files.offerEnabled = offer
        if readJunk { await m.junk.scan() }
        await m.refreshMap()
        return m
    }

    @Test func ownFilesThatFillTheDiskShowTheLine() async throws {
        let t = TempHome()
        t.write("Movies/Trip.mov", bytes: 12_000_000)
        t.write("Documents/Thesis.pdf", bytes: 6_000_000)
        t.write("Library/Caches/com.example.browser/cache.db", bytes: 300_000)
        let m = try await app(t, used: 20_000_000)
        let own = try #require(m.ownFilesOffer)
        #expect(own >= 18_000_000)
        #expect(m.junk.total < 1_000_000)
        #expect(own == DiskBand.from(m.map.tree).first { $0.kind == .yourFiles }?.bytes)
        // A clean in progress, or the Settings switch off, hides it.
        m.junk.askToClean()
        #expect(m.junk.step != .none)
        #expect(m.ownFilesOffer == nil)
        m.junk.cancel()
        #expect(m.ownFilesOffer != nil)
        m.files.offerEnabled = false
        #expect(m.ownFilesOffer == nil)
    }

    /// Own files are the largest part, but a lot can go: the cleaner helps first, so no line.
    @Test func ownFilesWithMuchJunkShowNoLine() async throws {
        let t = TempHome()
        t.write("Movies/Trip.mov", bytes: 12_000_000)
        t.write("Documents/Thesis.pdf", bytes: 6_000_000)
        t.write("Library/Caches/com.example.browser/cache.db", bytes: 3_000_000)
        let m = try await app(t, used: 22_000_000)
        let used = try #require(m.overview.overview?.used)
        #expect(DiskBand.from(m.map.tree).max { $0.bytes < $1.bytes }?.kind == .yourFiles)
        #expect(Double(m.junk.total) >= Double(used) * OortOffer.littleJunkShare)
        #expect(m.ownFilesOffer == nil)
    }

    /// While the Junk read is not finished, the line waits.
    @Test func noLineBeforeTheJunkReadIsDone() async throws {
        let t = TempHome()
        t.write("Movies/Trip.mov", bytes: 12_000_000)
        t.write("Documents/Thesis.pdf", bytes: 6_000_000)
        let m = try await app(t, used: 20_000_000, readJunk: false)
        #expect(m.junk.phase == .idle)
        #expect(m.map.tree != nil)
        #expect(m.ownFilesOffer == nil)
        await m.junk.scan()
        #expect(m.ownFilesOffer != nil)
    }

    @Test func aDiskFilledByCachesAndAppsShowsNoLine() async throws {
        let t = TempHome()
        t.write("Documents/Letter.pdf", bytes: 2_000_000)
        t.write("Library/Caches/com.example.browser/cache.db", bytes: 9_000_000)
        t.write("Library/Application Support/com.example.editor/data.bin", bytes: 6_000_000)
        let m = try await app(t, used: 18_000_000)
        #expect(m.map.tree != nil)
        #expect(m.ownFilesOffer == nil)
    }
}
