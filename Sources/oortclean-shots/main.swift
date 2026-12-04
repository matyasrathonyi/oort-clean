// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// oortclean-shots: draws each screen off screen to PNG, for review. It opens no window and takes no focus.
// Overview and Junk use read-only data from this Mac, with every personal file and folder name replaced by sample
// names before drawing. The steps of a clean are drawn from a real clean inside a temporary folder this tool makes
// and removes; nothing outside it is moved.
//
// usage: oortclean-shots <output folder> [--scale N]

import AppKit
import Darwin
import Foundation
import OortCleanCore
import OortCleanUI
import SwiftUI

var args = Array(CommandLine.arguments.dropFirst())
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

@MainActor func render<V: View>(_ view: V, _ name: String, dark: Bool, height: CGFloat? = nil, scale: CGFloat = scale) {
    let sized = view
        .environment(\.colorScheme, dark ? .dark : .light)
        .frame(width: 1000, height: height)
    let r = ImageRenderer(content: sized)
    r.scale = scale
    r.proposedSize = ProposedViewSize(width: 1000, height: height)
    guard let cg = r.cgImage else { print("could not draw \(name)"); return }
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
var ov = try live.overview()
print(String(format: "overview read in %.2f s", monotonicSeconds() - t0))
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
    let m = AppModel(overview: OverviewModel(services: sample, overview: ov), junk: JunkModel(services: sample), tab: .overview)
    // The whole Overview is tall; a smaller scale keeps the file under 500 KB.
    render(window(m), "overview-\(suffix)", dark: dark, scale: min(scale, 1.25))
    m.junk.apply(report, privateSizes: sizes)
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
