// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The Map on screen as Core Animation layers: one layer per block, with the continuous corner curve, composited by
// the GPU. Each frame the animator's springs set only what changed (position, size, corner radius, opacity), with
// implicit animations off. Labels are images made off the main thread, one sublayer each, so a frame draws no text.

import AppKit
import CoreText
import QuartzCore

/// A block's label as an image, made off the main thread for the size the block will have at rest.
public struct MapLabelImage: @unchecked Sendable {
    public var image: CGImage
    /// In points.
    public var size: CGSize
    /// True when only the size fits, without the name.
    public var sizeOnly: Bool
}

public enum MapLabels {
    nonisolated(unsafe) static let nameFont = NSFont.systemFont(ofSize: 11.5) as CTFont
    nonisolated(unsafe) static let sizeFont = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold) as CTFont

    static func line(_ s: String, _ font: CTFont, _ c: CGColor) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): c,
        ]))
    }

    /// The label for a block at rest, or nil when none fits. Same rules as `MapRenderer`.
    public static func image(for b: PlacedBlock, dark: Bool, scale: CGFloat) -> MapLabelImage? {
        guard b.level >= 1, !(b.drawsChildren && !b.nested) else { return nil }
        let r = b.rect
        let available = r.width - 2 * MapRenderer.labelInset
        guard r.width >= MapRenderer.minLabelWidth, r.height >= MapRenderer.sizeOnlyHeight else { return nil }
        let ink = MapTones.inkLabel(b.kind, dark: dark)
        let c = MapTones.color(ink ? 0x1D1D1F : 0xFFFFFF)
        let size = line(b.sizeText, sizeFont, c)
        let sizeW = CGFloat(CTLineGetTypographicBounds(size, nil, nil, nil))
        guard sizeW <= available else { return nil }
        let both = r.height >= MapRenderer.minLabelHeight
        var name: CTLine?
        var nameW: CGFloat = 0
        if both {
            let full = line(b.name, nameFont, MapTones.color(ink ? 0x1D1D1F : 0xFFFFFF, 0.82))
            let w = CGFloat(CTLineGetTypographicBounds(full, nil, nil, nil))
            if w <= available { name = full; nameW = w } else {
                let ell = line("\u{2026}", nameFont, MapTones.color(ink ? 0x1D1D1F : 0xFFFFFF, 0.82))
                name = CTLineCreateTruncatedLine(full, Double(available), .end, ell)
                nameW = name.map { CGFloat(CTLineGetTypographicBounds($0, nil, nil, nil)) } ?? 0
            }
        }
        let w = ceil(max(sizeW, nameW)) + 2
        let h: CGFloat = both ? 36 : 20
        guard let ctx = CGContext(data: nil, width: Int(w * scale), height: Int(h * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        // Bitmap origin is the bottom left; baselines are measured from the top.
        if let name {
            ctx.textPosition = CGPoint(x: 0, y: h - 11)
            CTLineDraw(name, ctx)
            ctx.textPosition = CGPoint(x: 0, y: h - 27)
        } else {
            ctx.textPosition = CGPoint(x: 0, y: h - 15)
        }
        CTLineDraw(size, ctx)
        guard let img = ctx.makeImage() else { return nil }
        return MapLabelImage(image: img, size: CGSize(width: w, height: h), sizeOnly: !both)
    }

    /// Labels for every block of a layout that has one at rest.
    public static func images(for l: MapLayout, dark: Bool, scale: CGFloat) -> [MapID: MapLabelImage] {
        var out: [MapID: MapLabelImage] = [:]
        for b in l.blocks { if let i = image(for: b, dark: dark, scale: scale) { out[b.id] = i } }
        return out
    }
}

@MainActor
public final class MapLayers {
    final class Block {
        let layer = CALayer()
        var label: CALayer?
        var labelID: MapID?
        var hatch: CALayer?
        var rect = CGRect.null
        var opacity: CGFloat = -1
        var radius: CGFloat = -1
        var labelAlpha: CGFloat = -1
        var colour = -1
    }

    public let root = CALayer()
    private var blocks: [UInt64: Block] = [:]
    private let hover = CALayer()
    private let ring = CALayer()
    private var hatchColour: (dark: Bool, colour: CGColor)?
    /// Layer properties set in the last sync, for the benchmark.
    public private(set) var lastSets = 0

    public init() {
        root.masksToBounds = false
        for l in [hover, ring] {
            l.anchorPoint = .zero
            l.cornerCurve = .continuous
            l.isHidden = true
            l.zPosition = 10
        }
        ring.borderWidth = 2
        root.addSublayer(hover)
        root.addSublayer(ring)
    }

    /// Makes the layers match the animator. With `reorder`, after a new layout, layers are created, removed and put
    /// in drawing order; otherwise only changed properties are set.
    public func sync(_ live: [LiveBlock], labels: [MapID: MapLabelImage], dark: Bool, scale: CGFloat, hovered: MapID?,
                     keyFocus: MapID?, reorder: Bool, atRest: Bool = false) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        var sets = 0
        if reorder {
            var seen = Set<UInt64>()
            seen.reserveCapacity(live.count)
            var order: [CALayer] = []
            order.reserveCapacity(live.count + 2)
            for b in live {
                seen.insert(b.key)
                let x = blocks[b.key] ?? make(b.key)
                order.append(x.layer)
            }
            for (k, x) in blocks where !seen.contains(k) { blocks[k] = nil; _ = x }
            order.append(hover)
            order.append(ring)
            root.sublayers = order
        }
        for b in live {
            guard let x = blocks[b.key] else { continue }
            let r = atRest ? align(b.rect, scale) : b.rect
            if r != x.rect {
                x.layer.bounds = CGRect(origin: .zero, size: r.size)
                x.layer.position = r.origin
                x.rect = r
                sets += 2
                x.hatch?.frame = CGRect(origin: .zero, size: r.size)
            }
            let rad = max(0, min(b.r.value, r.width / 2, r.height / 2))
            if abs(rad - x.radius) > 0.05 { x.layer.cornerRadius = rad; x.radius = rad; sets += 1 }
            let a = b.opacity
            if abs(a - x.opacity) > 0.004 || (a == 0) != (x.opacity == 0) { x.layer.opacity = Float(a); x.opacity = a; sets += 1 }
            let ck = Int(b.block.kind.rawValue) << 2 | (b.block.depth & 1) << 1 | (dark ? 1 : 0)
            if ck != x.colour {
                x.layer.backgroundColor = MapTones.color(MapTones.fill(b.block.kind, shade: b.block.depth, dark: dark))
                x.colour = ck
                setHatch(x, b.block.kind == .notVisible, dark: dark)
                sets += 1
            }
            if reorder || x.labelID != b.block.id { setLabel(x, labels[b.block.id], id: b.block.id, scale: scale) }
            if let l = x.label {
                let fit = labelFit(r, l.bounds.size)
                if abs(fit - x.labelAlpha) > 0.02 || (fit == 0) != (x.labelAlpha == 0) { l.opacity = Float(fit); x.labelAlpha = fit; sets += 1 }
            }
        }
        place(hover, live, hovered) { l, b in
            l.backgroundColor = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: dark ? 0.08 : 0.14)
        }
        place(ring, live, keyFocus) { l, _ in
            l.borderColor = dark ? MapTones.color(0xFFFFFF) : MapTones.color(0x1D1D1F)
        }
        lastSets = sets
    }

    private func place(_ l: CALayer, _ live: [LiveBlock], _ id: MapID?, _ style: (CALayer, LiveBlock) -> Void) {
        guard let id, let b = live.first(where: { $0.block.id == id && !$0.leaving }) else { l.isHidden = true; return }
        l.isHidden = false
        l.position = b.rect.origin
        l.bounds = CGRect(origin: .zero, size: b.rect.size)
        l.cornerRadius = max(0, min(b.r.value, b.rect.width / 2, b.rect.height / 2))
        l.opacity = Float(b.opacity)
        style(l, b)
    }

    private func make(_ key: UInt64) -> Block {
        let x = Block()
        x.layer.anchorPoint = .zero
        x.layer.cornerCurve = .continuous
        x.layer.masksToBounds = false
        blocks[key] = x
        return x
    }

    private func setLabel(_ x: Block, _ img: MapLabelImage?, id: MapID, scale: CGFloat) {
        x.labelID = id
        guard let img else {
            x.label?.removeFromSuperlayer(); x.label = nil; x.labelAlpha = -1
            return
        }
        let l = x.label ?? {
            let l = CALayer()
            l.anchorPoint = .zero
            x.layer.addSublayer(l)
            x.label = l
            return l
        }()
        l.contents = img.image
        l.contentsScale = scale
        l.contentsGravity = .topLeft
        l.bounds = CGRect(origin: .zero, size: img.size)
        l.position = CGPoint(x: MapRenderer.labelInset, y: img.sizeOnly ? 4 : MapRenderer.labelTop - 1)
        x.labelAlpha = -1
    }

    private func setHatch(_ x: Block, _ on: Bool, dark: Bool) {
        if !on { x.hatch?.removeFromSuperlayer(); x.hatch = nil; x.layer.masksToBounds = false; return }
        let h = x.hatch ?? {
            let h = CALayer()
            h.anchorPoint = .zero
            x.layer.insertSublayer(h, at: 0)
            x.hatch = h
            return h
        }()
        x.layer.masksToBounds = true
        h.backgroundColor = hatch(dark)
        h.frame = CGRect(origin: .zero, size: x.rect.isNull ? .zero : x.rect.size)
    }

    /// The stripes as a pattern colour, made once per appearance.
    private func hatch(_ dark: Bool) -> CGColor {
        if let h = hatchColour, h.dark == dark { return h.colour }
        let s: CGFloat = 10
        let img = NSImage(size: NSSize(width: s, height: s), flipped: false) { r in
            let c = NSGraphicsContext.current!.cgContext
            c.setStrokeColor(MapTones.stripe(dark: dark))
            c.setLineWidth(4)
            for o in [-s, 0, s] {
                c.move(to: CGPoint(x: o, y: 0)); c.addLine(to: CGPoint(x: o + s, y: s))
            }
            c.strokePath()
            return true
        }
        let colour = NSColor(patternImage: img).cgColor
        hatchColour = (dark, colour)
        return colour
    }

    /// How much of the label shows at this size: it fades in as the block grows past the room it needs.
    func labelFit(_ r: CGRect, _ size: CGSize) -> CGFloat {
        let w = min(1, max(0, (r.width - 2 * MapRenderer.labelInset - size.width) / 10 + 1))
        let h = min(1, max(0, (r.height - size.height - 4) / 6 + 1))
        return min(w, h)
    }
}
