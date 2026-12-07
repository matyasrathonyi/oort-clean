// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation
import OortCleanCore

/// Turns the Files read into the Map's tree: the chosen folders, their folders, and each listed file as a block of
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

    /// The Map of a first read still running: the largest files found so far, biggest first, in their chosen folder.
    public static func tree(streamed: [(path: String, record: FileRecord)], roots: [String]) -> Result {
        var byRoot: [String: [MapNode]] = [:]
        for (p, r) in streamed {
            guard let root = roots.first(where: { p.hasPrefix($0 + "/") }) else { continue }
            let id = fileID(p)
            byRoot[root, default: []].append(MapNode(id: id, name: r.name, bytes: r.allocated, kind: .yourFiles,
                                                     place: "", tint: tint(r.kind).rawValue, label: kindName(r.kind)))
        }
        let tops = roots.compactMap { r -> MapNode? in
            guard let kids = byRoot[r], !kids.isEmpty else { return nil }
            return MapNode(id: mapID("folder:" + r), name: (r as NSString).lastPathComponent, bytes: kids.reduce(0) { $0 + $1.bytes },
                           kind: .yourFiles, place: "Still reading.", children: kids, label: "Folder")
        }.sorted { $0.bytes > $1.bytes }
        return Result(tree: MapNode(id: rootID, name: "Your files", bytes: tops.reduce(0) { $0 + $1.bytes }, kind: .yourFiles,
                                    place: "", children: tops), files: [:])
    }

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
