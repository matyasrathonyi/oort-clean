// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The panel's colours, type, sizes and its one corner shape (docs/MENU-BAR.md, docs/DESIGN.md). The menu bar part links
// nothing of the app, so its colours are copies of the app's tokens (`Palette`, `Category`); a test checks they are
// the same values.

import AppKit
import OortCleanMenu

/// A colour for light and dark, as the app's `Tone`.
public struct PanelTone: Equatable, Sendable {
    public let light: UInt32
    public let dark: UInt32
    public let lightAlpha: CGFloat
    public let darkAlpha: CGFloat

    public init(_ light: UInt32, _ dark: UInt32, alpha: (CGFloat, CGFloat) = (1, 1)) {
        self.light = light; self.dark = dark; lightAlpha = alpha.0; darkAlpha = alpha.1
    }

    public func cg(_ dark: Bool) -> CGColor {
        let hex = dark ? self.dark : light
        return CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                       blue: CGFloat(hex & 0xFF) / 255, alpha: dark ? darkAlpha : lightAlpha)
    }

    public func ns(_ dark: Bool) -> NSColor { NSColor(cgColor: cg(dark)) ?? .labelColor }

    /// This tone moved `t` of the way toward `other` (0 to 1), in both looks: a step, not a new colour.
    public func toward(_ other: UInt32, _ t: Double) -> PanelTone {
        PanelTone(Self.mix(light, other, t), Self.mix(dark, other, t), alpha: (lightAlpha, darkAlpha))
    }

    static func mix(_ a: UInt32, _ b: UInt32, _ t: Double) -> UInt32 {
        func m(_ s: UInt32) -> UInt32 {
            UInt32((Double((a >> s) & 0xFF) * (1 - t) + Double((b >> s) & 0xFF) * t).rounded())
        }
        return m(16) << 16 | m(8) << 8 | m(0)
    }
}

/// The app's tokens the panel uses, the same values (`Palette`, `Category` in the app).
public enum PanelPalette {
    public static let text = PanelTone(0x1D1D1F, 0xF2F2F3)
    public static let secondaryText = PanelTone(0x636366, 0xA1A1A6)
    /// The neutral box: the reading boxes and the quiet Junk band.
    public static let box = PanelTone(0xF2F2F4, 0x2A2A2C)
    /// The one filled button.
    public static let press = PanelTone(0x345CD6, 0x416BE9)
    public static let pressLabel = PanelTone(0xFFFFFF, 0xFFFFFF)
    /// A bar's main part: the rings of memory, CPU and battery.
    public static let blue = PanelTone(0x345CD6, 0x4A72EA)
    /// A bar's track, on a box: what the rings and the pie leave.
    public static let track = PanelTone(0xFFFFFF, 0x1C1F24)
    /// The quiet buttons at the foot.
    public static let quietFill = PanelTone(0xFFFFFF, 0x3E3E3E)
    public static let quietEdge = PanelTone(0x1D1D1F, 0xFFFFFF, alpha: (0.16, 0.1))
    public static let quietShadow = PanelTone(0x1D1D1F, 0x000000, alpha: (0.14, 0))
    /// The window's ground: the stand-in for the popover's own ground in the offscreen renders only.
    public static let windowGround = PanelTone(0xFFFFFF, 0x1E1E1E)
    /// The pie's free slice: the light tone of the app icon's kept quarter (`icons/app`): its shaded end on the light
    /// box, where its middle was too faint, its middle on the dark one. The part in use is `press`, the accent.
    public static let pieSlice = PanelTone(0xA9BCF8, 0xB9C8FA)
}

/// How the panel is drawn right now: light or dark, and the person's display settings.
public struct PanelLook: Equatable, Sendable {
    public var dark: Bool
    /// Settings, Accessibility, Display, Increase contrast: secondary text in the text colour, an edge on every box.
    public var increaseContrast: Bool
    /// Reduce motion: the panel opens and closes without its movement.
    public var reduceMotion: Bool

    public init(dark: Bool, increaseContrast: Bool = false, reduceMotion: Bool = false) {
        self.dark = dark; self.increaseContrast = increaseContrast; self.reduceMotion = reduceMotion
    }

    @MainActor public static func current(for view: NSView) -> PanelLook {
        let ws = NSWorkspace.shared
        // The popover's appearance is a vibrant one: its name says whether it is dark.
        return PanelLook(dark: view.effectiveAppearance.name.rawValue.lowercased().contains("dark"),
                         increaseContrast: ws.accessibilityDisplayShouldIncreaseContrast,
                         reduceMotion: ws.accessibilityDisplayShouldReduceMotion)
    }

    public func c(_ t: PanelTone) -> CGColor { t.cg(dark) }
    public func ns(_ t: PanelTone) -> NSColor { t.ns(dark) }

    public var secondary: PanelTone { increaseContrast ? PanelPalette.text : PanelPalette.secondaryText }
    /// The edge a box and a track take with Increase contrast; none otherwise.
    public var edge: CGColor? {
        increaseContrast ? PanelTone(0x1D1D1F, 0xFFFFFF, alpha: (0.45, 0.5)).cg(dark) : nil
    }
    public var quietEdge: CGColor {
        increaseContrast ? PanelTone(0x1D1D1F, 0xFFFFFF, alpha: (0.5, 0.5)).cg(dark) : PanelPalette.quietEdge.cg(dark)
    }
}

/// The panel's sizes (pt), on the app's spacing scale 4 8 12 16 24. One distance between the panel's edge and its
/// pieces and between the pieces, as the oort popover has it; the pieces' corners are the popover's 20 less that.
public enum PanelMetrics {
    public static let width: CGFloat = 336
    /// The popover's corner as macOS draws it (measured 20 on macOS 27.2), for the renders' stand-in ground.
    public static let popoverRadius: CGFloat = 20
    /// The edge to a piece, and a piece to the next.
    public static let inset: CGFloat = 8
    /// Every piece's corner: concentric with the popover's (20 less the 8 inset).
    public static let radius: CGFloat = 12
    /// Inside a box, from its edge to what it holds.
    public static let padding: CGFloat = 12
    public static var pieceWidth: CGFloat { width - 2 * inset }

    /// The disk's box, the pie in it, and the gap from the pie to its figure.
    public static let diskHeight: CGFloat = 80
    public static let pie: CGFloat = 56
    public static let pieGap: CGFloat = 16
    /// The pie's gap between its two pieces, and the one radius of every tip and of the slice's corner.
    public static let pieSliceGap: CGFloat = 4
    public static let pieRound: CGFloat = 2.5

    /// A reading's row, its ring, the ring's line, the mark inside it, and the box's padding above and below the rows.
    public static let row: CGFloat = 36
    public static let ring: CGFloat = 28
    public static let ringLine: CGFloat = 3
    public static let ringMark: CGFloat = 16
    public static let rowsPadding: CGFloat = 4

    /// The Junk band and the offer's line: two lines of 13 pt text and their room, as the oort popover's band.
    public static let band: CGFloat = 44
    public static let bandMark: CGFloat = 18
    /// The three quiet buttons at the foot: tall enough for the 12 pt corner (the curve reaches 1.53 times it).
    public static let foot: CGFloat = 36
    public static let footWidths: [CGFloat] = [144, 88, 72]

    /// The keyboard's focus ring: 2 pt, 3 pt outside the piece, its corner concentric.
    public static let focusLine: CGFloat = 2
    public static let focusOut: CGFloat = 3

    /// The rows box's height for `rows` readings.
    public static func rowsHeight(_ rows: Int) -> CGFloat { 2 * rowsPadding + CGFloat(rows) * row }

    /// The panel's height: the disk, the readings, the Junk band, the offer when it shows, and the foot. It changes
    /// only with the content's shape (a battery or not, the offer or not), never with a figure.
    public static func height(rows: Int, offer: Bool) -> CGFloat {
        inset + diskHeight + inset + rowsHeight(rows) + inset + band + (offer ? inset + band : 0) + inset + foot + inset
    }
}

/// The panel's type: the system face, with tabular digits wherever a figure changes. The disk's figure is Funnel
/// Display, the face of the app's figures, read from the app's own bundle when it is there (nothing added to the menu
/// bar part), the system face in bold otherwise.
@MainActor
public enum PanelType {
    public static let bodySize: CGFloat = 13
    public static let diskFigureSize: CGFloat = 22

    public static var body: NSFont { NSFont.monospacedDigitSystemFont(ofSize: bodySize, weight: .regular) }
    public static var medium: NSFont { NSFont.monospacedDigitSystemFont(ofSize: bodySize, weight: .medium) }
    public static var emphasis: NSFont { NSFont.monospacedDigitSystemFont(ofSize: bodySize, weight: .semibold) }

    private static var registered = false
    public static let displayFamily = "Funnel Display"

    /// Registers the app's Funnel Display for this process, once. `appURL` is the app the menu bar part sits in.
    public static func registerDisplay(appURL: URL?) {
        guard !registered else { return }
        registered = true
        guard let appURL else { return }
        // The font sits in one of the app's resource bundles. Found by looking, so this binary names none of the
        // app's modules (scripts/budgets.tsv, forbid-agent).
        let resources = appURL.appendingPathComponent("Contents/Resources")
        let bundles = (try? FileManager.default.contentsOfDirectory(atPath: resources.path))?.filter { $0.hasSuffix(".bundle") } ?? []
        for b in bundles.sorted() {
            let url = resources.appendingPathComponent(b).appendingPathComponent("Contents/Resources/FunnelDisplay.woff2")
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            return
        }
    }

    /// Funnel Display Bold with tabular digits when registered, the system face in bold otherwise.
    public static func display(_ size: CGFloat) -> NSFont {
        let tabular: [NSFontDescriptor.FeatureKey: Int] = [.typeIdentifier: kNumberSpacingType, .selectorIdentifier: kMonospacedNumbersSelector]
        let d = NSFontDescriptor(fontAttributes: [.family: displayFamily, .face: "Bold"]).addingAttributes([.featureSettings: [tabular]])
        if let f = NSFont(descriptor: d, size: size), f.familyName == displayFamily { return f }
        return NSFont.monospacedDigitSystemFont(ofSize: size, weight: .bold)
    }
}

/// The continuous corner (Apple's corner curve), drawn by hand: the menu bar part has no view framework to ask for
/// it. Each corner is three cubic curves that leave the straight edge 1.528665 times the radius from the corner, the
/// published approximation of the system's shape. A corner never exceeds what the shorter side allows.
public enum PanelShape {
    static let reach: CGFloat = 1.52866483

    public static func rounded(_ r: CGRect, radius: CGFloat) -> CGPath {
        let p = CGMutablePath()
        let rad = max(0, min(radius, min(r.width, r.height) / 2 / reach))
        guard rad > 0.01 else { p.addRect(r); return p }
        let k = rad
        // The top right corner on a frame whose corner is (0, 0): (along the top edge, down the right edge), in radii.
        // Four points and three pairs of control points, from the top edge round to the right edge.
        let corner: [(CGFloat, CGFloat)] = [(1.52866483, 0), (1.08849323, 0), (0.86840689, 0), (0.63149399, 0.07491100),
                                            (0.37282392, 0.16905899), (0.16905899, 0.37282392), (0.07491100, 0.63149399),
                                            (0, 0.86840689), (0, 1.08849323), (0, 1.52866483)]
        func pts(_ cx: CGFloat, _ cy: CGFloat, _ sx: CGFloat, _ sy: CGFloat, swap: Bool) -> [CGPoint] {
            corner.map { a, b in
                let (u, v) = swap ? (b, a) : (a, b)
                return CGPoint(x: cx + sx * u * k, y: cy + sy * v * k)
            }
        }
        // Clockwise in a flipped (y down) frame: top right, bottom right, bottom left, top left.
        let tr = pts(r.maxX, r.minY, -1, 1, swap: false)
        let br = pts(r.maxX, r.maxY, -1, -1, swap: true)
        let bl = pts(r.minX, r.maxY, 1, -1, swap: false)
        let tl = pts(r.minX, r.minY, 1, 1, swap: true)
        p.move(to: tl[9])
        for c in [tr, br, bl, tl] {
            p.addLine(to: c[0])
            p.addCurve(to: c[3], control1: c[1], control2: c[2])
            p.addCurve(to: c[6], control1: c[4], control2: c[5])
            p.addCurve(to: c[9], control1: c[7], control2: c[8])
        }
        p.closeSubpath()
        return p
    }
}
