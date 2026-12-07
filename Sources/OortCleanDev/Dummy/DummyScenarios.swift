// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The made-up Macs the Dev build's dummy mode can start from. Every name is made up; no path is read.

import Foundation
import OortCleanCore
import OortCleanUI

/// The Junk rules as the dummy report shows them. Their ids are the real rules' ids; the text is short sample text.
enum DummyRules {
    static let all: [DummyRule] = [
        DummyRule(id: "xcode-derived-data", group: "Developer leftovers", title: "Xcode build data (DerivedData)",
                  what: "What Xcode writes while it builds.", why: "Xcode builds it again the next time a project opens.",
                  mustBeClosed: ["Xcode"], tickedByDefault: true),
        DummyRule(id: "xcode-device-support-ios", group: "Developer leftovers", title: "Old iOS device support",
                  what: "Symbols Xcode copied from phones it has seen.", why: "Xcode copies them again when that phone is plugged in.",
                  mustBeClosed: ["Xcode"], tickedByDefault: true),
        DummyRule(id: "simulators-unavailable", group: "Developer leftovers", title: "Unavailable simulators",
                  what: "Simulators of iOS versions no longer installed.", why: "They cannot run; Xcode makes new ones when asked.",
                  mustBeClosed: ["Simulator"], tickedByDefault: true,
                  command: ("/usr/bin/xcrun", ["simctl", "delete", "unavailable"])),
        DummyRule(id: "project-artifacts", group: "Developer leftovers", title: "Stale project folders",
                  what: "Build folders of projects untouched for months.", why: "The project's own build makes them again.",
                  tickedByDefault: false),
        DummyRule(id: "go-build-cache", group: "Package-manager caches", title: "Go build cache",
                  what: "Compiled packages Go keeps.", why: "Go compiles them again when needed.", mustBeClosed: ["Go"],
                  tickedByDefault: true, command: ("/opt/homebrew/bin/go", ["clean", "-cache"])),
        DummyRule(id: "uv-cache-prune", group: "Package-manager caches", title: "uv cache, unused entries",
                  what: "Python packages uv downloaded.", why: "uv downloads them again when a project needs them.",
                  mustBeClosed: ["uv"], tickedByDefault: true, command: ("/opt/homebrew/bin/uv", ["cache", "prune"])),
        DummyRule(id: "homebrew-cleanup", group: "Package-manager caches", title: "Homebrew downloads and old versions",
                  what: "Old downloads and versions Homebrew keeps.", why: "Homebrew downloads a package again when it needs it.",
                  mustBeClosed: ["Homebrew"], tickedByDefault: false, command: ("/opt/homebrew/bin/brew", ["cleanup", "--prune=30"])),
        DummyRule(id: "user-caches", group: "Caches", title: "App caches",
                  what: "Files apps keep to start faster.", why: "Each app makes its cache again as it runs.", tickedByDefault: true),
        DummyRule(id: "trash", group: "Trash", title: "Trash", what: "What is in the Trash now.", why: "It does not come back.",
                  tickedByDefault: false, refused: [DummyDisk.home + "/.Trash"]),
        DummyRule(id: "old-installers", group: "Old installers", title: "Old installers in Downloads",
                  what: "Disk images and installers in Downloads.", why: "They can be downloaded again.", tickedByDefault: false),
    ]
}

/// The first-launch choice on the made-up Mac: how long the person takes in System Settings, and macOS's answers
/// when the app asks for Desktop, Documents and Downloads one by one.
public struct DummyAccess: Sendable {
    /// Seconds after System Settings opens at Full Disk Access until access appears. Nil: it never appears, as when
    /// the person turns nothing on (the waiting screen then offers to open the app again).
    public var grantAfter: Double?
    /// The folders macOS refuses, by name. The rest are allowed.
    public var refuse: Set<String> = []
    /// Seconds the person takes to answer one of macOS's questions.
    public var answerSeconds: Double = 1.4
}

/// An app on the made-up Mac, or what a removed app left behind, as the Apps tab reads it.
public struct DummyApp: Sendable {
    public struct Part: Sendable {
        public var place: String
        public var title: String
        public var path: String
        public var evidence: AppEvidence
    }
    public var name: String
    public var bundleId: String
    public var version: String = "1.0"
    public var running = false
    public var parts: [Part]
    /// Why nothing of it can go (Apple's, running, protected), as the app's reader says it. Nil: it can go.
    public var notRemovable: String? = nil
}

/// A made-up Mac: its disk, its Junk, its chosen folders and what goes wrong.
public struct DummyScenario: Sendable {
    public enum Kind: String, CaseIterable, Sendable, Identifiable {
        case typical256, big2TB, ownFiles, developer, firstLaunch, nothingLeft, partlyHidden, skippedAndFailed
        case accessChoice, accessOneRefused, accessAllRefused
        case systemSnapshots, systemUpdate, systemUnexplained
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .typical256: "A 256 GB Mac, nearly full"
            case .big2TB: "A 2 TB Mac with little junk"
            case .ownFiles: "A full Mac of photos and films, little junk"
            case .developer: "A developer's Mac, large build leftovers"
            case .firstLaunch: "First launch, no saved scan"
            case .nothingLeft: "Nothing left that can go"
            case .partlyHidden: "Part of the disk cannot be seen"
            case .skippedAndFailed: "A clean with skipped and failed items"
            case .accessChoice: "First launch: the access choice, everything allowed"
            case .accessOneRefused: "First launch: folder by folder, Documents refused"
            case .accessAllRefused: "First launch: every request refused"
            case .systemSnapshots: "System Data: 60 GB of local snapshots"
            case .systemUpdate: "System Data: a macOS update waiting"
            case .systemUnexplained: "System Data: most not looked at, no full access"
            }
        }

        /// The Dev window's groups of scenarios, in the order its menu shows them.
        public enum Group: String, CaseIterable, Sendable, Identifiable {
            case macs = "Macs", firstLaunch = "First launch", systemData = "System Data", edgeCases = "Edge cases"
            public var id: String { rawValue }
            public var kinds: [Kind] { Kind.allCases.filter { $0.group == self } }
        }

        public var group: Group {
            switch self {
            case .typical256, .big2TB, .ownFiles, .developer: .macs
            case .firstLaunch, .accessChoice, .accessOneRefused, .accessAllRefused: .firstLaunch
            case .systemSnapshots, .systemUpdate, .systemUnexplained: .systemData
            case .nothingLeft, .partlyHidden, .skippedAndFailed: .edgeCases
            }
        }

        /// One line for the Dev window: what this made-up Mac is for.
        public var detail: String {
            switch self {
            case .typical256: "A 256 GB disk, nearly full: the common case."
            case .big2TB: "A large disk with little junk."
            case .ownFiles: "The disk is full of photos and films, with little junk."
            case .developer: "Large build leftovers to review."
            case .firstLaunch: "No saved Map yet: the first scan runs from nothing."
            case .accessChoice: "The first-launch question about access, with every folder allowed."
            case .accessOneRefused: "Folder by folder, with Documents refused."
            case .accessAllRefused: "Every request refused: what the app can still show."
            case .systemSnapshots: "System Data is mostly local snapshots."
            case .systemUpdate: "System Data holds a downloaded macOS update."
            case .systemUnexplained: "Without full access, most of System Data cannot be looked at."
            case .nothingLeft: "Everything that could go is gone."
            case .partlyHidden: "Some folders could only be read in part."
            case .skippedAndFailed: "A clean where some items are skipped and some fail."
            }
        }
    }

    public struct Held: Sendable {
        public var daysAgo: Double
        public var leaves: [DummyLeaf]
    }

    public var kind: Kind
    public var capacity: Int64 = 0
    /// macOS and the other volumes that share the container.
    public var otherVolumes: Int64 = 0
    public var notVisible: Int64 = 0
    public var purgeable: Int64 = 1_500_000_000
    public var leaves: [DummyLeaf] = []
    public var tops: [(kind: MapKind, path: String)] = []
    /// Folders below the top folders that the Map and Files show, each inside another listed folder.
    public var folders: [String] = []
    public var held: [Held] = []
    public var chosenFolders: [String] = []
    /// False for a first launch: the Map comes from a first-ever scan.
    public var savedMap = true
    public var fullDiskAccess = true
    public var fullDiskAccessPlaces: [(path: String, bytes: Int64)] = []
    /// Top folders the scan could read only in part.
    public var hidden: Set<String> = []
    /// Junk items whose app is running, by path: they cannot be ticked.
    public var blocked: [String: String] = [:]
    /// Junk items not ticked by default, with the reason.
    public var cautioned: [String: String] = [:]
    public var trouble = DummyTrouble()
    /// Folders Files may not open.
    public var unreadable: Set<String> = []
    public var apps: [DummyApp] = []
    /// What removed apps left behind: `name` is empty, `bundleId` names the app that is gone.
    public var leftovers: [DummyApp] = []
    /// The first-launch choice and how macOS answers. Nil: the scenario starts after the choice, as it says in
    /// `fullDiskAccess`.
    public var access: DummyAccess?
    /// Local snapshots, by name. macOS gives no size: their space is in `notVisible`.
    public var snapshots: [String] = []

    public static func make(_ k: Kind) -> DummyScenario {
        var b = Builder(kind: k)
        switch k {
        case .typical256, .firstLaunch, .skippedAndFailed, .accessChoice, .accessOneRefused, .accessAllRefused: b.typical256()
        case .big2TB: b.big2TB()
        case .ownFiles: b.ownFiles()
        case .developer: b.developer()
        case .nothingLeft: b.nothingLeft()
        case .partlyHidden: b.partlyHidden()
        case .systemSnapshots: b.systemSnapshots()
        case .systemUpdate: b.systemUpdate()
        case .systemUnexplained: b.systemUnexplained()
        }
        switch k {
        case .accessChoice: b.s.access = DummyAccess(grantAfter: 4)
        case .accessOneRefused: b.s.access = DummyAccess(grantAfter: 4, refuse: ["Documents"])
        case .accessAllRefused: b.s.access = DummyAccess(grantAfter: nil, refuse: Set(AccessModel.folders))
        default: break
        }
        if k == .firstLaunch || b.s.access != nil {
            b.s.savedMap = false
            b.s.held = []
            b.s.chosenFolders = []
        }
        if k == .skippedAndFailed {
            b.s.trouble.skipUnder = [(b.p("~/Library/Caches/com.example.browser"), "Browser"), (b.p("~/Library/Caches/com.example.chat"), "Chat")]
            b.s.trouble.fail = [b.p("~/Library/Developer/Xcode/DerivedData/Notes-bqkcmwz")]
        }
        return b.finish()
    }

    /// A builder that keeps the arithmetic in one place: sizes in GB, paths with "~" for the made-up home.
    struct Builder {
        var s: DummyScenario
        var free: Double = 10
        init(kind: Kind) { s = DummyScenario(kind: kind) }

        func p(_ rel: String) -> String { rel.hasPrefix("~") ? DummyDisk.home + rel.dropFirst() : rel }
        static func b(_ gb: Double) -> Int64 { Int64(gb * 1_000_000_000) }

        mutating func top(_ k: MapKind, _ rel: String, filler gb: Double = 0, subs: [(String, Double)] = []) {
            s.tops.append((k, p(rel)))
            if gb > 0 { fill(rel, gb) }
            for (sub, g) in subs { folder(rel + "/" + sub, filler: g) }
        }
        mutating func folder(_ rel: String, filler gb: Double = 0) {
            if !s.folders.contains(p(rel)) { s.folders.append(p(rel)) }
            if gb > 0 { fill(rel, gb) }
        }
        mutating func fill(_ rel: String, _ gb: Double) {
            s.leaves.append(DummyLeaf(path: p(rel) + "/(smaller items)", bytes: Self.b(gb), role: .filler))
        }
        mutating func junk(_ rule: String, _ rel: String, _ gb: Double) {
            s.leaves.append(DummyLeaf(path: p(rel), bytes: Self.b(gb), role: .junk(rule: rule)))
        }
        mutating func command(_ rule: String, _ rel: String, _ gb: Double) {
            s.leaves.append(DummyLeaf(path: p(rel), bytes: Self.b(gb), role: .commandTarget(rule: rule)))
        }
        mutating func file(_ rel: String, _ gb: Double, daysAgo: Int, recent: Bool = false) {
            s.leaves.append(DummyLeaf(path: p(rel), bytes: Self.b(gb), role: .file(modifiedDaysAgo: daysAgo), recent: recent))
        }
        /// A place only Full Disk Access can read: named with it, inside the remainder without it.
        mutating func fullDiskAccessPlace(_ k: MapKind, _ rel: String, _ gb: Double) {
            s.fullDiskAccessPlaces.append((p(rel), Self.b(gb)))
            if s.fullDiskAccess { top(k, rel, filler: gb) } else { s.notVisible += Self.b(gb) }
        }

        mutating func finish() -> DummyScenario {
            let named = s.leaves.reduce(0) { $0 + $1.bytes } + s.held.flatMap(\.leaves).reduce(0) { $0 + $1.bytes }
            // What no scan sees makes up the rest, so the free space comes out as the scenario says.
            s.notVisible = max(s.notVisible, s.capacity - s.otherVolumes - named - Self.b(free))
            return s
        }

        mutating func library(appSupport: [(String, Double)], cachesFiller: Double, logs: Double) {
            top(.apps, "~/Library/Application Support", filler: 1.2, subs: appSupport)
            top(.system, "~/Library/Caches", filler: cachesFiller)
            top(.system, "~/Library/Logs", filler: logs)
        }

        mutating func xcode(derived: [(String, Double)], deviceSupport: [(String, Double)], simulators: Double, filler: Double) {
            top(.developer, "~/Library/Developer", filler: filler)
            folder("~/Library/Developer/Xcode", filler: 0.4)
            folder("~/Library/Developer/Xcode/DerivedData")
            folder("~/Library/Developer/Xcode/iOS DeviceSupport")
            folder("~/Library/Developer/CoreSimulator", filler: 1.1)
            for (n, g) in derived { junk("xcode-derived-data", "~/Library/Developer/Xcode/DerivedData/" + n, g) }
            for (n, g) in deviceSupport { junk("xcode-device-support-ios", "~/Library/Developer/Xcode/iOS DeviceSupport/" + n, g) }
            if simulators > 0 { command("simulators-unavailable", "~/Library/Developer/CoreSimulator/Devices", simulators) }
        }

        /// The apps in /Applications. Each is an app the Apps tab lists, with its support files and caches when the
        /// scenario adds them with `support`.
        mutating func apps(_ list: [(String, Double)], filler: Double) {
            top(.apps, "/Applications", filler: filler, subs: list)
            for (name, _) in list where name.hasSuffix(".app") {
                let n = String(name.dropLast(4))
                s.apps.append(DummyApp(name: n, bundleId: Self.id(n), parts: [
                    DummyApp.Part(place: "app-bundle", title: "The app", path: "/Applications/" + name, evidence: .appBundle),
                    DummyApp.Part(place: "app-support", title: "Support files", path: p("~/Library/Application Support/" + Self.id(n)), evidence: .identifierName),
                    DummyApp.Part(place: "app-caches", title: "Caches", path: p("~/Library/Caches/" + Self.id(n)), evidence: .identifierName),
                ]))
            }
        }

        static func id(_ name: String) -> String { "com.example." + name.lowercased().filter { $0.isLetter || $0.isNumber } }

        /// An app's support folder, named by its identifier.
        mutating func support(_ app: String, _ gb: Double) {
            folder("~/Library/Application Support/" + Self.id(app), filler: gb)
        }

        /// What a removed app left behind in Application Support and Caches.
        mutating func leftover(_ name: String, support: Double, caches: Double) {
            let id = Self.id(name)
            folder("~/Library/Application Support/" + id, filler: support)
            folder("~/Library/Caches/" + id, filler: caches)
            s.leftovers.append(DummyApp(name: "", bundleId: id, parts: [
                DummyApp.Part(place: "app-support", title: "Support files", path: p("~/Library/Application Support/" + id), evidence: .identifierName),
                DummyApp.Part(place: "app-caches", title: "Caches", path: p("~/Library/Caches/" + id), evidence: .identifierName),
            ]))
        }

        mutating func running(_ name: String) {
            if let i = s.apps.firstIndex(where: { $0.name == name }) { s.apps[i].running = true }
        }

        // MARK: the Macs

        mutating func typical256() {
            s.capacity = 245_107_195_904
            s.otherVolumes = Self.b(17.6)
            free = 9.4
            top(.yourFiles, "~/Pictures", filler: 4.1, subs: [("Photos Library.photoslibrary", 44.8)])
            top(.yourFiles, "~/Movies", filler: 0.3)
            file("~/Movies/Wedding edit final.mov", 8.4, daysAgo: 410)
            file("~/Movies/Drone footage 4K.mov", 6.1, daysAgo: 520)
            file("~/Movies/Birthday clip.mp4", 1.7, daysAgo: 40)
            top(.yourFiles, "~/Documents", filler: 3.6, subs: [("Work", 5.2), ("Taxes", 0.4)])
            file("~/Documents/Archive 2019.zip", 3.8, daysAgo: 900)
            file("~/Documents/Scans of letters.pdf", 0.9, daysAgo: 300)
            file("~/Documents/Work/Quarterly deck.key", 1.3, daysAgo: 12)
            top(.yourFiles, "~/Downloads", filler: 4.4)
            file("~/Downloads/Holiday footage.mov", 3.2, daysAgo: 400)
            file("~/Downloads/Dataset sample.zip", 4.6, daysAgo: 220)
            file("~/Downloads/Course recording.mp4", 2.3, daysAgo: 30)
            file("~/Downloads/Screen Recording 2026-12-04.mov", 1.1, daysAgo: 0, recent: true)
            // Copies for the Duplicates state: the same name with " copy" or " (1)" and the same size.
            // Their 4.9 GB come out of the filler of Movies and Downloads, so the disk's figures stay as they were.
            file("~/Movies/Holiday footage.mov", 3.2, daysAgo: 430)
            file("~/Downloads/Birthday clip (1).mp4", 1.7, daysAgo: 38)
            junk("old-installers", "~/Downloads/Photo Studio 4.2.dmg", 1.4)
            junk("old-installers", "~/Downloads/Code Editor 2.1.dmg", 0.7)
            top(.yourFiles, "~/Desktop", filler: 1.9)
            file("~/Desktop/Presentation draft.key", 1.1, daysAgo: 60)
            top(.yourFiles, "~/Music", filler: 6.0)
            xcode(derived: [("WeatherApp-fxzqhcrd", 2.1), ("Notes-bqkcmwz", 1.3), ("sample-app-gkdpywe", 0.6)],
                  deviceSupport: [("iOS 26.1", 4.3)], simulators: 5.8, filler: 0.8)
            top(.developer, "~/Developer", filler: 6.2, subs: [("website", 1.4), ("sample-app", 0.8)])
            junk("project-artifacts", "~/Developer/website/node_modules", 0.9)
            top(.developer, "~/.Trash")
            junk("trash", "~/.Trash/Old project.zip", 0.8)
            junk("trash", "~/.Trash/Screenshots", 0.3)
            apps([("Video Editor.app", 6.8), ("Office", 4.4), ("Photo Studio.app", 3.9), ("Music Maker.app", 2.9), ("Browser.app", 0.7)], filler: 8.6)
            library(appSupport: [("Browser", 3.1), ("Music Maker", 2.2), ("Chat", 1.6)], cachesFiller: 1.9, logs: 1.1)
            junk("user-caches", "~/Library/Caches/com.example.browser", 2.4)
            junk("user-caches", "~/Library/Caches/com.example.videoeditor", 1.9)
            junk("user-caches", "~/Library/Caches/com.example.music", 0.8)
            junk("user-caches", "~/Library/Caches/com.example.chat", 0.6)
            junk("user-caches", "~/Library/Caches/com.example.maps", 0.35)
            command("homebrew-cleanup", "~/Library/Caches/Homebrew", 1.2)
            s.blocked[p("~/Library/Caches/com.example.videoeditor")] = "Video Editor"
            support("Video Editor", 1.4)
            support("Photo Studio", 0.6)
            support("Music Maker", 0.9)
            running("Video Editor")
            leftover("Old Game", support: 1.8, caches: 0.4)
            leftover("Trial Editor", support: 0.3, caches: 0.15)
            top(.system, "/Library", filler: 6.2)
            top(.system, "/private", filler: 3.8)
            fullDiskAccessPlace(.apps, "~/Library/Containers", 7.4)
            fullDiskAccessPlace(.apps, "~/Library/Group Containers", 2.3)
            fullDiskAccessPlace(.system, "~/Library/Mail", 1.9)
            fullDiskAccessPlace(.system, "~/Library/Messages", 0.8)
            s.held = [Held(daysAgo: 2, leaves: [
                DummyLeaf(path: p("~/Library/Caches/com.example.photostudio"), bytes: Self.b(1.6), role: .junk(rule: "user-caches")),
                DummyLeaf(path: p("~/Library/Caches/com.example.game"), bytes: Self.b(0.9), role: .junk(rule: "user-caches")),
            ])]
            s.chosenFolders = [p("~/Downloads"), p("~/Movies")]
        }

        mutating func big2TB() {
            s.capacity = 1_995_218_165_760
            s.otherVolumes = Self.b(19.2)
            free = 940
            top(.yourFiles, "~/Movies", filler: 312, subs: [("Projects", 64)])
            file("~/Movies/Projects/Documentary master.mov", 38, daysAgo: 700)
            file("~/Movies/Interview cam A.braw", 21, daysAgo: 380)
            file("~/Movies/Interview cam B.braw", 19, daysAgo: 380)
            top(.yourFiles, "~/Pictures", filler: 12, subs: [("Photos Library.photoslibrary", 176)])
            top(.yourFiles, "~/Virtual Machines", filler: 4)
            file("~/Virtual Machines/Linux test.utm", 64, daysAgo: 95)
            file("~/Virtual Machines/Old macOS.utm", 52, daysAgo: 610)
            top(.yourFiles, "~/Documents", filler: 22)
            top(.yourFiles, "~/Downloads", filler: 6.5)
            file("~/Downloads/Camera firmware.zip", 0.4, daysAgo: 200)
            file("~/Downloads/Sample footage.mov", 11.2, daysAgo: 3, recent: true)
            top(.yourFiles, "~/Music", filler: 41)
            apps([("Video Editor.app", 6.8), ("Pro Audio.app", 9.4), ("Office", 4.4), ("Game", 31.0)], filler: 9.1)
            library(appSupport: [("Video Editor", 14.2), ("Pro Audio", 22.4)], cachesFiller: 2.6, logs: 0.6)
            junk("user-caches", "~/Library/Caches/com.example.browser", 0.21)
            junk("user-caches", "~/Library/Caches/com.example.maps", 0.12)
            junk("user-caches", "~/Library/Caches/com.example.news", 0.08)
            support("Pro Audio", 18.6)
            support("Game", 4.2)
            top(.developer, "~/.Trash")
            junk("trash", "~/.Trash/Untitled export.mov", 0.11)
            top(.system, "/Library", filler: 9.8)
            top(.system, "/private", filler: 5.1)
            fullDiskAccessPlace(.apps, "~/Library/Containers", 12.6)
            fullDiskAccessPlace(.system, "~/Library/Mail", 6.2)
            s.chosenFolders = [p("~/Movies")]
        }

        /// A 256 GB Mac filled by the person's own photos and films: little rebuilds by itself, so the cleaner cannot
        /// help much, and the Overview shows the line offering oort (SPEC section 7).
        mutating func ownFiles() {
            s.capacity = 245_107_195_904
            s.otherVolumes = Self.b(17.4)
            free = 6.2
            top(.yourFiles, "~/Pictures", filler: 3.2, subs: [("Photos Library.photoslibrary", 71.5)])
            top(.yourFiles, "~/Movies", filler: 2.4, subs: [("Family", 18.6)])
            file("~/Movies/Family/Summer 2025.mov", 9.8, daysAgo: 470)
            file("~/Movies/Family/First steps.mov", 4.2, daysAgo: 610)
            file("~/Movies/Concert recording.mov", 6.7, daysAgo: 380)
            top(.yourFiles, "~/Documents", filler: 9.4, subs: [("Scans", 3.1)])
            file("~/Documents/Old phone backup.zip", 11.3, daysAgo: 820)
            top(.yourFiles, "~/Downloads", filler: 2.2)
            file("~/Downloads/Wedding photos.zip", 7.6, daysAgo: 300)
            top(.yourFiles, "~/Desktop", filler: 1.1)
            top(.yourFiles, "~/Music", filler: 14.8)
            apps([("Photo Studio.app", 3.9), ("Office", 4.4), ("Browser.app", 0.7)], filler: 7.9)
            library(appSupport: [("Browser", 2.4), ("Photo Studio", 1.3)], cachesFiller: 1.6, logs: 0.6)
            junk("user-caches", "~/Library/Caches/com.example.browser", 0.42)
            junk("user-caches", "~/Library/Caches/com.example.photostudio", 0.19)
            top(.developer, "~/.Trash")
            junk("trash", "~/.Trash/Untitled.png", 0.03)
            top(.system, "/Library", filler: 6.4)
            top(.system, "/private", filler: 3.5)
            fullDiskAccessPlace(.apps, "~/Library/Containers", 4.6)
            fullDiskAccessPlace(.system, "~/Library/Mail", 2.1)
            s.chosenFolders = [p("~/Movies")]
        }

        mutating func developer() {
            s.capacity = 994_662_584_320
            s.otherVolumes = Self.b(18.9)
            free = 68
            let derived: [(String, Double)] = [("oort-dpqhzkfw", 11.8), ("server-tools-awcxmepu", 8.6), ("ios-client-gfnrbhjq", 7.9),
                                               ("WeatherApp-fxzqhcrd", 5.4), ("website-preview-lzvytwke", 4.1), ("sample-app-gkdpywe", 3.3),
                                               ("Playground-hqjmnrsv", 2.9), ("Notes-bqkcmwz", 2.6), ("scratch-ytvbnmda", 1.4)]
            xcode(derived: derived, deviceSupport: [("iOS 26.1", 7.8), ("iOS 25.4", 7.1), ("iOS 25.0", 6.9)], simulators: 27.6, filler: 4.4)
            top(.developer, "~/Developer", filler: 61, subs: [("ios-client", 6.2), ("server", 4.4), ("website", 2.2), ("datasets", 38.5)])
            junk("project-artifacts", "~/Developer/website/node_modules", 2.4)
            junk("project-artifacts", "~/Developer/server/target", 4.9)
            junk("project-artifacts", "~/Developer/ios-client/.build", 1.8)
            s.cautioned[p("~/Developer/ios-client/.build")] = "Changed 3 days ago"
            top(.developer, "~/.cache", filler: 1.2)
            command("uv-cache-prune", "~/.cache/uv", 2.1)
            top(.developer, "~/go", filler: 0.6)
            command("go-build-cache", "~/go/build-cache", 4.2)
            top(.developer, "/opt", filler: 11.4)
            top(.developer, "~/.Trash")
            junk("trash", "~/.Trash/old-build.zip", 2.2)
            top(.yourFiles, "~/Documents", filler: 18)
            top(.yourFiles, "~/Downloads", filler: 9)
            file("~/Downloads/Xcode beta.xip", 12.4, daysAgo: 120)
            file("~/Downloads/model-weights.bin", 7.9, daysAgo: 45)
            file("~/Downloads/conference-talk.mov", 2.6, daysAgo: 1, recent: true)
            junk("old-installers", "~/Downloads/Harbor.dmg", 0.9)
            top(.yourFiles, "~/Pictures", filler: 34)
            top(.yourFiles, "~/Movies", filler: 22)
            apps([("Xcode.app", 18.4), ("Xcode-beta.app", 17.9), ("Video Editor.app", 6.8), ("Office", 4.4)], filler: 12.6)
            library(appSupport: [("Code Editor", 3.4), ("Browser", 4.2)], cachesFiller: 3.1, logs: 2.8)
            junk("user-caches", "~/Library/Caches/com.example.browser", 1.8)
            junk("user-caches", "~/Library/Caches/com.example.codeeditor", 1.2)
            junk("user-caches", "~/Library/Caches/org.swift.swiftpm", 2.6)
            command("homebrew-cleanup", "~/Library/Caches/Homebrew", 3.4)
            support("Xcode-beta", 0.8)
            leftover("Old Simulator Tool", support: 2.6, caches: 0.9)
            top(.system, "/Library", filler: 8.2)
            top(.system, "/private", filler: 6.6)
            fullDiskAccessPlace(.apps, "~/Library/Containers", 31.0)
            fullDiskAccessPlace(.apps, "~/Library/Group Containers", 4.8)
            s.held = [
                Held(daysAgo: 8, leaves: [DummyLeaf(path: p("~/Library/Caches/com.example.oldtool"), bytes: Self.b(0.7), role: .junk(rule: "user-caches"))]),
                Held(daysAgo: 1, leaves: [
                    DummyLeaf(path: p("~/Library/Developer/Xcode/DerivedData/Prototype-wqkdjzyt"), bytes: Self.b(3.6), role: .junk(rule: "xcode-derived-data")),
                    DummyLeaf(path: p("~/Library/Developer/Xcode/DerivedData/Demo-pzkvmqxs"), bytes: Self.b(1.9), role: .junk(rule: "xcode-derived-data")),
                ]),
                Held(daysAgo: 0.2, leaves: [DummyLeaf(path: p("~/Downloads/old-render.mov"), bytes: Self.b(4.4), role: .file(modifiedDaysAgo: 300))]),
            ]
            s.chosenFolders = [p("~/Downloads")]
        }

        mutating func nothingLeft() {
            s.capacity = 494_384_795_648
            s.otherVolumes = Self.b(18.1)
            free = 212
            top(.yourFiles, "~/Pictures", filler: 3, subs: [("Photos Library.photoslibrary", 88)])
            top(.yourFiles, "~/Documents", filler: 24)
            top(.yourFiles, "~/Downloads", filler: 3.1)
            file("~/Downloads/Family video.mov", 2.2, daysAgo: 500)
            top(.yourFiles, "~/Movies", filler: 31)
            apps([("Office", 4.4), ("Photo Studio.app", 3.9), ("Browser.app", 0.7)], filler: 9)
            library(appSupport: [("Browser", 2.1)], cachesFiller: 1.4, logs: 0.5)
            top(.system, "/Library", filler: 6.0)
            top(.system, "/private", filler: 3.6)
            fullDiskAccessPlace(.apps, "~/Library/Containers", 5.2)
            s.chosenFolders = [p("~/Downloads")]
        }

        /// Sets the capacity so that `notVisible` GB are what no scan sees and the free space stays as set.
        mutating func fitCapacity(notVisible gb: Double) {
            let named = s.leaves.reduce(0) { $0 + $1.bytes } + s.held.flatMap(\.leaves).reduce(0) { $0 + $1.bytes }
            s.notVisible = Self.b(gb)
            s.capacity = s.otherVolumes + named + s.notVisible + Self.b(free)
        }

        /// A Mac whose System Data is mostly local snapshots: listed, never sized, inside what no scan sees.
        mutating func systemSnapshots() {
            typical256()
            free = 18
            s.snapshots = (0..<24).map { String(format: "com.apple.TimeMachine.2026-12-04-%02d0000.local", $0) }
                + ["com.apple.os.update-5C7A41F0B0E2"]
            s.purgeable = Self.b(58.6)
            fitCapacity(notVisible: 61.8)
        }

        /// A Mac with a macOS update downloaded and waiting to install.
        mutating func systemUpdate() {
            typical256()
            free = 12
            top(.system, "/System", filler: 0.4)
            folder("/System/Library")
            folder("/System/Library/AssetsV2")
            folder("/System/Library/AssetsV2/com_apple_MobileAsset_MacSoftwareUpdate", filler: 12.7)
            folder("/Library/Updates", filler: 0.6)
            fitCapacity(notVisible: 6.3)
        }

        /// No full access: most of System Data is in places the scan did not enter.
        mutating func systemUnexplained() {
            partlyHidden()
            s.hidden = []
            s.snapshots = ["com.apple.TimeMachine.2026-12-05-090000.local"]
            fitCapacity(notVisible: s.notVisible > 0 ? Double(s.notVisible) / 1e9 + 14 : 52)
        }

        mutating func partlyHidden() {
            s.fullDiskAccess = false
            s.capacity = 494_384_795_648
            s.otherVolumes = Self.b(18.4)
            free = 41
            top(.yourFiles, "~/Pictures", filler: 2.4, subs: [("Photos Library.photoslibrary", 96)])
            top(.yourFiles, "~/Documents", filler: 41)
            top(.yourFiles, "~/Desktop", filler: 2.6)
            file("~/Desktop/Mockups.sketch", 1.9, daysAgo: 400)
            file("~/Desktop/Screen recording.mov", 2.8, daysAgo: 20)
            top(.yourFiles, "~/Downloads", filler: 7.2)
            file("~/Downloads/Backup of old phone.zip", 14.1, daysAgo: 800)
            top(.yourFiles, "~/Movies", filler: 48)
            apps([("Video Editor.app", 6.8), ("Office", 4.4)], filler: 14)
            library(appSupport: [("Browser", 3.0), ("Video Editor", 6.1)], cachesFiller: 2.2, logs: 1.4)
            junk("user-caches", "~/Library/Caches/com.example.browser", 1.6)
            junk("user-caches", "~/Library/Caches/com.example.videoeditor", 2.2)
            junk("old-installers", "~/Downloads/Office Installer.pkg", 1.1)
            top(.developer, "~/.Trash")
            top(.system, "/Library", filler: 7.6)
            top(.system, "/private", filler: 2.1)
            s.hidden = [p("/private"), p("~/Library/Application Support")]
            fullDiskAccessPlace(.apps, "~/Library/Containers", 18.0)
            fullDiskAccessPlace(.apps, "~/Library/Group Containers", 6.4)
            fullDiskAccessPlace(.system, "~/Library/Mail", 9.3)
            fullDiskAccessPlace(.system, "~/Library/Messages", 3.1)
            fullDiskAccessPlace(.system, "~/Library/Safari", 0.6)
            fullDiskAccessPlace(.developer, "~/.Trash", 4.4)
            s.unreadable = [p("~/Documents")]
            s.chosenFolders = [p("~/Desktop"), p("~/Downloads")]
        }
    }
}
