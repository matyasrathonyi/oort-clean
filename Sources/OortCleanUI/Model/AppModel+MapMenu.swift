// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The menu of a block of the Overview's Map (`MapMenu`). "Remove" opens the exact list for that folder in place, on
// the Overview's stage, through the one removal flow of the person's own files (FilesModel+MapMenu.swift): the same
// review, sentence, engine, checks and result as Largest, Old and Duplicates.

import Foundation
import OortCleanCore

extension AppModel {
    /// The menu of a block of the Overview's Map.
    public func overviewMenu(_ id: MapID) -> MapMenu {
        guard let node = map.tree?.find(id)?.node, let path = overviewPath(node) else { return .none }
        let lists = try? files.services.personalLists.load()
        let kept = lists.map { $0.protecting(path) != nil } ?? true
        let why = overviewRemoveRefusal(path, kind: node.kind)
        return MapMenu(path: path, canRemove: why == nil && files.step == .none && junk.step == .none,
                       remove: { [weak self] in self?.removeFromMap(path, id: id) },
                       canNeverTouch: !kept && lists != nil, neverTouch: { [weak self] in self?.neverTouch(path) })
    }

    /// The folder a block of the Overview's Map stands for, or nil for a block that is not one folder. A chain of
    /// folders drawn as one block stands for the folder its name ends with (`MapNode.standsFor`).
    public func overviewPath(_ node: MapNode) -> String? {
        node.standsFor.flatMap({ overview.folders?.path(of: $0) }) ?? overview.folders?.path(of: node.id)
    }

    /// What the detail line under the Overview's Map says about the block pointed at: the block's own words, with the
    /// folder's real path as its second part in place of its category, which the block's colour already shows.
    func overviewDetail(_ hover: MapHover) -> DetailInfo {
        var d = hover.detail
        if let node = map.tree?.find(hover.id)?.node, let path = overviewPath(node) {
            let shown = Format.path(path, home: overview.home)
            d.kind = shown == d.name ? "" : shown
        }
        return d
    }

    /// Why a folder of the Overview's Map cannot be removed from its menu, or nil when it can. The flow and its engine
    /// check it again, with more, once the folder is read.
    public func overviewRemoveRefusal(_ path: String, kind: MapKind) -> String? {
        // Apps go in Apps, with their parts; macOS, System Data and held items are never removed from here.
        switch kind {
        case .apps, .system, .notVisible, .held: return "Not removed from the Map."
        case .yourFiles, .developer, .canGo: break
        }
        let home = files.home
        let parent = (path as NSString).deletingLastPathComponent
        // Only inside one of the visible folders of the home folder, never a folder right in it: those are the engine's
        // allowed roots (`FilesModel.engineRoots`).
        guard isSameOrUnderPath(path, home), path != home, parent != home,
              files.engineRoots.contains(where: { isSameOrUnderPath(path, $0) }) else { return "Not inside a folder of your home folder." }
        // Apps and macOS keep their data in the Library; Junk and Apps remove what can go there, by their rules.
        if isSameOrUnderPath(path, home + "/Library") { return "Apps and macOS keep their data here. Junk and Apps remove what can go." }
        if let why = files.refusal(parent) ?? files.refusal(path) { return why }
        guard let lists = try? files.services.personalLists.load() else { return "Your keep list cannot be read." }
        if lists.protecting(path) != nil { return "It is on your keep list, or holds something on it." }
        if ProtectedPlaces.underHome.contains(where: { isSameOrUnderPath(home + "/" + $0, path) }) { return "It holds a place macOS guards." }
        // Reading it must not make macOS ask.
        if files.isGuarded(path), !files.mayOpenGuarded(path) { return "macOS guards the folder that holds it." }
        return nil
    }

    /// "Remove" in a block's menu on the Overview: the exact list for that folder, in place.
    public func removeFromMap(_ path: String, id: MapID) {
        let f = files
        f.menuTask = Task { await f.askToRemove(diskFolder: path, id: id) }
    }
}
