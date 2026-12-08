// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Sample trees for the renders, the tests and the benchmark. Every name is made up; nothing is read from a disk.

import Foundation

public enum MapSamples {
    static let gb: Int64 = 1_000_000_000

    /// A Mac like the one in the prototype the owner chose, with made-up names and a few levels of folders.
    /// `cleaned` takes the blue blocks out and holds their bytes; `freed` takes the held bytes out too.
    public static func mac(cleaned: Bool = false, freed: Bool = false) -> MapNode {
        var rng = SampleRandom(seed: 7)
        func folder(_ path: String, _ name: String, _ gb10: Int64, _ kind: MapKind, depth: Int) -> MapNode {
            let bytes = gb10 * gb / 10
            guard depth > 0, bytes > gb / 2 else {
                return MapNode(id: mapID(path), name: name, bytes: bytes, kind: kind, place: MapFolders.place(kind))
            }
            // Split into a few parts, the largest first, the way real folders fall.
            var kids: [MapNode] = []
            var left = gb10
            let parts = 2 + rng.next(4)
            for i in 0..<parts where left > 2 {
                let share = i == parts - 1 ? left : max(1, left * Int64(30 + rng.next(35)) / 100)
                left -= share
                kids.append(folder(path + "/\(i)", sampleName(kind, i, &rng), share, kind, depth: depth - 1))
            }
            if left > 0 { kids.append(MapNode(id: mapID(path + "/rest"), name: "Smaller items", bytes: left * gb / 10, kind: kind, place: MapFolders.place(kind))) }
            return MapNode(id: mapID(path), name: name, bytes: kids.reduce(0) { $0 + $1.bytes }, kind: kind, place: MapFolders.place(kind), children: kids)
        }
        func group(_ k: MapKind, _ kids: [MapNode]) -> MapNode {
            let kids = kids.filter { $0.bytes > 0 }
            return MapNode(id: mapID("group:\(k)"), name: MapFolders.groupName(k), bytes: kids.reduce(0) { $0 + $1.bytes }, kind: k,
                           place: MapFolders.place(k), children: kids)
        }
        let buildLeft: Int64 = cleaned ? 0 : 220
        let cachesLeft: Int64 = cleaned ? 0 : 160
        var groups = [
            group(.yourFiles, [folder("~/Pictures", "~/Pictures", 810, .yourFiles, depth: 3),
                               folder("~/Movies", "~/Movies", 390, .yourFiles, depth: 2),
                               folder("~/Projects", "~/Projects", 280, .yourFiles, depth: 3),
                               folder("~/Archive", "~/Archive", 90, .yourFiles, depth: 2)]),
            group(.developer, [folder("~/Virtual machines", "~/Virtual machines", 270, .developer, depth: 2),
                               MapNode(id: mapID("~/Library/Developer\u{0}cango"), name: "Build leftovers", bytes: buildLeft * gb / 10,
                                       kind: .canGo, place: MapFolders.place(.canGo)),
                               folder("~/Developer", "~/Developer", 160, .developer, depth: 3),
                               folder("~/.agents", "Agent transcripts", 60, .developer, depth: 1)]),
            group(.apps, [folder("/Applications", "/Applications", 420, .apps, depth: 3),
                          folder("~/Library/Application Support", "~/Library/Application Support", 200, .apps, depth: 2)]),
            group(.system, [folder("/System", "macOS", 380, .system, depth: 1),
                            MapNode(id: mapID("~/Library/Caches\u{0}cango"), name: "Caches and logs", bytes: cachesLeft * gb / 10,
                                    kind: .canGo, place: MapFolders.place(.canGo)),
                            folder("/Library", "/Library", 70, .system, depth: 1)]),
        ]
        if cleaned && !freed {
            groups.append(MapNode(id: mapID("held"), name: MapFolders.groupName(.held), bytes: 38 * gb, kind: .held, place: MapFolders.place(.held)))
        }
        groups.append(MapNode(id: mapID("remainder"), name: MapFolders.groupName(.notVisible), bytes: 67 * gb, kind: .notVisible,
                              place: MapFolders.place(.notVisible)))
        return MapNode(id: MapAdapter.rootID, name: "Whole disk", bytes: groups.reduce(0) { $0 + $1.bytes }, kind: .system, children: groups)
    }

    /// The id of a group of the sample tree, for zooming.
    public static func groupID(_ k: MapKind) -> MapID { mapID("group:\(k)") }

    static func sampleName(_ k: MapKind, _ i: Int, _ rng: inout SampleRandom) -> String {
        let names: [String]
        switch k {
        case .yourFiles: names = ["Library export", "Trips", "Family", "Scans", "Raw", "Edits", "Clips", "Drafts", "Old Mac"]
        case .developer: names = ["sample-app", "website", "ios-client", "server", "scratch", "tools", "datasets", "models"]
        case .apps: names = ["Video Editor", "Photo Studio", "Code Editor", "Game", "Music Maker", "Browser", "Office"]
        case .system: names = ["Frameworks", "Fonts", "Updates", "Speech", "Components", "Extensions"]
        default: names = ["Part"]
        }
        return names[(i + rng.next(names.count)) % names.count]
    }

    /// A tree that draws about `blocks` blocks with `MapMetrics.dense`: eight groups, then folders four levels deep.
    public static func synthetic(blocks: Int, seed: UInt64 = 1, canGoEvery: Int = 9) -> MapNode {
        var rng = SampleRandom(seed: seed)
        var made = 0
        let kinds: [MapKind] = [.yourFiles, .developer, .apps, .system]
        // Branching so that eight groups with four levels below reach `blocks`.
        let branch = max(2, Int(pow(Double(max(8, blocks)) / 8, 1.0 / 4).rounded(.up)))
        func node(_ path: String, _ level: Int, _ kind: MapKind) -> MapNode {
            made += 1
            if level == 4 || made >= blocks {
                let k: MapKind = made % canGoEvery == 0 ? .canGo : kind
                return MapNode(id: mapID(path), name: "item \(made)", bytes: Int64(1 + rng.next(1000)) * 1_000_000, kind: k)
            }
            var kids: [MapNode] = []
            for i in 0..<branch where made < blocks { kids.append(node(path + "/\(i)", level + 1, kind)) }
            return MapNode(id: mapID(path), name: "folder \(made)", bytes: kids.reduce(0) { $0 + $1.bytes }, kind: kind, children: kids)
        }
        var groups: [MapNode] = []
        for g in 0..<8 { groups.append(node("g\(g)", 0, kinds[g % kinds.count])) }
        groups.append(MapNode(id: mapID("remainder"), name: MapFolders.groupName(.notVisible), bytes: groups.reduce(0) { $0 + $1.bytes } / 8, kind: .notVisible))
        return MapNode(id: MapAdapter.rootID, name: "Whole disk", bytes: groups.reduce(0) { $0 + $1.bytes }, kind: .system, children: groups)
    }

    /// The tree with every block of a kind taken out, sizes added up again.
    public static func without(_ k: MapKind, in n: MapNode) -> MapNode {
        var m = n
        m.children = n.children.filter { $0.kind != k }.map { without(k, in: $0) }
        if !n.children.isEmpty { m.bytes = m.children.reduce(0) { $0 + $1.bytes } }
        return m
    }

    /// The tree as a scan that has read `fraction` of it: later folders are missing and sizes are partial.
    public static func partial(_ n: MapNode, fraction: Double) -> MapNode {
        var m = n
        guard !n.children.isEmpty else { m.bytes = Int64(Double(n.bytes) * (0.5 + fraction / 2)); return m }
        let keep = max(1, Int((Double(n.children.count) * fraction).rounded(.up)))
        m.children = n.children.prefix(keep).map { partial($0, fraction: fraction) }
        m.bytes = m.children.reduce(0) { $0 + $1.bytes }
        return m
    }
}

/// A small deterministic random source (SplitMix64), so sample trees are the same every run.
struct SampleRandom {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next(_ n: Int) -> Int {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Int(z % UInt64(max(1, n)))
    }
}

extension MapMetrics {
    /// Thin gaps and no labels' room, so a synthetic tree of 20,000 blocks draws them all. For the benchmark.
    public static var dense: MapMetrics {
        var m = MapMetrics()
        m.gap = 0.5; m.pad = 1; m.header = 0; m.nestWidth = 4; m.nestHeight = 4; m.headerMinHeight = .infinity
        m.minSide = 0.5; m.depth = 8; m.radii = [3, 2, 1]; m.nestNeedsHeader = false
        return m
    }
}
