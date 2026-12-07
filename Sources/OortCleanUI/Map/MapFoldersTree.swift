// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The Map's folders made from a plain tree, without a scan index. The Dev build's dummy disk uses it (docs/DEV.md).

import Foundation

/// A folder and the folders inside it, with sizes. `bytes` holds everything inside, children included.
public struct MapFolderTree: Sendable, Equatable {
    public var path: String
    public var bytes: Int64
    public var children: [MapFolderTree]
    public init(path: String, bytes: Int64, children: [MapFolderTree] = []) {
        self.path = path; self.bytes = bytes; self.children = children
    }
}

extension MapFolders {
    /// The folders of each group, top folders first. Names follow `read(index:)`: a top folder by its path as a
    /// person reads it, a child by its own name.
    public init(groups: [(kind: MapKind, tops: [MapFolderTree])], home: String, homeLooseFiles: Int64 = 0) {
        self.init()
        self.homeLooseFiles = homeLooseFiles
        func add(_ t: MapFolderTree, kind: MapKind, top: Bool) -> Int32 {
            let id = Int32(folders.count)
            folders.append(Folder(path: t.path, name: top ? MapPlaceNames.name(t.path, home: home) : (t.path as NSString).lastPathComponent,
                                  bytes: t.bytes, children: [], kind: kind))
            let kids = t.children.filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }.map { add($0, kind: kind, top: false) }
            folders[Int(id)].children = kids
            return id
        }
        var out: [(kind: MapKind, members: [Int32])] = []
        for k in Self.groupOrder {
            let tops = groups.filter { $0.kind == k }.flatMap(\.tops).filter { $0.bytes > 0 }
            guard !tops.isEmpty else { continue }
            let ids = tops.map { add($0, kind: k, top: true) }
            out.append((k, ids.sorted { folders[Int($0)].bytes > folders[Int($1)].bytes }))
        }
        self.groups = out
    }
}
