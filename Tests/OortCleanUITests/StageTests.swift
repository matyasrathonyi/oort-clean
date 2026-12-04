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

    @Test func smallRulesGatherAndTheTickedBlocksAddUpToWhatCanGo() {
        func item(_ id: String, _ b: Int64, _ t: Bool) -> PileItem { PileItem(id: id, title: id, glyph: "x", bytes: b, ticked: t, rules: [id]) }
        let raw = [item("a", 1_000, true), item("b", 600, false), item("c", 20, true), item("d", 15, true), item("e", 5, false)]
        let pile = PileItem.gather(raw)
        // Three rules under the share gather into one block; none is lost.
        #expect(pile.count == 3)
        #expect(pile.reduce(0) { $0 + $1.bytes } == raw.reduce(0) { $0 + $1.bytes })
        let smaller = try! #require(pile.first { $0.id == PileItem.smallerID })
        #expect(Set(smaller.rules) == ["c", "d", "e"])
        #expect(smaller.atLeast)
        // Ticked blocks come first, the gathered block last among them.
        #expect(pile.map(\.id) == ["a", PileItem.smallerID, "b"])
        // A gathered block is drawn at least at the gathering share; its label keeps its true figure.
        let drawn = PileItem.drawnSizes(pile)
        #expect(drawn[1] >= Double(pile.reduce(0) { $0 + $1.bytes }) * PileItem.gatherShare - 0.001)
        #expect(smaller.bytes == 40)
        // One small rule alone keeps its own name.
        let one = PileItem.gather([item("a", 1_000, true), item("z", 3, true)])
        #expect(one.map(\.id) == ["a", "z"])
        #expect(one[1].atLeast)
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

    @Test func aSmallGainIsMagnifiedAndABigOneIsNot() {
        let tb: Int64 = 2_000_000_000_000
        // 86 MB on 2 TB: far under 1 percent.
        #expect(DiskMeter.magnifies(capacity: tb, before: 1_700_000_000_000, after: 1_700_086_000_000, width: 672))
        // 38 GB on 2 TB is 1.9 percent, but 13 pt wide: too narrow for its figure.
        #expect(DiskMeter.magnifies(capacity: tb, before: 1_700_000_000_000, after: 1_738_000_000_000, width: 672))
        // 200 GB on 2 TB is wide enough to carry its figure.
        #expect(!DiskMeter.magnifies(capacity: tb, before: 1_000_000_000_000, after: 1_200_000_000_000, width: 672))
        // Nothing gained, nothing to magnify.
        #expect(!DiskMeter.magnifies(capacity: tb, before: 5, after: 5, width: 672))
    }
}

extension PileTone {
    static let allCasesForTests: [PileTone] = [.ticked, .notTicked, .held]
}
