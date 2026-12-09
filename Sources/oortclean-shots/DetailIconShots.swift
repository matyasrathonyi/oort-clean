// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The Apps detail line with an app's own icon (docs/DESIGN.md section 1, 2026-12-09), `oortclean-shots <folder>
// --detail-icon-only`: the 36 apps of mixed names, three of them with invented icons (a light one, a dark one, a
// colourful one), each hovered in turn, light and dark, at 2x, at the default window; the whole window and the line.
// Dummy Macs only: nothing on this Mac is read.

import AppKit
import OortCleanCore
import OortCleanDev
import OortCleanUI
import SwiftUI

@MainActor enum DetailIconShots {
    /// Invented icons from the dummy Macs' sample icons (`SampleAppIcons`): a light plate, a dark one, a vivid one.
    static let special: [String: NSImage] = [
        "Paper Browser": SampleAppIcons.icon(symbol: "doc.text.magnifyingglass", tint: 0xF4F4F2),
        "Northfold Terminal": SampleAppIcons.icon(symbol: "terminal", tint: 0x1C1C1E),
        "Marigold Photo Library": SampleAppIcons.icon(symbol: "camera.macro", tint: 0xFF375F),
    ]

    static let icons = AppIconSource { b in special[b.name] ?? SampleAppIcons.source.icon(b) }

    static func run(write writePNG: (CGImage, String) -> Void) async {
        let size = Size.window
        for name in ["Paper Browser", "Northfold Terminal", "Marigold Photo Library"] {
            for dark in [false, true] {
                let still = await AppsStillStates.mixed()
                guard let app = still.model.apps.apps.first(where: { $0.bundle.name == name }) else { still.release(); continue }
                still.model.apps.hovered = app.bundle.path
                let probe = StageProbe()
                let view = AppRoot(model: still.model).drawnOffscreen()
                    .environment(\.appIcons, icons).environment(\.stillHover, app.bundle.path).environment(\.stageProbe, probe)
                    .environment(\.colorScheme, dark ? .dark : .light).frame(width: size.width, height: size.height)
                let r = ImageRenderer(content: view)
                r.scale = 2
                r.proposedSize = ProposedViewSize(size)
                guard let cg = r.cgImage else { print("could not draw \(name)"); still.release(); continue }
                let slug = name.lowercased().replacingOccurrences(of: " ", with: "-") + (dark ? "-dark" : "-light")
                writePNG(cg, "apps-\(slug)")
                if let d = probe.frames[.detail] {
                    let crop = CGRect(x: (d.minX - 16) * 2, y: (d.minY - 12) * 2, width: (d.width + 32) * 2, height: (d.height + 24) * 2)
                    if let c = cg.cropping(to: crop) { writePNG(c, "line-\(slug)") }
                }
                still.release()
            }
        }
    }
}
