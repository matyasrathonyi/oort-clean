// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The stage (docs/DESIGN.md section 8). Every tab, and every step of a clean, is drawn on the same stage: the tab's
// name and one big figure at the top left, at most one sentence, the picture filling the middle, quiet controls at
// the lower left and the one filled button at the lower right. The filled button is in the same place on every tab
// and in every state, so the hand learns it once.

import SwiftUI

/// The stage's own sizes. Not gaps: gaps come from `Space`.
public enum StageMetrics {
    /// The headline figure: Funnel Display, tabular digits.
    public static let figureSize: CGFloat = 40 // off-scale: the stage's one big figure
    public static let figureLine: CGFloat = 46 // off-scale: its line height
    /// How far a stage moves when a tab changes, with the crossfade.
    public static let tabShift: CGFloat = 12 // off-scale: the tab change's travel
}

/// The headline figure: a value that rolls its digits when it changes, and a short qualifier beside it.
struct StageFigure: Equatable {
    var text: String
    /// The number behind `text`, so the roll knows which way to go.
    var value: Double
    var qualifier: String = ""
    /// Offscreen moments of a roll: the text it rolls from and how far it has rolled (0 to 1). Nil in the app.
    var rollFrom: String? = nil
    var rolled: Double? = nil
}

/// A tab's stage.
struct Stage<Picture: View, Quiet: View, Filled: View>: View {
    var title: String
    var figure: StageFigure?
    var sentence: String?
    /// A second, quieter line: a figure's provenance ("From the scan of 14:02. Updating.") or a problem.
    var note: String? = nil
    var noteTone: Tone = Palette.secondaryText
    /// A mark beside the title once a result has settled (the freed check), from 0 to 1.
    var settle: Double? = nil
    @ViewBuilder var picture: Picture
    @ViewBuilder var quiet: Quiet
    @ViewBuilder var filled: Filled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.bottom, Space.l)
            picture
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            HStack(spacing: Space.xs) {
                quiet
                Spacer(minLength: Space.m)
                filled
            }
            .frame(height: Size.control)
            .padding(.top, Space.l)
        }
        // No cap on the width: the picture scales with the window, so a wide window has no dead band.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, Space.xxl)
        .padding(.top, Space.l)
        .padding(.bottom, Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            HStack(spacing: Space.xs) {
                Text(title).font(TypeStyle.heading).foregroundStyle(Palette.secondaryText)
                    .accessibilityAddTraits(.isHeader)
                if let settle {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: TypeStyle.headingSize))
                        .foregroundStyle(Palette.safe)
                        .opacity(settle)
                        .scaleEffect(0.7 + 0.3 * settle)
                        .accessibilityHidden(true)
                }
            }
            if let figure {
                HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                    figureText(figure)
                    if !figure.qualifier.isEmpty {
                        Text(figure.qualifier).font(TypeStyle.sentence).monospacedDigit().foregroundStyle(Palette.secondaryText)
                            .lineLimit(1)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if let sentence {
                Text(sentence).font(TypeStyle.body).monospacedDigit().foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
            }
            if let note {
                Text(note).font(TypeStyle.body).monospacedDigit().foregroundStyle(noteTone)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
    }

    @ViewBuilder private func figureText(_ f: StageFigure) -> some View {
        let font = Fonts.display(size: StageMetrics.figureSize).monospacedDigit()
        if let from = f.rollFrom, let p = f.rolled {
            RollingText(from: from, to: f.text, progress: p, font: font, lineHeight: StageMetrics.figureLine)
                .foregroundStyle(Palette.text)
        } else {
            Text(f.text).font(font).foregroundStyle(Palette.text)
                .frame(height: StageMetrics.figureLine)
                .contentTransition(reduceMotion ? .opacity : .numericText(value: f.value))
                .animation(Motion.curve(Motion.roll), value: f.value)
        }
    }
}

/// The picture's ground where a tab has nothing to draw yet, or nothing left: a quiet block with one glyph and one
/// line. An empty state is still a picture on the stage, never a blank page.
struct StageCalm: View {
    var symbol: String
    var line: String
    /// A ring of blocks around the glyph, faint, so the empty stage still reads as made of blocks.
    var blocks = true

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Radius.box, style: .continuous).fill(Palette.box)
            if blocks { CalmBlocks().padding(Space.l) }
            // The glyph and the line on one plate of the window's ground, so the outlines never cross the words.
            VStack(spacing: Space.s) {
                Image(systemName: symbol).font(.system(size: 26, weight: .medium)) // off-scale: the calm glyph
                    .foregroundStyle(Palette.secondaryText)
                    .frame(height: 40) // off-scale: the glyph's line
                Text(line).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 320) // off-scale: the calm line's measure
            }
            .padding(Space.l)
            .background(Palette.windowGround, in: RoundedRectangle(cornerRadius: Radius.box, style: .continuous))
            .padding(Space.l)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A faint, fixed pack of empty blocks: the outline of a picture that is not there.
private struct CalmBlocks: View {
    var body: some View {
        GeometryReader { geo in
            let rects = PileLayout.squarify([5, 3, 2, 2, 1, 1], in: CGRect(origin: .zero, size: geo.size), gap: Space.xs)
            ZStack(alignment: .topLeading) {
                ForEach(Array(rects.enumerated()), id: \.offset) { _, r in
                    RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
                        .strokeBorder(Palette.quietEdgeBox, lineWidth: 1)
                        .frame(width: r.width, height: r.height)
                        .offset(x: r.minX, y: r.minY)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// What scrolls under a stage's picture: a scroll view in the app; off screen, the top of it, clipped, so a long list
/// never pushes the stage's header or buttons.
struct StageScroll<Content: View>: View {
    var content: Content
    @Environment(\.live) private var live

    var body: some View {
        if live {
            ScrollView { content }.scrollIndicators(.automatic)
        } else {
            GeometryReader { _ in content.frame(maxWidth: .infinity, alignment: .topLeading) }.clipped()
        }
    }
}
