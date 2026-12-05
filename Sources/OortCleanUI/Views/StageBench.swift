// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The stage's share of the frame budget (docs/DESIGN.md section 4): main-thread time per frame while a pile of
// blocks moves at 120 Hz. Synthetic blocks; reads nothing from the disk. Two figures: the motion itself (the spring
// for every block, done each frame), and the whole frame drawn off screen by SwiftUI (body, layout and drawing of
// the blocks with their labels), an upper bound for what the app's screen does per frame.

import AppKit
import SwiftUI

@MainActor public enum StageBench {
    public static func run(blocks n: Int = 12) -> String {
        let rect = CGRect(x: 0, y: 0, width: 672, height: 440)
        let sizes = (0..<n).map { Double(n - $0) * Double(n - $0) }
        func target(_ r: CGRect) -> [SceneBlock<PileContent>] {
            zip(0..<n, PileLayout.squarify(sizes, in: r, gap: Space.xs)).map { i, rr in
                SceneBlock(id: "b\(i)", rect: rr, content: PileContent(title: "Rule \(i)", glyph: "archivebox",
                                                                      figure: "\(n - i).\(i) GB", tone: .ticked, opens: nil), rank: i)
            }
        }
        var rows: [String] = []
        // Arrival: every block grows out of its centre, staggered.
        let a = target(rect)
        let arrive = ScenePlan.tracks(from: [], at: 0, to: a, reduceMotion: false)
        // A re-flow mid-motion: the stage shrinks to a strip, blocks turn toward their new places.
        let b = target(CGRect(x: 0, y: 0, width: 672, height: 112))
        let reflow = ScenePlan.tracks(from: arrive, at: 0.08, to: b, reduceMotion: false)
        for (name, tracks) in [("pile arrives", arrive), ("pile re-flows mid-motion", reflow)] {
            var motion: [Double] = [], whole: [Double] = []
            for f in 0..<Int(SceneMotion.duration * 120) {
                let t = Double(f) / 120
                let t0 = DispatchTime.now().uptimeNanoseconds
                let frames = tracks.map { ($0, $0.frame(at: t, reduceMotion: false)) }
                let t1 = DispatchTime.now().uptimeNanoseconds
                motion.append(Double(t1 - t0) / 1e6)
                if f % 4 == 0 {
                    let v = ZStack(alignment: .topLeading) {
                        ForEach(frames, id: \.0.id) { tr, fr in
                            PileBlockView(content: tr.block.content, size: fr.rect.size, labelAlpha: tr.labelAlpha(fr.rect), press: nil)
                                .frame(width: fr.rect.width, height: fr.rect.height).opacity(fr.opacity).offset(x: fr.rect.minX, y: fr.rect.minY)
                        }
                    }.frame(width: rect.width, height: rect.height, alignment: .topLeading)
                    let r = ImageRenderer(content: v)
                    r.scale = 2
                    let w0 = DispatchTime.now().uptimeNanoseconds
                    _ = r.cgImage
                    whole.append(Double(DispatchTime.now().uptimeNanoseconds - w0) / 1e6)
                }
            }
            func p(_ v: [Double], _ q: Double) -> Double { let s = v.sorted(); return s[min(s.count - 1, Int(Double(s.count - 1) * q))] }
            rows.append(String(format: "| %d | %@ | %d | %.3f | %.3f | %.2f | %.2f |", n, name, motion.count, p(motion, 0.5), p(motion, 0.99),
                               p(whole, 0.5), whole.max() ?? 0))
        }
        // The disk picture while the slice opens and the figures roll: one whole frame per step, a small gain with its
        // callout and a big gain with its figure inside.
        let tb: Int64 = 2_000_000_000_000
        let bands = [DiskBand(kind: .yourFiles, bytes: 900_000_000_000), DiskBand(kind: .apps, bytes: 140_000_000_000),
                     DiskBand(kind: .developer, bytes: 40_000_000_000), DiskBand(kind: .system, bytes: 60_000_000_000)]
        for (name, given) in [("disk rolls, callout", Int64(410_000_000)), ("disk rolls, wide block", Int64(600_000_000_000))] {
            var whole: [Double] = []
            for f in 0...Int(Motion.roll * 1.25 * 120) {
                let p = min(1, Double(f) / (Motion.roll * 1.25 * 120))
                let v = DiskPicture(capacity: tb, before: 900_000_000_000, given: given, bands: bands, progress: p,
                                    after: 900_000_000_000 + given)
                    .frame(width: rect.width, height: rect.height)
                let r = ImageRenderer(content: v)
                r.scale = 2
                let w0 = DispatchTime.now().uptimeNanoseconds
                _ = r.cgImage
                whole.append(Double(DispatchTime.now().uptimeNanoseconds - w0) / 1e6)
            }
            func p(_ v: [Double], _ q: Double) -> Double { let s = v.sorted(); return s[min(s.count - 1, Int(Double(s.count - 1) * q))] }
            rows.append(String(format: "| - | %@ | %d | - | - | %.2f | %.2f (after the first frame: %.2f) |", name, whole.count, p(whole, 0.5),
                               whole.max() ?? 0, whole.dropFirst().max() ?? 0))
        }
        return """
        | Blocks | Stage transition | Frames | Motion per frame median (ms) | p99 (ms) | Whole frame drawn off screen, median (ms) | worst (ms) |
        |---:|---|---:|---:|---:|---:|---:|
        """ + "\n" + rows.joined(separator: "\n")
    }
}
