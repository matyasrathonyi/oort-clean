// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import AppKit
import OortCleanCore
import SwiftUI

/// Frame times of the Apps grid with synthetic apps, off screen. Reads nothing from the disk.
@MainActor public enum AppsBench {
    /// Invented app names from short to very long, so the renders show how a tile treats a name that does not fit.
    /// Sample data names no real product or company.
    public static let names = ["Harbor Darkroom Classic", "Fernhill Slide Maker", "Bright Source Text", "Reel Trim Pro",
                        "Quillworks Drafts 2", "Paper Browser", "Fernhill Ledger", "Tempo Pro", "Brushworks Pro",
                        "Hail", "1Safehold", "Memos"]

    /// A Mac's worth of invented names, one word to four, with one long single word, for the renders of how tiles
    /// carry names (`oortclean-shots <folder> --app-tiles-only`).
    public static let mixedNames = [
        "Harbor Darkroom Classic", "Lantern Code (Preview)", "Stillwater Audio Workstation", "Cobaltworks Spreadsheet Creator",
        "Reel Trim Pro", "Marigold Photo Library", "Bright Source Text", "Fernhill Slide Maker Studio", "Paper Browser",
        "Quillworks Drafts 2", "Photocalibratorium", "Copperline Mail", "Tempo Pro", "Northfold Terminal", "Brushworks Pro",
        "Hail", "Paperclip Clipboard History", "Orbitty", "Fernhill Ledger", "Gramophone", "Kettle", "Tideline Notes",
        "Doodlepad Lite", "Wren", "Ferryman VPN", "Driftwood", "Atlasview Maps", "Moth", "Hearthside Recipes", "Signalbox",
        "Quietude Focus Timer", "Bramble Archive Utility", "Glasshouse", "1Safehold", "Memos", "Pinewhistle",
    ]

    static func sample(_ n: Int, names: [String] = names) -> [AppEntry] {
        var out: [AppEntry] = []
        var seed: UInt64 = 7
        for i in 0..<n {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let size = Int64(1 << 20) + Int64(seed >> 33) % Int64(4 << 30) / Int64(i + 1)
            let id = ItemIdentity(device: 1, inode: UInt64(i + 1), type: .directory, size: 0, mtimeNanos: 0)
            let name = i < names.count ? names[i] : "\(names[i % names.count]) \(i / names.count + 1)"
            let b = AppBundle(path: "/Applications/\(name).app", bundleId: "com.sample.app\(i)", name: name, version: "1.0",
                              teamId: "SAMPLE", groupIds: [], nestedIds: [], executables: [], fromAppStore: false,
                              hasSystemExtension: false, movable: true, moveBlock: nil, identity: id)
            let part = AppPart(placeId: "app-bundle", title: "The app", path: b.path, evidence: .appBundle, evidenceId: b.bundleId,
                               because: "", identity: id, allocated: size, privateBytes: nil, removable: true, tickedByDefault: true,
                               note: nil, sharedWith: [])
            out.append(AppEntry(bundle: b, parts: [part], running: false, notRemovable: nil))
        }
        return out.sorted { $0.trueSize > $1.trueSize }
    }

    /// A report of `n` synthetic apps and no leftovers, for the renders of the tiles at every count.
    public static func report(_ n: Int, home: String, names: [String] = names) -> AppsReport {
        AppsReport(rulesVersion: "", home: home, apps: sample(n, names: names), leftovers: [], unseen: [], fullDiskAccess: true, seconds: 0)
    }

    public static func run(apps n: Int, frames: Int = 60) -> String {
        let apps = sample(n)
        let largest = apps.first?.trueSize ?? 1
        let sizes = apps.map { a -> CGSize in let s = AppTile.side(a.trueSize, largest: largest); return CGSize(width: s, height: s) }
        var layout: [Double] = []
        for _ in 0..<frames {
            let t = DispatchTime.now().uptimeNanoseconds
            _ = AppsGridLayout.rows(sizes, width: 832, spacing: Space.xs)
            layout.append(Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6)
        }
        let icon = NSImage(size: NSSize(width: 64, height: 64))
        let icons = AppIconSource { _ in icon }
        var draw: [Double] = []
        for i in 0..<12 {
            let view = AppsGridLayout(spacing: Space.xs) {
                ForEach(apps) { a in AppTile(app: a, side: AppTile.side(a.trueSize, largest: largest), action: {}) }
            }
            .frame(width: 832)
            .environment(\.appIcons, icons)
            .drawnOffscreen()
            let r = ImageRenderer(content: view)
            r.scale = 2
            let t = DispatchTime.now().uptimeNanoseconds
            _ = r.cgImage
            if i > 1 { draw.append(Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6) }
        }
        func med(_ a: [Double]) -> Double { let s = a.sorted(); return s[s.count / 2] }
        return String(format: "%d apps: grid rows %.3f ms (median of %d), whole grid laid out and drawn off screen %.1f ms (median of %d, worst %.1f)",
                      n, med(layout), layout.count, med(draw), draw.count, draw.max() ?? 0)
    }
}
