// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The disk meter of a clean's scene (docs/DESIGN.md section 5): the volume as one squircle bar, used space in
// graphite and free space as the track. When space is freed, the used part draws back by exactly what the disk
// gained, read before and after, and the part given back stays marked in the held step of the can-go colour: the
// orange that left the pile became free space. When the gain is under 1 percent of the disk, the slice would be a
// sliver, so an inset above the bar shows that place magnified, with the slice at a readable width. Every figure is
// the engine's.

import SwiftUI

struct DiskMeter: View, Animatable {
    var capacity: Int64
    var before: Int64
    var after: Int64
    /// 0 before, 1 after.
    var progress: Double
    /// Labels under the bar ("Free before", "Free now"). Off while nothing has been freed yet.
    var showFigures = true
    /// Set by a layout that already knows the bar's width and found the slice too narrow to read.
    var forceLens = false

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    static let barHeight: CGFloat = 48     // off-scale: the meter's bar
    static let radius: CGFloat = 10        // the bar's corner, continuous; its fills sit 4 inside with 6
    static let inset: CGFloat = Space.xxs
    static let lensWidth: CGFloat = 220    // off-scale: the magnified inset
    static let lensHeight: CGFloat = 48    // off-scale
    static let lensShare: CGFloat = 0.34   // the slice's share of the inset's width
    static let labelWidth: CGFloat = 64    // off-scale: the narrowest slice that carries its figure
    /// Under this share of the disk the slice is always shown magnified.
    static let magnifyBelow = 0.01

    var gained: Int64 { max(0, after - before) }

    /// True when the slice given back is too narrow to read on a bar of `width`: under 1 percent of the disk, or
    /// narrower than its own figure. Then the inset shows it magnified.
    static func magnifies(capacity: Int64, before: Int64, after: Int64, width: CGFloat) -> Bool {
        let g = Double(max(0, after - before)), c = Double(max(1, capacity))
        guard g > 0 else { return false }
        return g / c < magnifyBelow || CGFloat(g / c) * (width - 2 * inset) < labelWidth
    }

    /// The meter's height for a layout: the bar, the figures, and the inset when there is one.
    static func height(magnified: Bool, figures: Bool = true) -> CGFloat {
        (magnified ? lensHeight + Space.l : 0) + barHeight + (figures ? Space.xs + Size.textRow - Space.xs : 0)
    }

    /// Where the used part ends after the gain, in the meter's own space: where what leaves the pile is heading.
    static func boundary(capacity: Int64, free: Int64, in rect: CGRect, magnified: Bool) -> CGPoint {
        let inner = rect.width - 2 * inset
        let used = CGFloat(Double(max(0, capacity - free)) / Double(max(1, capacity)))
        return CGPoint(x: rect.minX + inset + inner * used, y: rect.minY + (magnified ? lensHeight + Space.l : 0) + barHeight / 2)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            GeometryReader { geo in
                let w = geo.size.width
                let magnified = magnifiedHere || Self.magnifies(capacity: capacity, before: before, after: after, width: w)
                let inner = w - 2 * Self.inset
                let cap = Double(max(1, capacity))
                let p = min(1, max(0, progress))
                let freeNow = Double(before) + Double(gained) * p
                let usedNow = CGFloat((cap - freeNow) / cap) * inner
                let usedBefore = CGFloat((cap - Double(before)) / cap) * inner
                let slice = max(0, usedBefore - usedNow)
                let top: CGFloat = magnifiedHere ? Self.lensHeight + Space.l : 0
                ZStack(alignment: .topLeading) {
                    // The bar.
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: Self.radius, style: .continuous).fill(Palette.track)
                        RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                            .strokeBorder(Palette.quietEdgeBox, lineWidth: 1)
                        HStack(spacing: 0) {
                            Rectangle().fill(Palette.graphite).frame(width: max(0, usedNow))
                            Rectangle().fill(MapTones.swatch(.held)).frame(width: slice)
                                .overlay {
                                    if !magnified && slice >= Self.labelWidth {
                                        Text("+" + Format.bytes(Int64(Double(gained) * p))).font(TypeStyle.emphasis).monospacedDigit()
                                            .foregroundStyle(Tone(Category.ink, Category.ink)).lineLimit(1)
                                    }
                                }
                            Spacer(minLength: 0)
                        }
                        .frame(width: inner, height: Self.barHeight - 2 * Self.inset)
                        .clipShape(RoundedRectangle(cornerRadius: Self.radius - Self.inset, style: .continuous))
                        .padding(Self.inset)
                    }
                    .frame(height: Self.barHeight)
                    .offset(y: top)
                    if magnified {
                        lens(at: Self.inset + usedNow, barTop: top, width: w, p: p)
                    }
                }
            }
            .frame(height: (magnifiedHere ? Self.lensHeight + Space.l : 0) + Self.barHeight)
            if showFigures {
                HStack {
                    Text("Free before \(Format.bytes(before))").font(TypeStyle.amount).foregroundStyle(Palette.secondaryText)
                    Spacer()
                    HStack(spacing: Space.xxs) {
                        Text("Free now").font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                        RollingText(from: Format.bytes(before), to: Format.bytes(after), progress: progress,
                                    font: TypeStyle.emphasis.monospacedDigit(), lineHeight: Size.textRow - Space.xs)
                            .foregroundStyle(Palette.text)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Free before \(Format.bytes(before)), free now \(Format.bytes(after)), of \(Format.bytes(capacity))")
    }

    /// Whether the inset is drawn, read where the bar's width is not known yet: the meter asks for the inset's room
    /// when the gain is under 1 percent or narrower than its figure on the widest bar the stage draws.
    private var magnifiedHere: Bool { Self.magnifies(capacity: capacity, before: before, after: after, width: Size.column) || forceLens }

    /// The inset: the place on the bar where the used part ends, magnified so the slice given back reads, joined
    /// to that place by two hairlines.
    @ViewBuilder private func lens(at x: CGFloat, barTop: CGFloat, width: CGFloat, p: Double) -> some View {
        let lw = Self.lensWidth, lh = Self.lensHeight
        let lx = min(max(0, x - lw / 2), width - lw)
        let sliceW = lw * Self.lensShare * CGFloat(p)
        let mid = lw * 0.42 // the used part's end inside the inset before the gain
        ZStack(alignment: .topLeading) {
            Path { path in
                path.move(to: CGPoint(x: lx + Self.radius, y: lh))
                path.addLine(to: CGPoint(x: x, y: barTop + Self.inset))
                path.move(to: CGPoint(x: lx + lw - Self.radius, y: lh))
                path.addLine(to: CGPoint(x: x, y: barTop + Self.inset))
            }
            .stroke(Palette.checkEdge, lineWidth: 1)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: Self.radius, style: .continuous).fill(Palette.track)
                RoundedRectangle(cornerRadius: Self.radius, style: .continuous).strokeBorder(Palette.checkEdge, lineWidth: 1)
                HStack(spacing: 0) {
                    Rectangle().fill(Palette.graphite).frame(width: max(0, mid - sliceW))
                    Rectangle().fill(MapTones.swatch(.held)).frame(width: sliceW)
                        .overlay {
                            if sliceW >= Self.labelWidth {
                                Text("+" + Format.bytes(Int64(Double(gained) * p))).font(TypeStyle.emphasis).monospacedDigit()
                                    .foregroundStyle(Tone(Category.ink, Category.ink)).lineLimit(1)
                            }
                        }
                    Spacer(minLength: 0)
                }
                .frame(width: lw - 2 * Self.inset, height: lh - 2 * Self.inset)
                .clipShape(RoundedRectangle(cornerRadius: Self.radius - Self.inset, style: .continuous))
                .padding(Self.inset)
            }
            .frame(width: lw, height: lh)
            .background(Palette.windowGround, in: RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
            .offset(x: lx)
        }
    }
}
