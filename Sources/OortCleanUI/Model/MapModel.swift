// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation
import Observation
import OortCleanCore

/// How a new tree comes onto the Map.
public enum MapArrival: Sendable, Equatable {
    /// At once, with no motion: the saved Map at launch, so the first frame is already the whole picture.
    case instant
    /// Biggest first: a first-ever scan.
    case biggestFirst
    /// Blocks ease to their new sizes and places: a fresh scan after the saved one, a clean, a live change.
    case reflow
}

/// The Map's state: the tree, where the Map is zoomed, and the free space read from the disk. It gathers the facts
/// from the Overview and Junk models and hands them to `MapAdapter` off the main thread.
@MainActor @Observable
public final class MapModel {
    public private(set) var tree: MapNode?
    /// Goes up by one with every new tree, so the view lays out only when the tree changed.
    public private(set) var version = 0
    /// How the current tree should come in.
    public private(set) var arrival: MapArrival = .reflow
    /// Blocks at a moment of a transition, for the offscreen renders of filmstrips. Nil in the app.
    public var still: [LiveBlock]?
    public var focus: MapID = MapAdapter.rootID
    public var hover: MapHover?
    /// Called when a block with nothing inside is pressed (a file on a view's Map, the remainder on the Overview).
    /// Returns whether the page did something with it; when it did not, the Map zooms into the block that holds it.
    public var onPick: ((MapID) -> Bool)?
    /// The context menu of a block (`MapMenu`): a right click, a Control-click, a two-finger click or VoiceOver's
    /// "show menu". Set by the page that owns the Map; every block gets one.
    @ObservationIgnored public var menu: ((MapID) -> MapMenu)?
    /// The volume's free space, read again after every clean and every freeing.
    public private(set) var free: Int64?
    private var generation = 0
    private let services: Services

    public init(services: Services) { self.services = services }

    /// The trail from the whole disk to the focus, for the breadcrumb.
    public var trail: [(id: MapID, name: String)] {
        guard let tree, let (_, path) = tree.find(focus) else { return [] }
        var out: [(id: MapID, name: String)] = [(tree.id, tree.name)]
        var cur = tree
        for id in path.dropFirst() {
            guard let c = cur.children.first(where: { $0.id == id }) else { break }
            out.append((c.id, c.name))
            cur = c
        }
        return out
    }

    public var focusNode: MapNode? { tree?.find(focus)?.node }

    public func zoom(to id: MapID) {
        hover = nil
        focus = id
    }

    public func zoomOut() {
        let t = trail
        if t.count > 1 { zoom(to: t[t.count - 2].id) }
    }

    /// Back to the whole Map, on the same zoom as any other.
    public func zoomHome() {
        if let root = tree?.id, focus != root { zoom(to: root) }
    }

    /// Builds the tree from what the two models know now. The newest call wins.
    public func rebuild(overview: OverviewModel, junk: JunkModel) async {
        // Decided here, not per update: rebuilds that come quickly cancel each other, so the first tree drawn may
        // be from the second or third update of a first scan.
        let arrival: MapArrival = tree != nil ? .reflow
            : overview.savedAt != nil ? .instant
            : overview.overview == nil ? .biggestFirst : overview.arrival
        let facts = Self.facts(junk: junk, scannedAt: overview.scannedAt)
        generation += 1
        let g = generation
        let t: MapNode
        if let o = overview.overview {
            let folders = overview.folders
            t = await Task.detached(priority: .userInitiated) { MapAdapter.tree(overview: o, folders: folders, facts: facts) }.value
        } else if let p = overview.progress {
            let home = overview.home
            t = await Task.detached(priority: .userInitiated) { MapAdapter.tree(progress: p, home: home) }.value
        } else { return }
        guard g == generation else { return }
        set(t, arrival: arrival)
    }

    /// Sets a tree directly. Used by tests, the renders and the benchmark.
    public func set(_ t: MapNode, arrival: MapArrival = .reflow) {
        LaunchMarks.mark("map tree built")
        tree = t
        self.arrival = arrival
        version += 1
        if t.find(focus) == nil { focus = t.id }
    }

    /// The volume's size, read with the free space: facts of the file system, not a scan.
    public private(set) var capacity: Int64?

    /// Reads the free space again, and the volume's size.
    public func readFree() async {
        let read = services.freeSpace, size = services.capacity
        let (f, c) = await Task.detached { (read(), size()) }.value
        if let f { free = f }
        if let c { capacity = c }
    }

    /// What can go (the ticked items), what is no longer where the scan saw it, and what is held.
    static func facts(junk: JunkModel, scannedAt: Date?) -> MapFacts {
        var f = MapFacts()
        for g in junk.report?.groups ?? [] {
            for i in g.items where junk.isTicked(i) { f.canGo[i.path, default: 0] += i.allocated }
        }
        // While the rules are read again, what the read before marked stays orange until its rule is read, so the Map
        // changes rule by rule instead of losing its orange at the press (docs/DESIGN.md section 4, "A scan").
        if let run = junk.running {
            for p in run.earlierCanGo where !run.read.contains(p.rule) { f.canGo[p.path, default: 0] += p.bytes }
        }
        let since = scannedAt ?? .distantPast
        for h in junk.held {
            f.held += h.bytes
            if h.createdAt > since { for e in h.entries { f.gone[e.originalPath] = e.allocated } }
        }
        for h in junk.freedThisSession where h.createdAt > since {
            for e in h.entries { f.gone[e.originalPath] = e.allocated }
        }
        return f
    }
}
