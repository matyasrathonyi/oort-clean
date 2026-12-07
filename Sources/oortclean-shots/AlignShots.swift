// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// `--align-only`: every state of the dummy Mac at 2x, light and dark, at the window sizes, with every mark beside
// text measured on the pixels (docs/DESIGN.md section 11). Writes the renders, what the probe saw (JSON) and one
// table. `--align-compare <before> <after>`: the same marks measured on an earlier set of renders, and every render
// whose pixels changed.

import AppKit
import Foundation
import OortCleanDev
import OortCleanCore
import OortCleanMenu
import OortCleanMenuPanel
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

/// `--align-panel`: the menu bar panel at 2x, light and dark, with every row's mark and every button's words measured
/// against the words' capitals (docs/DESIGN.md section 11). The panel is AppKit and Core Graphics; its marks and lines
/// are placed by the same numbers as the app's.
enum AlignPanel {
    @MainActor static func run(_ outDir: String) {
        let dir = outDir + "/align-panel"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let mac = PanelReadings(disk: DiskSpace(free: 118_420_000_000, total: 994_660_000_000),
                                memory: MemoryUse(used: 21_340_000_000, total: 34_359_738_368), pressure: .normal, cpu: 0.084,
                                heat: .nominal, battery: Battery(percent: 84, charging: false, onPower: false, charged: false),
                                network: .init(inPerSecond: 1_243_000, outPerSecond: 41_700))
        let offer = MenuText.offer(MenuSummary(savedAt: 0, canGo: 1_200_000_000, ownFilesOffer: 412_000_000_000),
                                   disk: DiskSpace(free: 6_000_000_000, total: 994_000_000_000), nearlyFullGB: 10, offerSwitch: true)
        let capMiddle = PanelType.body.capHeight / 2
        var table = ["case\tscheme\tpiece\tmark off\tcaps off in shape"]
        for (name, canGo, off) in [("junk", Int64(3_214_000_000), String?.none), ("offer", Int64(1_200_000_000), offer), ("nothing", Int64(0), nil)] {
            for dark in [false, true] {
                let v = PanelView(content: PanelContent.make(mac, canGo: canGo, offer: off))
                v.standInGround = true
                v.forcedLook = PanelLook(dark: dark, increaseContrast: false)
                v.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let size = v.bounds.size
                guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { continue }
                rep.size = size
                v.cacheDisplay(in: v.bounds, to: rep)
                guard let cg = rep.cgImage, let b = InkBitmap(cg, scale: 2) else { continue }
                AlignShots.write(cg, dir + "/panel-\(name)-\(dark ? "dark" : "light").png")
                let m = PanelMetrics.self, l = v.layout
                func row(_ piece: String, mark: CGRect?, words: CGRect, shape: CGRect) {
                    let g = b.ground(shape.insetBy(dx: 2, dy: 2))
                    guard let base = b.baseline(words, ground: g) else { table.append("\(name)\t\(dark ? "dark" : "light")\t\(piece)\t-\t-"); return }
                    let caps = base - capMiddle
                    let markOff = mark.flatMap { b.inkBounds($0, ground: g, threshold: 0.5) }.map { String(format: "%+.2f", $0.midY - caps) } ?? "-"
                    table.append("\(name)\t\(dark ? "dark" : "light")\t\(piece)\t\(markOff)\t\(String(format: "%+.2f", caps - shape.midY))")
                }
                for i in 0..<v.content.rows.count {
                    let r = l.row(i)
                    let ring = CGRect(x: r.minX + m.padding, y: r.midY - m.ring / 2 - 1, width: m.ring, height: m.ring + 2)
                    // The reading's mark inside the ring (the ring's share arc is drawn around it).
                    row("row \(i)", mark: ring.insetBy(dx: 5, dy: 5), words: CGRect(x: ring.maxX + m.padding, y: r.minY, width: 120, height: r.height), shape: r)
                }
                for a in [PanelAction.junk, .offer, .open, .settings, .quit] {
                    guard let r = l.frame(a) else { continue }
                    let mark: CGRect? = a == .junk ? CGRect(x: r.minX + m.padding - 1, y: r.minY + 2, width: m.bandMark + 2, height: r.height - 4) : nil
                    let start = a == .junk ? r.minX + m.padding + m.bandMark + 2 : r.minX + 4
                    let end = (a == .junk || a == .offer) ? r.maxX - m.padding - m.bandMark - 4 : r.maxX - 4
                    row("\(a)", mark: mark, words: CGRect(x: start, y: r.minY + 1, width: end - start, height: r.height - 2), shape: r)
                }
            }
        }
        try? table.joined(separator: "\n").write(toFile: dir + "/measure.tsv", atomically: true, encoding: .utf8)
        print(table.joined(separator: "\n"))
    }
}

/// `--align-files-table`: the Files list (AppKit) at 2x, light and dark: each row's kind mark against the capitals of
/// the name beside it, found by scanning the mark's column.
enum AlignFilesTable {
    @MainActor static func run(_ outDir: String) async {
        let dir = outDir + "/align-files-table"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let d = DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant))
        let m = AppModel(services: d.services())
        await m.files.appear()
        var table = ["scheme\trow\tmark off the two lines' middle"]
        let capMiddle = MarkBesideText.capMiddle(systemSize: TypeStyle.bodySize)
        for dark in [false, true] {
            guard let cg = FilesBench.selectionShot(m.files, selected: IndexSet(), focused: false, dark: dark),
                  let b = InkBitmap(cg, scale: 2) else { continue }
            AlignShots.write(cg, dir + "/files-table-\(dark ? "dark" : "light").png")
            let h = CGFloat(cg.height) / 2
            // The mark's column: the box's padding, the cell's inset, the icon's width.
            let column = CGRect(x: Space.m + Space.xs - 1, y: 0, width: Size.icon + 2, height: h)
            let ground = b.ground(CGRect(x: 0, y: 0, width: CGFloat(cg.width) / 2, height: h))
            // Each mark: a run of rows with ink in the column.
            var y: CGFloat = 0, i = 0
            while y < h {
                guard let ink = b.inkBounds(CGRect(x: column.minX, y: y, width: column.width, height: min(24, h - y)), ground: ground, threshold: 0.25),
                      ink.maxY < y + 23 else { y += 2; continue }
                // The name above the mark's middle, its folder below: the mark stands for both lines, so it is
                // measured against their ink, the name's capitals to the folder's baseline.
                let name = CGRect(x: column.maxX + 4, y: ink.midY - 16, width: 220, height: 16)
                let folder = CGRect(x: column.maxX + 4, y: ink.midY, width: 220, height: 16)
                if let top = b.baseline(name, ground: ground), let bottom = b.baseline(folder, ground: ground) {
                    let middle = (top - 2 * capMiddle + bottom) / 2
                    table.append("\(dark ? "dark" : "light")\t\(i)\t\(String(format: "%+.2f", ink.midY - middle))")
                }
                i += 1
                y = ink.maxY + 4
            }
        }
        try? table.joined(separator: "\n").write(toFile: dir + "/measure.tsv", atomically: true, encoding: .utf8)
        print(table.joined(separator: "\n"))
    }
}
