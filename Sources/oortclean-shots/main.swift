// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// oortclean-shots: draws each screen off screen to PNG, for review. It opens no window and takes no focus.
// Overview and Junk use read-only data from this Mac, with every personal file and folder name replaced by sample
// names before drawing. The steps of a clean are drawn from a real clean inside a temporary folder this tool makes
// and removes; nothing outside it is moved.
//
// usage: oortclean-shots <output folder> [--scale N] [--map-only]
//        oortclean-shots --bench [sizes...]     frame times of the Map's animations, as a Markdown table

import AppKit
import Darwin
import Foundation
import OortCleanCore
import OortCleanUI
import SwiftUI

var args = Array(CommandLine.arguments.dropFirst())
if args.first == "--bench" {
    // Synthetic trees only; reads nothing from the disk.
    let sizes = args.dropFirst().compactMap { Int($0) }
    print(MapBench.table(MapBench.run(sizes: sizes.isEmpty ? [200, 2_000, 20_000] : sizes)))
    exit(0)
}
guard let outDir = args.first else {
    FileHandle.standardError.write(Data("usage: oortclean-shots <output folder> [--scale N]\n".utf8))
    exit(2)
}
var scale: CGFloat = 1.5
if let i = args.firstIndex(of: "--scale"), i + 1 < args.count, let v = Double(args[i + 1]) { scale = v }
try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
try forbidCloudDownloads()
raiseOpenFileLimit()
Fonts.register()
print("Funnel Display registered: \(Fonts.displayAvailable)")

// MARK: the Map from sample trees: filmstrips of each transition

func writePNG(_ cg: CGImage, _ name: String) {
    let rep = NSBitmapImageRep(cgImage: cg)
    guard let png = rep.representation(using: .png, properties: [:]) else { return }
    let path = outDir + "/" + name + ".png"
    try? png.write(to: URL(fileURLWithPath: path))
    print("\(path): \(cg.width)x\(cg.height), \(png.count / 1024) KB")
}

let film = CGSize(width: 400, height: 220)
let mac = MapSamples.mac()
let root = MapAdapter.rootID
let dev = MapSamples.groupID(.developer)
writePNG(MapFilm.strip(from: (mac, root), to: (mac, dev), times: [0, 40, 80, 120, 180, 300], size: film, dark: false, scale: 1.5),
         "map-zoom-light")
writePNG(MapFilm.strip(from: (mac, root), to: (MapSamples.mac(cleaned: true), root), times: [0, 40, 80, 120, 180, 300], size: film,
                       dark: false, scale: 1.5), "map-clean-light")
writePNG(MapFilm.strip(from: (mac, root), to: (mac, dev), times: [0, 50, 100, 150, 200, 300], size: film, dark: false,
                       reduceMotion: true, scale: 1.5), "map-reduce-motion-light")
writePNG(MapFilm.strip(from: (MapSamples.partial(mac, fraction: 0.34), root), to: (mac, root), times: [0, 40, 80, 120, 180, 300],
                       size: film, dark: true, scale: 1.5), "map-scan-dark")

// The freeing moment: the held block leaves the Map while the figure rolls up to what the disk gained.
@MainActor func freeingStrip() {
    let gb: Int64 = 1_000_000_000
    let outcome = FreeOutcome(freedItems: 214, failed: [], expected: 38 * gb, gained: 38 * gb, freeBefore: 33 * gb, freeAfter: 71 * gb)
    let times = [0, 60, 120, 180, 300]
    let mapStrip = MapFilm.strip(from: (MapSamples.mac(cleaned: true), root), to: (MapSamples.mac(cleaned: true, freed: true), root),
                                 times: times, size: film, dark: true, scale: 1.5)
    let gap: CGFloat = 16, cardH: CGFloat = 190
    let size = CGSize(width: CGFloat(mapStrip.width) / 1.5, height: CGFloat(mapStrip.height) / 1.5 + cardH + gap)
    let ctx = MapBench.context(size, scale: 1.5)
    ctx.setFillColor(MapTones.color(0x1E1E1E)); ctx.fill(CGRect(origin: .zero, size: size))
    ctx.saveGState()
    ctx.translateBy(x: 0, y: CGFloat(mapStrip.height) / 1.5); ctx.scaleBy(x: 1, y: -1)
    ctx.draw(mapStrip, in: CGRect(x: 0, y: 0, width: CGFloat(mapStrip.width) / 1.5, height: CGFloat(mapStrip.height) / 1.5))
    ctx.restoreGState()
    for (i, t) in times.enumerated() {
        let p = min(1, Double(t) / (Motion.roll * 1000))
        let card = FreedMoment(outcome: outcome, still: p) {}
            .frame(width: 520)
            .background(Palette.lifted, in: RoundedRectangle(cornerRadius: Radius.box, style: .continuous))
            .environment(\.colorScheme, .dark)
            .drawnOffscreen()
        let r = ImageRenderer(content: card)
        r.scale = 1.5
        guard let img = r.cgImage else { continue }
        let w = film.width, h = w * CGFloat(img.height) / CGFloat(img.width)
        let x = CGFloat(i) * (film.width + gap), y = CGFloat(mapStrip.height) / 1.5 + gap
        ctx.saveGState()
        ctx.translateBy(x: x, y: y + h); ctx.scaleBy(x: 1, y: -1)
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.restoreGState()
    }
    writePNG(ctx.makeImage()!, "map-free-dark")
}
freeingStrip()
if args.contains("--map-only") { exit(0) }

// MARK: sample names

/// Replaces personal names in paths with sample names. The same name always maps to the same sample.
final class Sampler {
    let realHome: String
    let sampleHome = "/Users/sample"
    var map: [String: String] = [:]
    var counters: [String: Int] = [:]
    static let keep: Set<String> = [
        "Applications", "Library", "System", "Users", "private", "var", "db", "folders", "log", "usr", "opt", "cores",
        "Volumes", "Data", "Documents", "Desktop", "Downloads", "Pictures", "Movies", "Music", "Public", "Developer",
        "Caches", "Application Support", "Containers", "Group Containers", "Mail", "Messages", "Safari", "Biome",
        "Trial", "Metadata", ".Trash", "Mobile Documents", "CloudStorage", "Xcode", "DerivedData", "Logs",
        ".Spotlight-V100", "Preferences", "Fonts", "Keychains", "Saved Application State", "WebKit", "HTTPStorages",
        "Cookies", "iOS DeviceSupport", "CoreSimulator", "node_modules", "target", ".build", ".venv", "Pods",
        "Homebrew", "Accounts", "Calendars", "Photos", "Daemon Containers", "Autosave Information", "Shortcuts",
        "Assistants", "Audio", "Compositions", "Favorites", "Frameworks", "Input Methods", "Keyboard Layouts",
        "LaunchAgents", "Passes", "PersonalizationPortrait", "Printers", "Sounds", "Spelling", "Suggestions",
        "Translation", "IdentityServices", "Sharing", "Staging", "Trash", "sw", "Recents",
        "AddressBook", "CallHistoryDB", "Photos Library.photoslibrary", "Reminders", "TV", "iTunes", "com.apple.TCC",
    ]
    static let topLevel = ["Projects", "Virtual machines", "Archive", "Work", "Notes", "Media", "Tools", "Backups",
                           "Scratch", "Courses", "Photos export", "Sketches", "Writing", "Games", "Old Mac"]
    static let apps = ["com.example.browser", "com.example.editor", "com.example.music", "com.example.chat",
                       "com.example.notes", "com.example.photos", "com.example.mail", "com.example.maps",
                       "com.example.video", "com.example.design", "com.example.terminal", "com.example.reader"]

    init(realHome: String) { self.realHome = realHome }

    func next(_ kind: String) -> Int { counters[kind, default: 0] += 1; return counters[kind]! }

    func name(_ n: String, parent: String, depth: Int) -> String {
        if Self.keep.contains(n) { return n }
        if let m = map[parent + "/" + n] { return m }
        let s: String
        switch parent {
        case "Caches", "Application Support", "Containers", "Group Containers", "Logs", "Preferences":
            let i = next("app")
            s = i <= Self.apps.count ? Self.apps[i - 1] : "com.example.app\(i)"
        case "DerivedData":
            s = "SampleApp\(next("dd"))-" + String("abcdefghijklmnopqrstuvwxyzab".shuffled().prefix(28))
        case "Downloads":
            let ext = (n as NSString).pathExtension
            s = "Installer \(next("dl"))" + (ext.isEmpty ? "" : "." + ext)
        default:
            if depth <= 1 {
                let i = next("top")
                s = i <= Self.topLevel.count ? Self.topLevel[i - 1] : "Folder \(i)"
            } else {
                s = "sample-\(next("any"))"
            }
        }
        map[parent + "/" + n] = s
        return s
    }

    func path(_ p: String) -> String {
        var prefix = ""
        var rest = p
        for root in ["/System/Volumes/Data" + realHome, realHome] where p == root || p.hasPrefix(root + "/") {
            prefix = (root == realHome ? "" : "/System/Volumes/Data") + sampleHome
            rest = String(p.dropFirst(root.count))
            break
        }
        if prefix.isEmpty {
            // Outside the home folder: keep the system's own names, replace the rest.
            var out: [String] = []
            var parent = ""
            for (d, c) in p.split(separator: "/").map(String.init).enumerated() {
                let n = (d < 3 && ["System", "Volumes", "Data"].contains(c)) || Self.keep.contains(c) ? c : name(c, parent: parent, depth: 9)
                out.append(n); parent = c
            }
            return "/" + out.joined(separator: "/")
        }
        var out: [String] = []
        var parent = "~"
        for (d, c) in rest.split(separator: "/").map(String.init).enumerated() {
            out.append(name(c, parent: parent, depth: d + 1))
            parent = c
        }
        return prefix + (out.isEmpty ? "" : "/" + out.joined(separator: "/"))
    }

    func findings(_ f: [Finding]) -> [Finding] {
        f.map { var g = $0; g.data = g.data.isEmpty ? [] : ["Sample App"]; return g }
    }
}

// MARK: drawing

@MainActor func render<V: View>(_ view: V, _ name: String, dark: Bool, height: CGFloat? = nil, scale: CGFloat = scale,
                                top: CGFloat? = nil) {
    let sized = view
        .environment(\.colorScheme, dark ? .dark : .light)
        .frame(width: 1000, height: height)
    let r = ImageRenderer(content: sized)
    r.scale = scale
    r.proposedSize = ProposedViewSize(width: 1000, height: height)
    guard var cg = r.cgImage else { print("could not draw \(name)"); return }
    // The top of a tall page, as the window shows it when it opens.
    if let top, CGFloat(cg.height) > top * scale, let c = cg.cropping(to: CGRect(x: 0, y: 0, width: cg.width, height: Int(top * scale))) { cg = c }
    let rep = NSBitmapImageRep(cgImage: cg)
    guard let png = rep.representation(using: .png, properties: [:]) else { return }
    let path = outDir + "/" + name + ".png"
    try? png.write(to: URL(fileURLWithPath: path))
    print("\(path): \(cg.width)x\(cg.height), \(png.count / 1024) KB")
}

@MainActor func window(_ model: AppModel) -> some View {
    RootView(model: model).drawnOffscreen()
}

let realHome = NSHomeDirectory()
let sampler = Sampler(realHome: realHome)
let noop: @Sendable (URL) -> Void = { _ in }

// MARK: Overview and Junk from this Mac, read-only

let live = try Services.live(home: realHome, openSettings: noop)
let t0 = monotonicSeconds()
var (ov, realFolders) = try live.overviewWithFolders!()
print(String(format: "overview read in %.2f s, %d folders kept for the Map", monotonicSeconds() - t0, realFolders?.count ?? 0))
let folders = realFolders?.renamed({ sampler.path($0) }, home: sampler.sampleHome)
for b in ov.bands.indices {
    for p in ov.bands[b].parts.indices { ov.bands[b].parts[p].path = sampler.path(ov.bands[b].parts[p].path) }
}
ov.scanRoot = sampler.path(ov.scanRoot)

let t1 = monotonicSeconds()
var report = try live.junkReport()
let realSizes = live.privateSizes(report.groups.flatMap { $0.items.filter { $0.blockers.isEmpty }.map(\.path) })
print(String(format: "junk read in %.2f s", monotonicSeconds() - t1))
var sizes: [String: Int64?] = [:]
for (k, v) in realSizes { sizes[sampler.path(k)] = v }
report.home = sampler.sampleHome
for g in report.groups.indices {
    for i in report.groups[g].items.indices {
        report.groups[g].items[i].path = sampler.path(report.groups[g].items[i].path)
        report.groups[g].items[i].blockers = sampler.findings(report.groups[g].items[i].blockers)
        report.groups[g].items[i].cautions = sampler.findings(report.groups[g].items[i].cautions)
        if report.groups[g].items[i].ownerBundleId != nil { report.groups[g].items[i].ownerBundleId = "com.example.app" }
    }
    report.groups[g].refused = []
    if report.groups[g].command != nil { report.groups[g].command!.blockers = sampler.findings(report.groups[g].command!.blockers) }
}

var sample = live
sample.home = sampler.sampleHome
// The drawn models never remove: their engine is refused.
sample.engine = { _ in nil }

for dark in [false, true] {
    let suffix = dark ? "dark" : "light"
    let m = AppModel(overview: OverviewModel(services: sample, overview: ov, folders: folders), junk: JunkModel(services: sample), tab: .overview)
    m.junk.apply(report, privateSizes: sizes)
    await m.refreshMap()
    // The window as it opens: the Map, with the bands below the fold.
    render(window(m), "overview-\(suffix)", dark: dark, top: 660)
    if dark, let tree = m.map.tree, let files = tree.children.first(where: { $0.kind == .yourFiles }) ?? tree.children.first {
        // Zoomed into a group, with the hover card on its largest block.
        m.map.zoom(to: files.id)
        let l = MapLayoutEngine.layout(root: tree, focus: files.id, bounds: CGRect(x: 0, y: 0, width: 672, height: 420))
        if let b = l.blocks.first(where: { $0.level == 1 }) {
            m.map.hover = MapHover(id: b.id, name: b.name, size: b.sizeText, place: b.place, kind: b.kind,
                                   point: CGPoint(x: b.rect.midX, y: b.rect.minY + 40))
        }
        render(window(m), "map-zoomed-dark", dark: true, top: 660)
        m.map.hover = nil
        m.map.zoom(to: tree.id)
    }
    if let g = report.groups.first(where: { $0.ruleId == "user-caches" && !$0.items.isEmpty }) { m.junk.expanded.insert(g.ruleId) }
    m.tab = .junk
    render(window(m), "junk-\(suffix)", dark: dark)
}
let files = AppModel(overview: OverviewModel(services: sample, overview: ov), junk: JunkModel(services: sample), tab: .files)
render(window(files), "files-light", dark: false, height: 660)

// MARK: the steps of a clean, in a temporary folder

let tmp = (NSTemporaryDirectory() as NSString).appendingPathComponent("oortclean-shots-" + UUID().uuidString)
let home = tmp + "/home"
func write(_ rel: String, mb: Int) {
    let p = home + "/" + rel
    try! FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: p, contents: Data(repeating: 0x5A, count: mb << 20))
}
func seed() {
    write("Library/Caches/com.example.browser/cache.db", mb: 24)
    write("Library/Caches/com.example.music/artwork.bin", mb: 12)
    write("Library/Caches/com.example.editor/index.bin", mb: 6)
    write("Library/Developer/Xcode/DerivedData/SampleApp-abcdefghijklmnop/Build/out.o", mb: 40)
}
seed()

let sandbox = try Services.live(home: resolved(home), openSettings: noop)
for (dark, stage) in [(false, 0), (true, 1)] {
    let suffix = dark ? "dark" : "light"
    seed()
    let m = AppModel(overview: OverviewModel(services: sandbox, overview: ov), junk: JunkModel(services: sandbox), tab: .junk)
    await m.junk.scan()
    // Owner commands act on the whole Mac. They are refused here anyway; untick them so the card shows none.
    m.junk.tickedCommands = []
    m.junk.askToClean()
    if stage == 0 { render(window(m), "clean-confirm-\(suffix)", dark: dark, height: 660) }
    await m.junk.confirmClean()
    if stage == 0 { render(window(m), "clean-moved-\(suffix)", dark: dark, height: 660) }
    await m.junk.keep()
    if stage == 1 { render(window(m), "recently-removed-\(suffix)", dark: dark) }
    if let h = m.junk.held.first { await m.junk.freeNow(h.folder) }
    if stage == 1 { render(window(m), "clean-freed-\(suffix)", dark: dark, height: 660) }
}

try? FileManager.default.removeItem(atPath: tmp)
print("removed \(tmp)")

func resolved(_ p: String) -> String {
    var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
    return realpath(p, &buf) != nil ? String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) : p
}
