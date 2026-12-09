// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The design tokens. oort clean is in the same design family as oort, so the values match oort's: the palette, the
// spacing scale, the radii, the type sizes and the motion. Every gap, radius, size and colour in the views names a
// value from this file.

import AppKit
import SwiftUI

/// A colour: one sRGB value for light and one for dark, with an opacity for each.
public struct Tone: ShapeStyle, Sendable, Hashable {
    public let light: UInt32
    public let dark: UInt32
    public let lightAlpha: Double
    public let darkAlpha: Double

    public init(_ light: UInt32, _ dark: UInt32, alpha: (Double, Double) = (1, 1)) {
        self.light = light; self.dark = dark; lightAlpha = alpha.0; darkAlpha = alpha.1
    }

    public func color(_ scheme: ColorScheme) -> Color {
        let hex = scheme == .dark ? dark : light
        return Color(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                     blue: Double(hex & 0xFF) / 255, opacity: scheme == .dark ? darkAlpha : lightAlpha)
    }

    public func resolve(in environment: EnvironmentValues) -> Color { color(environment.colorScheme) }

    /// The same colour for AppKit, following the view's appearance.
    public var nsColor: NSColor {
        let l = light, d = dark, la = lightAlpha, da = darkAlpha
        return NSColor(name: nil) { a in
            let dark = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let hex = dark ? d : l
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: dark ? da : la)
        }
    }
}

/// The palette.
public enum Palette {
    public static let windowGround = Tone(0xFFFFFF, 0x1E1E1E)
    public static let text = Tone(0x1D1D1F, 0xF2F2F3)
    public static let secondaryText = Tone(0x636366, 0xA1A1A6)
    /// The neutral box: a tonal block with no border.
    public static let box = Tone(0xF2F2F4, 0x2A2A2C)
    /// The sidebar pane where the system material cannot be drawn (off screen), and its selected row.
    public static let sidebarMaterial = Tone(0xE8EAEE, 0x2C2F35)
    public static let sidebarSelected = Tone(0xD6D9DF, 0x43464E)
    public static let disabledFill = Tone(0xF2F2F4, 0x2A2A2C)
    public static let disabledText = Tone(0xA8A8AD, 0x6C6C70)
    /// The one filled button of a screen, and a checkbox that is on.
    public static let press = Tone(0x345CD6, 0x416BE9)
    public static let pressLabel = Tone(0xFFFFFF, 0xFFFFFF)
    /// A selected row in a list: the press colour while the list has focus, with `pressLabel` on it; when it does not,
    /// a quiet step of the press colour toward the box, with `text` on it. Not new colours: steps of the press colour.
    public static let selectionQuiet = Tone(Category.mix(0x345CD6, toward: 0xF2F2F4, 0.75), Category.mix(0x416BE9, toward: 0x2A2A2C, 0.75))
    /// A bar's main part.
    public static let blue = Tone(0x345CD6, 0x4A72EA)
    /// A bar's graphite parts: what is used and not named, and what other volumes use.
    public static let graphite = Tone(0x5F6A78, 0x737D8A)
    public static let lightGraphite = Tone(0x8A93A0, 0x626B77)
    /// A bar's track, on a box.
    public static let track = Tone(0xFFFFFF, 0x1C1F24)
    /// The one warning colour, used sparingly.
    public static let orange = Tone(0xFF5C1A, 0xFF5C1A)
    public static let safe = Tone(0x1A7F3C, 0x30D158)
    public static let safeBox = Tone(0xE4F5E9, 0x1A2B20)
    public static let safeSecondary = Tone(0x2E6340, 0xA6D6B4)
    public static let problem = Tone(0xC4122F, 0xFF5A6E)
    /// A quiet button: a raised white pill with a hairline edge in light, a lifted fill in dark.
    public static let quietFillWindow = Tone(0xFFFFFF, 0x3E3E3E)
    public static let quietFillBox = Tone(0xFFFFFF, 0x48484A)
    public static let quietEdgeWindow = Tone(0x1D1D1F, 0xFFFFFF, alpha: (0.16, 0.1))
    public static let quietEdgeBox = Tone(0x1D1D1F, 0xFFFFFF, alpha: (0.14, 0.1))
    public static let quietShadow = Tone(0x1D1D1F, 0x000000, alpha: (0.14, 0))
    /// A checkbox that is off: its edge.
    public static let checkEdge = Tone(0x86868B, 0x7C7C80)
    public static let hoverPlate = Tone(0xFFFFFF, 0x303033)
    /// A card lifted over the page (the steps of a clean), and a list set into it.
    public static let lifted = Tone(0xFFFFFF, 0x2C2C2F)
    public static let inset = Tone(0xF2F2F4, 0x1E1E1E)
    /// The veil between the app and the card of the first open: the text colour, thin, in light and black in dark,
    /// as the quiet shadow is made. Not a new hue (the owner chose the card on 2026-12-09).
    public static let veil = Tone(0x1D1D1F, 0x000000, alpha: (0.22, 0.5))
}

/// The spacing scale (pt): 4 8 12 16 24 32 48. Nothing between them.
public enum Space {
    public static let xxs: CGFloat = 4
    public static let xs: CGFloat = 8
    public static let s: CGFloat = 12
    public static let m: CGFloat = 16
    public static let l: CGFloat = 24
    public static let xl: CGFloat = 32
    public static let xxl: CGFloat = 48
    public static let all: [CGFloat] = [xxs, xs, s, m, l, xl, xxl]
}

/// Radii: small 8, box 16, and the pill for every control and bar.
public enum Radius {
    public static let small: CGFloat = 8
    public static let box: CGFloat = 16
    public static func pill(height: CGFloat) -> CGFloat { height / 2 }
    /// A bar's fills sit this far inside its track.
    public static let barInset: CGFloat = 3
}

/// Sizes of single things (pt). Not gaps.
public enum Size {
    public static let control: CGFloat = 28
    /// The least a finger can aim at on a touchscreen. A control smaller than this is pressed by touch over a
    /// larger area than it draws (`TouchTarget`), never drawn larger.
    public static let touchTarget: CGFloat = 44
    public static let row: CGFloat = 36
    public static let textRow: CGFloat = 28
    public static let sidebarRow: CGFloat = 32
    public static let icon: CGFloat = 18
    public static let check: CGFloat = 14
    public static let swatch: CGFloat = 12
    public static let bar: CGFloat = 20
    public static let thinBar: CGFloat = 6
    /// The window's default and least sizes, and the sidebar pane.
    public static let window = CGSize(width: 960, height: 640)
    public static let windowMin = CGSize(width: 800, height: 520)
    public static let pane: CGFloat = 216
    public static let column: CGFloat = 880
    /// Room above the title, under the window's top edge: the traffic lights' line.
    public static let titleBar: CGFloat = 52
}

/// Type. Funnel Display Bold for headlines and big figures only; the system font for everything else. Every amount
/// has tabular digits.
public enum TypeStyle {
    public static let bodySize: CGFloat = 13
    public static let headingSize: CGFloat = 15
    public static let figureSize: CGFloat = 18
    public static let titleSize: CGFloat = 28

    /// A page's title.
    public static var title: Font { Fonts.display(size: titleSize) }
    /// A box's big figure.
    public static var figure: Font { Fonts.display(size: figureSize).monospacedDigit() }
    /// A section's heading.
    public static let heading = Font.system(size: headingSize, weight: .semibold)
    public static let body = Font.system(size: bodySize)
    /// An amount: tabular digits.
    public static let amount = Font.system(size: bodySize).monospacedDigit()
    public static let emphasis = Font.system(size: bodySize, weight: .semibold)
    public static let medium = Font.system(size: bodySize, weight: .medium)
    /// The line under a moment's headline.
    public static let sentence = Font.system(size: headingSize)
}

/// Motion: transform and opacity only, one ease-out curve, every step under 300 ms.
public enum Motion {
    /// How many times slower every animation runs: the springs of the Map, every fade and glide. 1 in the released
    /// app; only the Dev build's animation speed control changes it (docs/DEV.md). Set on the main thread.
    nonisolated(unsafe) public static var slowdown: Double = 1
    public static var hover: Double { 0.150 * slowdown }
    public static var fade: Double { 0.200 * slowdown }
    public static var glide: Double { 0.240 * slowdown }
    /// A figure rolling its digits to a new value.
    public static var roll: Double { 0.280 * slowdown }
    /// A control's press: it gives by 3 % and comes back. At least `PressTiming.minimumVisible` passes between the
    /// two, whatever the input (docs/DESIGN.md section 4, "Touch").
    public static let pressSeconds: Double = 0.100
    public static var press: Double { pressSeconds * slowdown }
    public static let pressScale: CGFloat = 0.97
    /// cubic-bezier(.16, 1, .3, 1).
    public static func curve(_ duration: Double) -> Animation {
        .timingCurve(0.16, 1, 0.3, 1, duration: duration)
    }
    /// A page's detail opening or closing (docs/DESIGN.md section 7): a glide, or with Reduce Motion a fade.
    public static func reveal(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: fade) : curve(glide)
    }
}
