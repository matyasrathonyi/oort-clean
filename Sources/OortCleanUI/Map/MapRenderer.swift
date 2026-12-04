// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Draws the Map into a Core Graphics context: the app's view, the offscreen renders and the benchmark all call this
// one function. Blocks of one colour are filled as one path, level by level, so 2,000 blocks are a few dozen fills.
// Labels are Core Text lines made once per block and kept.

import AppKit
import CoreText
import SwiftUI

/// The Map's colours: oort's graphite tones by kind, one blue for what can go, and a pale blue for what is held.
/// Two shades per kind, alternating with depth, so a block stands out from the block it sits in.
public enum MapTones {
    static func fill(_ k: MapKind, shade: Int, dark: Bool) -> UInt32 {
        let s = shade & 1
        switch (k, dark) {
        case (.yourFiles, false): return s == 0 ? 0x2B2E33 : 0x41454D
        case (.developer, false): return s == 0 ? 0x4E535B : 0x636871
        case (.apps, false): return s == 0 ? 0x737882 : 0x878C95
        case (.system, false): return s == 0 ? 0xA3A7AE : 0xB6B9BF
        case (.notVisible, false): return 0xA9ACB3
        case (.canGo, false): return s == 0 ? 0x345CD6 : 0x4469DC
        case (.held, false): return s == 0 ? 0xAFC1F2 : 0xBCCBF4
        case (.yourFiles, true): return s == 0 ? 0x6D737D : 0x7C828C
        case (.developer, true): return s == 0 ? 0x575C65 : 0x656A73
        case (.apps, true): return s == 0 ? 0x464A52 : 0x53575F
        case (.system, true): return s == 0 ? 0x36393F : 0x41444A
        case (.notVisible, true): return 0x34373C
        case (.canGo, true): return s == 0 ? 0x4A72EA : 0x5A7FEE
        case (.held, true): return s == 0 ? 0x2E3D68 : 0x364775
        }
    }

    /// True when the label on this kind is dark ink.
    static func inkLabel(_ k: MapKind, dark: Bool) -> Bool {
        !dark && (k == .system || k == .notVisible || k == .held)
    }

    static func stripe(dark: Bool) -> CGColor {
        dark ? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.09) : CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.5)
    }

    public static func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    /// The swatch colour of a kind, for the legend.
    public static func swatch(_ k: MapKind, dark: Bool) -> Tone {
        Tone(fill(k, shade: 0, dark: false), fill(k, shade: 0, dark: true))
    }
}

/// What the renderer needs besides the blocks.
public struct MapDrawState {
    public var dark: Bool
    public var hovered: MapID?
    /// The block the keyboard is on; drawn with a ring.
    public var keyFocus: MapID?
    /// The screen's backing scale, for pixel-aligned edges.
    public var scale: CGFloat
    public init(dark: Bool, hovered: MapID? = nil, keyFocus: MapID? = nil, scale: CGFloat = 2) {
        self.dark = dark; self.hovered = hovered; self.keyFocus = keyFocus; self.scale = scale
    }
}

public final class MapRenderer {
    final class Label {
        var name: String
        var size: String
        var nameLine: CTLine
        var nameWidth: CGFloat
        var sizeLine: CTLine
        var sizeWidth: CGFloat
        var truncated: (bucket: Int, line: CTLine)?
        init(name: String, size: String, nameLine: CTLine, nameWidth: CGFloat, sizeLine: CTLine, sizeWidth: CGFloat) {
            self.name = name; self.size = size; self.nameLine = nameLine; self.nameWidth = nameWidth
            self.sizeLine = sizeLine; self.sizeWidth = sizeWidth
        }
    }

    private var labels: [MapID: Label] = [:]
    private var labelsDark: Bool?
    private let nameFont = NSFont.systemFont(ofSize: 11.5) as CTFont
    private let sizeFont = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold) as CTFont
    private var colours: [Int: CGColor] = [:]
    /// Blocks drawn in the last frame, for the benchmark.
    public private(set) var lastDrawn = 0

    public init() {}

    // Label metrics (pt).
    static let labelInset: CGFloat = 9
    static let labelTop: CGFloat = 7
    static let minLabelWidth: CGFloat = 46
    /// Name and size need this height; below it, down to `sizeOnlyHeight`, only the size is shown.
    static let minLabelHeight: CGFloat = 42
    static let sizeOnlyHeight: CGFloat = 24

    private func colour(_ k: MapKind, _ depth: Int, _ dark: Bool) -> CGColor {
        let key = Int(k.rawValue) << 2 | (depth & 1) << 1 | (dark ? 1 : 0)
        if let c = colours[key] { return c }
        let c = MapTones.color(MapTones.fill(k, shade: depth, dark: dark))
        colours[key] = c
        return c
    }

    /// Draws `blocks` into `ctx`, whose origin is the Map's top left and whose y axis points down.
    public func draw(_ blocks: [LiveBlock], in ctx: CGContext, state: MapDrawState) {
        if labelsDark != state.dark { labels.removeAll(keepingCapacity: true); labelsDark = state.dark }
        lastDrawn = 0
        ctx.setShouldAntialias(true)
        // Level by level, blocks on their way out first in each. Within a level, siblings do not overlap at rest.
        var maxLevel = 0
        for b in blocks { maxLevel = max(maxLevel, b.block.level) }
        for level in 0...maxLevel {
            drawPass(blocks, ctx, state) { $0.leaving && $0.block.level == level }
            drawPass(blocks, ctx, state) { !$0.leaving && $0.block.level == level }
        }
        // The ring of the block the keyboard is on.
        if let k = state.keyFocus, let b = blocks.first(where: { $0.block.id == k && !$0.leaving }) {
            let r = align(b.rect, state.scale).insetBy(dx: 1, dy: 1)
            ctx.setStrokeColor(state.dark ? MapTones.color(0xFFFFFF) : MapTones.color(0x1D1D1F))
            ctx.setLineWidth(2)
            ctx.addPath(blockPath(r, max(0, b.r.value - 1)))
            ctx.strokePath()
        }
    }

    private func drawPass(_ blocks: [LiveBlock], _ ctx: CGContext, _ s: MapDrawState, _ include: (LiveBlock) -> Bool) {
        var batches: [Int: (CGColor, CGMutablePath)] = [:]
        var single: [Int] = []
        var hatched: [Int] = []
        var withLabel: [Int] = []
        for i in blocks.indices {
            let b = blocks[i]
            guard include(b) else { continue }
            let a = b.opacity
            if a < 0.01 { continue }
            let r = align(b.rect, s.scale)
            if r.width < 1 || r.height < 1 { continue }
            lastDrawn += 1
            if a < 0.995 {
                single.append(i)
            } else {
                let key = Int(b.block.kind.rawValue) << 1 | (b.block.depth & 1)
                let rad = min(b.r.value, r.width / 2, r.height / 2)
                if batches[key] == nil { batches[key] = (colour(b.block.kind, b.block.depth, s.dark), CGMutablePath()) }
                addBlock(batches[key]!.1, r, rad)
            }
            if b.block.kind == .notVisible { hatched.append(i) }
            // A label only where it fits whole, and never under the blocks drawn inside its own block.
            if b.block.level >= 1 && !(b.block.drawsChildren && !b.block.nested)
                && r.width >= Self.minLabelWidth && r.height >= Self.sizeOnlyHeight { withLabel.append(i) }
        }
        for (_, (c, p)) in batches.sorted(by: { $0.key < $1.key }) {
            ctx.setFillColor(c)
            ctx.addPath(p)
            ctx.fillPath()
        }
        for i in single {
            let b = blocks[i]
            let r = align(b.rect, s.scale)
            let rad = max(0, min(b.r.value, r.width / 2, r.height / 2))
            ctx.setFillColor(colour(b.block.kind, b.block.depth, s.dark).copy(alpha: b.opacity) ?? colour(b.block.kind, b.block.depth, s.dark))
            ctx.addPath(blockPath(r, rad))
            ctx.fillPath()
        }
        for i in hatched { hatch(blocks[i], ctx, s) }
        if let h = s.hovered, let b = blocks.first(where: { $0.block.id == h && include($0) && !$0.leaving }) {
            let r = align(b.rect, s.scale)
            let rad = max(0, min(b.r.value, r.width / 2, r.height / 2))
            ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: (s.dark ? 0.08 : 0.14) * b.opacity))
            ctx.addPath(blockPath(r, rad))
            ctx.fillPath()
        }
        for i in withLabel { label(blocks[i], ctx, s) }
    }

    private func hatch(_ b: LiveBlock, _ ctx: CGContext, _ s: MapDrawState) {
        let r = align(b.rect, s.scale)
        let rad = max(0, min(b.r.value, r.width / 2, r.height / 2))
        ctx.saveGState()
        ctx.addPath(blockPath(r, rad))
        ctx.clip()
        ctx.setAlpha(b.opacity)
        ctx.setStrokeColor(MapTones.stripe(dark: s.dark))
        ctx.setLineWidth(4)
        let step: CGFloat = 10
        var x = r.minX - r.height
        while x < r.maxX {
            ctx.move(to: CGPoint(x: x, y: r.maxY))
            ctx.addLine(to: CGPoint(x: x + r.height, y: r.minY))
            x += step
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func label(_ b: LiveBlock, _ ctx: CGContext, _ s: MapDrawState) {
        let r = align(b.rect, s.scale)
        let available = r.width - 2 * Self.labelInset
        let l = labelFor(b.block, s.dark)
        // The size must fit whole, or there is no label. Labels fade in as a block grows past the room they need.
        if l.sizeWidth > available { return }
        let both = r.height >= Self.minLabelHeight
        let fitW = min(1, max(0, (available - l.sizeWidth) / 10 + 1))
        let fitH = min(1, max(0, (r.height - (both ? 36 : 20) - 4) / 6 + 1))
        let alpha = min(fitW, fitH) * b.opacity
        if alpha < 0.02 { return }
        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        let x = r.minX + Self.labelInset
        if both {
            let line: CTLine
            if l.nameWidth <= available {
                line = l.nameLine
            } else {
                let bucket = Int(available / 6)
                if let t = l.truncated, t.bucket == bucket { line = t.line }
                else {
                    let ell = CTLineCreateWithAttributedString(NSAttributedString(string: "\u{2026}", attributes: attrs(nameFont, b.block.kind, s.dark, 0.82)))
                    line = CTLineCreateTruncatedLine(l.nameLine, Double(CGFloat(bucket) * 6), .end, ell) ?? l.nameLine
                    l.truncated = (bucket, line)
                }
            }
            ctx.textPosition = CGPoint(x: x, y: (r.minY + Self.labelTop + 11).rounded())
            CTLineDraw(line, ctx)
            ctx.textPosition = CGPoint(x: x, y: (r.minY + Self.labelTop + 11 + 16).rounded())
        } else {
            ctx.textPosition = CGPoint(x: x, y: (r.minY + 5 + 12).rounded())
        }
        CTLineDraw(l.sizeLine, ctx)
        ctx.restoreGState()
    }

    private func attrs(_ font: CTFont, _ k: MapKind, _ dark: Bool, _ alpha: CGFloat) -> [NSAttributedString.Key: Any] {
        let ink = MapTones.inkLabel(k, dark: dark)
        let c = ink ? MapTones.color(0x1D1D1F, alpha) : MapTones.color(0xFFFFFF, alpha)
        return [NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): c]
    }

    private func labelFor(_ b: PlacedBlock, _ dark: Bool) -> Label {
        if let l = labels[b.id], l.name == b.name, l.size == b.sizeText { return l }
        let n = CTLineCreateWithAttributedString(NSAttributedString(string: b.name, attributes: attrs(nameFont, b.kind, dark, 0.82)))
        let z = CTLineCreateWithAttributedString(NSAttributedString(string: b.sizeText, attributes: attrs(sizeFont, b.kind, dark, 1)))
        let l = Label(name: b.name, size: b.sizeText, nameLine: n, nameWidth: CGFloat(CTLineGetTypographicBounds(n, nil, nil, nil)),
                      sizeLine: z, sizeWidth: CGFloat(CTLineGetTypographicBounds(z, nil, nil, nil)))
        labels[b.id] = l
        return l
    }
}

/// Blocks thinner than this use a circular corner, whose curve cannot be told apart at that size. See
/// docs/DESIGN.md, Corners; `MapBench` measures both.
nonisolated(unsafe) public var mapContinuousMinSide: CGFloat = 0

/// A block's outline with Apple's continuous corner curve: the system's own shape, so it matches every other
/// rounded rectangle in the app, at every size while a block animates.
@inline(__always) func addBlock(_ path: CGMutablePath, _ r: CGRect, _ radius: CGFloat) {
    let rad = max(0, min(radius, r.width / 2, r.height / 2))
    if rad < 0.5 {
        path.addRect(r)
    } else if min(r.width, r.height) < mapContinuousMinSide {
        path.addRoundedRect(in: r, cornerWidth: rad, cornerHeight: rad) // corner-lint: allowed, the measured fallback
    } else {
        path.addPath(RoundedRectangle(cornerRadius: rad, style: .continuous).path(in: r).cgPath)
    }
}

func blockPath(_ r: CGRect, _ radius: CGFloat) -> CGPath {
    let p = CGMutablePath()
    addBlock(p, r, radius)
    return p
}

/// Rounds a rect's edges to the pixel grid, so block edges are sharp at rest.
@inline(__always) func align(_ r: CGRect, _ scale: CGFloat) -> CGRect {
    let x0 = (r.minX * scale).rounded() / scale, y0 = (r.minY * scale).rounded() / scale
    let x1 = (r.maxX * scale).rounded() / scale, y1 = (r.maxY * scale).rounded() / scale
    return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
}
