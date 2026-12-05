// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The disk as the picture of a clean's last steps (docs/DESIGN.md sections 5 and 8). It fills the stage's frame like
// the Map and the pile. Left to right: the used part, as the Overview's category colours in true proportion; the
// held part, in the held step of the can-go colour; then the free part as open ground. When the space is freed, the
// held part turns into the slice given back, in the can-go orange, with its "+N" figure. The slice opens out of the
// used part while the figures roll.
//
// When the slice would be narrower than its own figure, a lens grows out of it: one filled shape, the slice widening
// into a squircle that shows that place of the disk magnified. A readable slice never gets a lens. Every figure is
// the engine's; the band widths are the Map's own reading, scaled to the used part the volume reports.

import SwiftUI

/// One band of the used part: a category of the Map and the bytes the Map holds of it.
struct DiskBand: Equatable {
    var kind: MapKind
    var bytes: Int64

    /// The bands of the Overview's Map, in the legend's order. What can go and what is held are not bands: a clean
    /// draws those itself.
    static func from(_ tree: MapNode?) -> [DiskBand] {
        guard let tree else { return [] }
        // Counted below the root: the root block ("Whole disk") carries the system kind itself.
        return [MapKind.yourFiles, .apps, .developer, .system, .notVisible].compactMap { k in
            let b = tree.children.reduce(0) { $0 + $1.bytes(of: k) }
            return b > 0 ? DiskBand(kind: k, bytes: b) : nil
        }
    }
}

struct DiskPicture: View, Animatable {
    var capacity: Int64
    /// The free space before the held items were freed.
    var before: Int64
    /// What leaves the used part: the held items while they are freed; once freed, what the disk gained.
    var given: Int64
    var bands: [DiskBand]
    /// 0: the given part is still held, inside the used part. 1: it is free space, marked as given back.
    var progress: Double
    /// Free space after, as the engine read it. Nil while freeing.
    var after: Int64? = nil
    /// False while the held block of a scene stands in the held part itself.
    var drawHeld = true

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    static let inset: CGFloat = 6              // the picture's ground around its columns
    static let gap: CGFloat = 2                // between two columns
    static let figureSize: CGFloat = 26        // off-scale: a band's figure, as on the pile's large blocks
    static let sliceFigureSize: CGFloat = 30   // off-scale: the slice's "+N"
    static let lensFigureSize: CGFloat = 24    // off-scale: the "+N" inside the lens
    static let lensRing: CGFloat = 4           // the lens's ring and its neck, in the slice's colour
    static let caption: CGFloat = Size.textRow
    /// Under another tab's picture (the Map, the app's tile): a band of the stage, not the whole frame.
    static let compactHeight: CGFloat = 136 // off-scale
    static let leastHeight: CGFloat = 88 // off-scale: the meter in a short window

    /// Where everything of the picture sits for a frame of `size`.
    struct Geometry: Equatable {
        struct Column: Equatable {
            var kind: MapKind
            var rect: CGRect
            var bytes: Int64
        }
        var picture: CGRect
        var inner: CGRect
        var columns: [Column]
        var held: CGRect
        var slice: CGRect
        /// The slice at its final width: what decides the lens.
        var sliceFinal: CGRect
        var lens: Lens?
    }

    struct Lens: Equatable {
        var rect: CGRect
        /// Above the slice when the picture is tall, beside it when it is short.
        var above: Bool
        /// The column left of the held part, shown magnified in the lens.
        var neighbour: MapKind
    }

    /// The narrowest slice that carries its own figure.
    static func labelWidth(_ given: Int64, size: CGFloat = sliceFigureSize) -> CGFloat {
        let s = "+" + Format.bytes(given) as NSString
        let w = s.size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: .bold)]).width
        return ceil(w) + 2 * Space.s
    }

    static func geometry(size: CGSize, capacity: Int64, before: Int64, given: Int64, bands: [DiskBand], progress: Double) -> Geometry {
        let picture = CGRect(x: 0, y: 0, width: size.width, height: max(0, size.height - caption - Space.xs))
        let inner = picture.insetBy(dx: inset, dy: inset)
        let cap = Double(max(1, capacity))
        let k = Double(max(0, inner.width)) / cap
        let p = min(1, max(0, progress))
        let given = max(0, min(given, capacity - before))
        let stay = Double(max(0, capacity - before - given))
        let bands = bands.isEmpty ? [DiskBand(kind: .notVisible, bytes: Int64(stay))] : bands
        let sum = Double(max(1, bands.reduce(0) { $0 + $1.bytes }))
        var x = inner.minX
        var columns: [Geometry.Column] = []
        for b in bands {
            let w = CGFloat(stay * Double(b.bytes) / sum * k)
            columns.append(.init(kind: b.kind, rect: CGRect(x: x, y: inner.minY, width: w, height: inner.height), bytes: b.bytes))
            x += w
        }
        let gw = CGFloat(Double(given) * k)
        let held = CGRect(x: x, y: inner.minY, width: gw * CGFloat(1 - p), height: inner.height)
        let slice = CGRect(x: held.maxX, y: inner.minY, width: gw * CGFloat(p), height: inner.height)
        let sliceFinal = CGRect(x: x, y: inner.minY, width: gw, height: inner.height)
        var lens: Lens?
        if given > 0 && gw < labelWidth(given) {
            let neighbour = columns.last { $0.rect.width >= 1 }?.kind ?? .notVisible
            // Above the slice when there is room for the lens and its neck, so the band labels at the foot stay clear.
            let above = inner.height >= 150
            if above {
                let w = min(340, max(220, inner.width * 0.42)), h = min(150, max(72, inner.height * 0.4))
                let lx = min(max(inner.minX + Space.s, sliceFinal.midX - w / 2), inner.maxX - Space.s - w)
                lens = Lens(rect: CGRect(x: lx, y: inner.minY + Space.l, width: w, height: h).integral, above: true, neighbour: neighbour)
            } else {
                let h = max(40, inner.height - 2 * Space.s), w = min(300, max(180, inner.width * 0.4))
                let right = inner.maxX - sliceFinal.maxX >= w + Space.xxl
                let lx = right ? sliceFinal.maxX + Space.xl : max(inner.minX + Space.s, sliceFinal.minX - Space.xl - w)
                lens = Lens(rect: CGRect(x: lx, y: inner.minY + Space.s, width: w, height: h).integral, above: false, neighbour: neighbour)
            }
        }
        return Geometry(picture: picture, inner: inner, columns: columns, held: held, slice: slice, sliceFinal: sliceFinal, lens: lens)
    }

    var body: some View {
        GeometryReader { geo in
            let g = Self.geometry(size: geo.size, capacity: capacity, before: before, given: given, bands: bands, progress: progress)
            ZStack(alignment: .topLeading) {
                ground(g)
                columns(g)
                if let l = g.lens { lens(l, g) }
                captionRow(g)
                    .frame(width: geo.size.width)
                    .offset(y: g.picture.maxY + Space.xs)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibility)
    }

    private var accessibility: String {
        let freeNow = after ?? before
        return "Free before \(Format.bytes(before)), free now \(Format.bytes(freeNow)), of \(Format.bytes(capacity))"
    }

    // MARK: the parts

    private func ground(_ g: Geometry) -> some View {
        RoundedRectangle(cornerRadius: Radius.box, style: .continuous).fill(Palette.box)
            .frame(width: g.picture.width, height: g.picture.height)
    }

    private func columns(_ g: Geometry) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(g.columns.enumerated()), id: \.offset) { _, c in
                column(c.rect, fill: MapTones.swatch(c.kind)) {
                    // A label the lens would cover is left out rather than cut.
                    if !(g.lens.map { Self.labelArea(c.rect).intersects($0.rect.insetBy(dx: -Self.inset, dy: -Self.inset)) } ?? false) {
                        bandLabel(c)
                    }
                }
            }
            if drawHeld { column(g.held, fill: MapTones.swatch(.held)) { EmptyView() } }
            column(g.slice, fill: MapTones.swatch(.canGo)) {
                if g.lens == nil && g.slice.width >= Self.labelWidth(given) {
                    sliceFigure.frame(width: g.slice.width, height: g.slice.height)
                }
            }
        }
        .frame(width: g.picture.width, height: g.picture.height, alignment: .topLeading)
        .clipShape(Squircle(rect: g.inner, radius: Radius.box - Self.inset))
    }

    /// One column, inside the picture's clip: flush on the outer edges, a hair of ground between two.
    private func column<L: View>(_ r: CGRect, fill: Tone, @ViewBuilder label: () -> L) -> some View {
        let w = r.width > 3 * Self.gap ? r.width - Self.gap : r.width
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(fill)
            label()
        }
        .frame(width: max(0, w), height: r.height, alignment: .topLeading)
        .offset(x: r.minX, y: r.minY)
    }

    /// Where a band's label sits: its lower left corner.
    static func labelArea(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: r.maxY - 64, width: min(r.width, 180), height: 64)
    }

    @ViewBuilder private func bandLabel(_ c: Geometry.Column) -> some View {
        let fill = Category.fill(c.kind, step: 0, dark: false), fillDark = Category.fill(c.kind, step: 0, dark: true)
        let ink = Tone(Category.label(on: fill), Category.label(on: fillDark))
        if c.rect.width >= 120 && c.rect.height >= 96 {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Spacer(minLength: 0)
                Text(legendText(c.kind)).font(TypeStyle.medium).lineLimit(1)
                Text(Format.bytes(c.bytes)).font(Fonts.display(size: Self.figureSize).monospacedDigit()).lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(ink)
            .padding(Space.s)
            .frame(width: max(0, c.rect.width - Self.gap), height: c.rect.height, alignment: .bottomLeading)
        } else if c.rect.width >= 72 && c.rect.height >= 40 {
            Text(legendText(c.kind)).font(TypeStyle.medium).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(ink)
                .padding(Space.xs)
                .frame(width: max(0, c.rect.width - Self.gap), height: c.rect.height, alignment: .bottomLeading)
        }
    }

    private var givenNow: Int64 { Int64(Double(given) * min(1, max(0, progress))) }

    private var sliceFigure: some View {
        Text("+" + Format.bytes(givenNow)).font(Fonts.display(size: Self.sliceFigureSize).monospacedDigit())
            .foregroundStyle(Tone(Category.label(on: Category.canGo.0), Category.label(on: Category.canGo.1)))
            .lineLimit(1)
    }

    private func captionRow(_ g: Geometry) -> some View {
        HStack {
            Text("Free before \(Format.bytes(before))").font(TypeStyle.amount).foregroundStyle(Palette.secondaryText)
            Spacer()
            if let after {
                HStack(spacing: Space.xxs) {
                    Text("Free now").font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                    RollingText(from: Format.bytes(before), to: Format.bytes(after), progress: progress,
                                font: TypeStyle.emphasis.monospacedDigit(), lineHeight: Self.caption - Space.xs)
                        .foregroundStyle(Palette.text)
                }
            } else {
                Text("Of \(Format.bytes(capacity))").font(TypeStyle.amount).foregroundStyle(Palette.secondaryText)
            }
        }
        .frame(height: Self.caption - Space.xs)
    }

    // MARK: the lens

    /// The lens and its neck as one filled shape, in the slice's colour, with the magnified place inside.
    @ViewBuilder private func lens(_ l: Lens, _ g: Geometry) -> some View {
        let p = min(1, max(0, progress))
        // It grows out of the slice as the slice opens.
        let grow = min(1, p / 0.45)
        let eased = 1 - pow(1 - grow, 3)
        let s = g.sliceFinal
        let anchor = l.above ? CGPoint(x: s.midX, y: l.rect.maxY + Space.xl) : CGPoint(x: s.midX, y: l.rect.midY)
        let shape = LensShape(lens: l.rect, slice: s, above: l.above, radius: Radius.box)
        ZStack(alignment: .topLeading) {
            // A plate of the window's ground first, so the shape stands clear of the bands under it.
            shape.stroke(Palette.windowGround, style: StrokeStyle(lineWidth: 2 * Self.inset, lineJoin: .miter))
            shape.fill(MapTones.swatch(.canGo))
            lensInside(l, p: p)
                .frame(width: l.rect.width - 2 * Self.lensRing, height: l.rect.height - 2 * Self.lensRing)
                .clipShape(RoundedRectangle(cornerRadius: Radius.box - Self.lensRing, style: .continuous))
                .offset(x: l.rect.minX + Self.lensRing, y: l.rect.minY + Self.lensRing)
        }
        .scaleEffect(0.55 + 0.45 * eased, anchor: UnitPoint(x: anchor.x / max(1, g.picture.width), y: anchor.y / max(1, g.picture.height)))
        .opacity(min(1, p / 0.2))
        .allowsHitTesting(false)
    }

    /// The place where the used part ends, magnified: the band before it, what is still held, the slice and free
    /// ground. The slice is a third of the lens once open, so its figure reads.
    private func lensInside(_ l: Lens, p: Double) -> some View {
        GeometryReader { geo in
            let w = geo.size.width
            let lead = (w * 0.16).rounded()
            let share = w * 0.68
            HStack(spacing: Self.gap) {
                Rectangle().fill(MapTones.swatch(l.neighbour)).frame(width: lead)
                if p < 1 { Rectangle().fill(MapTones.swatch(.held)).frame(width: max(0, share * CGFloat(1 - p) - Self.gap)) }
                ZStack {
                    Rectangle().fill(MapTones.swatch(.canGo))
                    if share * CGFloat(p) >= Self.labelWidth(given, size: Self.lensFigureSize) - Space.s {
                        Text("+" + Format.bytes(givenNow)).font(Fonts.display(size: Self.lensFigureSize).monospacedDigit())
                            .foregroundStyle(Tone(Category.label(on: Category.canGo.0), Category.label(on: Category.canGo.1)))
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                .frame(width: share * CGFloat(p))
                Rectangle().fill(Palette.box)
            }
        }
    }
}

/// The lens's squircle and its neck, one shape. The neck starts on the slice, a little away from the lens, at the
/// slice's width (at least a few points), and widens into the lens's near edge. The squircle keeps continuous corners.
struct LensShape: Shape {
    var lens: CGRect
    var slice: CGRect
    var above: Bool
    var radius: CGFloat

    func path(in _: CGRect) -> Path {
        var p = Path()
        p.addPath(Path(roundedRect: lens, cornerSize: CGSize(width: radius, height: radius), style: .continuous))
        let half = max(3, slice.width / 2)
        if above {
            let y0 = lens.maxY + Space.xl, mid = slice.midX
            let top0 = max(lens.minX + radius, min(mid - lens.width * 0.16, lens.maxX - radius - lens.width * 0.32))
            let top1 = top0 + lens.width * 0.32
            p.move(to: CGPoint(x: mid - half, y: y0))
            p.addLine(to: CGPoint(x: top0, y: lens.maxY - 1))
            p.addLine(to: CGPoint(x: top1, y: lens.maxY - 1))
            p.addLine(to: CGPoint(x: mid + half, y: y0))
            p.closeSubpath()
        } else {
            let right = lens.minX > slice.maxX
            let x0 = right ? slice.maxX - 1 : slice.minX + 1
            let edge = right ? lens.minX + 1 : lens.maxX - 1
            let y = lens.midY, h0 = max(6, lens.height * 0.18), h1 = lens.height * 0.34
            p.move(to: CGPoint(x: x0, y: y - h0))
            p.addLine(to: CGPoint(x: edge, y: y - h1))
            p.addLine(to: CGPoint(x: edge, y: y + h1))
            p.addLine(to: CGPoint(x: x0, y: y + h0))
            p.closeSubpath()
        }
        return p
    }
}

/// A continuous squircle at a given rect of the space it is drawn in.
struct Squircle: Shape {
    var rect: CGRect
    var radius: CGFloat
    func path(in _: CGRect) -> Path {
        Path(roundedRect: rect, cornerSize: CGSize(width: radius, height: radius), style: .continuous)
    }
}
