// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The one loading path of the icon library (icons/README.md): a mark is path data compiled into the binary, read
// into a CGPath on first use and kept. No asset catalog, no file read, nothing at launch. The app (OortIcon) and the
// menu bar part (MenuGlyph, MenuMark) both draw through here, so the menu bar part carries this reader, its glyph and
// the few marks its panel draws.

import CoreGraphics
import Foundation

/// One layer of a mark: its outline on the mark's grid, scaled to a unit square, and its opacity. The back layer of
/// a two-layer mark has the set's second tone; the front layer is whole.
public struct IconLayer: @unchecked Sendable {
    public let opacity: CGFloat
    /// On a 1 by 1 square, y down.
    public let path: CGPath
}

public enum IconPath {
    /// The layers of a mark from its path data, scaled from its grid to a unit square.
    public static func layers(_ data: [(opacity: Double, path: String)], grid: CGFloat) -> [IconLayer] {
        data.map { IconLayer(opacity: CGFloat($0.opacity), path: path($0.path, scale: 1 / grid)) }
    }

    /// Reads path data: `M x y`, `L x y`, `A cx cy r start sweep` (a circular arc, degrees, y down) and `Z`.
    /// Anything else ends the path where it stands.
    public static func path(_ data: String, scale: CGFloat = 1) -> CGPath {
        let p = CGMutablePath()
        var op: Character = " "
        var n: [CGFloat] = []
        n.reserveCapacity(5)
        func flush() {
            switch op {
            case "M" where n.count == 2: p.move(to: CGPoint(x: n[0] * scale, y: n[1] * scale))
            case "L" where n.count == 2: p.addLine(to: CGPoint(x: n[0] * scale, y: n[1] * scale))
            case "A" where n.count == 5:
                p.addRelativeArc(center: CGPoint(x: n[0] * scale, y: n[1] * scale), radius: n[2] * scale,
                                 startAngle: n[3] * .pi / 180, delta: n[4] * .pi / 180)
            case "Z": p.closeSubpath()
            default: break
            }
            n.removeAll(keepingCapacity: true)
        }
        for token in data.split(separator: " ") {
            guard let first = token.first else { continue }
            var number = Substring(token)
            if first.isLetter {
                flush()
                op = first
                number = token.dropFirst()
                if number.isEmpty { continue }
            }
            guard let v = Double(number) else { return p }
            n.append(CGFloat(v))
        }
        flush()
        return p
    }

    /// Draws a mark into `rect` of a context whose y axis points down, in one colour; each layer takes its opacity
    /// as alpha, so a template image keeps the second tone.
    public static func draw(_ layers: [IconLayer], in ctx: CGContext, rect: CGRect, color: CGColor) {
        var t = CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: rect.width, y: rect.height)
        for l in layers {
            guard let path = l.path.copy(using: &t) else { continue }
            ctx.saveGState()
            ctx.setAlpha(l.opacity)
            ctx.setFillColor(color)
            ctx.addPath(path)
            ctx.fillPath()
            ctx.restoreGState()
        }
    }
}
