// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The disk's pie as the app icon draws its sign (icons/app/src/appicon.py): a disc cut in two pieces along two lines,
// each `gap / 2` off the line through the centre, so the gap has one width all along. Every tip and the convex
// piece's corner are rounded at `round`; the other piece's notch is rounded at `round + gap` about the same centre.
// Drawn by hand: Core Graphics has no fillet.

import CoreGraphics
import Foundation

public struct PieShape {
    /// The free share the pie shows: the real one, held between a floor and a ceiling so that a nearly full or a
    /// nearly empty disk still draws two whole pieces. Picked from renders at 2, 12, 50, 88 and 98 % free.
    public static let floor = 0.08
    public static let ceiling = 0.92
    public static func shown(free: Double) -> Double { min(ceiling, max(floor, free.isFinite ? free : floor)) }

    /// The part in use and the free slice, about the origin, y down, the slice's middle at `at`.
    public let used: CGPath
    public let slice: CGPath

    public init(radius: CGFloat, gap: CGFloat, round: CGFloat, free: Double, at: CGFloat) {
        let sliceIsConvex = free <= 0.5
        let half = CGFloat.pi * CGFloat(sliceIsConvex ? free : 1 - free)   // the convex piece's half angle
        let axis = sliceIsConvex ? at : at + .pi                            // the convex piece's middle
        let pair = Self.pair(radius: radius, gap: gap, round: round, half: half)
        var turn = CGAffineTransform(rotationAngle: axis)
        let convex = pair.convex.copy(using: &turn) ?? pair.convex
        let other = pair.other.copy(using: &turn) ?? pair.other
        (used, slice) = sliceIsConvex ? (other, convex) : (convex, other)
    }

    /// The two pieces with the convex one's middle on +x: the convex one, `half` either side, and the rest.
    static func pair(radius R: CGFloat, gap g: CGFloat, round rho: CGFloat, half a: CGFloat) -> (convex: CGPath, other: CGPath) {
        let sinA = sin(a), cosA = cos(a)
        let k = (g / 2) / sinA                              // where the offset lines meet, off the centre
        let up = CGPoint(x: cosA, y: sinA), down = CGPoint(x: cosA, y: -sinA)
        let corner = CGPoint(x: k + rho / sinA, y: 0)       // the centre of the convex corner and of the notch

        // A tip: the circle of radius rho inside the disc, touching it and the line through p along u, on n's side.
        func tip(_ p: CGPoint, _ u: CGPoint, _ n: CGPoint) -> (center: CGPoint, onLine: CGPoint, onArc: CGPoint) {
            let q = CGPoint(x: p.x + rho * n.x, y: p.y + rho * n.y)
            let b = q.x * u.x + q.y * u.y
            let cc = q.x * q.x + q.y * q.y - (R - rho) * (R - rho)
            let t = -b + (b * b - cc).squareRoot()
            let ctr = CGPoint(x: q.x + t * u.x, y: q.y + t * u.y)
            let s = R / (R - rho)
            return (ctr, CGPoint(x: p.x + t * u.x, y: p.y + t * u.y), CGPoint(x: ctr.x * s, y: ctr.y * s))
        }
        func angle(_ p: CGPoint, about c: CGPoint) -> CGFloat { atan2(p.y - c.y, p.x - c.x) }
        func foot(_ c: CGPoint, on p: CGPoint, _ u: CGPoint) -> CGPoint {
            let t = (c.x - p.x) * u.x + (c.y - p.y) * u.y
            return CGPoint(x: p.x + t * u.x, y: p.y + t * u.y)
        }
        // Arcs by increasing angle (left turns) or decreasing (right turns), each the short way round.
        func left(_ path: CGMutablePath, _ c: CGPoint, _ r: CGFloat, _ from: CGPoint, _ to: CGPoint) {
            let s = angle(from, about: c)
            var e = angle(to, about: c)
            while e < s { e += 2 * .pi }
            path.addArc(center: c, radius: r, startAngle: s, endAngle: e, clockwise: false)
        }
        func right(_ path: CGMutablePath, _ c: CGPoint, _ r: CGFloat, _ from: CGPoint, _ to: CGPoint) {
            let s = angle(from, about: c)
            var e = angle(to, about: c)
            while e > s { e -= 2 * .pi }
            path.addArc(center: c, radius: r, startAngle: s, endAngle: e, clockwise: true)
        }
        let o = CGPoint.zero

        // The convex piece: out along the lower line, its tip, the arc, the upper tip, back in, the corner.
        let apex = CGPoint(x: k, y: 0)
        let lo = tip(apex, down, CGPoint(x: sinA, y: cosA))
        let hi = tip(apex, up, CGPoint(x: sinA, y: -cosA))
        let inLo = foot(corner, on: apex, down), inHi = foot(corner, on: apex, up)
        let convex = CGMutablePath()
        convex.move(to: inLo)
        convex.addLine(to: lo.onLine)
        left(convex, lo.center, rho, lo.onLine, lo.onArc)
        left(convex, o, R, lo.onArc, hi.onArc)
        left(convex, hi.center, rho, hi.onArc, hi.onLine)
        convex.addLine(to: inHi)
        left(convex, corner, rho, inHi, inLo)
        convex.closeSubpath()

        // The rest: from the upper tip round the far side to the lower tip, in to the notch, round it, out again.
        let back = CGPoint(x: -k, y: 0)
        let hi2 = tip(back, up, CGPoint(x: -sinA, y: cosA))
        let lo2 = tip(back, down, CGPoint(x: -sinA, y: -cosA))
        let nLo = foot(corner, on: back, down), nHi = foot(corner, on: back, up)
        let other = CGMutablePath()
        other.move(to: hi2.onLine)
        left(other, hi2.center, rho, hi2.onLine, hi2.onArc)
        left(other, o, R, hi2.onArc, lo2.onArc)
        left(other, lo2.center, rho, lo2.onArc, lo2.onLine)
        other.addLine(to: nLo)
        right(other, corner, rho + g, nLo, nHi)
        other.closeSubpath()
        return (convex, other)
    }
}
