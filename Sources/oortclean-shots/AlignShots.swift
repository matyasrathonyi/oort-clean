// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// `--align-only`: every state of the dummy Mac at 2x, light and dark, at the window sizes, with every mark beside
// text measured on the pixels (docs/DESIGN.md section 12). Writes the renders, what the probe saw (JSON) and one
// table. `--align-compare <before> <after>`: the same marks measured on an earlier set of renders, and every render
// whose pixels changed.

import AppKit
import Foundation
import OortCleanDev
import OortCleanUI
import SwiftUI

struct AlignRecord: Codable {
    struct Mark: Codable { var x, y, w, h, capMiddle, textSize: Double; var site: String?; var readable: Bool? }
    struct Line: Codable { var x, y, w, h: Double }
    var marks: [Mark]
    var lines: [Line]
}

extension CGRect {
    init(_ m: AlignRecord.Mark) { self.init(x: m.x, y: m.y, width: m.w, height: m.h) }
    init(_ l: AlignRecord.Line) { self.init(x: l.x, y: l.y, width: l.w, height: l.h) }
}

enum AlignShots {
    static let sizes: [(CGFloat, CGFloat, String)] = [(Size.windowMin.width, Size.windowMin.height, "min"),
                                                      (Size.window.width, Size.window.height, "default"),
                                                      (1600, 1000, "large"), (1400, 560, "short")]

    /// Every state once by name: the window states and the lists with ticks.
    @MainActor static var states: [StageState] {
        var seen = Set<String>()
        return (StageStates.all + StageStates.tickLists).filter { seen.insert($0.name).inserted }
    }

    @MainActor static func run(_ outDir: String, only: String?, sizeTags: Set<String>?) async {
        let dir = outDir + "/align"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        var table = ["state\tsize\tscheme\tmark\tx\ty\ttext\toff\tgap\tsite"]
        for st in states where only.map({ st.name.hasPrefix($0) }) ?? true {
            let slug = st.name.replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: ",", with: "")
            for dark in [false, true] {
                for (w, h, tag) in sizes where sizeTags?.contains(tag) ?? true {
                    let m = await st.model()
                    let probe = StageProbe()
                    let view = AppRoot(model: m).drawnOffscreen().environment(\.appIcons, SampleAppIcons.source)
                        .environment(\.stageProbe, probe)
                        .environment(\.colorScheme, dark ? .dark : .light).frame(width: w, height: h)
                    let r = ImageRenderer(content: view)
                    r.scale = 2
                    r.proposedSize = ProposedViewSize(width: w, height: h)
                    guard let cg = r.cgImage else { print("could not draw \(slug) \(tag)"); continue }
                    let name = "\(slug)-\(tag)-\(dark ? "dark" : "light")"
                    write(cg, dir + "/" + name + ".png")
                    let window = CGRect(x: 0, y: 0, width: w, height: h), picture = MarkMeasure.picture(probe)
                    let rec = AlignRecord(
                        marks: probe.marks.map { .init(x: $0.frame.minX, y: $0.frame.minY, w: $0.frame.width, h: $0.frame.height,
                                                       capMiddle: $0.capMiddle, textSize: $0.textSize, site: $0.site,
                                                       readable: MarkMeasure.readable($0, window: window, picture: picture)) },
                        lines: probe.lines.map { .init(x: $0.minX, y: $0.minY, w: $0.width, h: $0.height) })
                    if let data = try? JSONEncoder().encode(rec) { try? data.write(to: URL(fileURLWithPath: dir + "/" + name + ".json")) }
                    guard let b = InkBitmap(cg, scale: 2) else { continue }
                    for (i, row) in measure(rec, on: b, slack: 0).enumerated() {
                        table.append("\(st.name)\t\(tag)\t\(dark ? "dark" : "light")\t\(i)\t\(row.x)\t\(row.y)\t\(row.text)\t\(row.off)\t\(row.gap)\t\(row.site)")
                    }
                }
            }
        }
        try? table.joined(separator: "\n").write(toFile: dir + "/measure.tsv", atomically: true, encoding: .utf8)
        print("\(table.count - 1) marks measured: \(dir)/measure.tsv")
    }

    struct Row { var x: String, y: String, text: String, off: String, gap: String, site: String }

    /// Each mark of a record against its line, on a render.
    static func measure(_ rec: AlignRecord, on b: InkBitmap, slack: CGFloat) -> [Row] {
        let marks = rec.marks.map { (CGRect($0), $0) }
        let lines = rec.lines.map(CGRect.init)
        return marks.map { frame, m in
            let sample = MarkSample(frame: frame, capMiddle: m.capMiddle, textSize: m.textSize)
            // The line the mark sits in: the smallest line holding its centre.
            let line = lines.filter { $0.insetBy(dx: -0.5, dy: -0.5).contains(CGPoint(x: frame.midX, y: frame.midY)) }
                .min { $0.width * $0.height < $1.width * $1.height } ?? frame
            let others = marks.map(\.0).filter { $0 != frame && line.intersects($0) }
            let r = m.readable == false ? nil : MarkMeasure.measure(sample, line: line, others: others, on: b, slack: slack)
            return Row(x: String(format: "%.1f", frame.minX), y: String(format: "%.1f", frame.minY), text: String(format: "%.0f", m.textSize),
                       off: m.readable == false ? "clipped" : r.map { String(format: "%+.2f", $0.off) } ?? "-", gap: r?.gap.map { String(format: "%.2f", $0) } ?? "-", site: m.site ?? "")
        }
    }

    /// The marks the probe saw in `after`, measured on `before` and on `after`; and every render whose pixels changed.
    @MainActor static func compare(before: String, after: String) {
        let fm = FileManager.default
        let names = ((try? fm.contentsOfDirectory(atPath: after)) ?? []).filter { $0.hasSuffix(".json") }.sorted()
        var table = ["render\tmark\tx\ty\ttext\tbefore\tafter\tgap before\tgap after\tsite"]
        var changed = ["render\tchanged pixels\tshare\tbounds (points)"]
        for n in names {
            let base = String(n.dropLast(5))
            guard let data = fm.contents(atPath: after + "/" + n), let rec = try? JSONDecoder().decode(AlignRecord.self, from: data),
                  let a = load(after + "/" + base + ".png"), let b = load(before + "/" + base + ".png"),
                  let ab = InkBitmap(a, scale: 2), let bb = InkBitmap(b, scale: 2) else { continue }
            let ra = measure(rec, on: ab, slack: 0), rb = measure(rec, on: bb, slack: 4)
            for i in ra.indices {
                table.append("\(base)\t\(i)\t\(ra[i].x)\t\(ra[i].y)\t\(ra[i].text)\t\(rb[i].off)\t\(ra[i].off)\t\(rb[i].gap)\t\(ra[i].gap)\t\(ra[i].site)")
            }
            if let d = diff(ab, bb) { changed.append("\(base)\t\(d.count)\t\(String(format: "%.4f", d.share))\t\(d.bounds)") }
        }
        try? table.joined(separator: "\n").write(toFile: after + "/compare.tsv", atomically: true, encoding: .utf8)
        try? changed.joined(separator: "\n").write(toFile: after + "/changed.tsv", atomically: true, encoding: .utf8)
        print("\(table.count - 1) marks compared, \(changed.count - 1) renders changed: \(after)/compare.tsv, \(after)/changed.tsv")
    }

    static func load(_ path: String) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    static func diff(_ a: InkBitmap, _ b: InkBitmap) -> (count: Int, share: Double, bounds: String)? {
        guard a.width == b.width, a.height == b.height else { return (-1, 1, "size changed") }
        var n = 0, x0 = Int.max, y0 = Int.max, x1 = -1, y1 = -1
        for y in 0..<a.height { for x in 0..<a.width {
            let p = a.rgb(x, y), q = b.rgb(x, y)
            if max(abs(p.0 - q.0), abs(p.1 - q.1), abs(p.2 - q.2)) > 8 { n += 1; x0 = min(x0, x); y0 = min(y0, y); x1 = max(x1, x); y1 = max(y1, y) }
        } }
        guard n > 0 else { return nil }
        return (n, Double(n) / Double(a.width * a.height), "\(x0 / 2),\(y0 / 2) to \(x1 / 2),\(y1 / 2)")
    }

    static func write(_ cg: CGImage, _ path: String) {
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: URL(fileURLWithPath: path))
    }
}
