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
    /// An app's icon on the title's line of its page.
    public static let titleImageSide: CGFloat = 22 // off-scale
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
    /// An image before the title, when the stage is one thing's own (an app's page: its icon).
    var titleImage: Image? = nil
    /// How far the page's scan is, for the indicator under the header (`ScanBar`). Nil: a stage that never scans.
    var scan: (@MainActor () -> ScanReading)? = nil
    @ViewBuilder var picture: Picture
    @ViewBuilder var quiet: Quiet
    @ViewBuilder var filled: Filled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.stageProbe) private var probe
    @Environment(\.live) private var live
    @Environment(\.stageRoll) private var roll

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                // The scan's indicator in the gap under the header's last line: it takes no room, so nothing moves when
                // it comes or goes (docs/DESIGN.md section 4, "A scan").
                .overlay(alignment: .bottomLeading) {
                    if let scan {
                        // A line of no height on the header's foot, and the bar hung from it, the gap below.
                        Color.clear.frame(height: 0)
                            .overlay(alignment: .topLeading) {
                                ScanBar(state: scan)
                                    .probed(probe, .scanBar)
                                    .padding(.top, ScanBarMetrics.gap)
                                    .fixedSize()
                            }
                    }
                }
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
        VStack(alignment: .leading, spacing: 0) {
            TextLine(face: .heading, spacing: Space.xs) {
                if let titleImage {
                    titleImage.resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                        .frame(width: StageMetrics.titleImageSide, height: StageMetrics.titleImageSide)
                        .markBeside(.heading)
                        .accessibilityHidden(true)
                }
                // A step of a page changes its words in place (`Swap`): the old leave before the new arrive.
                Swap(title) { t in Text(t).foregroundStyle(Palette.secondaryText) }
                    .accessibilityAddTraits(.isHeader)
                if let settle {
                    MarkGlyph(icon: .done, face: .heading, tone: Palette.safe)
                        .opacity(settle)
                        .scaleEffect(0.7 + 0.3 * settle)
                        .markBeside(.heading)
                        .accessibilityHidden(true)
                        // It settles in from its own progress; it leaves with the title it stands beside (`Swap`).
                        .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(SwapTiming.out)))
                }
            }
            // The figure, the sentence and the note are always there, as words or as nothing, so one that goes and
            // comes back within a step (a result's sentence, then a scan's) swaps instead of cutting. Each keeps the
            // gap above it inside, so nothing takes room when it is nothing.
            Swap(figure, key: { $0.map { SwapKey.figure($0.text) } ?? AnyHashable(0) }) { f in
                if let f {
                    // The figure and its caption on one baseline. A number rolls to a new number; a figure that
                    // becomes words swaps (`SwapKey.figure`). The caption swaps on its own, so a figure that stays
                    // while its words change (Review's "chosen of ...") stays.
                    TextLine(face: .figure, spacing: Space.xs) {
                        figureText(f)
                        Swap(f.qualifier, key: SwapKey.qualifier) { q in
                            if !q.isEmpty {
                                Text(q).font(TypeStyle.sentence).monospacedDigit().foregroundStyle(Palette.secondaryText)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .padding(.top, Space.xxs)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityHidden(figure == nil)
            Swap(sentence) { t in
                if let t {
                    Text(t).font(TypeStyle.body).monospacedDigit().foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, Space.xxs)
                }
            }
            Swap(note) { t in
                if let t {
                    Text(t).font(TypeStyle.body).monospacedDigit().foregroundStyle(noteTone)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, Space.xxs)
                }
            }
        }
    }

    @ViewBuilder private func figureText(_ f: StageFigure) -> some View {
        let font = Fonts.display(size: StageMetrics.figureSize).monospacedDigit()
        if let from = f.rollFrom ?? roll?.from, let p = f.rolled ?? roll?.rolled {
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
    public enum Part: Sendable { case header, buttons, picture, pictureContent, detail, scanBar, card }
    public private(set) var frames: [Part: CGRect] = [:]
    /// Every tick row drawn, by its id: its frame, and whether it can be ticked (TickRow.swift).
    public private(set) var rows: [String: (frame: CGRect, enabled: Bool)] = [:]
    /// Every tick row's press target, by the row's id: the area a click reaches.
    public private(set) var targets: [String: CGRect] = [:]
    /// Every Settings switch, by its row's id (TickRow.swift, `SwitchRowLayout`).
    public private(set) var switches: [String: CGRect] = [:]
    /// Every mark placed beside text, and every line of text and marks (MarkText.swift), in window points.
    public var marks: [MarkSample] { markOrder.compactMap { markByKey[$0] } }
    public var lines: [CGRect] { lineOrder.compactMap { lineByKey[$0] } }
    /// Every quiet button drawn (Controls.swift): its title, its frame in window points and whether it can be pressed.
    public var quietButtons: [QuietButtonSample] { buttonOrder.compactMap { buttonByKey[$0] } }
    // By the view that recorded it: a view's last frame replaces the ones its layout passed through.
    private var markByKey: [UUID: MarkSample] = [:], markOrder: [UUID] = []
    private var lineByKey: [UUID: CGRect] = [:], lineOrder: [UUID] = []
    private var buttonByKey: [UUID: QuietButtonSample] = [:], buttonOrder: [UUID] = []
    /// Every app tile drawn, by its app's path (AppsView.swift): its frame, whether it shows a size, and its name's lines.
    public private(set) var appTiles: [String: AppTileSample] = [:]
    public init() {}
    func record(_ p: Part, _ r: CGRect) { frames[p] = r }
    func recordRow(_ id: String, _ r: CGRect, enabled: Bool) { rows[id] = (r, enabled) }
    func recordTarget(_ id: String, _ r: CGRect) { targets[id] = r }
    func recordSwitch(_ id: String, _ r: CGRect) { switches[id] = r }
    func recordMark(_ key: UUID, _ m: MarkSample) { if markByKey.updateValue(m, forKey: key) == nil { markOrder.append(key) } }
    func recordLine(_ key: UUID, _ r: CGRect) { if lineByKey.updateValue(r, forKey: key) == nil { lineOrder.append(key) } }
    func recordAppTile(_ id: String, _ t: AppTileSample) { appTiles[id] = t }
    func recordButton(_ key: UUID, _ b: QuietButtonSample) { if buttonByKey.updateValue(b, forKey: key) == nil { buttonOrder.append(key) } }
    /// Forgets a quiet button that left the window, so `quietButtons` lists only what is drawn.
    func forgetButton(_ key: UUID) { buttonByKey[key] = nil; buttonOrder.removeAll { $0 == key } }
    public func reset() {
        frames = [:]; rows = [:]; targets = [:]; switches = [:]; markByKey = [:]; markOrder = []; lineByKey = [:]; lineOrder = []
        buttonByKey = [:]; buttonOrder = []; appTiles = [:]
    }
}

extension EnvironmentValues {
    @Entry public var stageProbe: StageProbe? = nil
    /// An offscreen film's moment of the headline's roll, for a figure that changes many times in a row (`ScanFilm`).
    @Entry var stageRoll: StageRoll? = nil
}

/// The text the headline rolls from and how far it has rolled, 0 to 1.
struct StageRoll: Equatable {
    var from: String
    var rolled: Double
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

/// The picture's ground where a tab has nothing to draw yet, or nothing left. While something is read, the outlines
/// of the blocks that will come, drawn straight on the box, fill in turn, with one mark and one plain line in the
/// largest. Empty or failed, the mark and the line alone, centred on the plain box: outlines with nothing coming read
/// as boxes inside a box. No plate under the words, so there is no card on the box (docs/DESIGN.md section 8). The
/// box keeps its size in every state, so nothing moves when reading ends. A state where nothing is ever read (Files
/// before a folder is chosen) hugs its words instead, so the box is not hollow.
struct StageCalm: View {
    var symbol: OortIcon
    var line: String
    /// The outlines of the blocks to come, drawn only while something is read. Off: never.
    var blocks = true
    /// Whether something is being read, so the outlines fill in turn while the person waits. Nil: a line that says
    /// it is reading or looking ("Reading the disk.", "Looking for what rebuilds by itself.") is one.
    var reading: Bool? = nil
    /// The box takes the height of the mark and the line, with the usual inner spacing, instead of the room it is
    /// given. Only for a state where nothing is ever read, so no outlines and no wait.
    var hugs = false

    private var isReading: Bool { reading ?? (line.hasPrefix("Reading") || line.hasPrefix("Looking")) }

    var body: some View {
        if hugs {
            CalmWords(symbol: symbol, line: line, fills: false)
                .padding(Space.m)
                .background(Palette.box, in: RoundedRectangle(cornerRadius: Radius.box, style: .continuous))
                .accessibilityElement(children: .combine)
                .accessibilityLabel(line)
        } else {
            filling
        }
    }

    private var filling: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Radius.box, style: .continuous).fill(Palette.box)
            GeometryReader { geo in
                if geo.size.height < CalmLayout.leastForWords {
                    // Too short for the mark above its line (a list kept at two rows): the mark beside the line, no
                    // outlines.
                    MarkText(face: .body) {
                        MarkGlyph(icon: symbol, face: .body, tone: Palette.secondaryText)
                    } words: {
                        Text(line).foregroundStyle(Palette.secondaryText).lineLimit(1)
                    }
                    .padding(.horizontal, Space.m)
                    .frame(width: geo.size.width, height: geo.size.height)
                } else {
                    tall(geo.size)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(line)
    }

    /// The mark above its line, in the block on top of the outlines while something is read.
    private func tall(_ size: CGSize) -> some View {
        let inner = CGRect(origin: .zero, size: size).insetBy(dx: Space.m, dy: Space.m)
        let rects = blocks && isReading ? CalmLayout.blocks(in: inner) : []
        let words = rects.first ?? inner
        return ZStack(alignment: .topLeading) {
            ForEach(Array(rects.enumerated()), id: \.offset) { i, r in
                CalmBlock(index: i, reading: isReading)
                    .frame(width: r.width, height: r.height)
                    .offset(x: r.minX, y: r.minY)
            }
            CalmWords(symbol: symbol, line: line)
                .frame(width: words.width, height: words.height)
                .offset(x: words.minX, y: words.minY)
        }
    }
}

/// Where the calm outlines go: one wide block on top, which holds the words, and a row of smaller blocks under it,
/// largest first, as a pile looks before it is read. A box too short for the row keeps the top block alone.
enum CalmLayout {
    /// The row's blocks, as shares of its width.
    static let row: [CGFloat] = [4, 3, 2, 1]
    /// Below this height the mark sits beside its line instead of above it, without outlines: the mark's line, the
    /// gap, one line of text and the padding around them.
    static let leastForWords: CGFloat = 104 // off-scale
    /// Below this height the row is dropped.
    static let leastForRow: CGFloat = 150 // off-scale: room for the words' block and a row of blocks

    static func blocks(in r: CGRect) -> [CGRect] {
        guard r.width > 0, r.height > 0 else { return [] }
        guard r.height >= leastForRow else { return [r] }
        let gap = Space.xs
        let top = (r.height - gap) * 0.58
        var out = [CGRect(x: r.minX, y: r.minY, width: r.width, height: top)]
        let y = r.minY + top + gap, h = r.maxY - y
        let room = r.width - gap * CGFloat(row.count - 1)
        let total = row.reduce(0, +)
        var x = r.minX
        for share in row {
            let w = (room * share / total).rounded()
            out.append(CGRect(x: x, y: y, width: min(w, r.maxX - x), height: h))
            x += w + gap
        }
        return out
    }
}

/// One outline. While something is being read it fills a little and empties again, each block a beat after the one
/// before: opacity only. Still with Reduce Motion and off screen, where the blocks show one fixed moment of it.
private struct CalmBlock: View {
    var index: Int
    var reading: Bool
    @State private var lit = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.live) private var live

    static let beat = 0.18 // off-scale: the delay from one block to the next
    static let breath = 0.9 // off-scale: a breath, as the waiting dot's

    private var fill: Double {
        guard reading else { return 0 }
        if !live || reduceMotion { return [1, 0.6, 0.3, 0.15, 0][min(index, 4)] }
        return lit ? 1 : 0
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
        shape.fill(Palette.quietEdgeBox).opacity(0.45 * fill)
            .overlay(shape.strokeBorder(Palette.quietEdgeBox, lineWidth: 1))
            .onAppear { start() }
            .onChange(of: reading) { start() }
            .accessibilityHidden(true)
    }

    private func start() {
        guard live, !reduceMotion else { return }
        if reading {
            withAnimation(.easeInOut(duration: Self.breath).repeatForever(autoreverses: true).delay(Double(index) * Self.beat)) { lit = true }
        } else {
            withAnimation(Motion.curve(Motion.fade)) { lit = false }
        }
    }
}

/// The mark and the one line, centred in the block that holds them.
private struct CalmWords: View {
    var symbol: OortIcon
    var line: String
    /// Fill the block it is given; off, take the height of the mark and the line.
    var fills = true

    var body: some View {
        VStack(spacing: Space.s) {
            Icon(symbol, size: 26) // alone: the calm glyph, above its line; off-scale
                .foregroundStyle(Palette.secondaryText)
                .frame(height: 40) // off-scale: the glyph's line
            Text(line).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 320) // off-scale: the calm line's measure
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, maxHeight: fills ? .infinity : nil)
    }
}

/// What scrolls under a stage's picture: a scroll view in the app; off screen, the top of it, clipped, so a long list
/// never pushes the stage's header or buttons.
struct StageScroll<Content: View>: View {
    var content: Content
    @Environment(\.live) private var live

    /// Content that goes on below the stage's middle fades out over this height above the button row, instead of being
    /// cut flat; the content ends with the same room, so scrolled to its end nothing of it is faded.
    static var fade: CGFloat { Space.m }
    /// The scroller's lane: the scroll view reaches this far into the stage's margin, past the content's right edge,
    /// and the content keeps its width, so the scroller runs beside what scrolls and never over it, and the content
    /// stays in line with the header and the button row (the owner, 2026-12-08: "looks weird that the scrollbar is
    /// covering it"). The scroller measures 17 pt in a hosted window, overlay or legacy (`AppTileNamesTests`).
    static var gutter: CGFloat { Space.l }

    var body: some View {
        Group {
            if live {
                ScrollView { content.padding(.bottom, Self.fade).padding(.trailing, Self.gutter) }
                    .scrollIndicators(.automatic)
                    .mask { fadeMask }
                    .padding(.trailing, -Self.gutter)
            } else {
                GeometryReader { _ in content.padding(.bottom, Self.fade).frame(maxWidth: .infinity, alignment: .topLeading) }.clipped()
                    .mask { fadeMask }
            }
        }
        .frame(minHeight: StageMetrics.listLeast)
    }

    private var fadeMask: some View {
        VStack(spacing: 0) {
            Color.black
            LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: Self.fade)
        }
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
