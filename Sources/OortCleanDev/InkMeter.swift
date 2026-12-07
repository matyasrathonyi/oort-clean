// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Measures marks beside text on a render (docs/DESIGN.md section 11): where a mark's ink is and where the text's
// baseline is, read from the pixels, not from the layout. MarkTextTests.swift and `oortclean-shots --align-only` use it.

import CoreGraphics
import Foundation
import OortCleanUI

public struct InkBitmap {
    public let width: Int, height: Int
    /// Pixels per point.
    public let scale: CGFloat
    let px: [UInt8]

    public init?(_ image: CGImage, scale: CGFloat) {
        width = image.width; height = image.height; self.scale = scale
        var buf = [UInt8](repeating: 0, count: width * height * 4)
        let ok = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard ok else { return nil }
        px = buf
    }

    public func rgb(_ x: Int, _ y: Int) -> (Int, Int, Int) {
        let i = (y * width + x) * 4
        return (Int(px[i]), Int(px[i + 1]), Int(px[i + 2]))
    }

    /// The pixel rectangle of `r` (points, y down), clipped to the image.
    func pixels(_ r: CGRect) -> (x0: Int, y0: Int, x1: Int, y1: Int)? {
        let x0 = max(0, Int((r.minX * scale).rounded(.down))), y0 = max(0, Int((r.minY * scale).rounded(.down)))
        let x1 = min(width, Int((r.maxX * scale).rounded(.up))), y1 = min(height, Int((r.maxY * scale).rounded(.up)))
        return x1 > x0 && y1 > y0 ? (x0, y0, x1, y1) : nil
    }

    /// The most common colour in `r`: the ground the ink is drawn on.
    public func ground(_ r: CGRect) -> (Int, Int, Int)? {
        guard let p = pixels(r) else { return nil }
        var counts: [Int: Int] = [:]
        for y in p.y0..<p.y1 { for x in p.x0..<p.x1 { let c = rgb(x, y); counts[(c.0 << 16) | (c.1 << 8) | c.2, default: 0] += 1 } }
        guard let k = counts.max(by: { $0.value < $1.value })?.key else { return nil }
        return (k >> 16, (k >> 8) & 0xFF, k & 0xFF)
    }

    /// How much of a pixel is ink: its distance from the ground against the strongest ink in the region, 0 to 1.
    func coverage(_ r: CGRect, ground g: (Int, Int, Int), excluding: [CGRect] = [], match: ((Int, Int, Int)) -> Bool = { _ in true })
        -> (p: (x0: Int, y0: Int, x1: Int, y1: Int), cov: [[Double]])? {
        guard let p = pixels(r) else { return nil }
        let ex = excluding.compactMap(pixels)
        var d = [[Double]](repeating: [Double](repeating: 0, count: p.x1 - p.x0), count: p.y1 - p.y0)
        var top = 0.0
        for y in p.y0..<p.y1 {
            for x in p.x0..<p.x1 where !ex.contains(where: { x >= $0.x0 && x < $0.x1 && y >= $0.y0 && y < $0.y1 }) {
                let c = rgb(x, y)
                guard match(c) else { continue }
                let v = Double(max(abs(c.0 - g.0), abs(c.1 - g.1), abs(c.2 - g.2)))
                d[y - p.y0][x - p.x0] = v
                top = max(top, v)
            }
        }
        guard top >= 24 else { return nil }
        return (p, d.map { $0.map { $0 / top } })
    }

    /// The bounds of the ink in `r` in points: the first and last rows and columns covered at least `threshold`.
    /// A mark's second tone is drawn at 0.45, so a mark is read at 0.25.
    public func inkBounds(_ r: CGRect, ground: (Int, Int, Int)? = nil, excluding: [CGRect] = [], threshold: Double = 0.5,
                          match: ((Int, Int, Int)) -> Bool = { _ in true }) -> CGRect? {
        guard let g = ground ?? self.ground(r), let (p, cov) = coverage(r, ground: g, excluding: excluding, match: match) else { return nil }
        var minX = Int.max, maxX = -1, minY = Int.max, maxY = -1
        for (yy, row) in cov.enumerated() { for (xx, v) in row.enumerated() where v >= threshold {
            minX = min(minX, xx); maxX = max(maxX, xx); minY = min(minY, yy); maxY = max(maxY, yy)
        } }
        guard maxX >= 0 else { return nil }
        return CGRect(x: CGFloat(p.x0 + minX) / scale, y: CGFloat(p.y0 + minY) / scale,
                      width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
    }

    /// The baseline of the text in `r`, in points: the line most columns of ink end on (letters without a descender
    /// stand on it; a round letter's overshoot is under half a pixel at 2x).
    public func baseline(_ r: CGRect, ground: (Int, Int, Int)? = nil, excluding: [CGRect] = [],
                         match: ((Int, Int, Int)) -> Bool = { _ in true }) -> CGFloat? {
        guard let g = ground ?? self.ground(r), let (p, cov) = coverage(r, ground: g, excluding: excluding, match: match) else { return nil }
        var lasts = [Int](repeating: -1, count: p.x1 - p.x0)
        for xx in 0..<(p.x1 - p.x0) {
            for yy in 0..<cov.count where cov[yy][xx] >= 0.5 { lasts[xx] = yy }
        }
        // A bar or a rule ends on one row for longer than any letter does: such runs are not text.
        let longest = Int(ceil(Double(cov.count) * 0.5))
        var ends: [Int: Int] = [:]
        var i = 0
        while i < lasts.count {
            var j = i
            while j + 1 < lasts.count && lasts[j + 1] == lasts[i] { j += 1 }
            if lasts[i] >= 0 && j - i + 1 <= longest { ends[lasts[i], default: 0] += j - i + 1 }
            i = j + 1
        }
        guard let row = ends.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) })?.key else { return nil }
        return CGFloat(p.y0 + row + 1) / scale
    }
}

/// One mark beside text, measured on a render.
public struct MarkMeasure: Sendable {
    /// The mark's ink.
    public var ink: CGRect
    /// The text's baseline, read from its ink.
    public var baseline: CGFloat
    /// The middle of the capitals: the baseline less half the face's cap height.
    public var capMiddle: CGFloat
    /// The mark's ink centre less the capitals' middle, in points, y down: positive is low.
    public var off: CGFloat { ink.midY - capMiddle }
    /// From the mark's ink to the text's ink, when the text is after the mark.
    public var gap: CGFloat?

    /// Measures the mark `m` against the text of the line `line` it sits in, on `b`. `others` are the frames of the
    /// line's other marks, kept out of the text. `slack` widens the search down and up, for a render whose mark is
    /// not where the probe saw it (the image before a fix).
    public static func measure(_ m: MarkSample, line: CGRect, others: [CGRect], on b: InkBitmap, slack: CGFloat = 0) -> MarkMeasure? {
        let over = (MarkBesideTextBox.box(m.textSize) - m.frame.height) / 2
        let markRegion = m.frame.insetBy(dx: -1, dy: -max(0, over) - 1 - slack)
        let lineH = ceil(m.textSize * 1.25) + 2
        // The text's first line: the band around the mark's line, without any mark.
        let firstLine = CGRect(x: line.minX - 2, y: m.frame.midY - lineH * 0.75 - slack, width: line.width + 4, height: lineH * 1.25 + 2 * slack)
        let ground = b.ground(line.insetBy(dx: -2, dy: -2))
        guard let ink = b.inkBounds(markRegion, ground: ground, threshold: 0.25) else { return nil }
        // The words next to the mark, not a bar or a figure far along the line: ten text sizes from the mark, on the
        // side the words are.
        // The words start past the mark's frame and its ink, whichever reaches further (a switch's track, a turned
        // chevron).
        let reach = 10 * m.textSize
        let right = max(ink.maxX, m.frame.maxX) + 0.5, left = min(ink.minX, m.frame.minX) - 0.5
        let after = CGRect(x: right, y: firstLine.minY, width: max(0, min(line.maxX + 2, right + reach) - right), height: firstLine.height)
        // A mark at a line's end (a switch, a check) reads the words before it, however far.
        let before = CGRect(x: line.minX - 2, y: firstLine.minY, width: max(0, left - line.minX + 2), height: firstLine.height)
        let kept = others.map { $0.insetBy(dx: -2, dy: -40) }
        guard let base = b.baseline(after, ground: ground, excluding: kept) ?? b.baseline(before, ground: ground, excluding: kept) else { return nil }
        let textInk = b.inkBounds(after, ground: ground, excluding: kept)
        return MarkMeasure(ink: ink, baseline: base, capMiddle: base - m.capMiddle, gap: textInk.map { $0.minX - ink.maxX })
    }

    /// Whether the mark and its first line are wholly on one side of every clip edge (`edges`, window y) and inside
    /// `window`: a row cut by a scroll view's edge, or out of the window, cannot be read.
    public static func readable(_ m: MarkSample, window: CGRect, picture: CGRect?) -> Bool {
        let over = max(0, (MarkBesideTextBox.box(m.textSize) - m.frame.height) / 2)
        let lineH = ceil(m.textSize * 1.25) + 2
        let top = m.frame.midY - lineH * 0.75 - over, bottom = m.frame.midY + lineH * 0.5 + over
        // Nothing with a mark is drawn under the picture's room: what is there is a list cut by its edge.
        if let p = picture, m.frame.midX > p.minX, m.frame.midX < p.maxX, m.frame.midY > p.minY, m.frame.maxY + 1 > p.maxY { return false }
        return top >= window.minY && bottom <= window.maxY && m.frame.minX >= window.minX && m.frame.maxX <= window.maxX
    }

    /// The room a stage's middle scrolls in.
    @MainActor public static func picture(_ probe: StageProbe) -> CGRect? {
        probe.frames[.picture]
    }
}

/// The square a mark of the set is drawn in (icons/README.md), for the measurement's search band.
enum MarkBesideTextBox {
    static func box(_ size: CGFloat) -> CGFloat { (size * 1.4).rounded() }
}
