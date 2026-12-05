// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import SwiftUI

/// The Overview's picture: the trail when the Map is inside a block (or in Details), and the Map with its hover card.
/// It is the same view in every state of the Overview's stage, so the Map's own motion carries a clean.
struct MapSection: View {
    var app: AppModel
    var showTrail: Bool
    static let mapHeight: CGFloat = 420 // off-scale: the Map's height on the Overview at rest, in the 660 pt window
    static let reviewHeight: CGFloat = 200 // off-scale: the Map's height above the exact list
    static let compactHeight: CGFloat = 260 // off-scale: the Map's height above a clean's result and meter
    static let leastHeight: CGFloat = 120 // off-scale: the Map above a list in a short window

    private var map: MapModel { app.map }

    var body: some View {
        let pane = CleanPaneState(app.junk.step)
        VStack(alignment: .leading, spacing: Space.s) {
            if showTrail { trail.transition(.opacity) }
            ZStack(alignment: .topLeading) {
                if map.tree == nil {
                    StageCalm(symbol: "internaldrive", line: app.overview.isScanning || app.overview.overview == nil
                              ? "Reading the disk." : "Nothing to draw.")
                }
                MapCanvas(model: map)
                if let h = map.hover, !pane.isActive { HoverCard(hover: h) }
            }
            .animation(Motion.curve(Motion.hover), value: map.hover)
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
        return HStack(spacing: Space.xxs) {
            ForEach(Array(t.enumerated()), id: \.element.id) { i, step in
                if i > 0 {
                    Image(systemName: "chevron.right")
                        .font(.system(size: TypeStyle.bodySize - 3, weight: .semibold))
                        .foregroundStyle(Palette.secondaryText)
                }
                if i == t.count - 1 {
                    Text(step.name).font(TypeStyle.medium).foregroundStyle(Palette.text).lineLimit(1)
                } else {
                    TrailButton(title: step.name) { map.zoom(to: step.id) }
                }
            }
            Spacer(minLength: Space.m)
            // Escape goes back from anywhere in the window, unless a step of a clean is open.
            Button("Back") { map.zoomOut() }
                .keyboardShortcut(.escape, modifiers: [])
                .disabled(t.count < 2 || app.junk.step != .none)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
            // The way back, one level per press (Escape and a swipe right too); the trail's first step goes home.
            if t.count > 1 {
                TrailButton(title: "Back") { map.zoomOut() }
            } else {
                Text("Press a block to go inside it").font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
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
        VStack(alignment: .leading, spacing: Space.xxs) {
        HStack(spacing: Space.m) {
            ForEach([MapKind.yourFiles, .apps, .developer, .system, .canGo, .notVisible], id: \.self) { k in
                HStack(spacing: Space.xs) {
                    Swatch(kind: k)
                    Text(legendText(k)).font(TypeStyle.body).foregroundStyle(Palette.secondaryText).lineLimit(1).fixedSize()
                }
            }
            if (map.tree?.bytes(of: .held) ?? 0) > 0 {
                HStack(spacing: Space.xs) {
                    Swatch(kind: .held)
                    Text(legendText(.held)).font(TypeStyle.body).foregroundStyle(Palette.secondaryText).lineLimit(1).fixedSize()
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        if app.junk.total > 0 {
            Text("Orange is what goes, marked where it is too small to draw.")
                .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
        }
        }
    }
}

/// One line under the Overview's Map when the person's own files are the largest part of the disk and little can be
/// cleaned: the offer of oort with their true size (SPEC section 7). Quiet: a sentence and a quiet button, in the place the access line
/// takes when part of the disk is not looked at. Pressing it opens the offer's pane in Files.
struct OwnFilesLine: View {
    var app: AppModel
    var bytes: Int64

    var body: some View {
        HStack(spacing: Space.s) {
            Text("Your own files take the most room on this disk.")
                .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
            Spacer(minLength: Space.m)
            QuietButton(title: OortOffer.title(bytes)) {
                app.tab = .files
                app.files.showOffer(bytes)
            }
            .onAppear { app.files.offerAppeared() }
        }
        .frame(height: Size.control)
    }
}

/// The legend's short names. The hover card and VoiceOver use the long ones.
func legendText(_ k: MapKind) -> String {
    switch k {
    case .developer: "Developer"
    case .system: "System"
    case .notVisible: "Not visible"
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
        }
        .onHover { hover = $0 }
    }
}

/// The card beside the pointer: the block's name, size, and where to deal with it.
struct HoverCard: View {
    var hover: MapHover
    static let width: CGFloat = 240 // off-scale: the card's width

    var body: some View {
        GeometryReader { geo in
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                    Text(hover.name).font(TypeStyle.emphasis).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: Space.xs)
                    Text(hover.size).font(TypeStyle.amount)
                }
                HStack(spacing: Space.xs) {
                    Swatch(kind: hover.kind)
                    Text(kindText(hover.kind)).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                }
                if !hover.place.isEmpty {
                    Text(hover.place).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(Space.s)
            .frame(width: Self.width, alignment: .leading)
            .background(Palette.lifted, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
            .shadow(color: .black.opacity(0.16), radius: Space.xs, y: Space.xxs) // off-scale: a shadow
            .offset(x: min(max(0, hover.point.x + Space.m), geo.size.width - Self.width),
                    y: hover.point.y + Space.m + 120 > geo.size.height ? max(0, hover.point.y - 120) : hover.point.y + Space.m)
            .allowsHitTesting(false)
            .transition(.opacity)
            .id(hover.id)
        }
    }
}
