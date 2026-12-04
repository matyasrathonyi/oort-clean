// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The category colours (the owner, 2026-12-04, from the oort website). They fill Map blocks, bar parts and legend
// swatches only: never a text colour, a box ground or a button. The one filled button of a screen stays `Palette.press`.
// Each category keeps its colour everywhere. Children inside a block are a lighter or darker step of their parent's
// colour, and the label colour on every fill and step is chosen by computed contrast, at least 4.5:1
// (`CategoryTests`). No other colour is added without the owner.

import Foundation

public enum Category {
    /// The six fills in the owner's order: light, dark.
    public static let files: (UInt32, UInt32) = (0x1B2F86, 0x345CD6)
    public static let apps: (UInt32, UInt32) = (0x2A8371, 0x2A8371)
    public static let developer: (UInt32, UInt32) = (0xF2C94C, 0xF2C94C)
    public static let system: (UInt32, UInt32) = (0x8EA6F0, 0x8EA6F0)
    public static let canGo: (UInt32, UInt32) = (0xFF5C1A, 0xFF5C1A)
    public static let unseen: (UInt32, UInt32) = (0x8A8D94, 0x8A8D94)

    /// The two label colours a fill can take.
    public static let white: UInt32 = 0xFFFFFF
    public static let ink: UInt32 = 0x1D1D1F

    /// How far one step moves a fill toward white or black.
    static let stepAmount = 0.16
    /// Held items are can-go items a clean moved: the can-go colour, three steps lighter. A step, not a new colour.
    static let heldSteps = 3

    static func base(_ k: MapKind, dark: Bool) -> UInt32 {
        let pair: (UInt32, UInt32)
        switch k {
        case .yourFiles: pair = files
        case .apps: pair = apps
        case .developer: pair = developer
        case .system: pair = system
        case .canGo, .held: pair = canGo
        case .notVisible: pair = unseen
        }
        return dark ? pair.1 : pair.0
    }

    /// The fill of a block of kind `k` at `step` (0 is the category's own colour; children alternate 0 and 1).
    public static func fill(_ k: MapKind, step: Int, dark: Bool) -> UInt32 {
        let b = base(k, dark: dark)
        if k == .held { return mix(b, toward: white, stepAmount * Double(heldSteps)) }
        // What can go is always the exact orange, wherever it sits, so it reads as one thing.
        if k == .notVisible || k == .canGo || step & 1 == 0 { return b }
        // A step goes lighter when the label still reaches 4.5:1 there, and darker otherwise.
        let lighter = mix(b, toward: white, stepAmount)
        if contrast(lighter, label(on: lighter)) >= 4.5 { return lighter }
        return mix(b, toward: 0x000000, stepAmount)
    }

    /// White or ink, whichever has more contrast on `fill`.
    public static func label(on fill: UInt32) -> UInt32 {
        contrast(fill, white) >= contrast(fill, ink) ? white : ink
    }

    public static func mix(_ a: UInt32, toward b: UInt32, _ t: Double) -> UInt32 {
        func ch(_ v: UInt32, _ s: UInt32) -> UInt32 { (v >> s) & 0xFF }
        func m(_ s: UInt32) -> UInt32 { UInt32((Double(ch(a, s)) * (1 - t) + Double(ch(b, s)) * t).rounded()) }
        return m(16) << 16 | m(8) << 8 | m(0)
    }

    /// WCAG relative luminance of an sRGB colour.
    public static func luminance(_ c: UInt32) -> Double {
        func lin(_ v: UInt32) -> Double {
            let s = Double(v) / 255
            return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin((c >> 16) & 0xFF) + 0.7152 * lin((c >> 8) & 0xFF) + 0.0722 * lin(c & 0xFF)
    }

    /// WCAG contrast ratio of two colours.
    public static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}
