// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import AppKit
import OortCleanCore
@testable import OortCleanDev
@testable import OortCleanUI
import SwiftUI
import Testing

/// An app's page and the result of removing an app, in a live window (the layout the app uses, not the offscreen one).
@MainActor @Suite struct AppsPageTests {
    /// An app with eight parts, long names and cautions: the case where rows used to overlap.
    static func crowded(home: String) -> AppEntry {
        let path = "/Applications/Studio Pro With A Very Long Name For A Narrow Window.app"
        let b = AppBundle(path: path, bundleId: "com.sample.studiopro", name: "Studio Pro With A Very Long Name For A Narrow Window", version: "2.4",
                          teamId: "SAMPLE1234", groupIds: [], nestedIds: [], executables: [], fromAppStore: false, hasSystemExtension: false,
                          movable: true, moveBlock: nil, identity: ItemIdentity(device: 1, inode: 1, type: .directory, size: 0, mtimeNanos: 0))
        let kinds: [(String, String, AppEvidence, String?)] = [
            ("app-bundle", "The app", .appBundle, nil),
            ("app-container", "Container", .containerMetadata, nil),
            ("app-group-container", "Shared container", .groupEntitlement, "Also used by Studio Sync, Studio Mixer and Studio Tape. Not ticked."),
            ("app-support", "Support files", .identifierName, nil),
            ("app-caches", "Caches", .identifierName, nil),
            ("app-preferences", "Settings", .identifierName, nil),
            ("app-saved-state", "Saved windows", .identifierName, nil),
            ("app-support-by-name", "Folder with the app's name", .nameHint, "Only its name matches. It may belong to this app; look before you remove it."),
        ]
        let parts = kinds.enumerated().map { i, k in
            AppPart(placeId: k.0, title: k.1, path: i == 0 ? path : home + "/Library/Application Support/part-\(i)-com.sample.studiopro.with.a.long.identifier",
                    evidence: k.2, evidenceId: b.bundleId, because: k.3 ?? "Named exactly with the app's identifier.",
                    identity: ItemIdentity(device: 1, inode: UInt64(10 + i), type: .directory, size: 0, mtimeNanos: 0),
                    allocated: Int64(1 << 20) * Int64(90 - i * 10), privateBytes: nil, removable: k.3 == nil, tickedByDefault: k.3 == nil,
                    note: k.3, sharedWith: [])
        }
        return AppEntry(bundle: b, parts: parts, running: false, notRemovable: nil)
    }

    @Test(arguments: [Size.windowMin, Size.window, CGSize(width: 1600, height: 1000), CGSize(width: 1400, height: 560)])
    func partRowsAreOneLineAndNeverOverlap(_ size: CGSize) async throws {
        let s = try #require(StageStates.all.first { $0.name == "apps" })
        let m = await s.model()
        let a = Self.crowded(home: m.apps.home)
        m.apps.apply(AppsReport(rulesVersion: "", home: m.apps.home, apps: [a], leftovers: [], unseen: [], fullDiskAccess: true, seconds: 0))
        await m.apps.openPage(a)
        let probe = StageProbe()
        let w = Hosted.window(m, size, probe: probe)
        await Hosted.settle(w)
        let rows = a.parts.compactMap { p in probe.rows[p.id].map { (p, $0.frame) } }
        // At least the rows the window shows were laid out; the rest scroll.
        #expect(rows.count >= 2, "\(size): \(rows.count) rows laid out")
        for (i, r) in rows.enumerated() {
            #expect(r.1.height <= Size.row + 1, "\(size): \(r.0.title) is \(r.1.height) high")
            for o in rows[(i + 1)...] {
                #expect(!r.1.insetBy(dx: 0, dy: 0.5).intersects(o.1), "\(size): \(r.0.title) overlaps \(o.0.title)")
            }
        }
        // The header and the buttons stay inside the window.
        let bounds = CGRect(origin: .zero, size: size).insetBy(dx: -1, dy: -1)
        if let b = probe.frames[.buttons] { #expect(bounds.contains(b), "\(size): buttons at \(b)") }
        if let h = probe.frames[.header] { #expect(bounds.contains(h), "\(size): header at \(h)") }
        // The folder that only shares the app's name is shown and cannot be ticked.
        let hint = try #require(a.parts.last)
        #expect(probe.rows[hint.id]?.enabled == false)
        #expect(!m.apps.ticked.contains(hint.id))
    }

    @Test func theResultsDiskTakesTheRemovedAppOutOfApps() async throws {
        let s = try #require(StageStates.all.first { $0.name == "app moved" })
        let m = await s.model()
        let removed = m.apps.removedByBand[.apps] ?? 0
        #expect(removed > 0, "the removed app was counted in no band: \(m.apps.removedByBand)")
        let before = DiskBand.from(m.map.tree)
        let apps = try #require(before.first { $0.kind == .apps }).bytes
        #expect(m.apps.bands(before, rolled: 1).first { $0.kind == .apps }?.bytes == max(0, apps - removed))
        // Before the roll the band still holds it.
        #expect(m.apps.bands(before, rolled: 0).first { $0.kind == .apps }?.bytes == apps)
        // Another band keeps its reading.
        if let files = before.first(where: { $0.kind == .yourFiles }) {
            #expect(m.apps.bands(before, rolled: 1).first { $0.kind == .yourFiles }?.bytes == files.bytes)
        }
        await m.apps.done()
        #expect(m.apps.removedByBand.isEmpty)
    }

    @Test func aPathCountsInTheMapsBand() {
        let home = "/Users/sample"
        #expect(AppsModel.band(of: "/Applications/Video Editor.app", home: home) == .apps)
        #expect(AppsModel.band(of: home + "/Applications/Notes.app", home: home) == .apps)
        #expect(AppsModel.band(of: home + "/Library/Application Support/com.sample.x", home: home) == .apps)
        #expect(AppsModel.band(of: home + "/Library/Containers/com.sample.x", home: home) == .apps)
        #expect(AppsModel.band(of: home + "/Library/Caches/com.sample.x", home: home) == .system)
        #expect(AppsModel.band(of: home + "/Library/Developer/Xcode", home: home) == .developer)
        #expect(AppsModel.band(of: home + "/.cache/x", home: home) == .developer)
        #expect(AppsModel.band(of: home + "/Documents/x", home: home) == .yourFiles)
    }
}
