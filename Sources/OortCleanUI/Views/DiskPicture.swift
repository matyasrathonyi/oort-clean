// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The disk as the picture of a clean's result (docs/DESIGN.md sections 5 and 8, round 4). One row of blocks in true
// proportion, with the Map's gap and continuous corners, read left to right: what is on the disk (the Overview's
// category colours), what is still held (the Settings switch), what the clean just gave back (can-go orange), and the
// free space that was already there (open ground). Nothing is ever drawn over the blocks.
//
// The block given back has its true width, with a floor of a few points so it always shows. When it is too narrow for
// its own figure, the figure stands in a callout in a lane above the row, with a short stem down to the block. The lane
// is there only when a callout shows. Every figure is the engine's; the band widths are the Map's own reading, scaled
// to the used part the volume reports.

import AppKit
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

extension DiskBand {
    /// The bands under the meter of a clean on the Overview: the Map's categories, less what a removal of the
    /// person's own files took out of "Your files", so the band says what the Map above it says.
    @MainActor static func meter(_ app: AppModel, _ parts: CleanParts) -> [DiskBand] {
        var bands = from(app.map.tree)
        guard parts.flow is FilesModel, case .freed(let o) = parts.step,
              let i = bands.firstIndex(where: { $0.kind == .yourFiles }) else { return bands }
        bands[i].bytes = max(0, bands[i].bytes - o.removed.reduce(0) { $0 + $1.upTo })
        return bands
    }
}

struct DiskPicture: View, Animatable {
    var capacity: Int64
    /// The free space before the clean gave anything back.
    var before: Int64
    /// What leaves the used part: the items while they are freed; once freed, what the disk gained.
    var given: Int64
    var bands: [DiskBand]
    /// 0: the given part is still used (or held). 1: it is free space, marked as given back.
    var progress: Double
    /// Free space after, as the engine read it. Nil while freeing.
    var after: Int64? = nil
    /// False while the held block of a scene stands in the held part itself.
    var drawHeld = true
    /// True when what is given back was held first (the Settings switch): it stands as its own "Held" block until it
    /// is freed. False: it is part of the used bands until it is freed.
    var fromHeld = false

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    static let gap: CGFloat = 3                // the Map's gap between two blocks
    static let radius: CGFloat = 10            // the Map's top-level corner
    static let floorWidth: CGFloat = 4         // the narrowest block given back, so it always shows
    static let figureSize: CGFloat = 26        // off-scale: a block's figure, as on the pile's large blocks
    static let pillHeight: CGFloat = 24        // off-scale: the callout
    static let pillPadding: CGFloat = 10       // off-scale: the callout's sides
    static let stem: CGFloat = Space.xs        // from the callout down to the block
    static let lane: CGFloat = pillHeight + stem
    static let settle: CGFloat = Space.xs      // the callout settles this far as it fades in
    static let caption: CGFloat = Size.textRow
    /// Under another tab's picture (the Map, the app's tile): a band of the stage, not the whole frame.
    static let compactHeight: CGFloat = 136 // off-scale
    static let leastHeight: CGFloat = 88 // off-scale: the picture in a short window

    /// What a block of the row stands for.
    enum Role: Equatable {
        case band(MapKind)
        /// The used space when the Map has not read the disk: one plain block, "Used", in the grey of what is not read. It
        /// names no category it does not know (2026-12-08: it was the hatched kind, "Needs access", with access on).
        case used
        case held
        case given
        case free
    }

    /// Where everything of the picture sits for a frame of `size`.
    struct Geometry: Equatable {
        struct Block: Equatable {
            var role: Role
            /// The block as drawn: its share of the row less the gap after it.
            var rect: CGRect
            var bytes: Int64
        }
        /// The lane and the row, above the caption.
        var picture: CGRect
        /// The row of blocks.
        var row: CGRect
        var blocks: [Block]
        /// The held block now (zero wide when nothing is held).
        var held: CGRect
        /// The block given back now, and at the end of the roll.
        var given: CGRect
        var givenFinal: CGRect
        /// Where a clean's blocks arrive: the held block when the clean held them, else the place of the block given back.
        var landing: CGRect
        var callout: Callout?
    }

    /// The gain's figure above the row, when the block given back is too narrow for it.
    struct Callout: Equatable {
        /// The pill at rest.
        var pill: CGRect
        /// The stem's x, on the block given back, and its ends.
        var stemX: CGFloat
        var stemTop: CGFloat
        var stemBottom: CGFloat
    }

    static func givenText(_ b: Int64) -> String { "+" + Format.bytes(b) }

    /// The width of a figure in Funnel Display (or the bold system font when it is not registered).
    static func displayWidth(_ s: String, size: CGFloat) -> CGFloat {
        measured("d\(size)|" + s) {
            let font: NSFont = Fonts.displayCTFont(size: size).map { $0 as NSFont } ?? .systemFont(ofSize: size, weight: .bold)
            return ceil((s as NSString).size(withAttributes: [.font: font]).width)
        }
    }

    static func textWidth(_ s: String, weight: NSFont.Weight = .medium) -> CGFloat {
        measured("t\(weight.rawValue)|" + s) {
            ceil((s as NSString).size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: TypeStyle.bodySize, weight: weight)]).width)
        }
    }

    /// Widths of the few strings the picture measures, kept so a frame of the roll measures nothing. NSCache is safe
    /// from any thread.
    private static let widths = NSCache<NSString, NSNumber>()
    private static func measured(_ key: String, _ measure: () -> CGFloat) -> CGFloat {
        if let w = widths.object(forKey: key as NSString) { return CGFloat(w.doubleValue) }
        let w = measure()
        widths.setObject(NSNumber(value: Double(w)), forKey: key as NSString)
        return w
    }

    /// The narrowest block given back that carries its own figure inside.
    static func labelWidth(_ given: Int64) -> CGFloat {
        displayWidth(givenText(given), size: figureSize) + 2 * Space.s
    }

    /// The narrowest block given back that carries its figure in the body size, for a short row.
    static func smallLabelWidth(_ given: Int64) -> CGFloat {
        textWidth(givenText(given), weight: .semibold) + 2 * Space.xs
    }

    /// The callout's pill for a figure.
    static func pillWidth(_ given: Int64) -> CGFloat {
        textWidth(givenText(given), weight: .semibold) + 2 * pillPadding
    }

    /// Whether the block given back, at its final size, carries its own figure; otherwise a callout does.
    static func figureFits(width: CGFloat, height: CGFloat, given: Int64) -> Bool {
        if height >= LabelTier.bigHeight && width >= labelWidth(given) { return true }
        return height >= LabelTier.figureHeight && width >= smallLabelWidth(given)
    }

    static func geometry(size: CGSize, capacity: Int64, before: Int64, given: Int64, bands: [DiskBand], progress: Double,
                         fromHeld: Bool = false) -> Geometry {
        let picture = CGRect(x: 0, y: 0, width: size.width, height: max(0, size.height - caption - Space.xs))
        let cap = Double(max(1, capacity))
        let before = max(0, min(before, capacity))
        let given = max(0, min(given, capacity - before))
        let p = CGFloat(min(1, max(0, progress)))
        let width = picture.width
        let k = Double(width) / cap
        // The block given back at its end: its true width, never under the floor (and its gap).
        let givenW: CGFloat = given > 0 ? max(CGFloat(Double(given) * k), floorWidth + gap) : 0
        let freeW = CGFloat(Double(before) * k)
        // The lane is decided by the end of the roll, so the row does not jump while it rolls.
        let fits = given == 0 || figureFits(width: givenW - gap, height: picture.height, given: given)
        let lane: CGFloat = fits ? 0 : lane
        let row = CGRect(x: 0, y: lane, width: width, height: max(0, picture.height - lane))
        let heldW = fromHeld ? givenW * (1 - p) : 0
        let givenNowW = givenW * p
        // The used part gives up what opens, so the row is always the whole disk.
        let usedW = max(0, width - freeW - heldW - givenNowW)
        let stay = max(0, capacity - before - given)
        let sum = Double(max(1, bands.reduce(0) { $0 + $1.bytes }))
        // A band's figure is the Map's own reading, so it stays still while the row rolls.
        var parts: [(Role, CGFloat, Int64)] = bands.isEmpty ? [(.used, usedW, stay)]
            : bands.map { b in (.band(b.kind), CGFloat(Double(b.bytes) / sum) * usedW, b.bytes) }
        parts.append((.held, heldW, fromHeld ? given : 0))
        parts.append((.given, givenNowW, given))
        parts.append((.free, freeW, before))
        // Every block but the last one shown keeps a gap after it.
        let last = parts.lastIndex { $0.1 >= 1 } ?? parts.count - 1
        var x = row.minX
        var blocks: [Geometry.Block] = []
        var heldRect = CGRect(x: x, y: row.minY, width: 0, height: row.height)
        var givenRect = heldRect
        for (i, part) in parts.enumerated() {
            let w = i == last ? part.1 : max(0, part.1 - gap)
            let r = CGRect(x: x, y: row.minY, width: w, height: row.height)
            if part.0 == .held { heldRect = r }
            if part.0 == .given { givenRect = r }
            blocks.append(.init(role: part.0, rect: r, bytes: part.2))
            x += part.1
        }
        // The block given back ends where the free space starts; it opens leftward out of the used part.
        let freeX = width - freeW
        let givenFinal = CGRect(x: freeX - givenW, y: row.minY, width: given > 0 ? (freeW >= 1 ? givenW - gap : givenW) : 0,
                                height: row.height)
        let landing = fromHeld ? CGRect(x: freeX - givenW, y: row.minY, width: max(0, givenW - gap), height: row.height) : givenFinal
        var callout: Callout?
        if !fits {
            let pw = pillWidth(given)
            let stemX = givenRect.width > 0 ? givenRect.midX : givenFinal.midX
            let px = min(max(row.minX, stemX - pw / 2), row.maxX - pw)
            callout = Callout(pill: CGRect(x: px, y: 0, width: pw, height: pillHeight), stemX: stemX,
                              stemTop: pillHeight, stemBottom: row.minY)
        }
        return Geometry(picture: picture, row: row, blocks: blocks, held: heldRect, given: givenRect, givenFinal: givenFinal,
                        landing: landing, callout: callout)
    }

    var body: some View {
        GeometryReader { geo in
            let g = Self.geometry(size: geo.size, capacity: capacity, before: before, given: given, bands: bands,
                                  progress: progress, fromHeld: fromHeld)
            let shown = g.blocks.filter { $0.rect.width >= 0.5 && ($0.role != .held || drawHeld) }
            ZStack(alignment: .topLeading) {
                // Every fill in one drawing, the labels as views over their blocks: a frame of the roll builds few views.
                Canvas { ctx, _ in
                    for b in shown { fill(b, in: &ctx) }
                    if let c = g.callout { calloutFill(c, in: &ctx) }
                }
                .frame(width: geo.size.width, height: g.picture.height)
                ForEach(Array(shown.enumerated()), id: \.offset) { _, b in
                    label(b).frame(width: b.rect.width, height: b.rect.height, alignment: .bottomLeading)
                        .offset(x: b.rect.minX, y: b.rect.minY)
                }
                if let c = g.callout, calloutIn > 0 { calloutFigure(c) }
                captionRow
                    .frame(width: geo.size.width)
                    .offset(y: g.picture.maxY + Space.xs)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibility)
    }

    private var accessibility: String {
        let freeNow = after ?? before
        var s = "Free before \(Format.bytes(before)), free now \(Format.bytes(freeNow)), of \(Format.bytes(capacity))"
        if after != nil && given > 0 { s += ", \(Format.bytes(given)) given back" }
        return s
    }

    // MARK: the blocks

    private var p: Double { min(1, max(0, progress)) }

    /// The figure given back so far, rolled with the headline: the same progress, the same digits.
    @ViewBuilder private func rolling(font: Font, lineHeight: CGFloat) -> some View {
        let to = Self.givenText(given)
        if p >= 1 {
            Text(to).font(font).lineLimit(1).frame(height: lineHeight)
        } else {
            RollingText(from: to.map { $0.isNumber ? "0" : $0 }.map(String.init).joined(), to: to, progress: p,
                        font: font, lineHeight: lineHeight)
        }
    }

    @Environment(\.colorScheme) private var scheme

    private func fill(_ b: Geometry.Block, in ctx: inout GraphicsContext) {
        let r = b.rect
        // A corner never exceeds a third of the shorter side, as on the Map, so a thin block stays a block.
        let radius = min(Self.radius, min(r.width, r.height) / 3)
        let path = Path(roundedRect: r, cornerRadius: radius, style: .continuous)
        switch b.role {
        case .free:
            ctx.fill(path, with: .color(Palette.box.color(scheme)))
            ctx.stroke(Path(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerRadius: max(0, radius - 0.5), style: .continuous),
                       with: .color(Palette.quietEdgeWindow.color(scheme)), lineWidth: 1)
        case .band(let k): ctx.fill(path, with: .color(MapTones.swatch(k).color(scheme)))
        case .used: ctx.fill(path, with: .color(MapTones.swatch(.notVisible).color(scheme)))
        case .held: ctx.fill(path, with: .color(MapTones.swatch(.held).color(scheme)))
        case .given: ctx.fill(path, with: .color(MapTones.swatch(.canGo).color(scheme)))
        }
    }

    /// How much a label needs: a name over a large figure, a name over a figure in the body size, or the name alone.
    enum LabelTier {
        static let bigHeight: CGFloat = 96
        static let smallHeight: CGFloat = 48
        static let figureHeight: CGFloat = 32
        static let nameHeight: CGFloat = 28
        /// One line of a label turned upright in a narrow block.
        static let turnedLine: CGFloat = 16
    }

    private func name(_ role: Role) -> String {
        switch role {
        // The Map's own names ("Needs Full Disk Access", "macOS and system"); the legend's short forms are the
        // legend's alone.
        case .band(let k): kindText(k)
        case .used: "Used"
        case .held: "Held"
        case .given: "Freed"
        case .free: after == nil ? "Free" : "Already free"
        }
    }

    private func ink(_ role: Role) -> Tone {
        switch role {
        case .free: return Palette.text
        case .band(let k): return Self.ink(k)
        case .used: return Self.ink(.notVisible)
        case .held: return Self.ink(.held)
        case .given: return Self.ink(.canGo)
        }
    }

    static func ink(_ k: MapKind) -> Tone {
        Tone(Category.label(on: Category.fill(k, step: 0, dark: false)), Category.label(on: Category.fill(k, step: 0, dark: true)))
    }

    /// A block's label at its lower left: as much as fits, never cut. While a block resizes, a label fades in or out
    /// over the last points instead of switching.
    @ViewBuilder private func label(_ b: Geometry.Block) -> some View {
        let r = b.rect
        let title = name(b.role)
        let figure = Format.bytes(b.bytes)
        let nameW = Self.textWidth(title)
        // The parts of the disk that stay carry one label size, whatever their width; only what was given back is loud.
        let stays: Bool = { switch b.role { case .band, .used: return true; default: return false } }()
        if b.role == .given {
            givenLabel(r, title: title, nameW: nameW)
        } else if !stays, r.height >= LabelTier.bigHeight, r.width >= max(nameW, Self.displayWidth(figure, size: Self.figureSize)) + 2 * Space.s {
            let need = max(nameW, Self.displayWidth(figure, size: Self.figureSize)) + 2 * Space.s
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(title).font(TypeStyle.medium).lineLimit(1)
                figureText(b, figure, font: Fonts.display(size: Self.figureSize).monospacedDigit(), lineHeight: Self.figureSize + 4)
            }
            .foregroundStyle(ink(b.role))
            .padding(Space.s)
            .opacity(fade(r.width, need))
        } else if r.height >= LabelTier.smallHeight, r.width >= max(nameW, Self.textWidth(figure, weight: .semibold)) + 2 * Space.xs {
            let need = max(nameW, Self.textWidth(figure, weight: .semibold)) + 2 * Space.xs
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(TypeStyle.medium).lineLimit(1)
                figureText(b, figure, font: TypeStyle.emphasis.monospacedDigit(), lineHeight: 16)
            }
            .foregroundStyle(ink(b.role))
            .padding(Space.xs)
            .opacity(fade(r.width, need))
        } else if r.height >= LabelTier.nameHeight, r.width >= nameW + 2 * Space.xs {
            Text(title).font(TypeStyle.medium).lineLimit(1)
                .foregroundStyle(ink(b.role))
                .padding(Space.xs)
                .opacity(fade(r.width, nameW + 2 * Space.xs))
        } else if b.role != .free {
            // A tall, narrow block (a small part of a large disk): its name, and its figure where there is room, turned
            // to read upward along its left edge, so every coloured block of the result is named.
            let figureW = Self.textWidth(figure, weight: .semibold)
            let both = r.width >= 2 * LabelTier.turnedLine + 2 * Space.xxs
                && r.height >= max(nameW, figureW) + 2 * Space.s
            if both || (r.width >= LabelTier.turnedLine + 2 * Space.xxs && r.height >= nameW + 2 * Space.s) {
                let long = both ? max(nameW, figureW) : nameW
                let thick = (both ? 2 : 1) * LabelTier.turnedLine
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(TypeStyle.medium).lineLimit(1).frame(height: LabelTier.turnedLine)
                    if both { figureText(b, figure, font: TypeStyle.emphasis.monospacedDigit(), lineHeight: LabelTier.turnedLine) }
                }
                .fixedSize()
                .frame(width: long, height: thick, alignment: .leading)
                .rotationEffect(.degrees(-90))
                .frame(width: thick, height: long)
                .foregroundStyle(ink(b.role))
                .padding(.horizontal, Space.xxs)
                .padding(.vertical, Space.s)
                .accessibilityHidden(true)
            }
        }
    }

    /// The block given back carries its figure first; its name only where there is room for both. When the figure does
    /// not fit, the callout carries it (`figureFits`).
    @ViewBuilder private func givenLabel(_ r: CGRect, title: String, nameW: CGFloat) -> some View {
        if r.height >= LabelTier.bigHeight && r.width >= Self.labelWidth(given) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                if r.width >= nameW + 2 * Space.s { Text(title).font(TypeStyle.medium).lineLimit(1) }
                rolling(font: Fonts.display(size: Self.figureSize).monospacedDigit(), lineHeight: Self.figureSize + 4)
            }
            .foregroundStyle(Self.ink(.canGo))
            .padding(Space.s)
            .opacity(fade(r.width, Self.labelWidth(given)))
        } else if r.height >= LabelTier.figureHeight && r.width >= Self.smallLabelWidth(given) {
            VStack(alignment: .leading, spacing: 0) {
                if r.height >= LabelTier.smallHeight && r.width >= nameW + 2 * Space.xs {
                    Text(title).font(TypeStyle.medium).lineLimit(1)
                }
                rolling(font: TypeStyle.emphasis.monospacedDigit(), lineHeight: 16)
            }
            .foregroundStyle(Self.ink(.canGo))
            .padding(Space.xs)
            .opacity(fade(r.width, Self.smallLabelWidth(given)))
        }
    }

    @ViewBuilder private func figureText(_ b: Geometry.Block, _ figure: String, font: Font, lineHeight: CGFloat) -> some View {
        Text(figure).font(font).lineLimit(1).frame(height: lineHeight)
    }

    /// Full when the label fits with its padding; over the last few points of a resize it fades instead of switching.
    /// The label is only placed when the block is at least `need - Self.fadeSpan` wide, so it never leaves the block.
    private func fade(_ width: CGFloat, _ need: CGFloat) -> Double {
        Double(min(1, max(0, (width - need + Self.fadeSpan) / Self.fadeSpan)))
    }
    static let fadeSpan: CGFloat = Space.xxs

    /// How far the callout has come in: it fades in and settles over the last part of the roll.
    private var calloutIn: Double {
        let t = min(1, max(0, (p - 0.55) / 0.45))
        return 1 - pow(1 - t, 3)
    }

    /// The callout's pill and its stem down to the block given back.
    private func calloutFill(_ c: Callout, in ctx: inout GraphicsContext) {
        let e = calloutIn
        guard e > 0 else { return }
        var ctx = ctx
        ctx.opacity = e
        ctx.translateBy(x: 0, y: -Self.settle * CGFloat(1 - e))
        let orange = Color(MapTones.swatch(.canGo).color(scheme))
        ctx.fill(Path(CGRect(x: c.stemX - 1, y: c.stemTop, width: 2, height: max(0, c.stemBottom - c.stemTop))), with: .color(orange))
        // A pill: the one allowed exception to continuous corners (AGENTS.md, Design).
        ctx.fill(Capsule().path(in: c.pill), with: .color(orange))
    }

    /// The callout's figure, rolled with the headline.
    private func calloutFigure(_ c: Callout) -> some View {
        let e = calloutIn
        return rolling(font: TypeStyle.emphasis.monospacedDigit(), lineHeight: c.pill.height)
            .foregroundStyle(Self.ink(.canGo))
            .frame(width: c.pill.width, height: c.pill.height)
            .offset(x: c.pill.minX, y: c.pill.minY - Self.settle * CGFloat(1 - e))
            .opacity(e)
            .allowsHitTesting(false)
    }

    private var captionRow: some View {
        HStack {
            Text("Free before \(Format.bytes(before))").font(TypeStyle.amount).foregroundStyle(Palette.secondaryText)
            Spacer()
            // "Of" gives way to "Free now" when the result comes (`Swap`).
            if let after {
                HStack(spacing: Space.xxs) {
                    Text("Free now").font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                    RollingText(from: Format.bytes(before), to: Format.bytes(after), progress: progress,
                                font: TypeStyle.emphasis.monospacedDigit(), lineHeight: Self.caption - Space.xs)
                        .foregroundStyle(Palette.text)
                }
                .transition(.swap)
            } else {
                Text("Of \(Format.bytes(capacity))").font(TypeStyle.amount).foregroundStyle(Palette.secondaryText)
                    .transition(.swap)
            }
        }
        .frame(height: Self.caption - Space.xs)
    }
}
