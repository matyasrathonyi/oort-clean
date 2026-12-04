// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Junk's picture, "the pile" (docs/DESIGN.md section 8): one block per rule that found something, sized by what it
// frees and packed like a small Map. What is ticked is the can-go orange; what was found and is not ticked is a pale
// step of it. Rules too small to carry a label gather into one "Smaller things" block. The pile is also the stage of
// a clean: the ticked blocks fold into one held block, the held block flows into the disk meter, and the meter's
// free part grows by what the disk gained.

import OortCleanCore
import SwiftUI

// MARK: layout

enum PileLayout {
    /// A squarified treemap of `sizes` (largest first) in `rect`, with `gap` between blocks. Same order as `sizes`.
    static func squarify(_ sizes: [Double], in rect: CGRect, gap: CGFloat) -> [CGRect] {
        let total = sizes.reduce(0, +)
        guard total > 0, rect.width > 0, rect.height > 0 else { return sizes.map { _ in .zero } }
        let scale = Double(rect.width * rect.height) / total
        let areas = sizes.map { $0 * scale }
        var out = [CGRect](repeating: .zero, count: sizes.count)
        var free = rect
        var i = 0
        while i < areas.count {
            let short = Double(min(free.width, free.height))
            var row = [i]
            var best = worst([areas[i]], short)
            var j = i + 1
            while j < areas.count {
                let w = worst((row + [j]).map { areas[$0] }, short)
                if w > best { break }
                row.append(j); best = w; j += 1
            }
            let sum = row.reduce(0) { $0 + areas[$1] }
            if free.width >= free.height {
                // A column at the left.
                let cw = CGFloat(sum / Double(free.height))
                var y = free.minY
                for k in row {
                    let h = CGFloat(areas[k] / sum) * free.height
                    out[k] = CGRect(x: free.minX, y: y, width: cw, height: h)
                    y += h
                }
                free = CGRect(x: free.minX + cw, y: free.minY, width: max(0, free.width - cw), height: free.height)
            } else {
                // A row at the top.
                let rh = CGFloat(sum / Double(free.width))
                var x = free.minX
                for k in row {
                    let w = CGFloat(areas[k] / sum) * free.width
                    out[k] = CGRect(x: x, y: free.minY, width: w, height: rh)
                    x += w
                }
                free = CGRect(x: free.minX, y: free.minY + rh, width: free.width, height: max(0, free.height - rh))
            }
            i = j
        }
        // The gap: each block gives half of it on every inner side; edges on whole points.
        return out.map { r in
            var g = r
            if r.minX > rect.minX + 0.5 { g.origin.x += gap / 2; g.size.width -= gap / 2 }
            if r.maxX < rect.maxX - 0.5 { g.size.width -= gap / 2 }
            if r.minY > rect.minY + 0.5 { g.origin.y += gap / 2; g.size.height -= gap / 2 }
            if r.maxY < rect.maxY - 0.5 { g.size.height -= gap / 2 }
            return CGRect(x: g.minX.rounded(), y: g.minY.rounded(), width: max(0, g.width.rounded()), height: max(0, g.height.rounded()))
        }
    }

    private static func worst(_ row: [Double], _ side: Double) -> Double {
        let s = row.reduce(0, +)
        guard s > 0, side > 0 else { return .infinity }
        let mx = row.max()!, mn = row.min()!
        return max(side * side * mx / (s * s), s * s / (side * side * mn))
    }
}

// MARK: what the pile holds

/// One block of the pile: a rule, or the small rules gathered.
struct PileItem: Equatable, Identifiable {
    var id: String
    var title: String
    var glyph: String
    /// What the block stands for: the ticked bytes when something is ticked, else what was found.
    var bytes: Int64
    var ticked: Bool
    /// The rules behind it.
    var rules: [String]
    /// Drawn at least at the gathering share, though smaller: its label keeps the true figure.
    var atLeast = false

    static let smallerID = "smaller"
}

extension PileItem {
    /// Under this share of the pile a rule has no room for its label; such rules gather into one block.
    static let gatherShare = 0.06

    /// The pile from Junk's read: a block per rule that found something, ticked ones first, each largest first.
    @MainActor static func items(_ m: JunkModel) -> [PileItem] {
        guard let r = m.report else { return [] }
        let raw: [PileItem] = r.groups.compactMap { g in
            let found = m.foundBytes(g), chosen = m.tickedBytes(g)
            guard found > 0 else { return nil }
            return PileItem(id: g.ruleId, title: shortTitle(g), glyph: glyph(g.ruleId), bytes: chosen > 0 ? chosen : found,
                            ticked: chosen > 0, rules: [g.ruleId])
        }
        return gather(raw)
    }

    static func gather(_ raw: [PileItem]) -> [PileItem] {
        let total = Double(raw.reduce(0) { $0 + $1.bytes })
        guard total > 0 else { return [] }
        var big: [PileItem] = [], small: [PileItem] = []
        for i in raw { (Double(i.bytes) / total < gatherShare ? { small.append(i) } : { big.append(i) })() }
        var out = big
        if small.count == 1 {
            var only = small[0]
            only.atLeast = true
            out.append(only)
        } else if small.count > 1 {
            out.append(PileItem(id: smallerID, title: "Smaller things", glyph: "square.grid.2x2",
                                bytes: small.reduce(0) { $0 + $1.bytes }, ticked: small.contains(where: \.ticked),
                                rules: small.flatMap(\.rules), atLeast: true))
        }
        return out.sorted { a, b in
            if a.ticked != b.ticked { return a.ticked }
            if a.atLeast != b.atLeast { return !a.atLeast }
            return a.bytes > b.bytes
        }
    }

    /// The sizes the layout draws: true sizes, except a gathered block, drawn at least at the gathering share.
    static func drawnSizes(_ items: [PileItem]) -> [Double] {
        let total = Double(items.reduce(0) { $0 + $1.bytes })
        return items.map { i in i.atLeast ? max(Double(i.bytes), total * gatherShare) : Double(i.bytes) }
    }

    /// The rule's title, without what is in brackets: the block names the thing, the review explains it.
    static func shortTitle(_ g: JunkGroup) -> String {
        if let i = g.title.firstIndex(of: "(") { return g.title[..<i].trimmingCharacters(in: .whitespaces) }
        return g.title
    }

    static func glyph(_ rule: String) -> String {
        switch rule {
        case "xcode-derived-data": "hammer"
        case "xcode-device-support-ios": "iphone"
        case "simulators-unavailable": "ipad.and.iphone"
        case "uv-cache-prune", "go-build-cache", "npm-cache", "homebrew-cleanup": "shippingbox"
        case "project-artifacts": "folder"
        case "user-caches": "square.stack.3d.up"
        case "trash": "trash"
        case "old-installers": "arrow.down.circle"
        default: "archivebox"
        }
    }
}

// MARK: tones

/// The pile's fills: steps of the can-go colour only, no new colour.
enum PileTone: Equatable {
    case ticked, notTicked, held

    func fill(dark: Bool) -> UInt32 {
        switch self {
        case .ticked: Category.fill(.canGo, step: 0, dark: dark)
        case .held: Category.fill(.held, step: 0, dark: dark)
        // A quiet step toward the ground it sits on.
        case .notTicked: Category.mix(Category.canGo.0, toward: dark ? 0x2A2A2C : 0xFFFFFF, 0.72)
        }
    }

    func label(dark: Bool) -> UInt32 { Category.label(on: fill(dark: dark)) }
    var tone: Tone { Tone(fill(dark: false), fill(dark: true)) }
    var labelTone: Tone { Tone(label(dark: false), label(dark: true)) }
}

/// What one block of the pile draws.
struct PileContent: Equatable {
    var title: String
    var glyph: String
    var figure: String
    var tone: PileTone
    /// What a press opens: a rule's review, or Review for the gathered block. Nil: not pressable.
    var opens: String?
}

// MARK: one block

struct PileBlockView: View {
    var content: PileContent
    var size: CGSize
    var labelAlpha: Double
    var press: ((String) -> Void)?
    @State private var hover = false
    static let radius: CGFloat = 14 // off-scale: a pile block's corner, continuous
    static let bigFigure: CGFloat = 26 // off-scale: the figure on a large block

    var body: some View {
        let minSide = min(size.width, size.height)
        let block = ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: min(Self.radius, minSide / 2), style: .continuous).fill(content.tone.tone)
            label(minSide)
                .opacity(labelAlpha)
        }
        // Hover lifts a block a little; a press gives (PressStyle).
        .scaleEffect(hover && press != nil ? 1.015 : 1)
        .animation(Motion.curve(Motion.hover), value: hover)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(content.title), \(content.figure)")
        if let press, let opens = content.opens {
            Button { press(opens) } label: {
                block.contentShape(RoundedRectangle(cornerRadius: min(Self.radius, minSide / 2), style: .continuous))
            }
            .buttonStyle(PressStyle())
            .focusEffectDisabled()
            .onHover { hover = $0 }
            .help("\(content.title), \(content.figure). Press to review.")
        } else {
            block
        }
    }

    @ViewBuilder private func label(_ minSide: CGFloat) -> some View {
        let ink = content.tone.labelTone
        let big = size.width >= 200 && size.height >= 140
        if size.width >= 96 && size.height >= 72 {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(content.title).font(TypeStyle.medium).lineLimit(size.height >= 96 ? 2 : 1).truncationMode(.tail)
                Text(content.figure)
                    .font(big ? Fonts.display(size: Self.bigFigure).monospacedDigit() : TypeStyle.emphasis.monospacedDigit())
                    .lineLimit(1)
                Spacer(minLength: 0)
                HStack {
                    Spacer(minLength: 0)
                    Image(systemName: content.glyph)
                        .font(.system(size: big ? 28 : 15, weight: .medium)) // off-scale: the block's glyph
                }
            }
            .foregroundStyle(ink)
            .padding(Space.s)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if size.width >= 56 && size.height >= 40 {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: content.glyph).font(.system(size: TypeStyle.bodySize, weight: .medium))
                Spacer(minLength: 0)
                Text(content.figure).font(TypeStyle.emphasis.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(ink)
            .padding(Space.xs)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if size.width >= 28 && size.height >= 28 {
            // Too narrow for a figure: the glyph alone says what it is; its figure is on hover and in Review.
            Image(systemName: content.glyph).font(.system(size: TypeStyle.bodySize, weight: .medium))
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: the scene

/// Which moment of Junk's stage the picture shows.
enum JunkScenePhase: Equatable {
    case reading
    case pile
    /// The exact list is open below; only what goes stays on the pile.
    case review
    /// One rule's items are open below; its block stays.
    case rule(String)
    /// Every item with its tick is open below; the pile is a strip.
    case detail
    case folding
    case held
    case freeing
    case freed
    case empty
    case failed

    @MainActor init(_ m: JunkModel) {
        switch m.step {
        case .confirming: self = .review
        case .cleaning: self = .folding
        case .cleaned(let o): self = o.moved.isEmpty ? .pile : .held
        case .freeing: self = .freeing
        case .freed: self = .freed
        case .failed: self = .pile
        case .none:
            switch m.phase {
            case .idle, .scanning: self = m.report == nil ? .reading : .pile
            case .failed: self = .failed
            case .ready:
                if m.found == 0 { self = .empty }
                else if let r = m.openRule { self = .rule(r) }
                else if m.detail { self = .detail }
                else { self = .pile }
            }
        }
    }

    /// The scene's height when something is open below it; nil fills the stage.
    var stripHeight: CGFloat? {
        switch self {
        case .review, .rule, .detail: 112 // off-scale: the pile as a strip above a list
        default: nil
        }
    }

    var meter: Bool { self == .held || self == .freeing || self == .freed }
}

/// The meter's figures for a scene: the volume's size and its free space before and after.
struct MeterFigures: Equatable {
    var capacity: Int64
    var before: Int64
    var after: Int64
}

struct JunkScene: View {
    var model: JunkModel
    var phase: JunkScenePhase
    var meter: MeterFigures?
    /// How far the meter has rolled, 0 to 1.
    var progress: Double
    @Environment(\.junkStill) private var junkStill

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let layout = Self.layout(model: model, phase: phase, meter: meter, size: size)
            ZStack(alignment: .topLeading) {
                ScenePlayer(target: layout.blocks, stillContent: { id in Self.stillContent(model, id) },
                            still: junkStill.map { stillFrom($0, size: size) }) { b, s, a in
                    PileBlockView(content: b.content, size: s, labelAlpha: a) { opens in open(opens) }
                }
                if let m = meter, let r = layout.meterRect {
                    DiskMeter(capacity: m.capacity, before: m.before, after: m.after, progress: phase == .freed ? progress : 0,
                              showFigures: true,
                              forceLens: phase == .freed && DiskMeter.magnifies(capacity: m.capacity, before: m.before, after: m.after, width: r.width))
                        .frame(width: r.width, height: r.height, alignment: .top)
                        .offset(x: r.minX, y: r.minY)
                        .transition(.opacity)
                }
                if phase == .reading {
                    StageCalm(symbol: "magnifyingglass", line: "Looking for what rebuilds by itself.").transition(.opacity)
                } else if phase == .empty {
                    StageCalm(symbol: "checkmark", line: "Nothing left that rebuilds by itself.").transition(.opacity)
                } else if phase == .failed {
                    StageCalm(symbol: "arrow.clockwise", line: "The rules could not run. Nothing will be removed.").transition(.opacity)
                }
            }
            .animation(Motion.curve(Motion.glide), value: layout.meterRect)
            .animation(Motion.curve(Motion.fade), value: phase)
        }
    }

    /// A still moment: the blocks as they rested in the phase before, and the time since the change.
    private func stillFrom(_ j: JunkStill, size: CGSize) -> SceneStill {
        guard let from = j.from else { return SceneStill(from: [:], t: j.t) }
        let before = Self.layout(model: model, phase: from, meter: meter, size: size).blocks
        return SceneStill(from: Dictionary(uniqueKeysWithValues: before.map { ($0.id, $0.rect) }), t: j.t,
                          leaving: Dictionary(uniqueKeysWithValues: before.compactMap { b in b.leaveTo.map { (b.id, $0) } }),
                          fading: Set(before.filter(\.fadeOnly).map(\.id)))
    }

    private func open(_ id: String) {
        if id == PileItem.smallerID {
            withAnimation(Motion.curve(Motion.glide)) { model.detail = true }
        } else {
            withAnimation(Motion.curve(Motion.glide)) { model.openRule = id }
        }
    }

    struct Layout {
        var blocks: [SceneBlock<PileContent>]
        var meterRect: CGRect?
    }

    static let heldID = "held"

    /// Where every block of the scene rests for a phase, in a picture of `size`.
    @MainActor static func layout(model: JunkModel, phase: JunkScenePhase, meter: MeterFigures?, size: CGSize) -> Layout {
        let rect = CGRect(origin: .zero, size: size)
        let items = PileItem.items(model)
        func blocks(_ items: [PileItem], in r: CGRect, leaveTo: CGPoint? = nil) -> [SceneBlock<PileContent>] {
            let rects = PileLayout.squarify(PileItem.drawnSizes(items), in: r, gap: Space.xs)
            return zip(items, rects).enumerated().map { k, e in
                let (i, rr) = e
                return SceneBlock(id: i.id, rect: rr,
                                  content: PileContent(title: i.title, glyph: i.glyph, figure: Format.bytes(i.bytes),
                                                       tone: i.ticked ? .ticked : .notTicked,
                                                       opens: model.step == .none ? (i.id == PileItem.smallerID ? i.id : i.rules.first) : nil),
                                  rank: k, leaveTo: leaveTo)
            }
        }
        let freedMagnified = meter.map { phase == .freed
            && DiskMeter.magnifies(capacity: $0.capacity, before: $0.before, after: $0.after, width: size.width) } ?? false
        let meterH = meter == nil ? 0 : DiskMeter.height(magnified: freedMagnified)
        let pileRect = CGRect(x: 0, y: 0, width: size.width, height: max(0, size.height - (meter == nil ? 0 : meterH + Space.l)))
        let heldRect = pileRect.insetBy(dx: (pileRect.width * 0.2).rounded(), dy: (pileRect.height * 0.16).rounded())
        let heldCentre = CGPoint(x: heldRect.midX, y: heldRect.midY)
        /// The pile: what is ticked heads for the held block when a clean moves it; the rest is set aside in place.
        func pile(_ items: [PileItem], in r: CGRect) -> [SceneBlock<PileContent>] {
            blocks(items, in: r).map { b in
                var b = b
                if b.content.tone == .ticked { b.leaveTo = heldCentre } else { b.fadeOnly = true }
                return b
            }
        }
        switch phase {
        case .reading, .empty, .failed:
            return Layout(blocks: [], meterRect: nil)
        case .pile, .detail:
            return Layout(blocks: pile(items, in: rect))
        case .review:
            // Only what goes stays; what is not ticked is set aside in place.
            return Layout(blocks: pile(items.filter(\.ticked), in: rect))
        case .rule(let id):
            let mine = items.filter { $0.rules.contains(id) }
            return Layout(blocks: pile(mine.isEmpty ? items : mine, in: rect))
        case .folding, .held, .freeing, .freed:
            let meterRect: CGRect? = meter == nil ? nil
                : phase == .freed ? CGRect(x: 0, y: max(0, (size.height - meterH) / 2).rounded(), width: size.width, height: meterH)
                : CGRect(x: 0, y: size.height - meterH, width: size.width, height: meterH)
            guard phase == .folding || phase == .held else { return Layout(blocks: [], meterRect: meterRect) }
            // Where the held block goes when the space is freed: the end of the used part, on the meter.
            let toMeter: CGPoint = {
                guard let m = meter, let r = meterRect else { return CGPoint(x: size.width / 2, y: size.height) }
                return DiskMeter.boundary(capacity: m.capacity, free: m.before, in: r, magnified: false)
            }()
            let movedBytes: Int64 = {
                if case .cleaned(let o) = model.step { return o.movedBytes }
                return model.total
            }()
            let held = SceneBlock(id: heldID, rect: heldRect,
                                  content: PileContent(title: "Held for 7 days", glyph: "clock.arrow.circlepath",
                                                       figure: Format.bytes(movedBytes), tone: .held, opens: nil),
                                  rank: 0, leaveTo: toMeter)
            return Layout(blocks: [held], meterRect: meterRect)
        }
    }

    /// What a block that only a still's `from` knows draws as it leaves.
    @MainActor static func stillContent(_ model: JunkModel, _ id: String) -> PileContent? {
        if id == heldID {
            let b: Int64 = { if case .cleaned(let o) = model.step { return o.movedBytes }; return model.total }()
            return PileContent(title: "Held for 7 days", glyph: "clock.arrow.circlepath", figure: Format.bytes(b), tone: .held, opens: nil)
        }
        guard let i = PileItem.items(model).first(where: { $0.id == id }) else { return nil }
        return PileContent(title: i.title, glyph: i.glyph, figure: Format.bytes(i.bytes), tone: i.ticked ? .ticked : .notTicked, opens: nil)
    }
}

/// A still moment of Junk's scene for the offscreen films: the phase it comes from (nil: a first appearance) and
/// the seconds since the change.
struct JunkStill {
    var from: JunkScenePhase?
    var t: Double
}

extension EnvironmentValues {
    @Entry var junkStill: JunkStill? = nil
}

/// Frames of the stage for the offscreen films: the whole window at one moment of a change. Draws only.
@MainActor public enum StageFilm {
    /// Where Junk's scene comes from in a frame.
    public enum JunkFrom: Sendable { case nothing, pile, review, folding, held, freeing }

    public static func window(_ app: AppModel, junkFrom: JunkFrom? = nil, t: Double = 1, progress: Double? = nil,
                              tabFrom: Tab? = nil, dark: Bool) -> AnyView {
        let phase: JunkScenePhase?? = junkFrom.map { f in
            switch f {
            case .nothing: return nil
            case .pile: return .pile
            case .review: return .review
            case .folding: return .folding
            case .held: return .held
            case .freeing: return .freeing
            }
        }
        return AnyView(RootView(model: app)
            .environment(\.junkStill, phase.map { JunkStill(from: $0, t: t) })
            .environment(\.tabStill, tabFrom.map { TabStill(from: $0, t: t) })
            .environment(\.stillProgress, progress)
            .environment(\.colorScheme, dark ? .dark : .light)
            .drawnOffscreen())
    }
}
