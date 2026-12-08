// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Draws the Map into a Core Graphics context: the app's view, the offscreen renders and the benchmark all call this
// one function. Blocks of one colour are filled as one path, level by level, so 2,000 blocks are a few dozen fills.
// Labels are Core Text lines made once per block and kept.

import AppKit
import CoreText
import SwiftUI

/// The Map's colours: the category fills of `Category`, a step lighter or darker with depth, so a block stands out
/// from the block it sits in, and a hatch over the used space that needs Full Disk Access.
public enum MapTones {
    /// `shade` is the block's depth from the whole disk: the groups (depth 1) have their category's own colour, and
    /// each level inside alternates with a step.
    static func fill(_ k: MapKind, shade: Int, dark: Bool, tint: UInt8 = 0) -> UInt32 {
        tint == 0 ? Category.fill(k, step: shade + 1, dark: dark) : Category.fileTint(tint, dark: dark, depth: shade)
    }

    /// The label colour on a block: white or ink, by computed contrast.
    static func label(_ k: MapKind, shade: Int, dark: Bool, tint: UInt8 = 0) -> UInt32 {
        Category.label(on: fill(k, shade: shade, dark: dark, tint: tint))
    }

    /// The colour key of a block: kind, tint, the parity of its depth, light or dark, and whether it is an outline.
    static func key(_ b: PlacedBlock, dark: Bool) -> Int {
        Int(b.kind.rawValue) << 2 | (b.depth & 1) << 1 | (dark ? 1 : 0) | Int(b.tint) << 8 | (b.unread ? 1 << 20 : 0)
    }

    /// The text colour of a block's label: by contrast on its fill, or the quiet text colour on an outline, which has
    /// none (`PlacedBlock.unread`).
    static func ink(_ b: PlacedBlock, dark: Bool) -> UInt32 {
        b.unread ? (dark ? 0xA1A1A6 : 0x636366) : label(b.kind, shade: b.depth, dark: dark, tint: b.tint)
    }

    /// The edge of an outline: the quiet edge of the stage's calm outlines (`Palette.quietEdgeBox`).
    static func unreadEdge(dark: Bool) -> CGColor { dark ? color(0xFFFFFF, 0.1) : color(0x1D1D1F, 0.14) }
    static let unreadEdgeWidth: CGFloat = 1

    /// The highlight's colour on a block: the block's own text colour, at reduced strength.
    static func outline(_ b: PlacedBlock, dark: Bool) -> CGColor {
        color(ink(b, dark: dark), DetailLineMetrics.highlightOpacity)
    }

    static func stripe(dark: Bool) -> CGColor { CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.32) }

    public static func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    /// The swatch colour of a kind, for legends and bars.
    public static func swatch(_ k: MapKind) -> Tone {
        Tone(Category.fill(k, step: 0, dark: false), Category.fill(k, step: 0, dark: true))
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
        var nameAttr: NSAttributedString
        /// The name's lines for one room (`MapLabels.nameLines`), kept while the room stays in the same bucket.
        var fitted: (key: Int, lines: [CTLine])?
        init(name: String, size: String, nameAttr: NSAttributedString, nameLine: CTLine, nameWidth: CGFloat, sizeLine: CTLine,
             sizeWidth: CGFloat) {
            self.name = name; self.size = size; self.nameAttr = nameAttr; self.nameLine = nameLine; self.nameWidth = nameWidth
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

    private func colour(_ b: PlacedBlock, _ dark: Bool) -> CGColor {
        let key = MapTones.key(b, dark: dark)
        if let c = colours[key] { return c }
        let c = MapTones.color(MapTones.fill(b.kind, shade: b.depth, dark: dark, tint: b.tint))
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
        var outlined: [Int] = []
        var withLabel: [Int] = []
        for i in blocks.indices {
            let b = blocks[i]
            guard include(b) else { continue }
            let a = b.opacity
            if a < 0.01 { continue }
            let r = align(b.rect, s.scale)
            if r.width < 1 || r.height < 1 { continue }
            lastDrawn += 1
            if b.block.unread {
                outlined.append(i)
            } else if a < 0.995 {
                single.append(i)
            } else {
                let key = MapTones.key(b.block, dark: false)
                let rad = min(b.r.value, r.width / 2, r.height / 2)
                if batches[key] == nil { batches[key] = (colour(b.block, s.dark), CGMutablePath()) }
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
            ctx.setFillColor(colour(b.block, s.dark).copy(alpha: b.opacity) ?? colour(b.block, s.dark))
            ctx.addPath(blockPath(r, rad))
            ctx.fillPath()
        }
        for i in hatched { hatch(blocks[i], ctx, s) }
        for i in outlined {
            let b = blocks[i]
            let w = MapTones.unreadEdgeWidth
            let r = align(b.rect, s.scale).insetBy(dx: w / 2, dy: w / 2)
            let rad = max(0, min(b.r.value, r.width / 2, r.height / 2) - w / 2)
            ctx.setStrokeColor(MapTones.unreadEdge(dark: s.dark).copy(alpha: MapTones.unreadEdge(dark: s.dark).alpha * b.opacity)!)
            ctx.setLineWidth(w)
            ctx.addPath(blockPath(r, rad))
            ctx.strokePath()
        }
        for i in blocks.indices where include(blocks[i]) && blocks[i].block.mark > 0 && blocks[i].opacity >= 0.01 {
            let b = blocks[i]
            guard let m = MapMark.rect(in: align(b.rect, s.scale), nested: b.block.nested) else { continue }
            let orange = MapTones.color(Category.fill(.canGo, step: 0, dark: s.dark), b.opacity)
            ctx.setFillColor(orange)
            ctx.addPath(blockPath(m, MapMark.radius))
            ctx.fillPath()
        }
        for i in withLabel { label(blocks[i], ctx, s) }
        // The highlight, as the app's layers draw it: an inner outline in the block's text colour, inside its edge, so
        // the label is never covered.
        if let h = s.hovered, let b = blocks.first(where: { $0.block.id == h && include($0) && !$0.leaving }) {
            let r = align(b.rect, s.scale)
            let w = DetailLineMetrics.highlightWidth, inset = DetailLineMetrics.highlightInset
            let rad = max(0, min(b.r.value, r.width / 2, r.height / 2))
            ctx.setStrokeColor(MapTones.color(MapTones.ink(b.block, dark: s.dark), DetailLineMetrics.highlightOpacity * b.opacity))
            ctx.setLineWidth(w)
            // Inside the edge by the inset, concentric with the block's corner: the radius less the inset and half the line.
            ctx.addPath(blockPath(r.insetBy(dx: inset + w / 2, dy: inset + w / 2), max(0, rad - inset - w / 2)))
            ctx.strokePath()
        }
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
        // The first line keeps clear of the can-go mark, as the app's layers draw it (`MapLabels.image`).
        let mark = b.block.mark > 0
        let first = available - (mark ? MapLabels.markRoom : 0)
        var names: [CTLine] = []
        if r.height >= Self.minLabelHeight {
            let two = !b.block.drawsChildren && r.height >= Self.minLabelHeight + MapLabels.nameGap
            let bucket = Int(available / 6)
            let key = bucket * 4 + (two ? 2 : 0) + (mark ? 1 : 0)
            if let f = l.fitted, f.key == key { names = f.lines }
            else {
                let ell = CTLineCreateWithAttributedString(NSAttributedString(string: "\u{2026}", attributes: attrs(nameFont, b.block, s.dark, 1)))
                let room = CGFloat(bucket) * 6
                names = MapLabels.nameLines(l.nameAttr, first: room - (mark ? MapLabels.markRoom : 0), available: room, two: two, ellipsis: ell)
                l.fitted = (key, names)
            }
        }
        if names.isEmpty && l.sizeWidth > first { return }
        let extra = CGFloat(max(0, names.count - 1)) * MapLabels.nameGap
        let fitW = min(1, max(0, (available - l.sizeWidth) / 10 + 1))
        let fitH = min(1, max(0, (r.height - (names.isEmpty ? 20 : 36 + extra) - 4) / 6 + 1))
        let alpha = min(fitW, fitH) * b.opacity
        if alpha < 0.02 { return }
        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        let x = r.minX + Self.labelInset
        if names.isEmpty {
            ctx.textPosition = CGPoint(x: x, y: (r.minY + 5 + 12).rounded())
        } else {
            for (k, n) in names.enumerated() {
                ctx.textPosition = CGPoint(x: x, y: (r.minY + Self.labelTop + 11 + CGFloat(k) * MapLabels.nameGap).rounded())
                CTLineDraw(n, ctx)
            }
            ctx.textPosition = CGPoint(x: x, y: (r.minY + Self.labelTop + 11 + extra + 16).rounded())
        }
        CTLineDraw(l.sizeLine, ctx)
        ctx.restoreGState()
    }

    private func attrs(_ font: CTFont, _ b: PlacedBlock, _ dark: Bool, _ alpha: CGFloat) -> [NSAttributedString.Key: Any] {
        let c = MapTones.color(MapTones.ink(b, dark: dark), alpha)
        return [NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): c]
    }

    private func labelFor(_ b: PlacedBlock, _ dark: Bool) -> Label {
        if let l = labels[b.id], l.name == b.name, l.size == b.sizeText { return l }
        let na = NSAttributedString(string: b.name, attributes: attrs(nameFont, b, dark, 1))
        let n = CTLineCreateWithAttributedString(na)
        let z = CTLineCreateWithAttributedString(NSAttributedString(string: b.sizeText, attributes: attrs(sizeFont, b, dark, 1)))
        let l = Label(name: b.name, size: b.sizeText, nameAttr: na, nameLine: n, nameWidth: CGFloat(CTLineGetTypographicBounds(n, nil, nil, nil)),
                      sizeLine: z, sizeWidth: CGFloat(CTLineGetTypographicBounds(z, nil, nil, nil)))
        labels[b.id] = l
        return l
    }
}

/// The orange mark on a block that holds what can go too small or too deep to draw: a small square in the block's
/// top right corner, inside its label strip. Not to scale; the block's label and the detail line give the true figure.
enum MapMark {
    static let side: CGFloat = 8
    static let inset: CGFloat = 6
    /// Continuous corners, like every block.
    static let radius: CGFloat = 2.5

    /// Where the mark sits in a block, or nil when the block is too small to hold it with room around it.
    static func rect(in r: CGRect, nested: Bool) -> CGRect? {
        guard r.width >= side + 2 * inset, r.height >= side + 2 * inset else { return nil }
        return CGRect(x: r.maxX - inset - side, y: r.minY + inset, width: side, height: side)
    }
}

/// A block's outline with Apple's continuous corner curve: the system's own shape, so it matches every other
/// rounded rectangle in the app, at every size while a block animates. There is no circular fallback (AGENTS.md,
/// Design).
@inline(__always) func addBlock(_ path: CGMutablePath, _ r: CGRect, _ radius: CGFloat) {
    let rad = max(0, min(radius, r.width / 2, r.height / 2))
    if rad < 0.5 {
        path.addRect(r)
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
