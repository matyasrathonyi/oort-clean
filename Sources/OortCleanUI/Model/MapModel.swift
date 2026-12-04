// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation
import Observation
import OortCleanCore

/// The Map's state: the tree, where the Map is zoomed, and the free space read from the disk. It gathers the facts
/// from the Overview and Junk models and hands them to `MapAdapter` off the main thread.
@MainActor @Observable
public final class MapModel {
    public private(set) var tree: MapNode?
    /// Goes up by one with every new tree, so the view lays out only when the tree changed.
    public private(set) var version = 0
    public var focus: MapID = MapAdapter.rootID
    public var hover: MapHover?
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

    /// Builds the tree from what the two models know now. The newest call wins.
    public func rebuild(overview: OverviewModel, junk: JunkModel) async {
        guard let o = overview.overview else { return }
        let folders = overview.folders
        let facts = Self.facts(junk: junk, scannedAt: overview.scannedAt)
        generation += 1
        let g = generation
        let t = await Task.detached(priority: .userInitiated) { MapAdapter.tree(overview: o, folders: folders, facts: facts) }.value
        guard g == generation else { return }
        set(t)
    }

    /// Sets a tree directly. Used by tests, the renders and the benchmark.
    public func set(_ t: MapNode) {
        tree = t
        version += 1
        if t.find(focus) == nil { focus = t.id }
    }

    /// Reads the free space again.
    public func readFree() async {
        let read = services.freeSpace
        let f = await Task.detached { read() }.value
        if let f { free = f }
    }

    /// What can go (the ticked items), what is no longer where the scan saw it, and what is held.
    static func facts(junk: JunkModel, scannedAt: Date?) -> MapFacts {
        var f = MapFacts()
        for g in junk.report?.groups ?? [] {
            for i in g.items where junk.isTicked(i) { f.canGo[i.path, default: 0] += i.allocated }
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
