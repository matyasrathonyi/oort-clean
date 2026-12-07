// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Tune up, as a state of the Overview's pane (no tab of its own, no card over the picture): a grid of task tiles in
// three bands, what runs as you, what asks for an administrator's password, and what opens macOS's own place. A tile
// is the task's mark, its title and its one sentence, and the whole tile is the button. Its state is drawn on it: a
// lock or an arrow at rest, a ring while it runs, a check or the attention mark after, with how it ended in the
// sentence's place. A tile's size never changes with its state. No filled button: nothing here is the page's one
// action.

import OortCleanCore
import SwiftUI

struct TuneUpView: View {
    var app: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var model: TuneUpModel { app.tuneUp }

    var body: some View {
        Stage(title: "Tune up", figure: nil, sentence: nil) {
            if let list = model.list {
                StageScroll(content: VStack(alignment: .leading, spacing: Space.l) {
                    // Three bands, set apart by space alone (docs/DESIGN.md, Tune up).
                    ForEach(TuneUpTask.Kind.allCases, id: \.self) { k in
                        let entries = list.entries(k)
                        if !entries.isEmpty {
                            TileGrid(minWidth: TuneUpTile.minWidth, spacing: Space.s) {
                                ForEach(entries) { e in TuneUpTile(model: model, entry: e) }
                            }
                        }
                    }
                })
            } else {
                StageCalm(symbol: .attention, line: "The list of tasks could not be read, so nothing runs here.")
            }
        } quiet: {
            QuietButton(title: "Back") { withAnimation(Motion.reveal(reduceMotion: reduceMotion)) { model.close() } }
        } filled: {
            EmptyView()
        }
    }
}

/// Equal tiles in as many columns as fit at `minWidth`, filling the width, in rows.
struct TileGrid: Layout {
    var minWidth: CGFloat
    var spacing: CGFloat

    private func columns(_ width: CGFloat) -> Int { max(1, Int((width + spacing) / (minWidth + spacing))) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? minWidth
        let cols = columns(width), rows = (subviews.count + cols - 1) / cols
        let h = subviews.first?.sizeThatFits(.unspecified).height ?? 0
        return CGSize(width: width, height: rows == 0 ? 0 : CGFloat(rows) * h + CGFloat(rows - 1) * spacing)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let cols = columns(bounds.width)
        let w = ((bounds.width - CGFloat(cols - 1) * spacing) / CGFloat(cols)).rounded(.down)
        let h = subviews.first?.sizeThatFits(.unspecified).height ?? 0
        for (i, s) in subviews.enumerated() {
            let x = bounds.minX + CGFloat(i % cols) * (w + spacing), y = bounds.minY + CGFloat(i / cols) * (h + spacing)
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: w, height: h))
        }
    }
}

/// One task as a tile: its mark, its title, its sentence, and its state in the top corner. The whole tile is the
/// button; pressing it does exactly what the row's button did before.
struct TuneUpTile: View {
    var model: TuneUpModel
    var entry: TuneUpEntry
    @State private var hover = false
    @FocusState private var focused: Bool

    static let minWidth: CGFloat = 200 // off-scale: two lines of a sentence at the least window, two columns
    static let radius: CGFloat = Radius.box
    /// The sentence keeps two lines whatever it says, so a tile never grows when its words change.
    static let lines = 2

    var body: some View {
        let state = model.state(entry.id)
        let enabled = model.canPress(entry.id)
        let lit = enabled && (hover || focused)
        let line = Self.line(entry, state)
        // A tile that is running or has run keeps its mark and title at full strength while the other tiles wait:
        // only a tile at rest dims.
        let strong = enabled || state != .rest
        PressButton(target: .none, action: { Task { await model.press(entry.id) } }) {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(alignment: .center, spacing: 0) {
                    Icon(Self.mark(entry.id), size: Self.markText) // alone: the tile's picture, above its words
                        .foregroundStyle(strong ? Palette.graphite : Palette.disabledText)
                    Spacer(minLength: Space.xs)
                    TuneUpCorner(kind: entry.kind, state: state, enabled: enabled)
                }
                .frame(height: Icon.box(Self.markText))
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(entry.title).font(TypeStyle.medium)
                        .foregroundStyle(strong ? Palette.text : Palette.disabledText)
                        .lineLimit(1).truncationMode(.tail)
                    Text(line.text).font(TypeStyle.body)
                        // How a run ended keeps its colour while another task runs; only the resting words dim.
                        .foregroundStyle(strong ? line.tone : Palette.disabledText)
                        .lineLimit(Self.lines, reservesSpace: true).truncationMode(.tail)
                        .contentTransition(.opacity)
                }
            }
            .padding(Space.s)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: Self.radius, style: .continuous).fill(Palette.box))
            .blockHighlight(lit, radius: Self.radius, ink: Palette.text)
            .contentShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
            .animation(Motion.curve(Motion.fade), value: state)
        }
        .focusEffectDisabled()
        .focused($focused)
        .disabled(!enabled)
        .onHover { hover = $0 }
        .helpIfAny(Self.help(entry, state))
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(entry.button.replacingOccurrences(of: "\u{2026}", with: "") + ", " + entry.title)
        .accessibilityValue(Self.spoken(state))
        .accessibilityHint(entry.sentence + (entry.kind == .administrator ? " Asks for an administrator's password." : ""))
    }

    /// The mark's text size: drawn at 24 pt, the set's own grid.
    static let markText: CGFloat = 17

    /// The sentence's place: the task's sentence, or how its last run ended.
    static func line(_ e: TuneUpEntry, _ s: TuneUpModel.RowState) -> (text: String, tone: Tone) {
        switch s {
        case .rest, .running: (e.sentence, Palette.secondaryText)
        case .done(let t): (t, Palette.safe)
        case .failed(let t): (t, Palette.problem)
        }
    }

    /// On hover: the whole of a reason that may not fit, what a tile with a lock asks, where a guide goes.
    static func help(_ e: TuneUpEntry, _ s: TuneUpModel.RowState) -> String? {
        switch s {
        case .failed(let t): return t
        case .done(let t): return t
        default: break
        }
        switch e.kind {
        case .administrator: return "Asks for an administrator's password."
        case .guide: return e.button
        case .plain: return nil
        }
    }

    static func spoken(_ s: TuneUpModel.RowState) -> String {
        switch s {
        case .rest: ""
        case .running: "Running"
        case .done(let t): t
        case .failed(let t): t
        }
    }

    /// Each task's mark, from the oort set.
    static func mark(_ t: TuneUpTask) -> OortIcon {
        switch t {
        case .restartFinder: .folder
        case .restartDock: .apps
        case .resetQuickLook: .image
        case .clearFontCaches: .caches
        case .verifyDisk: .drive
        case .flushDNS: .globe
        case .emptyDiskCache: .memory
        case .rebuildSpotlight: .search
        case .openDiskUtility: .tools
        case .openSpotlightSettings: .settings
        case .openLoginItems: .clock
        }
    }
}

/// The tile's corner: what kind of task it is at rest (a lock: asks for a password; an arrow: opens macOS's own
/// place), a ring while it runs, and how it ended. One fixed square, so nothing moves when it changes.
struct TuneUpCorner: View {
    var kind: TuneUpTask.Kind
    var state: TuneUpModel.RowState
    var enabled: Bool
    static let text: CGFloat = 13
    static var side: CGFloat { Icon.box(text) }

    var body: some View {
        ZStack {
            switch state {
            case .running: TuneUpRing()
            case .done: Icon(.done, size: Self.text).foregroundStyle(Palette.safe) // alone: the tile's corner state
            case .failed: Icon(.attention, size: Self.text).foregroundStyle(Palette.problem) // alone: the tile's corner state
            case .rest:
                switch kind {
                case .administrator: Icon(.encrypted, size: Self.text).foregroundStyle(enabled ? Palette.secondaryText : Palette.disabledText) // alone: the tile's corner state
                case .guide: Icon(.arrowRight, size: Self.text).foregroundStyle(enabled ? Palette.secondaryText : Palette.disabledText) // alone: the tile's corner state
                case .plain: EmptyView()
                }
            }
        }
        .frame(width: Self.side, height: Self.side)
        .transition(.opacity)
        .accessibilityHidden(true)
    }
}

/// A task running: an arc turning on a faint track, the size of the state coins. Still under Reduce Motion and off
/// screen.
struct TuneUpRing: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.live) private var live
    @State private var turned = false
    static let diameter: CGFloat = 14 // off-scale: the state coin's ink (radius 9 of 24) at 13 pt text
    static let width: CGFloat = 2     // the set's one weight

    var body: some View {
        // A circle: the pill-and-circle exception of the corner rule.
        ZStack {
            Circle().stroke(Palette.secondaryText.opacity(0.25), lineWidth: Self.width)
            Circle().trim(from: 0, to: 0.3)
                .stroke(Palette.press, style: StrokeStyle(lineWidth: Self.width, lineCap: .round))
                .rotationEffect(.degrees(turned ? 270 : -90))
        }
        .frame(width: Self.diameter, height: Self.diameter)
        .onAppear {
            guard live, !reduceMotion else { return }
            withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) { turned = true }
        }
    }
}

/// The way into Tune up from the Overview's Details: one quiet chip with the set's wrench.
struct TuneUpEntryRow: View {
    var app: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Chip(title: "Tune up", symbol: .tools) {
            withAnimation(Motion.reveal(reduceMotion: reduceMotion)) { app.tuneUp.open() }
        }
        .accessibilityLabel("Tune up")
        .accessibilityHint("Opens small things macOS can do. Nothing runs until you press a task.")
    }
}
