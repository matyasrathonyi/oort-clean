// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import CoreGraphics
import Foundation
import OortCleanCore
@testable import OortCleanUI
import Testing

/// The saved Map at launch, a first scan arriving, the freeing motion, and what can go staying visible.
@MainActor @Suite struct InstantMapTests {
    let bounds = CGRect(x: 0, y: 0, width: 880, height: 420)

    // MARK: the Map's folders, saved and read back

    func folders() throws -> MapFolders {
        let t = TempHome()
        t.write("Projects/site/a.bin", bytes: 4_000_000)
        t.write("Projects/site/node_modules/b.bin", bytes: 2_000_000)
        t.write("Library/Caches/com.example.a/c.bin", bytes: 3_000_000)
        t.write("Library/Developer/Xcode/DerivedData/x/d.bin", bytes: 5_000_000)
        let idx = try #require(Scanner().scan(t.root).index)
        return MapFolders.read(index: idx, home: t.home, holdingFolder: nil)
    }

    @Test func savedFoldersReadBackToTheSameMap() throws {
        let f = try folders()
        let back = try #require(MapFolders(decoding: f.encoded()))
        #expect(back.count == f.count)
        #expect(back.folders.map(\.path) == f.folders.map(\.path))
        #expect(back.folders.map(\.bytes) == f.folders.map(\.bytes))
        let o = OverviewForTests.make()
        #expect(MapAdapter.tree(overview: o, folders: back, facts: MapFacts()) == MapAdapter.tree(overview: o, folders: f, facts: MapFacts()))
    }

    @Test func damagedSavedFoldersAreIgnored() throws {
        let d = try folders().encoded()
        #expect(MapFolders(decoding: d.dropLast()) == nil)
        var other = d; other[4] = 99 // another format version
        #expect(MapFolders(decoding: other) == nil)
        #expect(MapFolders(decoding: Data()) == nil)
    }

    // MARK: arriving

    @Test func theSavedMapIsDrawnAtOnceWithNoMotion() {
        let a = MapAnimator()
        a.apply(MapLayoutEngine.layout(root: MapSamples.mac(), focus: MapAdapter.rootID, bounds: bounds), snap: true)
        #expect(!a.isMoving)
        #expect(a.blocks.allSatisfy { $0.opacity == ($0.block.level == 0 ? 0 : 1) })
    }

    @Test func aFirstScanArrivesBiggestFirstAndRestsSoon() {
        let a = MapAnimator()
        let tree = MapSamples.mac()
        a.apply(MapLayoutEngine.layout(root: tree, focus: tree.id, bounds: bounds), arrival: .biggestFirst)
        let tops = a.blocks.filter { $0.block.level == 1 }.sorted { $0.block.bytes > $1.block.bytes }
        #expect(tops.count > 2)
        for (x, y) in zip(tops, tops.dropFirst()) { #expect(x.delay <= y.delay) }
        #expect(tops.first!.delay == 0)
        // The last to start is within half a point of rest 300 ms after its turn.
        for _ in 0..<(36 + Int(MapAnimator.arrivalMax * 120) + 1) { a.step(1.0 / 120) }
        for lb in a.blocks { for sp in [lb.x, lb.y, lb.w, lb.h] { #expect(abs(sp.value - sp.target) <= 0.5) } }
    }

    @Test func theFirstScanTreeHasTheIdsOfTheFullOne() throws {
        let volume = VolumeFacts(mountPoint: "/", fileSystem: "apfs", device: 1, totalCapacity: 1 << 40, available: 1 << 39,
                                 availableForImportantUsage: nil, availableForOpportunisticUsage: nil, volumeUsed: 1 << 30)
        let parts = [OverviewPart(path: "/Users/me/Projects", bytes: 9_000, dealtWith: "", partlyRefused: false),
                     OverviewPart(path: "/Applications", bytes: 5_000, dealtWith: "", partlyRefused: false),
                     OverviewPart(path: "/Users/me/Library/Developer", bytes: 4_000, dealtWith: "", partlyRefused: false)]
        let p = OverviewProgress(seconds: 0.1, entries: 10, namedSoFar: 18_000, parts: parts, volume: volume)
        let t = MapAdapter.tree(progress: p, home: "/Users/me")
        #expect(t.find(mapID("group:\(MapKind.yourFiles)")) != nil)
        #expect(t.find(mapID("group:\(MapKind.apps)")) != nil)
        #expect(t.find(mapID("group:\(MapKind.developer)"))?.node.children.first?.id == mapID("/Users/me/Library/Developer"))
        #expect(t.find(mapID("/Users/me/Projects"))?.node.kind == .yourFiles)
    }

    // MARK: freeing

    @Test func freeingEmptiesTheHeldBlockInPlaceThenTheRestCloses() {
        let a = MapAnimator()
        a.freeingExit = .emptyThenClose
        let held = MapSamples.mac(cleaned: true), freed = MapSamples.mac(cleaned: true, freed: true)
        let first = MapLayoutEngine.layout(root: held, focus: held.id, bounds: bounds)
        a.apply(first, snap: true)
        let room = try! #require(a.blocks.first { $0.block.kind == .held }?.rect)
        a.apply(MapLayoutEngine.layout(root: freed, focus: freed.id, bounds: bounds, previousOrder: first.order))
        let staying = a.blocks.filter { !$0.leaving }.map(\.rect)
        // For the hold, the held block keeps its room and fades; nothing else moves.
        var ms = 0.0
        while ms < Double(MapAnimator.emptyHold) * 1000 - 10 { a.step(1.0 / 120); ms += 1000.0 / 120 }
        let h = try! #require(a.blocks.first { $0.block.kind == .held })
        #expect(h.rect == room && h.opacity < 0.2)
        #expect(a.blocks.filter { !$0.leaving }.map(\.rect) == staying)
        // Then the usual 300 ms: every block within half a point of rest.
        for _ in 0..<36 { a.step(1.0 / 120) }
        for lb in a.blocks where !lb.leaving { for sp in [lb.x, lb.y, lb.w, lb.h] { #expect(abs(sp.value - sp.target) <= 0.5) } }
        while a.step(1.0 / 120) {}
        #expect(!a.blocks.contains { $0.block.kind == .held })
    }

    // MARK: what can go, at any scale

    @Test func whatCanGoTooSmallToDrawCarriesTheMarkWithTheTrueFigure() {
        let gb: Int64 = 1_000_000_000
        let tiny = MapNode(id: 9, name: "Rebuilds by itself", bytes: 1_240_000_000, kind: .canGo)
        let caches = MapNode(id: 8, name: "Caches", bytes: 30 * gb, kind: .system, children: [
            MapNode(id: 7, name: "Big", bytes: 30 * gb - 1_240_000_000, kind: .system), tiny])
        let sys = MapNode(id: 6, name: "macOS and system", bytes: 60 * gb, kind: .system, children: [
            caches, MapNode(id: 5, name: "Other", bytes: 30 * gb, kind: .system)])
        let root = MapNode(id: MapAdapter.rootID, name: "Whole disk", bytes: 2_000 * gb, kind: .system, children: [
            sys, MapNode(id: 4, name: "Your files", bytes: 1_940 * gb, kind: .yourFiles)])
        let l = MapLayoutEngine.layout(root: root, focus: root.id, bounds: bounds)
        let orange = l.blocks.contains { $0.kind == .canGo }
        let marked = l.blocks.filter { $0.mark > 0 }
        #expect(orange || !marked.isEmpty, "what can go is always visible")
        if !orange { #expect(marked.map(\.mark) == [1_240_000_000]) }
        // When the orange block itself is drawn, nothing carries a mark for it.
        let zoomed = MapLayoutEngine.layout(root: root, focus: 8, bounds: bounds)
        #expect(zoomed.blocks.contains { $0.kind == .canGo })
        #expect(!zoomed.blocks.contains { $0.mark > 0 })
    }

    // MARK: labels

    @Test func aLabelShowsOnlyOnABlockNearItsSizeAtRest() {
        let layers = MapLayers()
        let a = MapAnimator()
        let tree = MapSamples.mac()
        a.apply(MapLayoutEngine.layout(root: tree, focus: tree.id, bounds: bounds), snap: true)
        a.apply(MapLayoutEngine.layout(root: tree, focus: MapSamples.groupID(.developer), bounds: bounds, previousOrder: a.layout!.order))
        a.step(1.0 / 120)
        // Mid-zoom the children growing out of the pressed block are far from their size, so their labels wait.
        let growing = a.blocks.filter { !$0.leaving && $0.block.level >= 2 }
        #expect(!growing.isEmpty)
        #expect(growing.allSatisfy { layers.settled($0) == 0 })
        while a.step(1.0 / 120) {}
        #expect(a.blocks.allSatisfy { layers.settled($0) == 1 })
    }

    // MARK: the pane

    @Test func aCleanIsAStateOfThePaneAndNeverPlannedFromTheSavedMap() throws {
        let t = TempHome()
        t.write("Library/Caches/com.example.a/c.bin", bytes: 3_000_000)
        let s = try services(t)
        let junk = JunkModel(services: s)
        // Only the saved Overview is known: there is no plan to clean until Junk has read the disk itself.
        junk.askToClean()
        #expect(junk.step == .none)
        #expect(CleanPaneState(junk.step) == .none)
        #expect(CleanPaneState(.cleaning) == .result(.cleaning))
        #expect(MapSection.mapHeight(.none) > MapSection.mapHeight(.result(.cleaning)))
    }

    @Test func savedThenFreshMarksTheMapAndClearsTheMark() {
        let t = TempHome()
        let m = OverviewModel(services: try! services(t))
        let o = OverviewForTests.make()
        let at = Date(timeIntervalSince1970: 1_000_000)
        m.receive(.init(.saved(o, scannedAt: at, summary: nil)))
        #expect(m.savedAt == at && m.arrival == .instant && m.overview != nil && m.scannedAt == at)
        m.receive(.init(.ready(o, .replay, summary: nil)))
        #expect(m.savedAt == nil && m.arrival == .reflow && !m.isScanning)
    }
}

enum OverviewForTests {
    static func make() -> Overview {
        let t = TempHome()
        t.write("Documents/a.bin", bytes: 1_000_000)
        let volume = VolumeFacts(mountPoint: t.root, fileSystem: "apfs", device: 1, totalCapacity: 100_000_000,
                                 available: 60_000_000, availableForImportantUsage: nil,
                                 availableForOpportunisticUsage: nil, volumeUsed: 30_000_000)
        return OverviewBuilder.build(volume: volume, snapshots: SnapshotList.read(mountPoint: t.root, runner: NoSnapshots(), home: t.home),
                                     scan: Scanner().scan(t.root), home: t.home)
    }
}
