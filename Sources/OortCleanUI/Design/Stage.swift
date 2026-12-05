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
    /// The least room a list in the middle keeps when the window is short: about two rows, so it still reads as a list
    /// that scrolls.
    public static let listLeast: CGFloat = 88 // off-scale: two rows and a gap
}

extension View {
    /// A band of the stage's middle with a height of its own (the Map above a list, the pile as a strip, the meter):
    /// its full height when there is room, down to `least` when the window is short, so the list below and the
    /// buttons keep their place. Nil: the band takes all the room there is.
    @ViewBuilder func stageBand(_ height: CGFloat?, least: CGFloat) -> some View {
        if let height {
            frame(minHeight: min(least, height), maxHeight: height).layoutPriority(1)
        } else {
            frame(maxHeight: .infinity)
        }
    }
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
    @Environment(\.stageProbe) private var probe
    @Environment(\.live) private var live

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                // Words only, nothing to press: a press on them is the title bar's.
                .allowsHitTesting(false)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, Space.l)
                // The header and the band above it are the window's title bar: drag to move, double click to zoom.
                .background { if live { WindowDragArea().padding(.top, -Space.l).padding(.horizontal, -Space.xxl) } }
                .layoutPriority(1)
                .probed(probe, .header)
            // The middle takes what the header and the buttons leave, at any window size; what is longer scrolls
            // inside it (StageScroll). The window never grows to fit it (WindowShell.swift).
            picture
                .probed(probe, .pictureContent)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
                .probed(probe, .picture)
            // A place with no buttons (Settings) has no button row, so its list runs to the stage's foot.
            if !(Quiet.self == EmptyView.self && Filled.self == EmptyView.self) {
                HStack(spacing: Space.xs) {
                    quiet
                    Spacer(minLength: Space.m)
                    // The filled button always says its whole name; the quiet controls take what is left.
                    filled.fixedSize().layoutPriority(1)
                }
                .frame(height: Size.control)
                .padding(.top, Space.l)
                .layoutPriority(1)
                .probed(probe, .buttons)
            }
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

/// Where a stage's header and button row were laid out, in the hosting view's coordinates. Tests put one in the
/// environment to check that both stay inside the window at every size; the app has none.
@MainActor public final class StageProbe {
    /// The header, the anchored button row, the middle's room, what the middle's content took of it, and the detail
    /// line under the picture.
    public enum Part: Sendable { case header, buttons, picture, pictureContent, detail }
    public private(set) var frames: [Part: CGRect] = [:]
    /// Every tick row drawn, by its id: its frame, and whether it can be ticked (TickRow.swift).
    public private(set) var rows: [String: (frame: CGRect, enabled: Bool)] = [:]
    /// Every tick row's press target, by the row's id: the area a click reaches.
    public private(set) var targets: [String: CGRect] = [:]
    public init() {}
    func record(_ p: Part, _ r: CGRect) { frames[p] = r }
    func recordRow(_ id: String, _ r: CGRect, enabled: Bool) { rows[id] = (r, enabled) }
    func recordTarget(_ id: String, _ r: CGRect) { targets[id] = r }
    public func reset() { frames = [:]; rows = [:]; targets = [:] }
}

extension EnvironmentValues {
    @Entry public var stageProbe: StageProbe? = nil
}

extension View {
    @ViewBuilder func probed(_ probe: StageProbe?, _ part: StageProbe.Part) -> some View {
        if let probe {
            onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { r in MainActor.assumeIsolated { probe.record(part, r) } }
        } else {
            self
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
        Group {
            if live {
                ScrollView { content }.scrollIndicators(.automatic)
            } else {
                GeometryReader { _ in content.frame(maxWidth: .infinity, alignment: .topLeading) }.clipped()
            }
        }
        .frame(minHeight: StageMetrics.listLeast)
    }
}

extension CleanParts {
    /// True when a list shares the stage's middle with the picture during a clean: the exact list, or the list of
    /// what went (asked for, or shown because there is no meter). The same condition the pages use to show it. Only
    /// then does the picture above keep a band of its own; otherwise it fills the room (docs/DESIGN.md section 8).
    func listBelow(showList: Bool, capacity: Int64?) -> Bool {
        plan != nil || ((showList || (isFreed && meter(capacity: capacity) == nil)) && !rows.isEmpty)
    }
}
