// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation
import OortCleanCore

/// Turns the Files read into the Map's tree: the folders read, their folders, and each listed file as a block of
/// its own, all in the files colour. A selected file is orange, the colour of what goes. Too many small blocks would
/// not draw, so in each folder what is smaller than 1/2,000 of the whole is gathered into one "Smaller files" block.
public enum FilesMap {
    public static let rootID = mapID("files:")
    public static let gatherFraction: Int64 = 2000

    public struct Result: Sendable {
        public var tree: MapNode
        /// The file behind each file block, as an index into `FilesIndex.files`.
        public var files: [MapID: Int32]
        /// The folder behind each folder block, as an index into `FilesIndex.folders`.
        public var folders: [MapID: Int32] = [:]
    }

    public static func fileID(_ path: String) -> MapID { mapID("file:" + path) }

    /// The tint of a kind of file on the Map and in the legend.
    public static func tint(_ k: FileKind) -> Category.FileTint {
        switch k {
        case .movie: .movie
        case .diskImage: .diskImage
        case .picture: .picture
        case .archive: .archive
        case .document: .document
        case .audio, .other: .other
        }
    }

    /// `only`: the legend's filter. Files of the other kinds are gathered in each folder into one block set aside,
    /// so every folder keeps its true size and the chosen kind stands out. `going`: a folder in the exact list before
    /// a removal, drawn as one block in the colour of what goes. `lit`: the files a state of the page is about (the
    /// copies of Duplicates); they stand out at any size, and the rest of each folder is set aside, as with `only`.
    /// The name and sentence of the block that holds what a lit state is not about.
    public struct Aside: Sendable {
        public var name: String
        public var place: String
    }
    public static let copiesAside = Aside(name: "Other files", place: "Files that are not copies of another.")
    public static let offerAside = Aside(name: "Other files", place: "Files not in this amount.")
    public static let listAside = Aside(name: "Other files", place: "Files not in this list.")
    /// The offer's one rule for the Map: every file its figure counts is drawn in the files colour itself, whatever
    /// its kind, and everything else (other files, files too small to draw) is the quiet set-aside block. So what is
    /// lit adds up to the figure, and nothing else looks lit.
    public static let offerTint = Category.FileTint.movie

    public static func tree(_ idx: FilesIndex, selected: Set<Int32>, only: Category.FileTint? = nil, going: Int32? = nil,
                            lit: Set<Int32>? = nil, aside: Aside = copiesAside, litTint: Category.FileTint? = nil,
                            lastUsed: (Int) -> Date) -> Result {
        let totals = idx.folderTotals()
        let whole = max(1, totals.prefix(idx.roots.count).reduce(0, +))
        let floor = whole / gatherFraction
        // A small folder that holds a lit file is drawn, not gathered, so the Map lights every lit byte.
        var holdsLit = [Bool](repeating: false, count: lit == nil ? 0 : idx.folders.count)
        for f in lit ?? [] where Int(f) < idx.files.count {
            var d = idx.files[Int(f)].folder
            while d >= 0 && !holdsLit[Int(d)] { holdsLit[Int(d)] = true; d = idx.folders[Int(d)].parent }
        }
        var kidsFolders = [[Int32]](repeating: [], count: idx.folders.count)
        for i in idx.folders.indices where idx.folders[i].parent >= 0 { kidsFolders[Int(idx.folders[i].parent)].append(Int32(i)) }
        var kidsFiles = [[Int32]](repeating: [], count: idx.folders.count)
        for i in idx.files.indices { kidsFiles[Int(idx.files[i].folder)].append(Int32(i)) }
        var files: [MapID: Int32] = [:]
        var folderIDs: [MapID: Int32] = [:]

        func folderNode(_ i: Int, path: String) -> MapNode {
            let id = mapID("folder:" + path)
            folderIDs[id] = Int32(i)
            let name = idx.folders[i].parent < 0 ? (path as NSString).lastPathComponent : idx.folders[i].name
            if let going, going == Int32(i) {
                return MapNode(id: id, name: name, bytes: totals[i], kind: .canGo, place: "Goes with this removal.", label: "Folder")
            }
            var children: [MapNode] = []
            var gathered: Int64 = idx.folders[i].looseBytes
            var setAside: Int64 = 0
            for c in kidsFolders[i] {
                let b = totals[Int(c)]
                guard b > 0 else { continue }
                let p = path + "/" + idx.folders[Int(c)].name
                // One tint for what is lit: a folder with nothing lit in it is part of the quiet block, not a block.
                if litTint != nil, lit != nil, !holdsLit[Int(c)] { setAside += b; continue }
                if b < floor && !(lit != nil && holdsLit[Int(c)]) { gathered += b; continue }
                children.append(folderNode(Int(c), path: p))
            }
            for f in kidsFiles[i] {
                let r = idx.files[Int(f)]
                if let lit {
                    if !lit.contains(f) && !selected.contains(f) { setAside += r.allocated; continue }
                } else {
                    if let only, tint(r.kind) != only, !selected.contains(f) { setAside += r.allocated; continue }
                    if r.allocated < floor && !selected.contains(f) { gathered += r.allocated; continue }
                }
                let p = path + "/" + r.name
                let id = fileID(p)
                files[id] = f
                let used = lastUsed(Int(f))
                children.append(MapNode(id: id, name: r.name, bytes: r.allocated, kind: selected.contains(f) ? .canGo : .yourFiles,
                                        place: "Last used \(used.formatted(.dateTime.month(.wide).year())). Press to select it.",
                                        tint: selected.contains(f) ? 0 : ((lit != nil ? litTint : nil) ?? tint(r.kind)).rawValue,
                                        label: kindName(r.kind)))
            }
            // One tint for what is lit: what is not lit, small or not, is set aside with the rest.
            if litTint != nil && lit != nil { setAside += gathered; gathered = 0 }
            if setAside > 0 {
                children.append(MapNode(id: mapID("aside:" + path), name: lit == nil ? "Other kinds" : aside.name, bytes: setAside, kind: .yourFiles,
                                        place: lit == nil ? "Files of the kinds the legend does not show now." : aside.place,
                                        tint: Category.FileTint.setAside.rawValue,
                                        label: "Files"))
            }
            if gathered > 0 {
                children.append(MapNode(id: mapID("smaller:" + path), name: "Smaller files", bytes: gathered, kind: .yourFiles,
                                        place: "Files too small to draw one by one, and files under 1 MB.",
                                        tint: Category.FileTint.other.rawValue, label: "Files"))
            }
            children.sort { $0.bytes > $1.bytes }
            return MapNode(id: id, name: name, bytes: totals[i], kind: .yourFiles,
                           place: "Press to go inside.", children: children, tint: Category.FileTint.folder.rawValue, label: "Folder")
        }

        var tops: [MapNode] = []
        for (i, r) in idx.roots.enumerated() where idx.folders[i].notEntered == .entered && totals[i] > 0 {
            tops.append(folderNode(i, path: r))
        }
        tops.sort { $0.bytes > $1.bytes }
        let tree = MapNode(id: rootID, name: "Your files", bytes: tops.reduce(0) { $0 + $1.bytes }, kind: .yourFiles,
                           place: "The folders you chose.", children: tops)
        return Result(tree: tree, files: files, folders: folderIDs)
    }

    /// The Overview's disk Map with a view's files on it (SPEC section 2): each folder of the person's own files
    /// that was read takes its place as the view drew it (`files`), with its lit files; everything else, at every
    /// level, becomes one quiet "Other files" block, so the Map keeps the disk's proportions and lights only what the
    /// view counts. A folder read that the disk Map gathered into a smaller block is added beside the others, so
    /// every lit byte is drawn.
    public static func onDisk(_ disk: MapNode, files r: Result, roots read: [String], path: (MapNode) -> String?,
                              aside: Aside) -> MapNode {
        // Only a folder with something lit takes its place; one with nothing lit is part of the quiet block.
        func hasLit(_ n: MapNode) -> Bool { r.files[n.id] != nil || n.kind == .canGo || n.children.contains(where: hasLit) }
        var byRoot: [String: MapNode] = [:]
        for root in read {
            let id = mapID("folder:" + root)
            if let t = r.tree.children.first(where: { $0.id == id }), hasLit(t) { byRoot[root] = t }
        }
        let roots = Array(byRoot.keys)
        var placed: Set<String> = []
        func walk(_ n: MapNode) -> MapNode? {
            let p = path(n)
            if let p, let sub = byRoot[p] { placed.insert(p); return sub }
            let mayHold = p.map { p in roots.contains { $0 != p && isUnder($0, p) } } ?? !n.children.isEmpty
            guard mayHold else { return nil }
            var kids: [MapNode] = []
            var other = max(0, n.bytes - n.children.reduce(0) { $0 + $1.bytes })
            for c in n.children {
                if let k = walk(c) { kids.append(k) } else { other += c.bytes }
            }
            guard !kids.isEmpty else { return nil }
            if other > 0 { kids.append(asideNode(n, other, aside)) }
            kids.sort { $0.bytes > $1.bytes }
            var out = n
            out.children = kids
            out.bytes = kids.reduce(0) { $0 + $1.bytes }
            return out
        }
        var out = walk(disk) ?? {
            var o = disk
            o.children = disk.bytes > 0 ? [asideNode(disk, disk.bytes, aside)] : []
            return o
        }()
        let missing = roots.filter { !placed.contains($0) }.compactMap { byRoot[$0] }
        if !missing.isEmpty, let g = out.children.firstIndex(where: { $0.kind == .yourFiles && !$0.children.isEmpty }) {
            // Into the "Your files" group, where the Map draws the person's own folders.
            out.children[g].children += missing
            out.children[g].children.sort { $0.bytes > $1.bytes }
            out.children[g].bytes = out.children[g].children.reduce(0) { $0 + $1.bytes }
            out.children.sort { $0.bytes > $1.bytes }
            out.bytes = out.children.reduce(0) { $0 + $1.bytes }
        } else if !missing.isEmpty {
            out.children += missing
            out.children.sort { $0.bytes > $1.bytes }
            out.bytes = out.children.reduce(0) { $0 + $1.bytes }
        }
        return out
    }

    /// The disk Map with one block in the colour of what goes: a folder of the Overview's Map in the exact list,
    /// from its context menu.
    public static func going(_ disk: MapNode, _ id: MapID) -> MapNode {
        var out = disk
        if disk.id == id {
            out.kind = .canGo
            out.children = []
            out.place = "Goes with this removal."
            return out
        }
        out.children = disk.children.map { going($0, id) }
        return out
    }

    private static func asideNode(_ n: MapNode, _ bytes: Int64, _ aside: Aside) -> MapNode {
        MapNode(id: mapID("lens-aside:\(n.id)"), name: aside.name, bytes: bytes, kind: n.kind == .yourFiles ? .yourFiles : n.kind,
                place: aside.place, tint: Category.FileTint.setAside.rawValue, label: "Other")
    }

    private static func isUnder(_ p: String, _ root: String) -> Bool { p == root || p.hasPrefix(root == "/" ? "/" : root + "/") }

    public static func kindName(_ k: FileKind) -> String {
        switch k {
        case .movie: "Movie"
        case .picture: "Picture"
        case .audio: "Audio"
        case .archive: "Archive"
        case .diskImage: "Disk image"
        case .document: "Document"
        case .other: "File"
        }
    }

    /// The mark of a kind (`OortIcon`): the list's quiet cue, in the secondary text colour.
    public static func symbol(_ k: FileKind) -> OortIcon {
        switch k {
        case .movie: .film
        case .picture: .image
        case .audio: .music
        case .archive: .box
        case .diskImage: .drive
        case .document: .documents
        case .other: .file
        }
    }
}
