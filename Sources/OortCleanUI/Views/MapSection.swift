// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import SwiftUI

/// The Overview's picture: the trail when the Map is inside a block (or in Details), and the Map. Nothing floats over
/// the Map: the block under the pointer lights up and the detail line under it tells about it (`MapDetailLine`).
/// It is the same view in every state of the Overview's stage, so the Map's own motion carries a clean.
struct MapSection: View {
    var app: AppModel
    /// The Map shown: the Overview's own, or a view's with its files lit (`AppModel.shownMap`).
    var map: MapModel
    var showTrail: Bool
    static let mapHeight: CGFloat = 420 // off-scale: the Map's height on the Overview at rest, in the 660 pt window
    static let reviewHeight: CGFloat = 200 // off-scale: the Map's height above the exact list
    static let compactHeight: CGFloat = 260 // off-scale: the Map's height above a clean's result and meter
    static let leastHeight: CGFloat = 120 // off-scale: the Map above a list in a short window

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if showTrail { trail.transition(.opacity) }
            ZStack(alignment: .topLeading) {
                if map.tree == nil {
                    // Before a scan, the quiet box the Map will fill, its size kept so nothing moves when the Map arrives.
                    // While the disk is read the Map comes at its first sizes, a sixth of a second in, with the used space
                    // not read yet as an outline: the box shows no breathing outlines before it (docs/DESIGN.md section 4).
                    StageCalm(symbol: .drive, line: app.overview.isScanning ? "Reading the disk."
                              : app.overview.overview == nil ? CanGo.Press.overview : "Nothing to draw.", blocks: false)
                }
                MapCanvas(model: map)
            }
        }
    }

    /// The Map's height in each state of a clean, for the 660 pt window and the offscreen films.
    static func mapHeight(_ pane: CleanPaneState) -> CGFloat {
        switch pane {
        case .none: mapHeight
        case .review: reviewHeight
        case .result: compactHeight
        }
    }

    // MARK: trail

    private var trail: some View {
        let t = map.trail
        return TextLine(face: .medium, spacing: Space.xxs) {
            ForEach(Array(t.enumerated()), id: \.element.id) { i, step in
                if i > 0 {
                    MarkGlyph(icon: .chevron, face: TextFace.medium.chevron, tone: Palette.secondaryText).markBeside(.medium)
                }
                if i == t.count - 1 {
                    Text(step.name).font(TypeStyle.medium).foregroundStyle(Palette.text).lineLimit(1)
                } else {
                    TrailButton(title: step.name) { map.zoom(to: step.id) }
                }
            }
            Spacer(minLength: Space.m)
            // The way back, one level per press (Escape and a swipe right too); the trail's first step goes home.
            if t.count > 1 {
                TrailButton(title: "Back") { map.zoomOut() }
            }
        }
        .frame(height: Size.textRow)
        .animation(Motion.curve(Motion.fade), value: t.map(\.id))
    }

}

/// The Overview's Details under the Map: the legend with the sentence about the orange mark.
struct MapDetails: View {
    var app: AppModel
    private var map: MapModel { app.map }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            legend
        }
    }

    // MARK: legend

    private var legend: some View {
        // The hatched swatch and the held one show only while that block is on the Map, so every colour drawn is named
        // and no name stands for a block that is not there.
        let kinds: [MapKind] = [.yourFiles, .apps, .developer, .system, .canGo]
            + ((map.tree?.bytes(of: .notVisible) ?? 0) > 0 ? [.notVisible] : [])
            + ((map.tree?.bytes(of: .held) ?? 0) > 0 ? [.held] : [])
        let half = (kinds.count + 1) / 2
        return VStack(alignment: .leading, spacing: Space.xxs) {
        // One row when it fits, else two, so a narrow window never cuts a name or widens the page.
        ViewThatFits(in: .horizontal) {
            legendRow(kinds)
            VStack(alignment: .leading, spacing: Space.xxs) {
                legendRow(Array(kinds.prefix(half)))
                legendRow(Array(kinds.dropFirst(half)))
            }
        }
        .accessibilityElement(children: .combine)
        if app.junk.total > 0 {
            Text("Orange is what goes, marked where it is too small to draw.")
                .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
        }
        }
    }

    private func legendRow(_ kinds: [MapKind]) -> some View {
        HStack(spacing: Space.m) {
            ForEach(kinds, id: \.self) { k in
                HStack(spacing: Space.xs) {
                    Swatch(kind: k)
                    Text(legendText(k)).font(TypeStyle.body).foregroundStyle(Palette.secondaryText).lineLimit(1).fixedSize()
                }
            }
        }
        .fixedSize()
    }
}

/// One line under the Overview's Map when the person's own files are the largest part of the disk and little can be
/// cleaned: the offer of oort with their true size (SPEC section 7). Quiet: a sentence and a quiet button, in the place the access line
/// takes when part of the disk is not looked at. Pressing it opens the offer's pane as a state of the Overview.
struct OwnFilesLine: View {
    var app: AppModel
    var bytes: Int64

    var body: some View {
        // In a narrow window the sentence goes and the button stays whole: neither ends in a stump.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.s) {
                Text("Your own files take the most room on this disk.")
                    .font(TypeStyle.body).foregroundStyle(Palette.secondaryText).lineLimit(1).fixedSize()
                Spacer(minLength: Space.m)
                button
            }
            HStack(spacing: Space.s) {
                Spacer(minLength: 0)
                button
            }
        }
        .frame(height: Size.control)
        .onAppear { app.files.offerAppeared() }
    }

    private var button: some View {
        QuietButton(title: OortOffer.title(bytes)) {
            app.files.showOffer(bytes)
        }
        .fixedSize()
    }
}

/// The legend's short names. The detail line and VoiceOver use the long ones.
func legendText(_ k: MapKind) -> String {
    switch k {
    case .developer: "Developer"
    case .system: "System"
    case .notVisible: "Needs access"
    case .held: "Held"
    default: kindText(k)
    }
}

/// A legend swatch: the kind's colour, striped where no app can see inside.
struct Swatch: View {
    var kind: MapKind
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { ctx, size in
            ctx.withCGContext { cg in
                let r = CGRect(origin: .zero, size: size)
                let path = blockPath(r, 3)
                cg.addPath(path)
                cg.setFillColor(MapTones.color(Category.fill(kind, step: 0, dark: scheme == .dark)))
                cg.fillPath()
                if kind == .notVisible {
                    cg.addPath(path); cg.clip()
                    cg.setStrokeColor(MapTones.stripe(dark: scheme == .dark)); cg.setLineWidth(2)
                    var x = -size.height
                    while x < size.width { cg.move(to: CGPoint(x: x, y: size.height)); cg.addLine(to: CGPoint(x: x + size.height, y: 0)); x += 5 }
                    cg.strokePath()
                }
            }
        }
        .frame(width: Size.swatch, height: Size.swatch)
    }
}

/// A step of the trail that goes back to it.
struct TrailButton: View {
    var title: String
    var action: () -> Void
    @State private var hover = false

    var body: some View {
        PressButton(action: action) {
            Text(title).font(TypeStyle.medium).foregroundStyle(Palette.press).lineLimit(1)
                .opacity(hover ? 0.8 : 1)
                .animation(Motion.curve(Motion.hover), value: hover)
                // At least 24 pt high and a little wider than its word, so the pointer does not have to aim.
                .padding(.horizontal, Space.xxs)
                .frame(minHeight: 24)
                .contentShape(Rectangle())
        }
        .helpIfAny(title)
        .onHover { hover = $0 }
    }
}

/// The detail line under a Map: the block under the pointer, and nothing at rest (its height stays). It reads the
/// Map's hover itself, so a new block draws this row again and nothing else of the page.
struct MapDetailLine<Rest: View>: View {
    var map: MapModel
    /// The detail for the block pointed at; nil: the block's own words.
    var detail: ((MapHover) -> DetailInfo)? = nil
    @ViewBuilder var rest: Rest

    var body: some View {
        DetailLine(info: map.hover.map { detail?($0) ?? $0.detail }) { rest }
    }
}

extension MapDetailLine where Rest == EmptyView {
    init(map: MapModel) {
        self.init(map: map) { EmptyView() }
    }
}

/// The row under the Overview's Map, in the place of the access line and the offer of oort: while a block is pointed
/// at it tells about the block; otherwise it shows the access line or the offer when one applies, else, in Details,
/// the way into Tune up (`tuneUp`), else nothing. One height whichever shows, so nothing on the stage moves.
struct OverviewDetailLine: View {
    var app: AppModel
    /// Details is open on Everything: the row at rest holds the Tune up chip when nothing else takes it.
    var tuneUp = false

    /// True when the row at rest holds nothing of its own: no access line, no offer.
    static func isFree(_ app: AppModel) -> Bool { !showsAccess(app) && app.ownFilesOffer == nil }

    /// The access line names what a scan did not look at, so it waits for a scan: before one there is no hatched part.
    static func showsAccess(_ app: AppModel) -> Bool {
        AccessLine.shows(app.access) && (app.scanAsked || app.overview.overview != nil)
    }

    var body: some View {
        MapDetailLine(map: app.map, detail: app.overviewDetail) {
            if Self.showsAccess(app) {
                // Part of the disk not looked at: one sentence and the way back to the choice (SPEC section 8).
                AccessLine(access: app.access)
                    // The line keeps its own side padding from the earlier layout; the stage's edge is the column's.
                    .padding(.horizontal, -Space.m)
            } else if let own = app.ownFilesOffer {
                // The person's own files fill the disk: one quiet line offering oort (SPEC section 7).
                OwnFilesLine(app: app, bytes: own)
                    .transition(.opacity)
            } else if tuneUp {
                // Details' first control, in the row the Map leaves under it, so the room below is the lists'.
                TuneUpEntryRow(app: app)
            }
        }
    }
}
