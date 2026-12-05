// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// "What is in System Data", a state of the Overview's stage (docs/DESIGN.md sections 7 and 8). The picture is the
// block language: each cause a block sized by its true size, packed like Junk's pile, the other named files a step
// of the system colour, the part no scan could name hatched like the Map's. One figure, one sentence. A block
// pressed shows what it is and its one safe action; "Back" (Escape) returns to the Map.

import OortCleanCore
import SwiftUI

struct SystemDataView: View {
    var app: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var model: SystemDataModel { app.systemData }

    var body: some View {
        let report = app.overview.overview?.systemData
        Stage(title: "What is in System Data",
              figure: report.map { StageFigure(text: Format.bytes($0.total), value: Double($0.total), qualifier: SystemDataModel.qualifier) },
              sentence: report.map(model.sentence) ?? "The next scan names what is in it.",
              note: report.flatMap(model.note)) {
            if let report {
                VStack(alignment: .leading, spacing: Space.m) {
                    SystemDataPicture(blocks: SystemDataModel.blocks(report), selected: model.selected, press: { id in
                        withAnimation(Motion.curve(Motion.fade)) { model.press(id) }
                        InputLog.shared.followed(String(format: "System Data: the explanation fades in over %.0f ms", Motion.fade * 1000))
                    }, hovering: { id, inside in HoverTarget.update(&model.hovered, id: id, inside: inside) })
                    // The detail line under the blocks: the block pointed at, or the hint.
                    SystemDataDetailLine(model: model, blocks: SystemDataModel.blocks(report))
                }
            } else {
                StageCalm(symbol: "internaldrive", line: "Reading the disk.")
            }
        } quiet: {
            QuietButton(title: "Back") {
                withAnimation(Motion.reveal(reduceMotion: reduceMotion)) { model.close() }
            }
        } filled: {
            if let report, let a = model.action(report) {
                FilledButton(title: a.label) { model.perform(a) }
            }
        }
    }
}

/// The blocks of System Data, packed by Junk's pile layout: every block carries its name and figure at its true
/// size, and a cause too small for them is a chip under the picture.
struct SystemDataPicture: View {
    var blocks: [SystemDataModel.Block]
    var selected: String?
    var press: (String) -> Void
    var hovering: ((String, Bool) -> Void)? = nil
    @State private var arrived = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.live) private var live

    /// The Map's spring, critically damped (docs/DESIGN.md section 4): no overshoot, at rest within 300 ms.
    static func spring(delay: Double) -> Animation {
        .interpolatingSpring(mass: 1, stiffness: MapAnimator.omega * MapAnimator.omega, damping: 2 * MapAnimator.omega).delay(delay)
    }

    var body: some View {
        GeometryReader { geo in
            let items = blocks.map { PileItem(id: $0.id, title: $0.title, glyph: $0.glyph, bytes: $0.bytes, ticked: false, rules: []) }
            let arr = PileArrangement.make(items, in: CGRect(origin: .zero, size: geo.size))
            ZStack(alignment: .topLeading) {
                ForEach(Array(arr.blocks.enumerated()), id: \.element.item.id) { i, b in
                    let block = blocks.first { $0.id == b.item.id }!
                    // Arrivals grow out of their centre, biggest first, 18 ms apart and at most 140 ms after the first.
                    let shown = arrived || !live
                    SystemDataBlock(block: block, size: b.rect.size, dimmed: selected != nil && selected != block.id, press: press,
                                    hovering: { hovering?(block.id, $0) })
                        .frame(width: b.rect.width, height: b.rect.height)
                        .scaleEffect(shown || reduceMotion ? 1 : 0.2)
                        .opacity(shown ? 1 : 0)
                        .animation(Self.spring(delay: min(0.14, 0.018 * Double(i))), value: arrived)
                        .offset(x: b.rect.minX, y: b.rect.minY)
                }
                if let strip = arr.strip {
                    HStack(spacing: Space.xs) {
                        ForEach(arr.chips) { c in
                            let block = blocks.first { $0.id == c.id }!
                            SystemDataChip(block: block, dimmed: selected != nil && selected != block.id, press: press,
                                           hovering: { hovering?(block.id, $0) })
                        }
                        if arr.more > 0 {
                            Text("\(arr.more) more").font(TypeStyle.medium).foregroundStyle(Palette.secondaryText)
                        }
                    }
                    .frame(width: strip.width, height: strip.height, alignment: .leading)
                    .offset(x: strip.minX, y: strip.minY)
                    .opacity(arrived || !live ? 1 : 0)
                    .animation(Motion.curve(Motion.fade).delay(0.14), value: arrived)
                }
            }
        }
        .onAppear { arrived = true }
    }
}

/// The fill of a block: causes in the system colour, other files a step of it, the unexplained part the unseen grey
/// with the Map's hatch. No new colour (docs/DESIGN.md section 2).
enum SystemDataTone {
    static func fill(_ k: SystemDataModel.Block.Kind, dark: Bool) -> UInt32 {
        switch k {
        case .cause: Category.fill(.system, step: 0, dark: dark)
        case .other: Category.fill(.system, step: 1, dark: dark)
        case .unexplained: Category.fill(.notVisible, step: 0, dark: dark)
        }
    }

    static func tone(_ k: SystemDataModel.Block.Kind) -> Tone { Tone(fill(k, dark: false), fill(k, dark: true)) }
    static func label(_ k: SystemDataModel.Block.Kind) -> Tone {
        Tone(Category.label(on: fill(k, dark: false)), Category.label(on: fill(k, dark: true)))
    }
}

struct SystemDataBlock: View {
    var block: SystemDataModel.Block
    var size: CGSize
    var dimmed: Bool
    var press: (String) -> Void
    /// The pointer came onto the block (true) or left it, or the keyboard focused it, or a finger rested on it.
    var hovering: ((Bool) -> Void)? = nil
    @State private var hover = false
    @FocusState private var focused: Bool
    @State private var feedback = PressFeedback()
    @Environment(\.stillHover) private var stillHover

    var body: some View {
        let radius = min(PileBlockView.radius, min(size.width, size.height) / 2)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        // Hover, the keyboard's focus or a finger resting on it outline the block inside its edge; the detail line
        // under the blocks tells about it. A press gives (PressStyle).
        let lit = hover || focused || feedback.peeking || (stillHover != nil && stillHover == block.id)
        PressButton(feedback: feedback, target: .none, action: { press(block.id) }) {
            ZStack(alignment: .topLeading) {
                shape.fill(SystemDataTone.tone(block.kind))
                if block.kind == .unexplained { Hatch().clipShape(shape) }
                label
            }
            .blockHighlight(lit, radius: radius, ink: SystemDataTone.label(block.kind))
            .contentShape(shape)
        }
        .focusEffectDisabled()
        .focused($focused)
        .onHover { hover = $0; hovering?($0) }
        .onChange(of: focused) { _, f in hovering?(f) }
        .onChange(of: feedback.peeking) { _, p in hovering?(p) }
        .onDisappear { hovering?(false) }
        .opacity(dimmed ? PileBlockView.dimmed : 1)
        .animation(Motion.curve(Motion.fade), value: dimmed)
        .accessibilityLabel(SystemDataTone.detail(block).accessibilityLabel)
        .accessibilityHint(SystemDataTone.detail(block).accessibilityHelp)
    }

    @ViewBuilder private var label: some View {
        let big = size.width >= 200 && size.height >= 140
        if PileArrangement.fits(CGRect(origin: .zero, size: size)) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(block.title).font(TypeStyle.medium).lineLimit(size.height >= 96 ? 2 : 1).truncationMode(.tail)
                Text(Format.bytes(block.bytes))
                    .font(big ? Fonts.display(size: PileBlockView.bigFigure).monospacedDigit() : TypeStyle.emphasis.monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if size.height >= 96 && size.width >= 120 {
                    HStack {
                        Spacer(minLength: 0)
                        Image(systemName: block.glyph).font(.system(size: big ? 28 : 15, weight: .medium)) // off-scale: the block's glyph
                    }
                }
            }
            .foregroundStyle(SystemDataTone.label(block.kind))
            .padding(size.height >= 72 ? Space.s : Space.xs)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

/// The Map's hatch: diagonal stripes 10 pt apart and 4 pt wide, white at 32 %, drawn in the block's own shape.
struct Hatch: View {
    var body: some View {
        Canvas { ctx, size in
            var p = Path()
            var x = -size.height
            while x < size.width {
                p.move(to: CGPoint(x: x, y: size.height))
                p.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 10
            }
            ctx.stroke(p, with: .color(.white.opacity(0.32)), lineWidth: 4)
        }
        .allowsHitTesting(false)
    }
}

/// A cause too small for a named block: a pill with its tone as a dot, its name and its figure. A pill: one of the
/// corner rule's two exceptions.
struct SystemDataChip: View {
    var block: SystemDataModel.Block
    var dimmed: Bool
    var press: (String) -> Void
    var hovering: ((Bool) -> Void)? = nil

    var body: some View {
        PressButton(action: { press(block.id) }) {
            // The same measures as Junk's chips, so the arrangement's widths hold.
            HStack(spacing: 6) {
                Circle().fill(SystemDataTone.tone(block.kind)).frame(width: PileChip.swatch, height: PileChip.swatch)
                Text(block.title).font(TypeStyle.medium).foregroundStyle(Palette.text).lineLimit(1)
                Text(Format.bytes(block.bytes)).font(TypeStyle.amount).foregroundStyle(Palette.secondaryText).lineLimit(1)
            }
            .padding(.horizontal, PileChip.pad)
            .frame(height: Size.control)
            .background(Palette.box, in: Capsule())
            .fixedSize()
            .contentShape(Capsule())
        }
        .focusEffectDisabled()
        .onHover { hovering?($0) }
        .onDisappear { hovering?(false) }
        .opacity(dimmed ? PileBlockView.dimmed : 1)
        .accessibilityLabel("\(block.title), \(Format.bytes(block.bytes))")
    }
}

extension SystemDataTone {
    /// What the detail line and VoiceOver say about a block of System Data.
    static func detail(_ b: SystemDataModel.Block) -> DetailInfo {
        let kind: String, sentence: String
        switch b.kind {
        case .cause: kind = "Part of System Data"; sentence = "Press it to see what it is."
        case .other: kind = "Named files"; sentence = "Files oort clean names that fit no cause here."
        case .unexplained: kind = "Not explained"; sentence = "Press it to see why."
        }
        return DetailInfo(id: b.id, name: b.title, kind: kind, sentence: sentence, size: Format.bytes(b.bytes),
                          chip: tone(b.kind), hatched: b.kind == .unexplained)
    }
}

/// The detail line under System Data's blocks.
struct SystemDataDetailLine: View {
    var model: SystemDataModel
    var blocks: [SystemDataModel.Block]

    var body: some View {
        DetailLine(info: model.hovered.flatMap { id in blocks.first { $0.id == id } }.map(SystemDataTone.detail),
                   hint: "Point at a block to see what it is")
    }
}
