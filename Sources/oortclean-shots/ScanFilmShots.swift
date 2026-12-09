// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Films of a whole scan, from the Scan press to the result (docs/DESIGN.md section 4, "A scan"): Junk and the
// Overview, each from a first scan and from a scan over an earlier result, on a dummy Mac. Every frame of the window
// at 30 frames a second, at 2x, into one folder per film, for `ffmpeg` to join. Reads nothing of this Mac.
//
//   oortclean-shots <folder> --scan-film-only [--light]
//
// The timeline is fixed, so a film of another version of the app can be made on the same moments: the press at
// 0.5 s; Junk's rules over 4.5 s, each rule its share of the read (`DummyDisk.readShare`); a first walk of the disk
// over 6 s, its sizes every sixth of a second; a walk over an earlier Map brought up to date 0.1 s after the press.

import AppKit
import OortCleanCore
import OortCleanDev
import OortCleanUI
import SwiftUI

@MainActor enum ScanFilmShots {
    static let fps = 30.0
    static let press = 0.5
    static let junkRead = 4.5
    static let walk = 6.0
    static let replay = 0.1
    static let hold = 1.2

    /// When each of `times` reaches the page through a feed that hands over at most once per `interval`, the first at
    /// once and the rest when the interval has passed (`ThrottledFeed`). Nil: still waiting when the read ended at
    /// `end`, so the end's whole result carries it.
    static func deliveries(_ times: [Double], interval: Double, end: Double) -> [Double?] {
        var out = [Double?](repeating: nil, count: times.count)
        var last = -Double.infinity
        var timer: Double?
        var pending: [Int] = []
        for (i, t) in times.enumerated() {
            if let at = timer, at <= t {
                for k in pending { out[k] = at }
                pending = []; last = at; timer = nil
            }
            if t - last >= interval && timer == nil {
                out[i] = t; last = t
            } else {
                pending.append(i)
                if timer == nil { timer = last + interval }
            }
        }
        if let at = timer, at < end { for k in pending { out[k] = at } }
        return out
    }

    enum Event {
        case begin
        case found([(group: JunkGroup, sizes: [String: PrivateSize.Reading?], done: Int, of: Int)])
        case line(String)
        case junkEnd
        case overviewStarts
        case overview(OverviewUpdate)
    }

    static func run(outDir: String, dark: Bool) async {
        for (name, first, tab) in [("junk-first", true, OortCleanUI.Tab.junk), ("junk-again", false, OortCleanUI.Tab.junk),
                                   ("overview-first", true, OortCleanUI.Tab.overview), ("overview-again", false, OortCleanUI.Tab.overview)] {
            await film(name: "film-scan-\(name)-\(dark ? "dark" : "light")", first: first, tab: tab, outDir: outDir, dark: dark)
        }
    }

    static func film(name: String, first: Bool, tab: OortCleanUI.Tab, outDir: String, dark: Bool) async {
        var scenario = DummyScenario.make(.typical256)
        scenario.savedMap = !first
        let disk = DummyDisk(scenario, clock: DummyClock(.instant))
        let s = disk.services()
        let app = AppModel(services: s)
        // A launch as the app makes it: nothing read, an earlier result shown with its age.
        await app.start()
        await app.refreshMap()
        app.tab = tab

        // What the read finds, rule by rule, and the Overview's updates, gathered first and then placed on the timeline.
        final class Gathered: @unchecked Sendable { var events: [JunkScanEvent] = [] }
        let g = Gathered()
        let report = try! s.junkReading!({ e in g.events.append(e) })
        var sizes: [String: PrivateSize.Reading?] = [:]
        var timed: [(Double, Event)] = [(press, .begin)]
        var at = press
        var matched: [(Double, JunkGroup, [String: PrivateSize.Reading?], Int)] = []
        var lines: [(Double, String)] = []
        var rules = 0, started = 0
        for e in g.events {
            switch e {
            case .starts(let n):
                rules = n
            case .reading(let id, let title):
                started += 1
                lines.append((at, title))
                at += junkRead * DummyDisk.readShare(id)
            case .matched(let grp):
                let sz = s.freesReadings(grp.items.filter { $0.blockers.isEmpty }.map(\.path))
                sizes.merge(sz) { a, _ in a }
                matched.append((at, grp, sz, started))
            }
        }
        let end = press + junkRead + 0.05
        let dm = deliveries(matched.map(\.0), interval: 1.0 / 6, end: end)
        var byTime: [Double: [(group: JunkGroup, sizes: [String: PrivateSize.Reading?], done: Int, of: Int)]] = [:]
        for (k, d) in dm.enumerated() { if let d { byTime[d, default: []].append((matched[k].1, matched[k].2, matched[k].3, rules)) } }
        for (t, f) in byTime { timed.append((t, .found(f))) }
        let dl = deliveries(lines.map(\.0), interval: 0.5, end: end)
        var lastLine: [Double: String] = [:]
        for (k, d) in dl.enumerated() { if let d { lastLine[d] = lines[k].1 } }
        for (t, l) in lastLine { timed.append((t, .line(l))) }
        timed.append((end, .junkEnd))

        var last = end
        if tab == .overview, let make = s.session {
            timed.append((press, .overviewStarts))
            // The walk's sizes six times a second, as the app takes them, from the dummy disk's own partial sizes.
            if first {
                let step = 1.0 / 6
                let steps = Int(((walk - 0.1) / step).rounded())
                for k in 0..<steps {
                    let p = disk.progress(Double(k + 1) / Double(steps + 1), seconds: 0.045 + Double(k) * step)
                    timed.append((press + 0.045 + Double(k) * step, .overview(.progress(p))))
                }
            }
            for await u in make(false).updates(forceFullScan: first) {
                guard case .ready = u else { continue }
                let t = press + (first ? walk : replay)
                timed.append((t, .overview(u)))
                last = max(last, t)
            }
        }
        // In time order; at one moment, the read's start first and its end last.
        func rank(_ e: Event) -> Int {
            switch e { case .begin, .overviewStarts: 0; case .junkEnd: 2; default: 1 }
        }
        timed.sort { $0.0 != $1.0 ? $0.0 < $1.0 : rank($0.1) < rank($1.1) }

        let folder = outDir + "/" + name
        try? FileManager.default.removeItem(atPath: folder)
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let f = ScanFilm(app: app, dark: dark, size: Size.window)
        f.probe()
        print("\(name): pile \(f.probed.pile), map \(f.probed.map)")
        f.settle()
        await f.changed(at: 0)
        var read = 0
        var next = 0
        let frames = Int(((last + hold) * fps).rounded(.up))
        for i in 0...frames {
            let t = Double(i) / fps
            while next < timed.count, timed[next].0 <= t {
                let (et, e) = timed[next]
                switch e {
                case .begin: read = f.beginJunkRead()
                case .found(let found): f.deliver(found, read: read)
                case .line(let title): f.line(title, read: read)
                case .junkEnd: f.endJunkRead(read, report: report, sizes: sizes)
                case .overviewStarts: f.overviewStarts()
                case .overview(let u): f.receive(u)
                }
                next += 1
                // Everything at one moment is one change.
                if next == timed.count || timed[next].0 > et { await f.changed(at: et) }
            }
            write(f.frame(at: t), size: Size.window, to: folder + String(format: "/%04d.png", i))
        }
        print("\(folder): \(frames + 1) frames, \(String(format: "%.2f", Double(frames + 1) / fps)) s")
    }

    static func write(_ v: AnyView, size: CGSize, to path: String) {
        let r = ImageRenderer(content: v.frame(width: size.width, height: size.height))
        r.scale = 2
        r.proposedSize = ProposedViewSize(size)
        guard let cg = r.cgImage, let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else { return }
        try? png.write(to: URL(fileURLWithPath: path))
    }
}
