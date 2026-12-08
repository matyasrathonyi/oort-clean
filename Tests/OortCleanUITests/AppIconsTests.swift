// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The app shows each app's own icon; dummy Macs and renders use sample icons, never the generic document icon.

import AppKit
import Foundation
import OortCleanCore
@testable import OortCleanUI
import Testing

@MainActor @Suite struct AppIconsTests {
    /// A small bitmap of an icon, to compare two icons by what they show.
    func pixels(_ i: NSImage) -> Data? {
        let side = 32
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        i.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        return rep.bitmapData.map { Data(bytes: $0, count: rep.bytesPerRow * side) }
    }

    /// The real reader on /System/Applications (read only; an empty temporary folder as home): each app gets its own
    /// icon from the system, not the generic one a path without a bundle gets.
    @Test func realAppsShowTheirOwnIcons() throws {
        let home = (NSTemporaryDirectory() as NSString).appendingPathComponent("oortclean-icons-" + UUID().uuidString)
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: home) }
        var r = AppsReader(rules: try AppRuleLoader.loadBundled(), home: home, fullDiskAccess: false, running: nil)
        r.appFoldersOverride = ["/System/Applications"]
        let apps = r.read().apps.prefix(4)
        #expect(apps.count >= 2)
        let generic = try #require(pixels(NSWorkspace.shared.icon(forFile: home + "/Nothing.app")))
        var seen = Set<Data>()
        for a in apps {
            let icon = try #require(AppIconSource.workspace.icon(a.bundle))
            let p = try #require(pixels(icon))
            #expect(p != generic, "\(a.bundle.name) has the generic icon")
            seen.insert(p)
        }
        #expect(seen.count == apps.count, "two apps share one icon")
    }

    @Test func sampleIconsAreNotTheGenericIcon() throws {
        let generic = try #require(pixels(NSWorkspace.shared.icon(forFile: "/dev/null/Video Editor.app")))
        let b = AppBundle(path: "/dev/null/Video Editor.app", bundleId: "com.example.video", name: "Video Editor", version: nil, teamId: nil,
                          groupIds: [], nestedIds: [], executables: [], fromAppStore: false, hasSystemExtension: false, movable: true,
                          moveBlock: nil, identity: ItemIdentity(device: 1, inode: 1, type: .directory, size: 0, mtimeNanos: 0))
        let icon = try #require(SampleAppIcons.source.icon(b))
        #expect(pixels(icon) != generic)
        // The same name always gets the same plate.
        #expect(SampleAppIcons.tint(for: "Browser") == SampleAppIcons.tint(for: "Browser"))
    }

    @Test func tilesFillTheRoomAndManyScrollInFullRows() throws {
        let room = CGSize(width: 632, height: 403)
        // One, four and twelve apps fill the room: the tiles and the gaps between them cover it, every tile reads.
        for few in [[CGFloat(168)], [168, 166, 145, 103], [168, 166, 145, 113, 104, 103, 100, 98, 96, 94, 93, 87]] {
            let l = try #require(AppsTreemap.layout(few, in: room, gap: 8, sizeOrder: true))
            #expect(l.height == room.height)
            #expect(AppsTreemap.reads(l.rects))
            let covered = l.rects.reduce(0) { $0 + $1.width * $1.height }
            #expect(covered > room.width * room.height * 0.85)
            #expect(l.rects.allSatisfy { CGRect(origin: .zero, size: room).insetBy(dx: -0.5, dy: -0.5).contains($0) })
            // No two tiles overlap.
            for (i, a) in l.rects.enumerated() { for b in l.rects[(i + 1)...] { #expect(!a.insetBy(dx: 0.5, dy: 0.5).intersects(b)) } }
            // Areas keep their order: a larger app never gets a smaller tile.
            let areas = l.rects.map { $0.width * $0.height }
            #expect(zip(areas, areas.dropFirst()).allSatisfy { $0 >= $1 * 0.9 })
        }
        // Sixty apps run past the room in rows as wide as it, every tile still readable, and scroll.
        let many = (0..<60).map { (CGFloat(168) - CGFloat($0) * 1.6).rounded() }
        let l = try #require(AppsTreemap.layout(many, in: room, gap: 8, sizeOrder: true))
        #expect(l.height > room.height)
        #expect(AppsTreemap.reads(l.rects))
        #expect(abs((l.rects.map(\CGRect.maxX).max() ?? 0) - room.width) <= 1)
        // In another order the tiles read in rows, in that order.
        let named = try #require(AppsTreemap.layout([100, 168, 90, 140], in: room, gap: 8, sizeOrder: false))
        let starts = named.rects.map { ($0.minY, $0.minX) }
        #expect(zip(starts, starts.dropFirst()).allSatisfy { $0.0 < $1.0 || ($0.0 == $1.0 && $0.1 < $1.1) })
    }

    /// What a tile says follows from its size alone: a tile larger in both directions never says less, and the size
    /// is only shown where its longest form fits on one line.
    @Test func aTileSaysMoreAsItGrows() {
        func rank(_ w: AppTile.Words) -> Int { switch w { case .none: 0; case .size, .beside: 1; case .nameAndSize, .filling: 2 } }
        let steps = stride(from: CGFloat(64), through: 320, by: 4).map { $0 }
        for w in steps {
            for h in steps {
                let here = rank(AppTile.words(width: w, height: h))
                #expect(rank(AppTile.words(width: w + 4, height: h)) >= here, "\(w)x\(h) wider")
                #expect(rank(AppTile.words(width: w, height: h + 4)) >= here, "\(w)x\(h) taller")
            }
        }
        // The size under the icon has the tile's width less its padding; beside the icon, what the icon leaves.
        let longest = ("999.9 MB" as NSString).size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: TypeStyle.bodySize, weight: .regular)]).width
        #expect(84 - 2 * Space.xs >= longest)
        #expect(AppTile.wordsLeast >= longest)
    }

    /// While the first read fills the grid, every tile is one size, of the kind that shows a name and a size, in the
    /// apps' order, row by row, within the room's width.
    @Test func aFillingGridHasRoomForEverySize() throws {
        for (n, width) in [(1, CGFloat(632)), (12, 632), (40, 632), (120, 472), (7, 70)] {
            let l = try #require(AppsTreemap.filling(n, width: width, room: 403, gap: 8))
            #expect(l.rects.count == n)
            #expect(l.rects.allSatisfy { $0.size == l.rects[0].size })
            for r in l.rects {
                #expect(AppTile.words(width: r.width, height: r.height) == .nameAndSize || width < 96, "\(n) in \(width)")
                #expect(r.maxX <= width + 0.5)
            }
            let starts = l.rects.map { ($0.minY, $0.minX) }
            #expect(zip(starts, starts.dropFirst()).allSatisfy { $0.0 < $1.0 || ($0.0 == $1.0 && $0.1 < $1.1) })
            #expect(l.height >= 403 && l.height >= (l.rects.map(\.maxY).max() ?? 0))
        }
    }

    /// While the grid fills, a name is set on at most two lines of the tile's room, broken between words, each line
    /// whole; ordinary names fit the filling tile; only a name that cannot fit two lines is left out, never cut.
    @Test func aFillingTileSetsItsNameOnTwoWholeLines() throws {
        let room = AppsTreemap.fillingWidth - 2 * Space.xs
        let names = AppsBench.names + ["Harbor Darkroom Classic 10", "Quillworks Drafts 2 3"]
        for n in names {
            let lines = try #require(AppTile.nameLines(n, room: room), "\(n) does not fit two lines")
            #expect(lines.count <= 2)
            #expect(lines.joined(separator: " ") == n)
            for l in lines { #expect(AppTile.nameWidth(l) <= room, "\(l)") }
        }
        // A word wider than the room, or a name of three lines, is left out whole.
        #expect(AppTile.nameLines("Supercalifragilisticexpialidocious", room: room) == nil)
        #expect(AppTile.nameLines("Harbor Darkroom Classic Studio Edition Plus", room: room) == nil)
        // The filling tile has the height for the icon, two name lines and the size line.
        let f = NSFont.systemFont(ofSize: TypeStyle.bodySize, weight: .medium)
        let lineHeight = ceil(f.ascender - f.descender + f.leading)
        #expect(AppTile.fillingIcon + 3 * lineHeight + 2 * Space.xxs <= AppsTreemap.fillingHeight - 2 * Space.xs)
    }

    /// A tile shows its app's name only whole (the owner, 2026-12-07): where it fits the room the tile's size gives a
    /// name, never cut; else no name. Where the icon and size go depends on the size alone, so a tile without its name
    /// lays them out as its neighbours do.
    @Test func aTileShowsANameOnlyWhole() throws {
        let names = ["Hail", "Memos", "Tempo Pro", "Paper Browser", "Fernhill Slide Maker", "Harbor Darkroom Classic"]
        for w in stride(from: CGFloat(64), through: 320, by: 8) {
            for h in stride(from: CGFloat(64), through: 200, by: 8) {
                for n in names {
                    let fits = AppTile.nameFits(n, width: w, height: h)
                    if let room = AppTile.nameRoom(width: w, height: h) {
                        #expect(fits == (AppTile.nameWidth(n) <= room), "\(n) at \(w)x\(h)")
                        // A tile of the same kind and wider never drops a name a narrower one shows.
                        if fits, AppTile.words(width: w + 8, height: h) == AppTile.words(width: w, height: h) {
                            #expect(AppTile.nameFits(n, width: w + 8, height: h), "\(n) at \(w + 8)x\(h)")
                        }
                    } else {
                        #expect(!fits, "\(n) at \(w)x\(h): this size shows no name")
                    }
                }
            }
        }
        #expect(AppTile.nameFits("Hail", width: 112, height: 112))
        #expect(!AppTile.nameFits("Harbor Darkroom Classic", width: 112, height: 112))
        #expect(AppTile.nameFits("Harbor Darkroom Classic", width: 320, height: 160))
        // The tile never cuts a name with an ellipsis.
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/OortCleanUI/Views/AppsView.swift")
        let src = try String(contentsOf: file.standardizedFileURL, encoding: .utf8)
        let tile = try #require(src.range(of: "struct AppTile: View {")).lowerBound
        let end = try #require(src.range(of: "struct AppsDetailLine", range: tile..<src.endIndex)).lowerBound
        #expect(!src[tile..<end].contains("truncationMode"))
    }
}
