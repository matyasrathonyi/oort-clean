// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The stage (docs/DESIGN.md section 8): the pile's layout and what it stands for, the spring every block moves on,
// the tints it may use, and the meter's inset.

import CoreGraphics
import Foundation
@testable import OortCleanUI
import Testing

@Suite struct StageTests {
    // MARK: the pile's layout

    @Test func thePileIsToScaleInsideItsRectAndNothingOverlaps() {
        let sizes: [Double] = [50, 20, 12, 8, 6, 4]
        let rect = CGRect(x: 0, y: 0, width: 672, height: 420)
        let rects = PileLayout.squarify(sizes, in: rect, gap: 0)
        let total = sizes.reduce(0, +)
        for (s, r) in zip(sizes, rects) {
            #expect(rect.insetBy(dx: -0.5, dy: -0.5).contains(r))
            // Edges are on whole points, so the area is within a point of the true share.
            let share = Double(r.width * r.height) / Double(rect.width * rect.height)
            #expect(abs(share - s / total) < 0.01)
        }
        for i in rects.indices { for j in rects.indices where i < j { #expect(rects[i].intersection(rects[j]).width * rects[i].intersection(rects[j]).height < 2) } }
        // With a gap, neighbours are apart.
        let gapped = PileLayout.squarify(sizes, in: rect, gap: 8)
        for i in gapped.indices { for j in gapped.indices where i < j { #expect(!gapped[i].intersects(gapped[j])) } }
    }

    /// Every block carries its name, at its true size: no floor, no gathering. A rule too small for its name is a
    /// chip under the pile, with its own name and figure; nothing is lost.
    @MainActor @Test func everyBlockIsNamedAndSmallRulesAreChips() {
        func item(_ id: String, _ b: Int64, _ t: Bool) -> PileItem { PileItem(id: id, title: id, glyph: "x", bytes: b, ticked: t, rules: [id]) }
        let raw = [item("a", 1_000, true), item("b", 600, false), item("c", 20, true), item("d", 15, true), item("e", 5, false)]
        for size in [CGSize(width: 672, height: 420), CGSize(width: 380, height: 200), CGSize(width: 1240, height: 640)] {
            let rect = CGRect(origin: .zero, size: size)
            let a = PileArrangement.make(raw, in: rect)
            #expect(a.blocks.allSatisfy { PileArrangement.fits($0.rect) })
            #expect(a.blocks.count + a.chips.count + a.more == raw.count)
            #expect(Set(a.blocks.map(\.item.id) + a.chips.map(\.id)).count == a.blocks.count + a.chips.count)
            // Blocks keep their true share of the pile's area: no floor.
            let area = a.blocks.reduce(0.0) { $0 + Double($1.rect.width * $1.rect.height) }
            let bytes = Double(a.blocks.reduce(0) { $0 + $1.item.bytes })
            for (i, r) in a.blocks { #expect(abs(Double(r.width * r.height) / area - Double(i.bytes) / bytes) < 0.03) }
            // The chips sit in a strip under the pile, inside the frame.
            if let strip = a.strip {
                #expect(rect.contains(strip))
                #expect(a.blocks.allSatisfy { $0.rect.maxY <= strip.minY })
            } else {
                #expect(a.chips.isEmpty && a.more == 0)
            }
        }
        // The largest rule is always a block.
        #expect(PileArrangement.make(raw, in: CGRect(x: 0, y: 0, width: 120, height: 120)).blocks.first?.item.id == "a")
    }

    // MARK: motion

    @Test func theSpringIsCriticallyDampedAndSettlesIn300ms() {
        var last = 0.0
        for ms in stride(from: 0, through: 600, by: 4) {
            let (x, _) = SceneMotion.spring(0, 0, 100, Double(ms) / 1000)
            // No overshoot, and it never goes back.
            #expect(x <= 100.0001)
            #expect(x >= last - 0.0001)
            last = x
        }
        #expect(abs(SceneMotion.spring(0, 0, 100, 0.125).0 - 100) < 6)
        #expect(abs(SceneMotion.spring(0, 0, 100, 0.300).0 - 100) < 0.5)
        // Every step, staggered arrivals included, comes to rest within the stage's duration.
        #expect(SceneMotion.delay(rank: 1_000) == SceneMotion.maxStagger)
        #expect(SceneMotion.duration < 0.5)
    }

    @Test func aNewTargetMidMotionKeepsPositionAndSpeed() {
        let a = SceneBlock(id: "a", rect: CGRect(x: 0, y: 0, width: 100, height: 100), content: 1)
        let first = ScenePlan.tracks(from: [], at: 0, to: [a], reduceMotion: false, stagger: false)
        let t = 0.05
        let mid = first[0].frame(at: t, reduceMotion: false)
        var b = a
        b.rect = CGRect(x: 300, y: 0, width: 100, height: 100)
        let second = ScenePlan.tracks(from: first, at: t, to: [b], reduceMotion: false)
        // It starts where it was, at the speed it had: no jump.
        #expect(second[0].from == mid.rect)
        #expect(second[0].velocity == mid.velocity)
        let now = second[0].frame(at: 0, reduceMotion: false)
        #expect(now.rect == mid.rect)
        // And it ends on the new target.
        #expect(abs(second[0].frame(at: 1, reduceMotion: false).rect.minX - 300) < 0.5)
    }

    @Test func withReduceMotionNothingMovesOrResizes() {
        let a = SceneBlock(id: "a", rect: CGRect(x: 10, y: 10, width: 100, height: 60), content: 1)
        let tr = ScenePlan.tracks(from: [], at: 0, to: [a], reduceMotion: true)
        for ms in [0, 50, 100, 200, 300] {
            let f = tr[0].frame(at: Double(ms) / 1000, reduceMotion: true)
            #expect(f.rect == a.rect)
        }
        #expect(tr[0].frame(at: 0.1, reduceMotion: true).opacity > 0 && tr[0].frame(at: 0.1, reduceMotion: true).opacity < 1)
        #expect(tr[0].frame(at: 0.2, reduceMotion: true).opacity == 1)
    }

    @Test func aLeavingBlockHeadsForWhereItGoes() {
        var a = SceneBlock(id: "a", rect: CGRect(x: 0, y: 0, width: 100, height: 100), content: 1)
        a.leaveTo = CGPoint(x: 500, y: 400)
        let rest = ScenePlan.tracks(from: [], at: 0, to: [a], reduceMotion: false, stagger: false)
        let gone = ScenePlan.tracks(from: rest, at: 1, to: [], reduceMotion: false)
        let end = gone[0].frame(at: 1, reduceMotion: false)
        #expect(abs(end.rect.midX - 500) < 1 && abs(end.rect.midY - 400) < 1)
        #expect(end.opacity < 0.01)
    }

    @Test func theEaseCurveRunsFromZeroToOne() {
        #expect(Motion.ease(0) == 0)
        #expect(abs(Motion.ease(1) - 1) < 0.001)
        #expect(Motion.ease(0.2) > 0.5) // an ease-out: most of the way early
    }

    // MARK: tints

    @Test func everyStageTintKeepsItsLabelAt4_5To1() {
        for dark in [false, true] {
            for t in PileTone.allCasesForTests {
                #expect(Category.contrast(t.fill(dark: dark), t.label(dark: dark)) >= 4.5, "\(t) dark \(dark)")
            }
            for k in Category.FileTint.allCases {
                for depth in [0, 1] {
                    let f = Category.fileTint(k.rawValue, dark: dark, depth: depth)
                    #expect(Category.contrast(f, Category.label(on: f)) >= 4.5, "\(k) dark \(dark) depth \(depth)")
                }
            }
            for f in [AppTile.fillHex.0, AppTile.fillHex.1] { #expect(Category.contrast(f, Category.label(on: f)) >= 4.5) }
            for k in [MapKind.system, .canGo, .yourFiles, .apps] {
                let f = Category.fill(k, step: 0, dark: dark)
                #expect(Category.contrast(f, Category.label(on: f)) >= 4.5, "sidebar \(k)")
            }
        }
    }

    @Test func kindsOfFilesAreToldApart() {
        for dark in [false, true] {
            let fills = Category.FileTint.allCases.filter { $0 != .setAside && $0 != .folder }.map { Category.fileTint($0.rawValue, dark: dark) }
            #expect(Set(fills).count == fills.count)
            // No kind of file has the colour of a folder at either depth.
            for d in [0, 1] { #expect(!fills.contains(Category.fileTint(Category.FileTint.folder.rawValue, dark: dark, depth: d))) }
        }
    }

    // MARK: the meter

    /// The lens only when the slice is narrower than its own figure; never on a readable slice.
    @MainActor @Test func aSmallGainIsMagnifiedAndABigOneIsNot() {
        let tb: Int64 = 2_000_000_000_000
        func lens(_ before: Int64, _ given: Int64, _ size: CGSize = CGSize(width: 672, height: 420)) -> DiskPicture.Geometry {
            DiskPicture.geometry(size: size, capacity: tb, before: before, given: given, bands: [], progress: 1)
        }
        // 86 MB on 2 TB: a sliver.
        #expect(lens(1_700_000_000_000, 86_000_000).lens != nil)
        // 38 GB on 2 TB: about 13 pt wide, too narrow for its figure.
        #expect(lens(1_700_000_000_000, 38_000_000_000).lens != nil)
        // 600 GB on 2 TB is about 200 pt wide: it carries its figure.
        let big = lens(1_000_000_000_000, 600_000_000_000)
        #expect(big.lens == nil)
        #expect(big.slice.width >= DiskPicture.labelWidth(600_000_000_000))
        // Nothing gained, nothing to magnify.
        #expect(lens(5, 0).lens == nil)
        // The lens stays inside the picture, small or wide.
        for size in [CGSize(width: 380, height: 180), CGSize(width: 1240, height: 640)] {
            let g = lens(1_700_000_000_000, 86_000_000, size)
            let l = try! #require(g.lens)
            #expect(g.picture.contains(l.rect))
        }
    }

    /// The disk is in true proportion: the used part, the held part and the free part add up to the inner width.
    @MainActor @Test func theDiskIsInTrueProportion() {
        let cap: Int64 = 256_000_000_000
        let bands = [DiskBand(kind: .yourFiles, bytes: 120_000_000_000), DiskBand(kind: .apps, bytes: 60_000_000_000)]
        for p in [0.0, 0.5, 1.0] {
            let g = DiskPicture.geometry(size: CGSize(width: 800, height: 400), capacity: cap, before: 30_000_000_000,
                                         given: 20_000_000_000, bands: bands, progress: p)
            let used = g.columns.reduce(0) { $0 + $1.rect.width }
            let k = g.inner.width / CGFloat(cap)
            #expect(abs(used - CGFloat(cap - 30_000_000_000 - 20_000_000_000) * k) < 0.5)
            #expect(abs(g.held.width + g.slice.width - 20_000_000_000 * k) < 0.5)
            #expect(abs(g.columns[0].rect.width / g.columns[1].rect.width - 2) < 0.01)
        }
    }
}

extension PileTone {
    static let allCasesForTests: [PileTone] = [.ticked, .notTicked, .held]
}
