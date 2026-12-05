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

    @Test func fewAppsFillTheRoomAndManyScroll() {
        let few: [CGFloat] = [168, 133, 128, 122]
        let room = CGSize(width: 730, height: 450)
        let k = AppsGridLayout.fill(few, in: room, spacing: 8)
        #expect(k > 1.3)
        let rows = AppsGridLayout.rows(few.map { CGSize(width: $0 * k, height: $0 * k) }, width: room.width, spacing: 8)
        let h = rows.reduce(0) { $0 + $1.height } + 8 * CGFloat(rows.count - 1)
        #expect(h <= room.height && h > room.height * 0.8)
        // Ratios stay: each tile still shows its true size against the others.
        #expect(AppsGridLayout.fill(Array(repeating: 64, count: 300), in: room, spacing: 8) == 1)
    }
}
