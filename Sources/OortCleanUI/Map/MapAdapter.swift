// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The one file that turns the core's facts into the Map's tree. Two steps:
// 1. `MapFolders.read` runs right after a scan, off the main thread, while the scan index is still in memory. It
//    keeps the largest folders (at most `budget`) with their paths, sorted into five groups. The index is then
//    dropped, so the app does not hold it.
// 2. `MapAdapter.tree` places the later facts (what can go, what a clean moved or freed, what is held) and returns
//    the view-ready `MapNode` tree. It is pure and fast, and runs off the main thread too.

import Foundation
import OortCleanCore

/// The folders the Map can show, read once from a scan. Paths are kept so later facts can be placed; they never
/// reach the Map.
public struct MapFolders: Sendable {
    struct Folder: Sendable {
        var path: String
        var name: String
        /// The folder's bytes, without the folders other groups claim.
        var bytes: Int64
        var children: [Int32]
        var kind: MapKind
    }

    var folders: [Folder] = []
    /// For each group kind, its top folders, in order.
    var groups: [(kind: MapKind, members: [Int32])] = []
    var homeLooseFiles: Int64 = 0
    /// Bytes that can go inside a folder's smaller items, by folder. Set by `MapAdapter.place`.
    var canGoInside: [Int32: Int64] = [:]
    /// What the scan puts before the home folder's path, such as the data volume's mount point. Facts from Junk use
    /// the plain path, so they are looked up with and without it.
    var scanPrefix = ""

    public var count: Int { folders.count }

    /// The groups, their names and where each is dealt with.
    static let groupOrder: [MapKind] = [.yourFiles, .developer, .apps, .system]
    static func groupName(_ k: MapKind) -> String {
        switch k {
        case .yourFiles: "Your files"
        case .developer: "Developer and tools"
        case .apps: "Apps"
        case .system: "macOS and system"
        case .canGo: "Can go"
        case .held: "Held for undo"
        case .notVisible: UnaddedSpace.needsAccess
        }
    }
    /// The detail line's sentence for a block of each category: where to deal with it, in words a person reads once.
    static func place(_ k: MapKind) -> String {
        switch k {
        case .yourFiles: "Go through your own files in Details, Largest and Old."
        case .developer: "Build leftovers are in Junk."
        case .apps: "Each app's size and parts are in Apps."
        case .system: "macOS manages most of this. Caches and logs are in Junk."
        case .canGo: "It rebuilds by itself. Clean it in Junk."
        case .held: "Put it back or free the space in Junk."
        case .notVisible: UnaddedSpace.needsAccessHover
        }
    }

    /// The folder a block of the Map stands for, as a plain path (without `scanPrefix`), or nil for a block that is
    /// not one folder ("Smaller items", a group, System Data).
    public func path(of id: MapID) -> String? {
        guard let x = folders.first(where: { mapID($0.path) == id }) else { return nil }
        if !scanPrefix.isEmpty, x.path.hasPrefix(scanPrefix + "/") { return String(x.path.dropFirst(scanPrefix.count)) }
        return x.path
    }

    /// The same folders with every path passed through `rename`. The offscreen renderer uses it to draw sample names.
    public func renamed(_ rename: (String) -> String, home: String) -> MapFolders {
        var m = self
        let tops = Set(groups.flatMap { $0.members })
        for i in m.folders.indices {
            let p = rename(m.folders[i].path)
            m.folders[i].path = p
            m.folders[i].name = tops.contains(Int32(i)) ? MapPlaceNames.name(p, home: home) : (p as NSString).lastPathComponent
        }
        if !m.scanPrefix.isEmpty { m.scanPrefix = rename(m.scanPrefix) }
        return m
    }

    /// Reads the folders from a scan's index. `budget` caps the number of folders kept.
    public static func read(index idx: FolderIndex, home: String, holdingFolder: String?, budget: Int = 4000) -> MapFolders {
        let n = idx.count
        guard n > 0 else { return MapFolders() }
        // Children as one flat list: about 8 bytes a folder, instead of one array each.
        var start = [Int32](repeating: 0, count: n + 1)
        for i in 1..<n { if let p = idx.parentOf(i) { start[p + 1] += 1 } }
        for i in 0..<n { start[i + 1] += start[i] }
        var fill = start
        var flat = [Int32](repeating: 0, count: max(0, n - 1))
        for i in 1..<n { if let p = idx.parentOf(i) { flat[Int(fill[p])] = Int32(i); fill[p] += 1 } }
        func kids(_ i: Int) -> ArraySlice<Int32> { flat[Int(start[i])..<Int(start[i + 1])] }
        func child(_ i: Int, named s: Substring) -> Int? { kids(i).first { idx.name(Int($0)) == s }.map(Int.init) }
        func find(_ path: String) -> Int? {
            let root = idx.name(0)
            guard mapUnder(path, root) else { return nil }
            if path == root { return 0 }
            var cur = 0
            for part in path.dropFirst(root == "/" ? 1 : root.count + 1).split(separator: "/") {
                guard let c = child(cur, named: part) else { return nil }
                cur = c
            }
            return cur
        }

        let root = idx.name(0)
        let homeInScan = mapUnder(home, root) ? home : (root == "/" ? home : root + home)
        let homeId = find(homeInScan)

        // Sort the top folders into groups. A folder claimed by a group is taken out of its parent's size.
        var claims: [(Int, MapKind)] = []
        var excluded = Set<Int>()
        var homeChain = Set<Int>()
        if let h = homeId {
            var c = h
            while let p = idx.parentOf(c) { homeChain.insert(c); c = p }
        }
        func rootKind(_ name: String) -> MapKind {
            switch name {
            case "Applications": .apps
            case "opt", "usr", "sw": .developer
            default: .system
            }
        }
        for c in kids(0).map(Int.init) where !idx.wasNotRead(c) {
            let name = idx.name(c)
            if homeChain.contains(c) { continue }
            if name == "Library", let d = child(c, named: "Developer"), !idx.wasNotRead(d) {
                claims.append((d, .developer)); excluded.insert(d)
            }
            claims.append((c, rootKind(name)))
        }
        if let h = homeId {
            // Other users and anything beside the home folder on its way down.
            var cur = h
            while let parent = idx.parentOf(cur), parent != 0 {
                for s in kids(parent).map(Int.init) where s != cur && !idx.wasNotRead(s) { claims.append((s, .system)) }
                cur = parent
            }
            for c in kids(h).map(Int.init) where !idx.wasNotRead(c) {
                let name = idx.name(c)
                if name == "Library" {
                    for l in kids(c).map(Int.init) where !idx.wasNotRead(l) {
                        switch idx.name(l) {
                        case "Developer": claims.append((l, .developer))
                        case "Application Support", "Containers", "Group Containers": claims.append((l, .apps))
                        default: claims.append((l, .system))
                        }
                    }
                } else if name.hasPrefix(".") || name == "Developer" {
                    claims.append((c, .developer))
                } else {
                    claims.append((c, .yourFiles))
                }
            }
        }
        if let held = holdingFolder.flatMap({ find(mapUnder($0, root) ? $0 : root + $0) }) { excluded.insert(held) }

        // Bytes each folder loses to excluded folders below it.
        var minus = [Int32: Int64]()
        for e in excluded {
            var c = idx.parentOf(e)
            while let p = c { minus[Int32(p), default: 0] += idx.totalAllocated[e]; c = idx.parentOf(p) }
        }
        func bytes(_ i: Int) -> Int64 { max(0, idx.totalAllocated[i] - (minus[Int32(i)] ?? 0)) }

        var out = MapFolders()
        if homeInScan != home && homeInScan.hasSuffix(home) { out.scanPrefix = String(homeInScan.dropLast(home.count)) }
        if let h = homeId { out.homeLooseFiles = idx.ownAllocated[h] }
        var byKind: [MapKind: [Int32]] = [:]
        // A frontier of folders to open, largest first.
        var heap = Heap()
        func add(_ i: Int, kind: MapKind, top: Bool) -> Int32 {
            let path = idx.path(i)
            let id = Int32(out.folders.count)
            out.folders.append(Folder(path: path, name: top ? MapPlaceNames.name(path, home: home) : idx.name(i),
                                      bytes: bytes(i), children: [], kind: kind))
            heap.push(bytes(i), id, Int32(i))
            return id
        }
        for (i, k) in claims where bytes(i) > 0 {
            byKind[k, default: []].append(add(i, kind: k, top: true))
        }
        while out.folders.count < budget, let (b, fid, iid) = heap.pop() {
            let i = Int(iid)
            // Children worth a block: at least 1 % of the parent, at most 24, largest first.
            let floor = max(Int64(1), b / 100)
            let list = kids(i).map(Int.init).filter { !excluded.contains($0) && !idx.wasNotRead($0) && bytes($0) >= floor }
                .sorted { bytes($0) != bytes($1) ? bytes($0) > bytes($1) : $0 < $1 }
                .prefix(24)
            for c in list where out.folders.count < budget {
                let k = out.folders[Int(fid)].kind
                let cid = add(c, kind: k, top: false)
                out.folders[Int(fid)].children.append(cid)
            }
        }
        out.groups = groupOrder.compactMap { k in byKind[k].map { (k, $0.sorted { out.folders[Int($0)].bytes > out.folders[Int($1)].bytes }) } }
        return out
    }

    /// A binary max-heap of (bytes, folder, index id).
    struct Heap {
        var items: [(Int64, Int32, Int32)] = []
        mutating func push(_ b: Int64, _ f: Int32, _ i: Int32) {
            items.append((b, f, i))
            var c = items.count - 1
            while c > 0 {
                let p = (c - 1) / 2
                if items[p].0 >= items[c].0 { break }
                items.swapAt(p, c); c = p
            }
        }
        mutating func pop() -> (Int64, Int32, Int32)? {
            guard !items.isEmpty else { return nil }
            items.swapAt(0, items.count - 1)
            let top = items.removeLast()
            var p = 0
            while true {
                let l = 2 * p + 1, r = l + 1
                var m = p
                if l < items.count && items[l].0 > items[m].0 { m = l }
                if r < items.count && items[r].0 > items[m].0 { m = r }
                if m == p { break }
                items.swapAt(p, m); p = m
            }
            return top
        }
    }
}

/// Facts that arrive after the scan, placed on the folders.
public struct MapFacts: Sendable {
    /// Items the rules say can go, by path, with their allocated bytes.
    public var canGo: [String: Int64] = [:]
    /// Items no longer in their place since the scan (moved by a clean, or freed), by path.
    public var gone: [String: Int64] = [:]
    /// Everything held for undo now.
    public var held: Int64 = 0
    public init(canGo: [String: Int64] = [:], gone: [String: Int64] = [:], held: Int64 = 0) {
        self.canGo = canGo; self.gone = gone; self.held = held
    }
}

public enum MapAdapter {
    /// Labels the adapter writes itself. Everything else in a node's name came from the file system.
    public static let labels: Set<String> = Set(MapFolders.groupOrder.map(MapFolders.groupName))
        .union([MapFolders.groupName(.canGo), MapFolders.groupName(.held), MapFolders.groupName(.notVisible),
                UnaddedSpace.onlyMacOS, "Smaller items", "Rebuilds by itself", MapPlaceNames.otherVolumes, "Loose files", "Whole disk"])

    public static let rootID = mapID("root")

    /// The block of the used space no scan could name (`Overview.remainder`; the owner, 2026-12-07). Without Full
    /// Disk Access, while places that need it were refused, it is its own hatched group, "Needs Full Disk Access", and
    /// pressing it opens the access choice. Otherwise it is a plain part of "macOS and system", "Only macOS can read",
    /// in that group's colour, and pressing it opens "What is in System Data".
    public static let remainderID = mapID("remainder")

    /// The Map's tree: the volume's used space, in groups, with what can go in orange. Free space is not drawn. The
    /// groups add up to the used space the volume and macOS's other volumes report (`MapTests`).

    public static func tree(overview o: Overview, folders: MapFolders?, facts: MapFacts) -> MapNode {
        var groups: [MapNode] = []
        if var f = folders {
            place(&f, facts)
            for (kind, members) in f.groups {
                var kids = members.map { node(f, Int($0), pathPrefix: "") }
                if kind == .yourFiles && f.homeLooseFiles > 0 {
                    kids.append(MapNode(id: mapID("loose"), name: "Loose files", bytes: f.homeLooseFiles, kind: .yourFiles,
                                        place: MapFolders.place(.yourFiles)))
                }
                if kind == .system {
                    let others = max(0, o.volume.containerUsed - o.used)
                    if others > 0 {
                        kids.append(MapNode(id: mapID("othervolumes"), name: MapPlaceNames.otherVolumes, bytes: others, kind: .system,
                                            place: "macOS manages this. It cannot be removed here."))
                    }
                }
                kids = kids.filter { $0.bytes > 0 }
                let total = kids.reduce(0) { $0 + $1.bytes }
                if total > 0 {
                    groups.append(MapNode(id: mapID("group:\(kind)"), name: MapFolders.groupName(kind), bytes: total, kind: kind,
                                          place: MapFolders.place(kind), children: kids))
                }
            }
        } else {
            groups = coarseGroups(o, facts)
        }
        if facts.held > 0 {
            groups.append(MapNode(id: mapID("held"), name: MapFolders.groupName(.held), bytes: facts.held, kind: .held,
                                  place: MapFolders.place(.held)))
        }
        if o.remainder > 0 {
            if o.remainderNeedsFullDiskAccess {
                groups.append(MapNode(id: remainderID, name: MapFolders.groupName(.notVisible), bytes: o.remainder, kind: .notVisible,
                                      place: MapFolders.place(.notVisible)))
            } else {
                // Its name says what it is, so the detail line does not add the group's name as its kind.
                let part = MapNode(id: remainderID, name: UnaddedSpace.onlyMacOS, bytes: o.remainder, kind: .system,
                                   place: UnaddedSpace.onlyMacOSHover(snapshots: !o.snapshots.names.isEmpty),
                                   label: UnaddedSpace.onlyMacOS)
                if let i = groups.firstIndex(where: { $0.kind == .system && $0.id == mapID("group:\(MapKind.system)") }) {
                    groups[i].children.append(part)
                    groups[i].bytes += part.bytes
                } else {
                    groups.append(MapNode(id: mapID("group:\(MapKind.system)"), name: MapFolders.groupName(.system), bytes: part.bytes,
                                          kind: .system, place: MapFolders.place(.system), children: [part]))
                }
            }
        }
        return MapNode(id: rootID, name: "Whole disk", bytes: groups.reduce(0) { $0 + $1.bytes }, kind: .system, children: groups)
    }

    /// The block of the used space a first-ever walk has not read yet (`MapNode.unread`).
    public static let unreadID = mapID("unread")
    static let unreadName = "Not read yet"

    /// The Map while a first-ever scan runs: the top folders found so far with their running sizes, in the same
    /// groups and with the same ids as the full tree, so the full one grows out of this one; the part of the volume that
    /// is not this volume's own ("macOS itself"), known before any read; and the used space not read yet, as an outline
    /// (docs/DESIGN.md section 4, "A scan"). The whole is the used space from the first moment, as the full tree's is, so
    /// the Map keeps its scale while it is read: a block only grows, and the outline gives way to it.
    public static func tree(progress p: OverviewProgress, home: String) -> MapNode {
        let root = p.volume.mountPoint
        let homeInScan = root == "/" || home.hasPrefix(root + "/") ? home : root + home
        let library = homeInScan + "/Library"
        var byKind: [MapKind: [MapNode]] = [:]
        for part in p.parts {
            guard let b = part.bytes, b > 0 else { continue }
            let name = (part.path as NSString).lastPathComponent
            let parent = (part.path as NSString).deletingLastPathComponent
            let k: MapKind
            if parent == root {
                k = name == "Applications" ? .apps : ["opt", "usr", "sw"].contains(name) ? .developer : .system
            } else if parent == library {
                k = name == "Developer" ? .developer : ["Application Support", "Containers", "Group Containers"].contains(name) ? .apps : .system
            } else if parent == homeInScan {
                k = name.hasPrefix(".") || name == "Developer" ? .developer : .yourFiles
            } else {
                k = .system
            }
            byKind[k, default: []].append(MapNode(id: mapID(part.path), name: MapPlaceNames.name(part.path, home: home), bytes: b, kind: k,
                                                  place: MapFolders.place(k)))
        }
        let used = p.volume.volumeUsed ?? p.volume.containerUsed
        let others = max(0, p.volume.containerUsed - used)
        if others > 0 {
            byKind[.system, default: []].append(MapNode(id: mapID("othervolumes"), name: MapPlaceNames.otherVolumes, bytes: others,
                                                        kind: .system, place: "macOS manages this. It cannot be removed here."))
        }
        var groups = MapFolders.groupOrder.compactMap { k -> MapNode? in
            guard let kids = byKind[k], !kids.isEmpty else { return nil }
            return MapNode(id: mapID("group:\(k)"), name: MapFolders.groupName(k), bytes: kids.reduce(0) { $0 + $1.bytes }, kind: k,
                           place: MapFolders.place(k), children: kids)
        }
        // What is read so far counts every byte the walk has passed, also those in no block drawn yet.
        let notRead = max(0, used - p.namedSoFar)
        if notRead > 0 {
            var n = MapNode(id: unreadID, name: unreadName, bytes: notRead, kind: .system,
                            place: "The scan has not reached this part of the disk yet.", label: unreadName)
            n.unread = true
            groups.append(n)
        }
        return MapNode(id: rootID, name: "Whole disk", bytes: groups.reduce(0) { $0 + $1.bytes }, kind: .system, children: groups)
    }

    /// Places what can go and what is gone on the deepest folder kept for each path.
    static func place(_ f: inout MapFolders, _ facts: MapFacts) {
        var byPath: [String: Int32] = [:]
        var parent: [Int32: Int32] = [:]
        for (i, x) in f.folders.enumerated() {
            byPath[x.path] = Int32(i)
            for c in x.children { parent[c] = Int32(i) }
        }
        let prefix = f.scanPrefix
        func deepest(_ p: String) -> (Int32, exact: Bool)? {
            var s = !prefix.isEmpty && byPath[p] == nil && p.hasPrefix("/") ? prefix + p : p
            var exact = true
            while !s.isEmpty && s != "/" {
                if let i = byPath[s] { return (i, exact) }
                s = (s as NSString).deletingLastPathComponent
                exact = false
            }
            return nil
        }
        func subtract(_ i: Int32, _ b: Int64) {
            var c: Int32? = i
            while let x = c { f.folders[Int(x)].bytes = max(0, f.folders[Int(x)].bytes - b); c = parent[x] }
        }
        func clear(_ i: Int32) {
            f.folders[Int(i)].bytes = 0
            for c in f.folders[Int(i)].children { clear(c) }
        }
        for (p, b) in facts.gone {
            guard let (i, exact) = deepest(p) else { continue }
            if exact {
                // The folder and everything kept inside it are gone; its parents lose what it held.
                let held = f.folders[Int(i)].bytes
                clear(i)
                if let up = parent[i] { subtract(up, held) }
            } else {
                subtract(i, b)
            }
        }
        for (p, b) in facts.canGo where facts.gone[p] == nil {
            guard let (i, exact) = deepest(p) else { continue }
            if exact {
                markCanGo(&f, i)
            } else {
                // Inside a folder's smaller items: one blue block per folder holds them.
                f.canGoInside[i, default: 0] += b
            }
        }
    }

    static func markCanGo(_ f: inout MapFolders, _ i: Int32) {
        f.folders[Int(i)].kind = .canGo
        for c in f.folders[Int(i)].children { markCanGo(&f, c) }
    }

    static func node(_ f: MapFolders, _ i: Int, pathPrefix: String) -> MapNode {
        let x = f.folders[i]
        var kids = x.children.map { node(f, Int($0), pathPrefix: "") }.filter { $0.bytes > 0 }
        let shown = kids.reduce(0) { $0 + $1.bytes }
        var rest = max(0, x.bytes - shown)
        if let blue = f.canGoInside[Int32(i)], blue > 0 {
            let b = min(blue, rest)
            rest -= b
            if b > 0 {
                kids.append(MapNode(id: mapID(x.path + "\u{0}cango"), name: "Rebuilds by itself", bytes: b, kind: .canGo,
                                    place: MapFolders.place(.canGo)))
            }
        }
        if !kids.isEmpty && rest > 0 && rest * 200 >= x.bytes {
            kids.append(MapNode(id: mapID(x.path + "\u{0}rest"), name: "Smaller items", bytes: rest, kind: x.kind,
                                place: MapFolders.place(x.kind)))
        }
        let total = kids.isEmpty ? x.bytes : kids.reduce(0) { $0 + $1.bytes }
        // A folder that is nearly all one folder is drawn as one block, named for both, so no block only frames another.
        if kids.count == 1, let only = kids.first, only.kind == x.kind {
            var merged = MapNode(id: mapID(x.path), name: x.name + "/" + only.name, bytes: total, kind: x.kind, place: only.place,
                                 children: only.children)
            merged.standsFor = only.standsFor ?? only.id
            return merged
        }
        return MapNode(id: mapID(x.path), name: x.name, bytes: total, kind: x.kind, place: MapFolders.place(x.kind), children: kids)
    }

    /// Without a scan index (tests, or an Overview read elsewhere): one level, from the Overview's named parts.
    static func coarseGroups(_ o: Overview, _ facts: MapFacts) -> [MapNode] {
        guard let band = o.bands.first(where: { $0.kind == .namedWithoutPermission }) else { return [] }
        var byKind: [MapKind: [MapNode]] = [:]
        for p in band.parts {
            guard let b = p.bytes, b > 0 else { continue }
            let k: MapKind
            switch p.dealtWith {
            case let s where s.hasPrefix("Apps tab"): k = .apps
            case let s where s.hasPrefix("Junk tab"): k = .system
            case let s where s.hasPrefix("Details, Largest and Old"): k = Format.name(p.path).hasPrefix(".") || Format.name(p.path) == "Developer" ? .developer : .yourFiles
            default: k = .system
            }
            let blue = facts.canGo.filter { mapUnder($0.key, p.path) }.reduce(Int64(0)) { $0 + $1.value }
            let gone = facts.gone.filter { mapUnder($0.key, p.path) }.reduce(Int64(0)) { $0 + $1.value }
            let left = max(0, b - gone)
            var kids: [MapNode] = []
            if blue > 0 && blue < left {
                kids = [MapNode(id: mapID(p.path + "\u{0}cango"), name: "Rebuilds by itself", bytes: blue, kind: .canGo, place: MapFolders.place(.canGo)),
                        MapNode(id: mapID(p.path + "\u{0}rest"), name: "Smaller items", bytes: left - blue, kind: k, place: MapFolders.place(k))]
            }
            byKind[k, default: []].append(MapNode(id: mapID(p.path), name: Format.name(p.path), bytes: left, kind: k,
                                                  place: p.dealtWith, children: kids))
        }
        return MapFolders.groupOrder.compactMap { k in
            guard let kids = byKind[k], !kids.isEmpty else { return nil }
            return MapNode(id: mapID("group:\(k)"), name: MapFolders.groupName(k), bytes: kids.reduce(0) { $0 + $1.bytes }, kind: k,
                           place: MapFolders.place(k), children: kids)
        }
    }
}

/// True when `path` is `root` or inside it.
func mapUnder(_ path: String, _ root: String) -> Bool {
    path == root || root == "/" && path.hasPrefix("/") || path.hasPrefix(root + "/")
}

/// The names the Map gives the places of the disk (docs/DESIGN.md section 8, "One row for every list"): a place macOS
/// or apps keep has a plain name a person knows ("App data" for `~/Library/Application Support`); a folder of the
/// person's own, and any place not in the table, keeps its real name. One table, so the Map, its trail and the first
/// scan's Map say the same. The real path stays in the detail line under the Map and in the block's menu.
public enum MapPlaceNames {
    /// The part of the system volume and the other volumes of the container that no folder stands for.
    public static let otherVolumes = "macOS itself"

    /// Folders right in the home folder's Library.
    static let library: [String: String] = [
        "Application Support": "App data",          // apps' own data and settings files
        "Containers": "App sandboxes",               // the data of sandboxed apps, each in its own container
        "Group Containers": "Shared app data",       // data an app shares with its extensions and sibling apps
        "Caches": "Caches",
        "Logs": "Logs",
        "Developer": "Xcode and simulators",         // Xcode's build data, device support and the simulators
        "Mobile Documents": "iCloud Drive",          // iCloud Drive's local copy
        "CloudStorage": "Cloud drives",              // Dropbox, Google Drive and others that use File Provider
        "Preferences": "App settings",
        "Saved Application State": "Saved windows",  // what apps reopen with
        "Metadata": "Search data",                   // Spotlight's per-app data
        "Biome": "Activity data",                    // what macOS learns from use, for suggestions
        "HTTPStorages": "Web storage",
        "WebKit": "Web data",
    ]
    /// Folders right at the top of the disk.
    static let root: [String: String] = [
        "System": "macOS",
        "private": "macOS working files",            // /private/var: caches, swap, temporary files and logs
        "Library": "App data, all users",            // shared app data, fonts, audio content, printers
        "usr": "Command-line tools",
        "bin": "Command-line tools",
        "sbin": "Command-line tools",
        "opt": "Add-on tools",                       // Homebrew on Apple silicon, and others
        "sw": "Add-on tools",
        "cores": "Crash dumps",
        "Volumes": "Other disks",
    ]
    /// Places with a path of two parts at the top of the disk.
    static let rootNested: [String: String] = [
        "Library/Developer": "Simulators and tools", // the command-line tools and the simulators' runtimes
    ]
    /// Folders right in the home folder that are not the person's own.
    static let home: [String: String] = [
        ".Trash": "Trash",
    ]

    /// The name of the place at `path`. `home` is the home folder's plain path; a scan of the data volume puts its
    /// mount point before both, and that is set aside here.
    public static func name(_ path: String, home: String) -> String {
        var p = path
        if p.hasPrefix(Format.dataVolume + "/") { p = String(p.dropFirst(Format.dataVolume.count)) }
        let last = (p as NSString).lastPathComponent
        if p.hasPrefix(home + "/") {
            let rel = String(p.dropFirst(home.count + 1))
            if rel.hasPrefix("Library/"), !rel.dropFirst(8).contains("/") { return library[String(rel.dropFirst(8))] ?? last }
            if !rel.contains("/") { return self.home[rel] ?? last }
            return last
        }
        if p.hasPrefix("/") {
            let rel = String(p.dropFirst())
            if !rel.contains("/") { return root[rel] ?? last }
            if let n = rootNested[rel] { return n }
        }
        return last.isEmpty ? p : last
    }
}
