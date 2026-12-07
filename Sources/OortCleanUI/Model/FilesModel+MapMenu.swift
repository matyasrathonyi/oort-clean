// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// A block of the Map removed from its context menu (the owner, 2026-12-07: "i should be able to delete a standalone
// block ... by right clicking"). It goes through the one removal flow of the person's own files, in place on the
// Overview: the same exact list and sentence, the same engine and checks, holding or freeing as Settings says, the
// same result. A file block is that file; a folder block is the whole folder as one item (SPEC section 3, rule 8). A
// block of the Overview's disk Map is handed here (`askToRemove(diskFolder:id:)`).

import Foundation
import OortCleanCore

extension FilesModel {
    /// The menu of a block of a view's Map (Largest, Old, Duplicates).
    public func blockMenu(_ id: MapID) -> MapMenu {
        guard let idx = index else { return .none }
        let p: String
        let remove: @MainActor () -> Void
        let why: String?
        if let i = mapFiles[id], Int(i) < idx.files.count {
            p = idx.path(file: Int(i))
            why = isKept(p) ? "kept" : nil
            remove = { [weak self] in self?.menuTask = Task { await self?.askToRemove(file: i) } }
        } else if let f = mapFolders[id], Int(f) < idx.folders.count {
            p = idx.path(folder: Int(f))
            why = folderRefusal(f, in: idx)
            remove = { [weak self] in self?.askToRemove(folder: f) }
        } else {
            return .none
        }
        let idle = step == .none && offer == nil && dupes == nil
        return MapMenu(path: p, canRemove: idle && why == nil, remove: remove, canNeverTouch: !isKept(p),
                       neverTouch: { [weak self] in self?.neverTouch?(p) })
    }

    /// Why a folder of the read cannot go as one item, or nil when it can. Every reason the engine would refuse it
    /// for that the read already knows, so "Remove" is disabled instead of failing; the engine checks all of them
    /// again, and more, at the moment of removal.
    func folderRefusal(_ f: Int32, in idx: FilesIndex) -> String? {
        let fi = Int(f)
        // A folder read is never an item: the engine removes only inside an allowed folder.
        guard idx.folders[fi].parent >= 0 else { return "It is one of the folders of your home folder." }
        let p = idx.path(folder: fi)
        let sub = Self.subtree(f, in: idx)
        if sub.contains(where: { idx.folders[$0].notEntered != .entered }) { return "Part of it was not looked at." }
        readKeptRoots()
        guard let kept = keptRoots else { return "Your keep list cannot be read." }
        if kept.contains(where: { isSameOrUnderPath(p, $0) || isSameOrUnderPath($0, p) }) { return "It is on your keep list, or holds something on it." }
        if ProtectedPlaces.underHome.contains(where: { isSameOrUnderPath(home + "/" + $0, p) }) { return "It holds a place macOS guards." }
        if let why = refusal(p) { return why }
        return nil
    }

    /// The folder and every folder inside it, as indexes into `FilesIndex.folders`. Folders come after their parent.
    static func subtree(_ f: Int32, in idx: FilesIndex) -> [Int] {
        var inside = [Bool](repeating: false, count: idx.folders.count)
        inside[Int(f)] = true
        var out = [Int(f)]
        for i in (Int(f) + 1)..<idx.folders.count {
            let parent = Int(idx.folders[i].parent)
            if parent >= 0, inside[parent] { inside[i] = true; out.append(i) }
        }
        return out
    }

    /// The exact list for one file, from its block's menu. What it frees is read first, as for a selection.
    public func askToRemove(file i: Int32) async {
        guard step == .none, let idx = index, Int(i) < idx.files.count else { return }
        let p = idx.path(file: Int(i))
        guard !isKept(p) else { return }
        let read = services.freesReadings
        var item = fileItem(i, in: idx)
        if item.privateBytes == nil {
            let got = await Task.detached(priority: .userInitiated) { read([p]) }.value
            item.take(got[p] ?? nil)
        }
        guard step == .none, index != nil else { return }
        review([item])
    }

    /// The exact list for one whole folder, from its block's menu: one line with its size and how many items it holds.
    public func askToRemove(folder f: Int32) {
        guard step == .none, let idx = index, Int(f) < idx.folders.count, folderRefusal(f, in: idx) == nil else { return }
        let p = idx.path(folder: Int(f))
        let sub = Self.subtree(f, in: idx)
        let inSub = Set(sub.map(Int32.init))
        let files = idx.files.reduce(0) { $0 + (inSub.contains($1.folder) ? 1 : 0) }
        let count = files + sub.reduce(0) { $0 + Int(idx.folders[$1].looseFiles) } + sub.count - 1
        // The folder as it is now: the engine moves it only while it is still this folder (rule 7). A place that is
        // not there (dummy mode's made-up disk) gets an identity no real folder has, which the real engine refuses.
        let identity = ItemIdentity.read(p) ?? ItemIdentity(device: 0, inode: 0, type: .directory, size: 0, mtimeNanos: 0)
        goingFolder = f
        rebuildMap(arrival: .reflow)
        review([PlanItem(ruleId: HeldClean.ownFilesRule, path: p, identity: identity, allocated: idx.folderTotals()[Int(f)],
                         itemCount: count)])
    }

    /// A block of the Overview's disk Map, from its context menu: the exact list for that folder, in place on the
    /// Overview. The folder alone is read first (the person asked to remove it), so the list says how many items it
    /// holds and every check the engine would refuse it for is known: a part not looked at, a keep entry, a place
    /// macOS guards inside it. The engine checks all of them again, and more, at the moment of removal.
    public func askToRemove(diskFolder path: String, id: MapID) async {
        guard step == .none else { return }
        if let why = refusal(path) { step = .failed("Nothing was removed. \(why)"); return }
        guard engineRoots.contains(where: { isSameOrUnderPath(path, $0) && path != $0 }) else {
            step = .failed("Nothing was removed. It is not inside a folder of your home folder.")
            return
        }
        let read = services.filesRead
        let opts = FilesScanOptions.forChosen([path], home: home, fullDiskAccess: services.fullDiskAccess())
        let idx = await Task.detached(priority: .userInitiated) { read([path], opts) }.value
        guard step == .none else { return }
        guard !idx.folders.isEmpty, idx.folders[0].notEntered == .entered else {
            step = .failed("Nothing was removed. It is no longer there, or it could not be read.")
            return
        }
        if idx.folders.contains(where: { $0.notEntered != .entered }) { step = .failed("Nothing was removed. Part of it was not looked at."); return }
        readKeptRoots()
        guard let kept = keptRoots else { step = .failed("Nothing was removed. Your keep list cannot be read."); return }
        if kept.contains(where: { isSameOrUnderPath(path, $0) || isSameOrUnderPath($0, path) }) {
            step = .failed("Nothing was removed. It is on your keep list, or holds something on it.")
            return
        }
        if ProtectedPlaces.underHome.contains(where: { isSameOrUnderPath(home + "/" + $0, path) }) {
            step = .failed("Nothing was removed. It holds a place macOS guards.")
            return
        }
        let count = idx.files.count + idx.folders.reduce(0) { $0 + Int($1.looseFiles) } + idx.folders.count - 1
        // The folder as it is now: the engine moves it only while it is still this folder (rule 7). A place that is
        // not there (dummy mode's made-up disk) gets an identity no real folder has, which the real engine refuses.
        let identity = ItemIdentity.read(path) ?? ItemIdentity(device: 0, inode: 0, type: .directory, size: 0, mtimeNanos: 0)
        if let disk = diskTree?() {
            diskGoing = id
            map.set(FilesMap.going(disk, id), arrival: map.tree == nil ? .instant : .reflow)
        }
        review([PlanItem(ruleId: HeldClean.ownFilesRule, path: path, identity: identity, allocated: idx.totalBytes, itemCount: count)])
    }

    /// The folder of the read at this path, or nil.
    func folderIndex(_ path: String) -> Int32? {
        guard let idx = index else { return nil }
        for i in idx.folders.indices where idx.folders[i].parent >= 0 || idx.roots.contains(path) {
            if idx.path(folder: i) == path { return Int32(i) }
        }
        return nil
    }

    /// The read without what left: files and folders that went, so the Map closes over them without a new read.
    static func without(_ gone: Set<String>, in idx: FilesIndex) -> FilesIndex {
        var out = idx
        var goneFolder = [Bool](repeating: false, count: idx.folders.count)
        if !gone.isEmpty {
            for i in idx.folders.indices {
                let parent = Int(idx.folders[i].parent)
                if (parent >= 0 && goneFolder[parent]) || (parent >= 0 && gone.contains(idx.path(folder: i))) { goneFolder[i] = true }
            }
        }
        for i in idx.folders.indices where goneFolder[i] { out.folders[i].looseBytes = 0; out.folders[i].looseFiles = 0 }
        out.files = idx.files.indices.filter { !goneFolder[Int(idx.files[$0].folder)] && !gone.contains(idx.path(file: $0)) }.map { idx.files[$0] }
        return out
    }

    /// The stage is back at rest: the folder drawn as going is drawn as it is, and a view's Map comes back.
    func reviewEnded() {
        if goingFolder != nil { goingFolder = nil; rebuildMap(arrival: .reflow) }
        if diskGoing != nil {
            diskGoing = nil
            rebuildMap(arrival: .instant)
        }
    }
}
