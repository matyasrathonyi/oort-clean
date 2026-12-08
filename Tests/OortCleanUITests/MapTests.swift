// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import CoreGraphics
import Foundation
import OortCleanCore
@testable import OortCleanUI
import Testing

@MainActor @Suite struct MapTests {

    // MARK: layout

    @Test func squarifyFillsTheRectInProportionWithoutOverlap() {
        let values: [Double] = [50, 20, 12, 8, 5, 3, 1, 1]
        let r = CGRect(x: 10, y: 20, width: 600, height: 300)
        let rects = MapLayoutEngine.squarify(values, in: r)
        let total = values.reduce(0, +)
        for (v, x) in zip(values, rects) {
            #expect(abs(Double(x.width * x.height) - v / total * Double(r.width * r.height)) < 0.5)
            #expect(r.insetBy(dx: -0.01, dy: -0.01).contains(x))
        }
        for i in rects.indices { for j in rects.indices where i < j {
            let o = rects[i].intersection(rects[j])
            #expect(o.isNull || o.width * o.height < 0.01)
        } }
    }

    @Test func childrenSitInsideTheirParentAndIdsAreUnique() {
        let tree = MapSamples.mac()
        let l = MapLayoutEngine.layout(root: tree, focus: tree.id, bounds: CGRect(x: 0, y: 0, width: 880, height: 420))
        let byID = Dictionary(l.blocks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        #expect(byID.count == l.blocks.count)
        #expect(Set(l.blocks.map(\.level)).isSuperset(of: [1, 2]), "at least two levels are drawn")
        for b in l.blocks where b.level >= 2 {
            let p = try! #require(byID[b.parent])
            #expect(p.rect.insetBy(dx: -0.5, dy: -0.5).contains(b.rect))
        }
    }

    @Test func orderStaysWhenSizesChangeALittle() {
        let tree = MapSamples.mac()
        let b = CGRect(x: 0, y: 0, width: 880, height: 420)
        let first = MapLayoutEngine.layout(root: tree, focus: tree.id, bounds: b)
        var grown = tree
        // The second group grows by 30 %: not enough to pass the first, so nothing changes places.
        grown.children[1].bytes = grown.children[1].bytes * 13 / 10
        let second = MapLayoutEngine.layout(root: grown, focus: tree.id, bounds: b, previousOrder: first.order)
        #expect(second.order[tree.id] == first.order[tree.id])
    }

    // MARK: motion

    @Test func aSecondPressContinuesFromWhereBlocksAreWithNoJump() {
        let tree = MapSamples.mac()
        let b = CGRect(x: 0, y: 0, width: 880, height: 420)
        let a = MapAnimator()
        a.apply(MapLayoutEngine.layout(root: tree, focus: tree.id, bounds: b), snap: true)
        a.apply(MapLayoutEngine.layout(root: tree, focus: MapSamples.groupID(.developer), bounds: b, previousOrder: a.layout!.order))
        for _ in 0..<5 { a.step(1.0 / 120) }
        let before = Dictionary(a.blocks.map { ($0.key, ($0.rect, $0.x.velocity)) }, uniquingKeysWith: { x, _ in x })
        a.apply(MapLayoutEngine.layout(root: tree, focus: tree.id, bounds: b, previousOrder: a.layout!.order))
        var kept = 0
        for lb in a.blocks {
            guard let (r, v) = before[lb.key] else { continue }
            kept += 1
            #expect(lb.rect == r, "a new target never moves a block by itself")
            #expect(lb.x.velocity == v, "and keeps its speed")
        }
        #expect(kept > 10)
    }

    @Test func everyTransitionRestsWithin300ms() {
        let tree = MapSamples.mac()
        let b = CGRect(x: 0, y: 0, width: 880, height: 420)
        for reduce in [false, true] {
            let a = MapAnimator()
            a.reduceMotion = reduce
            a.apply(MapLayoutEngine.layout(root: tree, focus: tree.id, bounds: b), snap: true)
            for (t, f) in [(tree, MapSamples.groupID(.yourFiles)), (tree, tree.id), (MapSamples.mac(cleaned: true), tree.id)] {
                a.apply(MapLayoutEngine.layout(root: t, focus: f, bounds: b, previousOrder: a.layout!.order))
                // 300 ms at 120 Hz. By then every block is within half a point of rest and its opacity within 1 %.
                for _ in 0..<36 { a.step(1.0 / 120) }
                var worst: CGFloat = 0, worstA: CGFloat = 0
                for lb in a.blocks {
                    for s in [lb.x, lb.y, lb.w, lb.h] { worst = max(worst, abs(s.value - s.target)) }
                    worstA = max(worstA, abs(lb.a.value - lb.a.target))
                }
                #expect(worst <= 0.5 && worstA <= 0.01, "reduce motion \(reduce): \(worst) pt, \(worstA) opacity")
                while a.step(1.0 / 120) {}
            }
        }
    }

    @Test func reduceMotionOnlyFades() {
        let tree = MapSamples.mac()
        let b = CGRect(x: 0, y: 0, width: 880, height: 420)
        let a = MapAnimator()
        a.reduceMotion = true
        a.apply(MapLayoutEngine.layout(root: tree, focus: tree.id, bounds: b), snap: true)
        a.apply(MapLayoutEngine.layout(root: tree, focus: MapSamples.groupID(.developer), bounds: b))
        let start = Dictionary(a.blocks.map { ($0.key, $0.rect) }, uniquingKeysWith: { x, _ in x })
        for _ in 0..<12 {
            a.step(1.0 / 120)
            for lb in a.blocks { #expect(lb.rect == start[lb.key], "no block moves or resizes") }
        }
    }

    @Test func aCleanFoldsIntoTheHeldBlockAndAPutBackUnfoldsFromIt() {
        let b = CGRect(x: 0, y: 0, width: 880, height: 420)
        let a = MapAnimator()
        let tree = MapSamples.mac()
        a.apply(MapLayoutEngine.layout(root: tree, focus: tree.id, bounds: b), snap: true)
        #expect(a.blocks.contains { $0.block.kind == .canGo })
        let cleaned = MapLayoutEngine.layout(root: MapSamples.mac(cleaned: true), focus: tree.id, bounds: b, previousOrder: a.layout!.order)
        let held = try! #require(cleaned.blocks.first { $0.kind == .held }?.rect)
        a.apply(cleaned)
        for lb in a.blocks where lb.block.kind == .canGo {
            // Each orange block heads into the held block, and fades as it arrives.
            let to = CGRect(x: lb.x.target, y: lb.y.target, width: lb.w.target, height: lb.h.target)
            #expect(lb.leaving && lb.a.target == 0 && held.contains(to))
        }
        while a.step(1.0 / 120) {}
        #expect(!a.blocks.contains { $0.block.kind == .canGo })
        let heldNow = try! #require(a.blocks.first { $0.block.kind == .held }?.rect)
        // Put back: the same path the other way. Every orange block starts inside the held block.
        a.apply(MapLayoutEngine.layout(root: tree, focus: tree.id, bounds: b, previousOrder: a.layout!.order))
        let back = a.blocks.filter { $0.block.kind == .canGo && !$0.leaving }
        #expect(!back.isEmpty)
        for lb in back { #expect(heldNow.contains(lb.rect) && lb.opacity == 0) }
    }

    // MARK: the adapter

    @Test func theAdapterGroupsFoldersAndPlacesWhatCanGoAndWhatIsHeld() throws {
        let t = TempHome()
        t.write("Projects/site/a.bin", bytes: 4_000_000)
        t.write("Projects/site/b.bin", bytes: 2_000_000)
        t.write(".npm/cache.bin", bytes: 3_000_000)
        let cache = t.write("Library/Caches/com.example.a/c.bin", bytes: 1_500_000)
        t.write("Library/Caches/com.example.b/c.bin", bytes: 1_000_000)
        let scan = Scanner().scan(t.root)
        let index = try #require(scan.index)
        let volume = VolumeFacts(mountPoint: t.root, fileSystem: "apfs", device: 1, totalCapacity: 100_000_000,
                                 available: 60_000_000, availableForImportantUsage: nil,
                                 availableForOpportunisticUsage: nil, volumeUsed: 30_000_000)
        let o = OverviewBuilder.build(volume: volume, snapshots: SnapshotList.read(mountPoint: t.root, runner: NoSnapshots(), home: t.home),
                                      scan: scan, home: t.home)
        let folders = MapFolders.read(index: index, home: t.home, holdingFolder: nil)
        let cacheFolder = (cache as NSString).deletingLastPathComponent

        let plain = MapAdapter.tree(overview: o, folders: folders, facts: MapFacts())
        let kinds = Set(plain.children.map(\.kind))
        #expect(kinds.isSuperset(of: [.yourFiles, .developer, .system]))
        // Nothing here needs Full Disk Access: what the scan could not name is a part of "macOS and system", not a
        // hatched block of its own (the owner, 2026-12-07).
        #expect(!o.remainderNeedsFullDiskAccess && o.remainder > 0)
        #expect(plain.bytes(of: .notVisible) == 0)
        let system = try #require(plain.children.first { $0.kind == .system })
        let folded = try #require(system.children.first { $0.id == MapAdapter.remainderID })
        #expect(folded.bytes == o.remainder && folded.kind == .system && folded.name == UnaddedSpace.onlyMacOS)
        #expect(plain.bytes == plain.children.reduce(0) { $0 + $1.bytes })
        // The parts add up to the used space: the volume's, and macOS's other volumes as "macOS itself".
        #expect(plain.bytes == o.used + max(0, o.volume.containerUsed - o.used))
        for g in plain.children where !g.children.isEmpty { #expect(g.bytes == g.children.reduce(0) { $0 + $1.bytes }) }

        let size = index.totalAllocated[try #require(index.id(of: cacheFolder, children: index.childLists()))]
        let blue = MapAdapter.tree(overview: o, folders: folders, facts: MapFacts(canGo: [cacheFolder: size]))
        #expect(blue.bytes(of: .canGo) == size)
        #expect(blue.bytes == plain.bytes, "marking what can go moves no bytes")

        // After a clean: the item is gone from its place and held.
        let held = MapAdapter.tree(overview: o, folders: folders, facts: MapFacts(gone: [cacheFolder: size], held: size))
        #expect(held.bytes(of: .canGo) == 0)
        #expect(held.bytes(of: .held) == size)
        #expect(held.bytes == plain.bytes, "a clean moves bytes into the held block; the volume has not gained yet")

        // A folder that went takes the folders kept inside it along: nothing of it stays on the Map.
        let projects = t.home + "/Projects"
        let projectBytes = index.totalAllocated[try #require(index.id(of: projects, children: index.childLists()))]
        let movedProjects = MapAdapter.tree(overview: o, folders: folders, facts: MapFacts(gone: [projects: projectBytes], held: projectBytes))
        #expect(movedProjects.find(mapID(projects)) == nil || movedProjects.find(mapID(projects))!.node.bytes == 0)
        #expect(movedProjects.find(mapID(projects + "/site")).map { $0.node.bytes } ?? 0 == 0)
        #expect(movedProjects.bytes == plain.bytes)

        // After freeing: gone, and nothing held.
        let freed = MapAdapter.tree(overview: o, folders: folders, facts: MapFacts(gone: [cacheFolder: size]))
        #expect(freed.bytes == plain.bytes - size)
        // Ids are stable: the same folder has the same id in every tree.
        #expect(Set(plain.children.map(\.id)).isSubset(of: Set(held.children.map(\.id))))
        // A whole-volume scan sees the home folder under the volume's mount point; Junk names the plain path. The
        // adapter matches both: here the scan root plays the mount point and the home folder is named without it.
        let plainHome = "/" + (t.home as NSString).lastPathComponent
        let prefixed = MapFolders.read(index: index, home: plainHome, holdingFolder: nil)
        let plainCache = plainHome + "/Library/Caches/com.example.a"
        let viaPrefix = MapAdapter.tree(overview: o, folders: prefixed, facts: MapFacts(canGo: [plainCache: size]))
        #expect(viaPrefix.bytes(of: .canGo) == size)
        // Names from the disk reach the tree only as names.
        #expect(MapAdapter.labels.contains("Smaller items"))
    }

    // MARK: corners

    /// Corners are continuous everywhere except pills and circles (the owner, 2026-12-04). Fails on a circular
    /// rounded rectangle, a layer with a corner radius and no continuous curve, or a Core Graphics rounded rect
    /// (use `blockPath`). A line marked `corner-lint: allowed` is a named exception (a pill or a circle). A table or
    /// outline view draws its own selection (a row view with continuous corners) and its own header:
    /// the system's are square bands.
    @Test func cornersAreContinuous() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var problems: [String] = []
        for dir in ["Sources/OortCleanUI", "Sources/OortCleanDev", "Sources/oortclean-shots", "App"] {
            let e = FileManager.default.enumerator(atPath: root.appendingPathComponent(dir).path)
            while let f = e?.nextObject() as? String {
                guard f.hasSuffix(".swift") else { continue }
                let path = root.appendingPathComponent(dir).appendingPathComponent(f).path
                let text = try String(contentsOfFile: path, encoding: .utf8)
                for (n, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                    let l = String(line)
                    if l.trimmingCharacters(in: .whitespaces).hasPrefix("//") || l.contains("corner-lint: allowed") { continue }
                    let at = "\(dir)/\(f):\(n + 1)"
                    if l.contains("RoundedRectangle(") && !l.contains(".continuous") { problems.append(at + " RoundedRectangle without .continuous") }
                    if l.contains(".circular") { problems.append(at + " circular corner") }
                    if l.contains("addRoundedRect(") || l.contains("CGPath(roundedRect:") || l.contains("NSBezierPath(roundedRect:") {
                        problems.append(at + " Core Graphics rounded rect: use blockPath or addBlock")
                    }
                    if l.contains(".cornerRadius =") && !text.contains("cornerCurve = .continuous") {
                        problems.append(at + " layer corner radius in a file that sets no continuous curve")
                    }
                    if (l.contains("NSTableView()") || l.contains("NSOutlineView()") || l.contains(": NSTableView {"))
                        && !text.contains("rowViewForRow") {
                        problems.append(at + " a table with the system's square selection: give it a row view that draws its own")
                    }
                    if l.contains("NSTableHeaderView()") { problems.append(at + " the system's square header bar: draw the titles only") }
                    if l.contains(".selectionHighlightStyle = .regular") || l.contains("List(selection:") || l.contains("Table(") && l.contains("selection:") {
                        problems.append(at + " the system's square selection")
                    }
                }
            }
        }
        #expect(problems.isEmpty, "\(problems)")
    }

    // MARK: the benchmark runs

    @Test func theBenchmarkRunsEveryTransitionToRest() {
        let rows = MapBench.run(sizes: [200])
        #expect(rows.count == 11)
        for r in rows { #expect(r.frames < 240, "\(r.transition) did not come to rest") }
    }
}

/// The owner's category colours (2026-12-04): exact fills, and every label on every fill and step at 4.5:1 or more.
@Suite struct CategoryTests {
    @Test func theFillsAreTheOwnersTable() {
        let table: [(MapKind, UInt32, UInt32)] = [
            (.yourFiles, 0x1B2F86, 0x345CD6), (.apps, 0x2A8371, 0x2A8371), (.developer, 0xF2C94C, 0xF2C94C),
            (.system, 0x8EA6F0, 0x8EA6F0), (.canGo, 0xFF5C1A, 0xFF5C1A), (.notVisible, 0x8A8D94, 0x8A8D94),
        ]
        for (k, light, dark) in table {
            #expect(Category.fill(k, step: 0, dark: false) == light)
            #expect(Category.fill(k, step: 0, dark: true) == dark)
        }
    }

    @Test func everyLabelReachesFourAndAHalfToOne() {
        for k in MapKind.allCases {
            for dark in [false, true] {
                for step in 0...3 {
                    let f = Category.fill(k, step: step, dark: dark)
                    let l = Category.label(on: f)
                    let c = Category.contrast(f, l)
                    #expect(c >= 4.5, "\(k) step \(step) \(dark ? "dark" : "light"): fill \(String(f, radix: 16)) label \(String(l, radix: 16)) is \(c)")
                }
            }
        }
    }

    @Test func aChildStepDiffersFromItsParent() {
        for k in MapKind.allCases where k != .notVisible && k != .held && k != .canGo {
            for dark in [false, true] { #expect(Category.fill(k, step: 1, dark: dark) != Category.fill(k, step: 0, dark: dark)) }
        }
    }
}
