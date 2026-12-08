// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Junk's picture, "the pile" (docs/DESIGN.md section 8): one block per rule that found something, sized by what it
// frees and packed like a small Map. What is ticked is the can-go orange; what was found and is not ticked is a pale
// step of it. Every block carries its name at its true size; a rule too small for its name is a chip under the pile.
// The pile is also the stage of a clean: the ticked blocks slide together into one held block in the pile's place,
// the held block shrinks into its place on the disk picture, and the disk shows the slice given back.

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

/// One block of the pile: a rule, or the held block of a clean.
struct PileItem: Equatable, Identifiable {
    var id: String
    var title: String
    var glyph: OortIcon
    /// What the block stands for: the ticked bytes when something is ticked, else what was found.
    var bytes: Int64
    var ticked: Bool
    /// The rules behind it.
    var rules: [String]
    /// While a read runs: a rule found by the read before, not read again yet. Drawn as an outline at its earlier size
    /// with its name and no figure, until its fresh block takes its place (docs/DESIGN.md section 4, "A scan").
    var unread = false
}

extension PileItem {
    /// The pile from Junk's read: a block per rule that found something, ticked ones first, each largest first.
    /// Every rule keeps its true size; a rule too small to carry its name goes to the chips under the pile.
    /// While a read runs, the blocks of the read before whose rule is not read again yet stay as outlines.
    @MainActor static func items(_ m: JunkModel) -> [PileItem] {
        guard let r = m.report else { return [] }
        var raw: [PileItem] = r.groups.compactMap { g in
            let found = m.foundBytes(g), chosen = m.tickedBytes(g)
            guard found > 0 else { return nil }
            return PileItem(id: g.ruleId, title: shortTitle(g), glyph: glyph(g.ruleId), bytes: chosen > 0 ? chosen : found,
                            ticked: chosen > 0, rules: [g.ruleId])
        }
        if let run = m.running {
            raw += run.earlier.filter { !run.read.contains($0.id) }.map { var i = $0; i.unread = true; return i }
        }
        return raw.sorted { a, b in
            if a.ticked != b.ticked { return a.ticked }
            return a.bytes > b.bytes
        }
    }

    /// The rule's title, without what is in brackets: the block names the thing, the review explains it.
    static func shortTitle(_ g: JunkGroup) -> String { shortTitle(g.title) }

    static func shortTitle(_ title: String) -> String {
        if let i = title.firstIndex(of: "(") { return title[..<i].trimmingCharacters(in: .whitespaces) }
        return title
    }

    static func glyph(_ rule: String) -> OortIcon {
        switch rule {
        case "xcode-derived-data": .code
        case "xcode-device-support-ios": .phone
        case "simulators-unavailable": .phone
        case "uv-cache-prune", "go-build-cache", "npm-cache", "homebrew-cleanup", "pip-cache", "pnpm-store-prune",
             "go-module-cache", "cocoapods-cache", "cargo-registry-src", "cargo-git-checkouts", "cargo-registry-cache": .box
        case "playwright-browsers", "puppeteer-browsers": .globe
        case "huggingface-hub": .chip
        case "vscode-code-cache", "vscode-logs", "jetbrains-caches", "jetbrains-logs": .code
        case "simulator-dyld-cache": .phone
        case "project-artifacts": .folder
        case "user-caches": .caches
        case "trash": .trash
        case "old-installers": .download
        default: .box
        }
    }
}

/// How the pile is packed into a frame: blocks at their true sizes, each big enough to carry its name, and the
/// rules that are not, as chips in a strip under the pile.
struct PileArrangement: Equatable {
    var blocks: [(item: PileItem, rect: CGRect)]
    /// The chips that fit the strip's width, largest first.
    var chips: [PileItem]
    /// Chips that did not fit: one last chip says how many, and opens Review.
    var more: Int
    /// Where the strip sits. Nil without chips.
    var strip: CGRect?

    static func == (a: PileArrangement, b: PileArrangement) -> Bool {
        a.blocks.map(\.item) == b.blocks.map(\.item) && a.blocks.map(\.rect) == b.blocks.map(\.rect)
            && a.chips == b.chips && a.more == b.more && a.strip == b.strip
    }

    /// The smallest block that carries its name and its figure.
    static let named = CGSize(width: 88, height: 52) // off-scale: a title line and a figure line with their padding

    static func fits(_ r: CGRect) -> Bool { r.width >= named.width && r.height >= named.height }

    /// `make`, but an outline of a rule not read yet that does not fit as a block is left out instead of becoming a
    /// chip: an outline stands for room on the pile, and a chip takes none (docs/DESIGN.md section 4, "A scan").
    static func make(droppingOutlineChips items: [PileItem], in rect: CGRect) -> PileArrangement {
        var shown = items
        while true {
            let a = make(shown, in: rect)
            let blocks = Set(a.blocks.map(\.item.id))
            let drop = Set(shown.filter { $0.unread && !blocks.contains($0.id) }.map(\.id))
            if drop.isEmpty { return a }
            shown.removeAll { drop.contains($0.id) }
        }
    }

    /// Packs `items` (in the pile's order) into `rect`. The smallest rule leaves for the chips until every block
    /// fits its name. The first item always stays a block.
    static func make(_ items: [PileItem], in rect: CGRect, gap: CGFloat = Space.xs) -> PileArrangement {
        var shown = items
        var chipped: [PileItem] = []
        while true {
            let strip = chipped.isEmpty ? nil
                : CGRect(x: rect.minX, y: rect.maxY - Size.control, width: rect.width, height: Size.control)
            let r = strip == nil ? rect
                : CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: max(0, rect.height - Size.control - Space.s))
            let rects = PileLayout.squarify(shown.map { Double($0.bytes) }, in: r, gap: gap)
            if shown.count > 1, rects.contains(where: { !fits($0) }),
               let k = shown.indices.dropFirst().min(by: { shown[$0].bytes < shown[$1].bytes }) {
                chipped.append(shown.remove(at: k))
                continue
            }
            let order = chipped.sorted { a, b in a.ticked != b.ticked ? a.ticked : a.bytes > b.bytes }
            var chips: [PileItem] = [], used: CGFloat = 0
            for (i, c) in order.enumerated() {
                let w = PileChip.width(c)
                let rest = order.count - i - 1
                // Room for this chip, and for the "more" chip when others follow.
                let need = used + w + (rest > 0 ? Space.xs + PileChip.moreWidth(rest) : 0)
                if need > rect.width && !(rest == 0 && used + w <= rect.width) { break }
                chips.append(c); used += w + Space.xs
            }
            return PileArrangement(blocks: Array(zip(shown, rects)).map { ($0.0, $0.1) }, chips: chips,
                                   more: order.count - chips.count, strip: strip)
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
    var glyph: OortIcon
    var figure: String
    var tone: PileTone
    /// What a press opens: a rule's review. Nil: not pressable.
    var opens: String?
    /// Set aside while a clean runs: it stays, quieter.
    var dimmed = false
    /// An outline of a rule not read yet, while a read runs (`PileItem.unread`).
    var unread = false
}

// MARK: one block

struct PileBlockView: View {
    var content: PileContent
    var size: CGSize
    var labelAlpha: Double
    var press: ((String) -> Void)?
    /// The pointer came onto the block (true) or left it, or the keyboard focused it, or a finger rested on it.
    var hovering: ((Bool) -> Void)? = nil
    @State private var hover = false
    @FocusState private var focused: Bool
    @State private var feedback = PressFeedback()
    @Environment(\.stillHover) private var stillHover
    static let radius: CGFloat = 14 // off-scale: a pile block's corner, continuous
    static let bigFigure: CGFloat = 26 // off-scale: the figure on a large block
    /// How quiet a block set aside is.
    static let dimmed = 0.38

    var body: some View {
        let minSide = min(size.width, size.height)
        let radius = min(Self.radius, minSide / 2)
        let pressable = press != nil && content.opens != nil
        // Hover, the keyboard's focus or a finger resting on it outline the block inside its edge; nothing grows past
        // the block, so nothing is clipped. The detail line under the pile tells about it. A press gives (PressStyle).
        let lit = pressable && (hover || focused || feedback.peeking || (stillHover != nil && stillHover == content.opens))
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let block = ZStack(alignment: .topLeading) {
            // An outline of a rule not read yet: the same block with its fill faded out and a quiet edge, so its fresh
            // block takes its place by fading the fill back in, opacity only (docs/DESIGN.md section 4, "A scan").
            shape.fill(content.tone.tone).opacity(content.unread ? 0 : 1)
            shape.strokeBorder(Palette.quietEdgeBox, lineWidth: 1).opacity(content.unread ? 1 : 0)
            label
                .opacity(labelAlpha)
        }
        .animation(Motion.curve(Motion.fade), value: content.unread)
        .blockHighlight(lit, radius: radius, ink: content.tone.labelTone)
        .opacity(content.dimmed ? Self.dimmed : 1)
        .animation(Motion.curve(Motion.fade), value: content.dimmed)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(content.unread ? "\(content.title), not read yet" : "\(content.title), \(content.figure)")
        // One view whether it can be pressed or not: a block that stops being pressable (a clean or a read starts)
        // keeps its identity, so it moves on from where it is instead of being drawn anew mid-change.
        PressButton(feedback: feedback, target: .none, action: { if pressable, let opens = content.opens { press?(opens) } }) {
            block.contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
        .focusEffectDisabled()
        .focused($focused)
        .disabled(!pressable)
        .allowsHitTesting(pressable)
        .accessibilityAddTraits(pressable ? [] : .isStaticText)
        .onHover { h in hover = pressable && h; hovering?(pressable && h) }
        .onChange(of: focused) { _, f in hovering?(f) }
        .onChange(of: feedback.peeking) { _, p in hovering?(p) }
        .onChange(of: pressable) { _, p in if !p { hover = false; hovering?(false) } }
        // A block that goes while pointed at (the pile re-flows, a review opens) leaves the line.
        .onDisappear { hovering?(false) }
        .environment(\.pressFilmID, content.opens.map { "pile-\($0)" })
    }

    /// Every block at rest carries its name and its figure (the arrangement sends smaller rules to the chips).
    /// While a block moves, its label shows only near its resting size. Only what goes (and the held block it becomes)
    /// takes the large figure and mark on a large block; what is not ticked keeps one quiet size in every block.
    @ViewBuilder private var label: some View {
        let ink = content.unread ? Palette.secondaryText : content.tone.labelTone
        let big = content.tone != .notTicked && !content.unread && size.width >= 200 && size.height >= 140
        if PileArrangement.fits(CGRect(origin: .zero, size: size)) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                // Two lines where the block has room for them, else one cut in the middle: a title never ends in a stump.
                Text(content.title).font(TypeStyle.medium).lineLimit(size.height >= 72 ? 2 : 1).truncationMode(.middle)
                // An outline has no figure yet: its rule is not read.
                if !content.unread {
                    Text(content.figure)
                        .font(big ? Fonts.display(size: Self.bigFigure).monospacedDigit() : TypeStyle.emphasis.monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
                if size.height >= 96 && size.width >= 120 {
                    HStack {
                        Spacer(minLength: 0)
                        Icon(content.glyph, size: big ? 28 : 15) // alone: the block's glyph; off-scale
                    }
                }
            }
            .foregroundStyle(ink)
            // A block just tall enough for a name on two lines takes a little less room above and below, so the name
            // wraps before it is cut; its left edge stays the one of the blocks beside it.
            .padding(.horizontal, size.height >= 72 ? Space.s : Space.xs)
            .padding(.vertical, size.height >= 80 ? Space.s : Space.xs)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

// MARK: the chips

/// A rule too small to be a named block: its name and figure in a chip under the pile. Pressing it opens the
/// rule's review, as pressing a block does. The chip is a pill: one of the corner rule's two exceptions.
struct PileChip: View {
    var item: PileItem
    var dimmed = false
    /// "N more": opens Review.
    var more: Int? = nil
    var press: ((String) -> Void)?
    /// The pointer came onto the chip or left it: the detail line tells about its rule.
    var hovering: ((Bool) -> Void)? = nil
    @State private var hover = false

    nonisolated static let swatch: CGFloat = 8 // off-scale: the chip's dot
    nonisolated static let pad: CGFloat = 10   // off-scale: the chip's side padding

    nonisolated static func textWidth(_ s: String, weight: NSFont.Weight) -> CGFloat {
        ceil((s as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: TypeStyle.bodySize, weight: weight)]).width)
    }

    nonisolated static func width(_ i: PileItem) -> CGFloat {
        2 * pad + swatch + 6 + textWidth(i.title, weight: .medium) + 6 + textWidth(Format.bytes(i.bytes), weight: .regular)
    }

    nonisolated static func moreWidth(_ n: Int) -> CGFloat { 2 * pad + textWidth("\(n) more", weight: .medium) }

    var body: some View {
        let chip = HStack(spacing: 6) {
            if let more {
                Text("\(more) more").font(TypeStyle.medium).foregroundStyle(Palette.text)
            } else {
                Circle().fill((item.ticked ? PileTone.ticked : PileTone.notTicked).tone)
                    .frame(width: Self.swatch, height: Self.swatch)
                Text(item.title).font(TypeStyle.medium).foregroundStyle(Palette.text).lineLimit(1)
                Text(Format.bytes(item.bytes)).font(TypeStyle.amount).foregroundStyle(Palette.secondaryText).lineLimit(1)
            }
        }
        .padding(.horizontal, Self.pad)
        .frame(height: Size.control)
        .background(hover ? Palette.hoverPlate : Palette.box, in: Capsule()) // a pill: the corner rule's exception
        .fixedSize()
        .opacity(dimmed ? PileBlockView.dimmed : 1)
        if let press, !dimmed {
            PressButton(action: { press(more == nil ? item.id : PileChip.moreID) }) { chip.contentShape(Capsule()) }
                .focusEffectDisabled()
                .onHover { hover = $0; if more == nil { hovering?($0) } }
                .onDisappear { if more == nil { hovering?(false) } }
                .accessibilityLabel(more == nil ? "\(item.title), \(Format.bytes(item.bytes))" : "\(more ?? 0) more rules")
        } else {
            chip
        }
    }

    static let moreID = "more"
}

// MARK: the scene

/// Which moment of Junk's stage the picture shows.
enum JunkScenePhase: Equatable {
    /// Nothing read yet in this run and no earlier read to show: the state before a scan (the owner, 2026-12-07).
    case notScanned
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
        switch m.step(on: .junk) {
        case .confirming: self = .review
        // A clean that frees at once goes from the pile straight into the disk; one that holds folds into the held block.
        case .cleaning: self = m.freesAtOnce ? .freeing : .folding
        case .cleaned(let o): self = o.moved.isEmpty ? .pile : .held
        case .freeing: self = .freeing
        case .freed: self = .freed
        case .failed: self = .pile
        case .none:
            switch m.phase {
            case .idle: self = m.report == nil ? .notScanned : .pile
            // A read rule by rule: the pile builds itself; the calm box only until its first block or outline.
            case .scanning where m.running != nil: self = PileItem.items(m).isEmpty ? .reading : .pile
            case .scanning: self = m.report == nil ? .reading : .pile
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

    /// The strip's height in a short window.
    static let stripLeast: CGFloat = 64 // off-scale: the strip at its least

}

/// The disk's figures for a scene: the volume's size and its free space before and after.
struct MeterFigures: Equatable {
    var capacity: Int64
    var before: Int64
    var after: Int64
}

struct JunkScene: View {
    var model: JunkModel
    var phase: JunkScenePhase
    var meter: MeterFigures?
    /// The Map's categories, for the disk's used part.
    var bands: [DiskBand] = []
    /// How far the figures have rolled, 0 to 1.
    var progress: Double
    @Environment(\.junkStill) private var junkStill
    @Environment(\.sceneSizeProbe) private var sizeProbe

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let layout = Self.layout(model: model, phase: phase, meter: meter, bands: bands, size: size)
            ZStack(alignment: .topLeading) {
                if let d = layout.disk {
                    DiskPicture(capacity: d.capacity, before: d.before, given: d.given, bands: bands,
                                progress: phase == .freed ? progress : 0, after: phase == .freed ? d.after : nil,
                                drawHeld: phase == .freed, fromHeld: !model.freesAtOnce)
                        .frame(width: size.width, height: size.height)
                        // The disk takes the pile's place, and the pile the disk's, as a tab change's pages do: what
                        // goes flies into it while what stays leaves in half a glide (`AnyTransition.picture`).
                        .transition(.picture)
                }
                let _ = sizeProbe?(size)
                ScenePlayer(target: layout.blocks, stillContent: { id in Self.stillContent(model, id) },
                            still: junkStill.flatMap { $0.tracks == nil ? stillFrom($0, size: size) : nil },
                            fixed: junkStill.flatMap { j in j.tracks.map { ($0, j.t) } }) { b, s, a in
                    PileBlockView(content: b.content, size: s, labelAlpha: a, press: { opens in open(opens) },
                                  hovering: b.content.opens.map { id in { inside in HoverTarget.update(&model.hovered, id: id, inside: inside) } })
                }
                if let strip = layout.pile?.strip, let pile = layout.pile {
                    chips(pile, dimmed: phase == .folding || phase == .held)
                        .frame(width: strip.width, height: strip.height, alignment: .leading)
                        .offset(x: strip.minX, y: strip.minY)
                        .transition(.opacity)
                }
                if phase == .notScanned {
                    // The same quiet box as when nothing is left, its size kept so nothing moves when the pile arrives.
                    StageCalm(symbol: .clean, line: CanGo.Press.junk, blocks: false).transition(.opacity)
                } else if phase == .reading {
                    // Until the first block arrives (docs/DESIGN.md section 4, "A scan"): the mark and the line, no
                    // breathing outlines, since the pile itself shows what is read.
                    StageCalm(symbol: .search, line: "Looking for what rebuilds by itself.", blocks: model.running == nil && model.services.junkReading == nil)
                        .transition(.opacity)
                } else if phase == .empty {
                    StageCalm(symbol: .check, line: "Nothing left that rebuilds by itself.").transition(.opacity)
                } else if phase == .failed {
                    StageCalm(symbol: .reload, line: "The rules could not run. Nothing will be removed.").transition(.opacity)
                }
            }
            .animation(Motion.curve(Motion.fade), value: phase)
        }
    }

    private func chips(_ a: PileArrangement, dimmed: Bool) -> some View {
        let press: ((String) -> Void)? = model.step == .none && model.running == nil ? { id in open(id) } : nil
        return HStack(spacing: Space.xs) {
            ForEach(a.chips) { c in
                PileChip(item: c, dimmed: dimmed, press: press,
                         hovering: { inside in HoverTarget.update(&model.hovered, id: c.id, inside: inside) })
            }
            if a.more > 0, let first = a.chips.first ?? a.blocks.last?.item {
                PileChip(item: first, dimmed: dimmed, more: a.more, press: press)
            }
        }
    }

    /// A still moment: the blocks as they rested in the phase before, and the time since the change.
    private func stillFrom(_ j: JunkStill, size: CGSize) -> SceneStill {
        guard let from = j.from else { return SceneStill(from: [:], t: j.t) }
        let before = Self.layout(model: model, phase: from, meter: meter, bands: bands, size: size).blocks
        return SceneStill(from: Dictionary(uniqueKeysWithValues: before.map { ($0.id, $0.rect) }), t: j.t,
                          leaving: Dictionary(uniqueKeysWithValues: before.compactMap { b in b.leaveTo.map { (b.id, $0) } }),
                          fading: Set(before.filter(\.fadeOnly).map(\.id)))
    }

    private func open(_ id: String) {
        InputLog.shared.followed(String(format: "The review opens: a glide of %.0f ms", Motion.glide * 1000))
        if id == PileChip.moreID {
            withAnimation(Motion.curve(Motion.glide)) { model.detail = true }
        } else {
            withAnimation(Motion.curve(Motion.glide)) { model.openRule = id }
        }
    }

    /// The disk under the scene: its figures and what leaves the used part.
    struct Disk: Equatable {
        var capacity: Int64
        var before: Int64
        var after: Int64
        var given: Int64
    }

    struct Layout {
        var blocks: [SceneBlock<PileContent>]
        var pile: PileArrangement?
        var disk: Disk?
    }

    static let heldID = "held"
    static let heldTitle = "Held for 7 days"
    static let heldGlyph = OortIcon.clock

    /// What the held block stands for: what the clean moved, or while it runs, what it will move.
    @MainActor static func heldBytes(_ model: JunkModel) -> Int64 {
        if case .cleaned(let o) = model.step { return o.movedBytes }
        if case .freeing = model.step { return model.freeingBytes }
        if case .freed(let o) = model.step { return max(0, o.gained ?? o.expected) }
        return model.total
    }

    /// Where every block of the scene rests for a phase, in a picture of `size`.
    @MainActor static func layout(model: JunkModel, phase: JunkScenePhase, meter: MeterFigures?, bands: [DiskBand] = [],
                                  size: CGSize) -> Layout {
        let rect = CGRect(origin: .zero, size: size)
        let items = PileItem.items(model)
        // While a read runs the pile is to look at: a block opens its rule once the read is whole.
        let open = model.step == .none && model.running == nil
        func blocks(_ a: PileArrangement, dimmed: Bool = false) -> [SceneBlock<PileContent>] {
            a.blocks.enumerated().map { k, e in
                let (i, r) = e
                let tone: PileTone = i.id == heldID ? .held : i.ticked ? .ticked : .notTicked
                return SceneBlock(id: i.id, rect: r,
                                  content: PileContent(title: i.title, glyph: i.glyph, figure: i.unread ? "" : Format.bytes(i.bytes), tone: tone,
                                                       opens: open && i.id != heldID ? i.rules.first : nil,
                                                       dimmed: dimmed && i.id != heldID, unread: i.unread),
                                  rank: k)
            }
        }
        /// The moved step's arrangement: one held block in the pile's place, with what was not moved beside it.
        func heldArrangement(_ heldBytes: Int64, rest: [PileItem]) -> PileArrangement {
            let held = PileItem(id: heldID, title: heldTitle, glyph: heldGlyph, bytes: max(1, heldBytes), ticked: false, rules: [])
            return PileArrangement.make([held] + rest, in: rect)
        }
        /// The pile: what is ticked heads for the held block when a clean moves it; the rest is set aside in place.
        func pile(_ shown: [PileItem]) -> Layout {
            let a = PileArrangement.make(droppingOutlineChips: shown, in: rect)
            // While a read runs nothing is cleaned: a block that leaves shrinks to its own centre.
            if model.running != nil { return Layout(blocks: blocks(a), pile: a) }
            let target: CGRect
            if model.willFree, let m = meter {
                // A clean that frees at once: what goes leaves straight into the disk, where its space is.
                target = DiskPicture.geometry(size: size, capacity: m.capacity, before: m.before, given: model.total,
                                              bands: bands, progress: 0).landing
            } else {
                let held = heldArrangement(model.total, rest: items.filter { !$0.ticked })
                target = held.blocks.first { $0.item.id == heldID }?.rect ?? rect
            }
            let into = CGPoint(x: target.midX, y: target.midY)
            return Layout(blocks: blocks(a).map { b in
                var b = b
                if b.content.tone == .ticked { b.leaveTo = into } else { b.fadeOnly = true }
                return b
            }, pile: a)
        }
        switch phase {
        case .notScanned, .reading, .empty, .failed:
            return Layout(blocks: [])
        case .pile, .detail:
            return pile(items)
        case .review:
            // Only what goes stays; what is not ticked is set aside in place.
            return pile(items.filter(\.ticked))
        case .rule(let id):
            let mine = items.filter { $0.rules.contains(id) }
            return pile(mine.isEmpty ? items : mine)
        case .folding, .held:
            // While the clean runs the report still lists what moves; once it moved, the report lists only the rest.
            let rest = phase == .folding ? items.filter { !$0.ticked } : items
            let a = heldArrangement(heldBytes(model), rest: rest)
            return Layout(blocks: blocks(a, dimmed: true).map { b in
                var b = b
                // What was set aside only fades when the disk takes the stage.
                if b.id != heldID { b.fadeOnly = true }
                return b
            }, pile: a)
        case .freeing, .freed:
            guard let m = meter else {
                // Without the volume's figures there is no disk to draw: the held block stays until the result.
                if phase == .freed { return Layout(blocks: []) }
                return Layout(blocks: blocks(heldArrangement(heldBytes(model), rest: []), dimmed: true))
            }
            let given = phase == .freed ? max(0, m.after - m.before) : heldBytes(model)
            let disk = Disk(capacity: m.capacity, before: m.before, after: m.after, given: given)
            guard phase == .freeing else { return Layout(blocks: [], disk: disk) }
            // A clean that frees at once: the ticked blocks leave the pile into the place where the space given back
            // opens, and nothing rests over the disk's blocks while the engine works.
            if model.freesAtOnce { return Layout(blocks: [], disk: disk) }
            // With the Settings switch on: the held block shrinks into the disk's held block, between the used part and
            // the free space.
            let g = DiskPicture.geometry(size: size, capacity: m.capacity, before: m.before, given: given, bands: bands, progress: 0,
                                         fromHeld: true)
            let held = SceneBlock(id: heldID, rect: g.landing,
                                  content: PileContent(title: heldTitle, glyph: heldGlyph, figure: Format.bytes(given), tone: .held, opens: nil),
                                  rank: 0, fadeOnly: true)
            return Layout(blocks: [held], disk: disk)
        }
    }

    /// What a block that only a still's `from` knows draws as it leaves.
    @MainActor static func stillContent(_ model: JunkModel, _ id: String) -> PileContent? {
        if id == heldID {
            return PileContent(title: heldTitle, glyph: heldGlyph, figure: Format.bytes(heldBytes(model)), tone: .held, opens: nil)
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
    /// A film of many changes in a row: the tracks as the film planned them, `t` seconds in (`ScanFilm`).
    var tracks: [SceneTrack<PileContent>]? = nil
}

extension EnvironmentValues {
    @Entry var junkStill: JunkStill? = nil
    /// Told the size of Junk's scene and of the Map when they are drawn off screen, so a film plans its motion in the
    /// room the page gives them (`ScanFilm`). Nil in the app.
    @Entry var sceneSizeProbe: ((CGSize) -> Void)? = nil
}

/// Frames of the stage for the offscreen films: the whole window at one moment of a change. Draws only.
@MainActor public enum StageFilm {
    /// Where Junk's scene comes from in a frame.
    public enum JunkFrom: Sendable { case nothing, pile, review, folding, held, freeing }

    /// Puts Junk in the freeing step for a frame, as `freeNow` does while the engine works.
    public static func freeing(_ m: JunkModel, bytes: Int64) {
        m.freeingBytes = bytes
        m.step = .freeing
    }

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

// MARK: the detail line

extension PileItem {
    /// What the detail line says about a rule of the pile: its whole title, whether it is ticked, the first sentence
    /// of why it comes back when that says something on its own, and its figure.
    @MainActor static func detail(_ m: JunkModel, rule id: String) -> DetailInfo? {
        guard let g = m.report?.groups.first(where: { $0.ruleId == id }),
              let i = items(m).first(where: { $0.id == id }) else { return nil }
        return DetailInfo(id: id, name: g.title, kind: i.ticked ? "Ticked" : "Not ticked",
                          sentence: firstSentence(g.whyItRebuilds), size: Format.bytes(i.bytes),
                          chip: (i.ticked ? PileTone.ticked : PileTone.notTicked).tone)
    }

    /// The first sentence of `s`, when it is long enough to say something without the next one ("It does not." is
    /// not).
    static func firstSentence(_ s: String) -> String? {
        let first = s.range(of: ". ").map { String(s[..<$0.lowerBound]) + "." } ?? s
        return first.count >= 24 ? first : nil
    }
}

/// The detail line under Junk's pile.
struct PileDetailLine: View {
    var model: JunkModel

    var body: some View {
        DetailLine(info: model.hovered.flatMap { PileItem.detail(model, rule: $0) }, hint: nil)
    }
}
