// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Sample app icons for the Dev build's dummy Macs and the offscreen renders: a symbol on a continuous squircle plate,
// in tints of the palette. Third-party icons are not committed to this public repository, and a dummy app has no
// bundle on disk to take an icon from, so the system would draw its generic document icon instead. The app itself
// always shows each app's own icon (AppIconSource.workspace).

import AppKit
import SwiftUI

public enum SampleAppIcons {
    /// Plate tints, all from the palette: the category colours and the graphite of the bars.
    static let tints: [UInt32] = [Category.files.0, Category.apps.0, Category.developer.0, Category.system.0, Category.canGo.0,
                                  Palette.graphite.light]

    /// A symbol for the sample apps' names; anything else gets the generic app glyph.
    static let symbols: [String: String] = [
        "Video Editor": "film", "Photo Studio": "camera.aperture", "Music Maker": "music.note", "Browser": "globe",
        "Pro Audio": "waveform", "Office": "doc.richtext", "Game": "gamecontroller", "Xcode": "hammer", "Xcode-beta": "hammer",
    ]

    /// The same name always gets the same tint (a fixed hash: Swift's own changes from run to run).
    static func tint(for name: String) -> UInt32 {
        var h: UInt32 = 5381
        for u in name.unicodeScalars { h = (h &* 33) &+ u.value }
        return tints[Int(h % UInt32(tints.count))]
    }

    @MainActor static var cache: [String: NSImage] = [:]

    /// A 128 pt icon: the plate inset as macOS insets its own icons, the symbol in the label colour for the tint.
    @MainActor public static func icon(symbol: String, tint: UInt32) -> NSImage {
        let key = "\(symbol)-\(tint)"
        if let i = cache[key] { return i }
        let side: CGFloat = 128
        let img = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            let inset: CGFloat = 12 // off-scale: macOS's icon grid leaves this margin around the plate
            let rect = NSRect(x: inset, y: inset, width: side - 2 * inset, height: side - 2 * inset)
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.addPath(Path(roundedRect: rect, cornerRadius: 24, style: .continuous).cgPath) // off-scale: the plate's corner
            ctx.setFillColor(MapTones.color(tint))
            ctx.fillPath()
            if let s = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 46, weight: .medium)) { // off-scale: the glyph on the plate
                let label = MapTones.color(Category.label(on: tint))
                let tinted = NSImage(size: s.size, flipped: false) { r in
                    s.draw(in: r)
                    NSColor(cgColor: label)?.set()
                    r.fill(using: .sourceAtop)
                    return true
                }
                tinted.draw(in: NSRect(x: (side - s.size.width) / 2, y: (side - s.size.height) / 2, width: s.size.width, height: s.size.height))
            }
            return true
        }
        cache[key] = img
        return img
    }

    /// Icons for apps by name, for dummy Macs and renders.
    public static let source = AppIconSource { b in
        icon(symbol: symbols[b.name] ?? "app", tint: tint(for: b.name))
    }
}
