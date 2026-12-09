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
    /// An invented icon: a plate inset as macOS insets its own, with a glyph.
    static func icon(_ symbol: String, plate: [UInt32], glyph: UInt32) -> NSImage {
        let side: CGFloat = 128
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let rect = NSRect(x: 12, y: 12, width: side - 24, height: side - 24)
            ctx.saveGState()
            ctx.addPath(Path(roundedRect: rect, cornerRadius: 24, style: .continuous).cgPath)
            ctx.clip()
            let colours = plate.map { MapTones.color($0) }
            if colours.count == 1 {
                ctx.setFillColor(colours[0]); ctx.fill(rect)
            } else if let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colours as CFArray, locations: nil) {
                ctx.drawLinearGradient(g, start: CGPoint(x: rect.minX, y: rect.maxY), end: CGPoint(x: rect.maxX, y: rect.minY), options: [])
            }
            ctx.restoreGState()
            if let s = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 46, weight: .semibold)) {
                let tinted = NSImage(size: s.size, flipped: false) { r in
                    s.draw(in: r); NSColor(cgColor: MapTones.color(glyph))?.set(); r.fill(using: .sourceAtop); return true
                }
                tinted.draw(in: NSRect(x: (side - s.size.width) / 2, y: (side - s.size.height) / 2, width: s.size.width, height: s.size.height))
            }
            return true
        }
    }

    static let special: [String: NSImage] = [
        "Paper Browser": icon("doc.text.magnifyingglass", plate: [0xF4F4F2], glyph: 0x3A3A3C),
        "Northfold Terminal": icon("terminal", plate: [0x1C1C1E], glyph: 0x9BE38F),
        "Marigold Photo Library": icon("camera.macro", plate: [0xFF9F0A, 0xFF375F, 0xBF5AF2, 0x0A84FF], glyph: 0xFFFFFF),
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
