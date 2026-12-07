// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Marks beside text (docs/DESIGN.md section 11): the one place that says where a mark sits beside a line of text.
// A mark's ink centre is on the cap-height midpoint of the text's first line, half the font's cap height above its
// baseline; the gap from the mark's ink to the text is one token per text size. The app's SwiftUI component
// (`MarkText`) and the menu bar panel (AppKit and Core Graphics) both place marks with these numbers, from the font's
// own metrics, so no call site writes an offset of its own.

import CoreGraphics
import CoreText
import Foundation

public enum MarkBesideText {
    /// A mark of the set is drawn this many times the size of the text beside it, square (icons/README.md).
    public static let drawScale: CGFloat = 1.4

    /// The side of the square a mark of the set is drawn in, for text of `textSize`.
    public static func box(_ textSize: CGFloat) -> CGFloat { (textSize * drawScale).rounded() }

    /// The gap between a mark's ink and the text after it, one token per text size: 4 below 13 pt, 8 from 13 pt to
    /// under 20 pt, 12 from 20 pt.
    public static func gap(_ textSize: CGFloat) -> CGFloat {
        textSize < 13 ? 4 : textSize < 20 ? 8 : 12
    }

    /// How far above the baseline the middle of the capitals is: half the font's cap height.
    public static func capMiddle(_ font: CTFont) -> CGFloat { CTFontGetCapHeight(font) / 2 }

    /// The system font's cap middle at `size`. The cap height of the system font does not change with weight.
    public static func capMiddle(systemSize size: CGFloat) -> CGFloat {
        capMiddle(CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil))
    }

    /// Where a line's baseline goes so that its capitals are centred on `centerY`, in a y-down space.
    public static func baseline(capsCenteredOn centerY: CGFloat, font: CTFont) -> CGFloat {
        centerY + capMiddle(font)
    }

    /// The square to draw a mark in so its ink is centred on `centerY` and its ink's left edge is at `inkLeft`, in a
    /// y-down space. `ink` is the bounds of the mark's ink on its unit square (`OortIcon.ink`, `MenuMark.ink`).
    public static func markRect(ink: CGRect, side: CGFloat, inkLeft: CGFloat, centerY: CGFloat) -> CGRect {
        CGRect(x: inkLeft - ink.minX * side, y: centerY - ink.midY * side, width: side, height: side)
    }

    /// The bounds of a mark's ink on its unit square, from its layers.
    public static func ink(_ layers: [IconLayer]) -> CGRect {
        layers.reduce(CGRect.null) { $0.union($1.path.boundingBoxOfPath) }
    }
}
