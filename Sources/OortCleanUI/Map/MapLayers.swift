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
    /// What the image shows. The same key draws the same pixels, so a new layout does not swap it.
    public var key: String = ""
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
        let labelHex = MapTones.ink(b, dark: dark)
        let c = MapTones.color(labelHex)
        let size = line(b.sizeText, sizeFont, c)
        let sizeW = width(size)
        guard sizeW <= available else { return nil }
        // The first line keeps clear of the can-go mark in the block's top right corner.
        let first = available - (b.mark > 0 ? markRoom : 0)
        var names: [CTLine] = []
        if r.height >= MapRenderer.minLabelHeight {
            let ink = MapTones.color(labelHex, 1)
            names = nameLines(attributed(b.name, nameFont, ink), first: first, available: available,
                              two: !b.drawsChildren && r.height >= MapRenderer.minLabelHeight + nameGap, ellipsis: line("\u{2026}", nameFont, ink))
        }
        // A size alone is the first line: beside the mark, or no label.
        guard !names.isEmpty || sizeW <= first else { return nil }
        let both = !names.isEmpty
        let w = ceil(max(sizeW, names.map(width).max() ?? 0)) + 2
        let extra = CGFloat(max(0, names.count - 1)) * nameGap
        let h: CGFloat = both ? 36 + extra : 20
        guard let ctx = CGContext(data: nil, width: Int(w * scale), height: Int(h * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        // Bitmap origin is the bottom left; baselines are measured from the top.
        if both {
            for (k, n) in names.enumerated() {
                ctx.textPosition = CGPoint(x: 0, y: h - 11 - CGFloat(k) * nameGap)
                CTLineDraw(n, ctx)
            }
            ctx.textPosition = CGPoint(x: 0, y: h - 27 - extra)
        } else {
            ctx.textPosition = CGPoint(x: 0, y: h - 15)
        }
        CTLineDraw(size, ctx)
        guard let img = ctx.makeImage() else { return nil }
        let shownName = names.map { CTLineGetStringRange($0) }.map { "\($0.location):\($0.length)" }.joined(separator: ",")
        return MapLabelImage(image: img, size: CGSize(width: w, height: h), sizeOnly: !both,
                             key: "\(both ? b.name : "")\u{0}\(shownName)\u{0}\(b.sizeText)\u{0}\(labelHex)\u{0}\(Int(available))\u{0}\(b.mark > 0)")
    }

    /// From one name line's baseline to the next.
    static let nameGap: CGFloat = 14
    /// What the can-go mark takes from a label's first line: the mark, its inset and a gap, less the label's inset.
    static let markRoom: CGFloat = MapMark.side + MapMark.inset + 4 - MapRenderer.labelInset

    static func width(_ l: CTLine) -> CGFloat { CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil)) }

    static func attributed(_ s: String, _ font: CTFont, _ c: CGColor) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): c,
        ])
    }

    /// A block's name as it fits: whole on one line `first` wide; else, when the block is tall enough for it (`two`),
    /// on two lines broken between words, the first `first` wide and the second `available` wide, each whole; else cut
    /// in the middle on one line (`fitted`); else no name.
    static func nameLines(_ full: NSAttributedString, first: CGFloat, available: CGFloat, two: Bool, ellipsis: CTLine) -> [CTLine] {
        let one = CTLineCreateWithAttributedString(full)
        if width(one) <= first { return [one] }
        let text = full.string as NSString
        if two, first > 0 {
            let ts = CTTypesetterCreateWithAttributedString(full)
            let n = CTTypesetterSuggestLineBreak(ts, 0, Double(first))
            // Only between words: the break must follow a space.
            if n > 1, n < text.length, text.character(at: n - 1) == 0x20 {
                let a = CTTypesetterCreateLine(ts, CFRange(location: 0, length: n - 1))
                let b = CTLineCreateWithAttributedString(full.attributedSubstring(from: NSRange(location: n, length: text.length - n)))
                if width(a) <= first && width(b) <= available { return [a, b] }
            }
        }
        return fitted(one, available: first, ellipsis: ellipsis).map { [$0] } ?? []
    }

    /// The least a name keeps when it is cut, counted in characters around the ellipsis.
    static let leastKept = 10

    /// The name as it fits `available`: whole, else cut in the middle, else nil when the cut would leave fewer than
    /// `leastKept` characters. A name never ends in a stump; the detail line and the menu give it whole.
    static func fitted(_ full: CTLine, available: CGFloat, ellipsis: CTLine) -> CTLine? {
        if CGFloat(CTLineGetTypographicBounds(full, nil, nil, nil)) <= available { return full }
        guard available > 0, let cut = CTLineCreateTruncatedLine(full, Double(available), .middle, ellipsis) else { return nil }
        return CTLineGetGlyphCount(cut) - 1 >= leastKept ? cut : nil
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
        /// Holds the label's image; its opacity follows how well the label fits and how settled the block is.
        var label: CALayer?
        var labelImage: CALayer?
        var labelKey: String?
        var labelID: MapID?
        var mark: CALayer?
        var z: Float = -1
        var hatch: CALayer?
        var rect = CGRect.null
        var opacity: CGFloat = -1
        var radius: CGFloat = -1
        var labelAlpha: CGFloat = -1
        var colour = -1
    }

    public let root = CALayer()
    private var blocks: [UInt64: Block] = [:]
    /// The highlight on the block under the pointer: an inner outline in the block's text colour. Two layers made
    /// once and reused, so moving between blocks cross-fades (the old one fades out where it was, the new one in on
    /// its block) and no layer is made or removed while the pointer moves.
    private let hovers = [CALayer(), CALayer()]
    private var hoverSlot = 0
    private var hoverID: MapID?
    private let ring = CALayer()
    /// Layer properties set in the last sync, for the benchmark.
    public private(set) var lastSets = 0

    public init() {
        root.masksToBounds = false
        for l in hovers + [ring] {
            l.anchorPoint = .zero
            l.cornerCurve = .continuous
            l.isHidden = true
            l.zPosition = 100
            root.addSublayer(l)
        }
        ring.borderWidth = 2
        for l in hovers { l.borderWidth = DetailLineMetrics.highlightWidth }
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
            // Drawing order by zPosition (level by level, blocks on their way out under the ones that stay), so a
            // new layout adds and removes only the layers that changed instead of setting every sublayer again.
            var seen = Set<UInt64>()
            seen.reserveCapacity(live.count)
            for b in live {
                seen.insert(b.key)
                let x = blocks[b.key] ?? make(b.key)
                let z = Float(b.block.level * 2 + (b.leaving ? 0 : 1))
                if z != x.z { x.layer.zPosition = CGFloat(z); x.z = z }
            }
            for (k, x) in blocks where !seen.contains(k) { x.layer.removeFromSuperlayer(); blocks[k] = nil }
        }
        for b in live {
            guard let x = blocks[b.key] else { continue }
            let r = atRest ? align(b.rect, scale) : b.rect
            if r != x.rect {
                x.layer.bounds = CGRect(origin: .zero, size: r.size)
                x.layer.position = r.origin
                x.rect = r
                sets += 2
            }
            let rad = max(0, min(b.r.value, r.width / 2, r.height / 2))
            if abs(rad - x.radius) > 0.05 { x.layer.cornerRadius = rad; x.radius = rad; sets += 1 }
            let a = b.opacity
            if abs(a - x.opacity) > 0.004 || (a == 0) != (x.opacity == 0) { x.layer.opacity = Float(a); x.opacity = a; sets += 1 }
            let ck = MapTones.key(b.block, dark: dark)
            if ck != x.colour {
                if b.block.unread {
                    // The used space not read yet: an outline only, the layer's own continuous corner for its edge.
                    x.layer.backgroundColor = nil
                    x.layer.borderWidth = MapTones.unreadEdgeWidth
                    x.layer.borderColor = MapTones.unreadEdge(dark: dark)
                } else {
                    x.layer.backgroundColor = MapTones.color(MapTones.fill(b.block.kind, shade: b.block.depth, dark: dark, tint: b.block.tint))
                    x.layer.borderWidth = 0
                }
                x.colour = ck
                setHatch(x, b.block.kind == .notVisible, dark: dark)
                sets += 1
            }
            if reorder || x.labelID != b.block.id { setLabel(x, labels[b.block.id], id: b.block.id, scale: scale) }
            if let l = x.label {
                let fit = atRest ? labelFit(r, l.bounds.size) : labelFit(r, l.bounds.size) * settled(b)
                if abs(fit - x.labelAlpha) > 0.02 || (fit == 0) != (x.labelAlpha == 0) { l.opacity = Float(fit); x.labelAlpha = fit; sets += 1 }
            }
            if reorder { setMark(x, b.block, dark: dark) }
            if let m = x.mark, let mr = MapMark.rect(in: CGRect(origin: .zero, size: r.size), nested: b.block.nested) {
                if m.frame != mr { m.frame = mr }
                if m.isHidden { m.isHidden = false }
            } else if let m = x.mark, !m.isHidden { m.isHidden = true }
        }
        if hovered != hoverID { moveHover(to: hovered, live, dark: dark, animated: false) }
        // The highlight follows its block while the Map moves.
        place(hovers[hoverSlot], live, hoverID, inset: DetailLineMetrics.highlightInset) { l, b in l.borderColor = MapTones.outline(b.block, dark: dark) }
        place(ring, live, keyFocus) { l, _ in
            l.borderColor = dark ? MapTones.color(0xFFFFFF) : MapTones.color(0x1D1D1F)
        }
        lastSets = sets
    }

    /// Moves the highlight to the block `id` (nil: none). The outline that was showing fades out where it is and the
    /// other one fades in on the new block, in the detail line's cross-fade time; without `animated` (Reduce Motion)
    /// it swaps at once. Sets only these two layers.
    public func moveHover(to id: MapID?, _ live: [LiveBlock], dark: Bool, animated: Bool) {
        guard id != hoverID else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let old = hovers[hoverSlot]
        if !old.isHidden {
            if animated { Self.fadeHighlight(old, to: 0) } else { old.removeAnimation(forKey: "fade"); old.isHidden = true }
        }
        hoverID = id
        hoverSlot = 1 - hoverSlot
        let new = hovers[hoverSlot]
        new.removeAnimation(forKey: "fade")
        place(new, live, id, inset: DetailLineMetrics.highlightInset) { l, b in l.borderColor = MapTones.outline(b.block, dark: dark) }
        if !new.isHidden && animated { Self.fadeHighlight(new, from: 0, to: new.opacity) }
    }

    private static func fadeHighlight(_ l: CALayer, from: Float? = nil, to: Float) {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from ?? (l.presentation()?.opacity ?? l.opacity)
        a.toValue = to
        a.duration = DetailLineMetrics.crossfade * Motion.slowdown
        a.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
        l.opacity = to
        l.add(a, forKey: "fade")
    }

    /// Puts `l` on the block `id`, `inset` inside its edge with a concentric corner.
    private func place(_ l: CALayer, _ live: [LiveBlock], _ id: MapID?, inset: CGFloat = 0, _ style: (CALayer, LiveBlock) -> Void) {
        guard let id, let b = live.first(where: { $0.block.id == id && !$0.leaving }) else { l.isHidden = true; return }
        l.isHidden = false
        let r = b.rect.insetBy(dx: inset, dy: inset)
        l.position = r.origin
        l.bounds = CGRect(origin: .zero, size: CGSize(width: max(0, r.width), height: max(0, r.height)))
        l.cornerRadius = max(0, min(b.r.value - inset, r.width / 2, r.height / 2))
        l.opacity = Float(b.opacity)
        style(l, b)
    }

    private func make(_ key: UInt64) -> Block {
        let x = Block()
        x.layer.anchorPoint = .zero
        x.layer.cornerCurve = .continuous
        x.layer.masksToBounds = false
        root.addSublayer(x.layer)
        blocks[key] = x
        return x
    }

    /// How settled a block's size is: 1 within 10 % of where it is going, 0 past 30 %. A label shows only on a
    /// block near its size at rest, so the labels of a parent and the children growing out of it never meet mid-zoom.
    func settled(_ b: LiveBlock) -> CGFloat {
        let ew = abs(b.w.value - b.w.target) / max(b.w.target, 1), eh = abs(b.h.value - b.h.target) / max(b.h.target, 1)
        return min(1, max(0, 1 - (max(ew, eh) - 0.1) * 5))
    }

    /// The label's figures change with a cross-fade, never at once.
    private func setLabel(_ x: Block, _ img: MapLabelImage?, id: MapID, scale: CGFloat) {
        let sameBlock = x.labelID == id
        x.labelID = id
        guard let img else {
            x.label?.removeFromSuperlayer(); x.label = nil; x.labelImage = nil; x.labelKey = nil; x.labelAlpha = -1
            return
        }
        if img.key == x.labelKey, x.label != nil { return }
        let box = x.label ?? {
            let l = CALayer()
            l.anchorPoint = .zero
            x.layer.addSublayer(l)
            x.label = l
            return l
        }()
        let image = CALayer()
        image.anchorPoint = .zero
        image.contents = img.image
        image.contentsScale = scale
        image.contentsGravity = .topLeft
        image.bounds = CGRect(origin: .zero, size: img.size)
        image.position = .zero
        box.bounds = CGRect(origin: .zero, size: img.size)
        box.position = CGPoint(x: MapRenderer.labelInset, y: img.sizeOnly ? 4 : MapRenderer.labelTop - 1)
        if let old = x.labelImage, sameBlock, x.labelAlpha > 0.05 {
            box.addSublayer(image)
            Self.fade(image, from: 0, to: 1)
            Self.fade(old, from: 1, to: 0) { old.removeFromSuperlayer() }
        } else {
            x.labelImage?.removeFromSuperlayer()
            box.addSublayer(image)
        }
        x.labelImage = image
        x.labelKey = img.key
        x.labelAlpha = -1
    }

    /// An opacity fade run by Core Animation, so it costs no frame of the display link.
    static func fade(_ l: CALayer, from: Float, to: Float, then: (@MainActor () -> Void)? = nil) {
        CATransaction.begin()
        if let then { CATransaction.setCompletionBlock { MainActor.assumeIsolated { then() } } }
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = to
        a.duration = Motion.fade
        a.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
        l.opacity = to
        l.add(a, forKey: "fade")
        CATransaction.commit()
    }

    private func setMark(_ x: Block, _ b: PlacedBlock, dark: Bool) {
        guard b.mark > 0 else { x.mark?.removeFromSuperlayer(); x.mark = nil; return }
        let m = x.mark ?? {
            let m = CALayer()
            m.cornerCurve = .continuous
            m.cornerRadius = MapMark.radius
            m.zPosition = 1
            x.layer.addSublayer(m)
            x.mark = m
            return m
        }()
        m.backgroundColor = MapTones.color(Category.fill(.canGo, step: 0, dark: dark))
    }

    private func setHatch(_ x: Block, _ on: Bool, dark: Bool) {
        if !on { x.hatch?.removeFromSuperlayer(); x.hatch = nil; x.layer.masksToBounds = false; return }
        x.hatch?.removeFromSuperlayer()
        let h = stripes(dark)
        x.layer.insertSublayer(h, at: 0)
        x.hatch = h
        x.layer.masksToBounds = true
    }

    /// Diagonal stripes 10 pt apart and 4 pt wide, as in the still drawer: one thin layer repeated by the GPU, so a
    /// hatched block costs nothing per frame. The block clips it with its own continuous corners.
    private func stripes(_ dark: Bool) -> CALayer {
        let line = CALayer()
        line.backgroundColor = MapTones.stripe(dark: dark)
        line.bounds = CGRect(x: 0, y: 0, width: 4, height: 4000)
        line.position = CGPoint(x: -1500, y: 0)
        line.transform = CATransform3DMakeRotation(.pi / 4, 0, 0, 1)
        let r = CAReplicatorLayer()
        r.instanceCount = 460
        r.instanceTransform = CATransform3DMakeTranslation(10, 0, 0)
        r.addSublayer(line)
        r.anchorPoint = .zero
        r.position = .zero
        return r
    }

    /// How much of the label shows at this size: it fades in as the block grows past the room it needs.
    func labelFit(_ r: CGRect, _ size: CGSize) -> CGFloat {
        let w = min(1, max(0, (r.width - 2 * MapRenderer.labelInset - size.width) / 10 + 1))
        let h = min(1, max(0, (r.height - size.height - 4) / 6 + 1))
        return min(w, h)
    }
}
