// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import SwiftUI

/// The top of the Overview: free space and what can go, the trail, the Map with its hover card, and the legend. A
/// clean's review and result are states of this same pane.
struct MapSection: View {
    var app: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static let mapHeight: CGFloat = 420 // off-scale: the Map's height
    static let compactHeight: CGFloat = 240 // off-scale: the Map's height beside a clean's list or result

    private var map: MapModel { app.map }

    var body: some View {
        let pane = CleanPaneState(app.junk.step)
        let detail = app.overview.detail
        VStack(alignment: .leading, spacing: Space.s) {
            if !pane.isActive { header }
            // The trail shows in Details, and whenever the Map is inside a block so the way back is always there.
            if !pane.isActive && (detail || map.trail.count > 1) { trail }
            ZStack(alignment: .topLeading) {
                if map.tree == nil {
                    RoundedRectangle(cornerRadius: Radius.small, style: .continuous).fill(Palette.box)
                    Text(app.overview.isScanning || app.overview.overview == nil ? "Reading the disk" : "Nothing to draw")
                        .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                MapCanvas(model: map)
                if let h = map.hover, !pane.isActive { HoverCard(hover: h) }
            }
            .frame(height: Self.mapHeight(pane))
            .animation(Motion.curve(Motion.hover), value: map.hover)
            switch pane {
            case .none:
                // Part of the disk not looked at: one sentence and the way back to the choice (SPEC section 8).
                AccessLine(access: app.access)
                if detail {
                    Group {
                        legend
                        ownFilesLine
                    }
                    .transition(.opacity)
                }
            case .review(let plan): CleanReview(model: app.junk, plan: plan).padding(.horizontal, Space.m)
            case .result(let step):
                CleanResult(model: app.junk, step: step, capacity: app.overview.overview?.volume.totalCapacity)
                    .padding(.horizontal, Space.m)
            }
        }
    }

    /// The Map keeps its place in every state, so its motion carries on; beside a clean's list or result it is
    /// shorter, and the pane fits the window without scrolling.
    static func mapHeight(_ pane: CleanPaneState) -> CGFloat { pane.isActive ? compactHeight : mapHeight }

    // MARK: header

    private var header: some View {
        let o = app.overview.overview
        let free = map.free ?? o?.volume.available ?? 0
        let canGo = app.junk.total
        return HStack(alignment: .center, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                    Text(Format.bytes(free)).font(TypeStyle.figure)
                        .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(free)))
                        .animation(Motion.curve(Motion.roll), value: free)
                    Text("free of \(Format.bytes(o?.volume.totalCapacity ?? 0))").font(TypeStyle.amount)
                        .foregroundStyle(Palette.secondaryText)
                }
                Text(canGoLine(canGo)).font(TypeStyle.body).monospacedDigit().foregroundStyle(Palette.secondaryText)
                    .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(canGo)))
                    .animation(Motion.curve(Motion.roll), value: canGo)
                if let at = app.overview.savedAt {
                    // The saved Map is shown at once at launch; it says quietly that it is from an earlier scan.
                    Text("From the scan of \(Format.when(at, now: app.overview.services.now())). Updating.")
                        .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                        .transition(.opacity)
                }
            }
            Spacer(minLength: Space.m)
            FilledButton(title: canGo > 0 ? "Clean \(Format.bytes(canGo))" : "Clean", enabled: app.junk.canClean) {
                app.junk.askToClean()
            }
        }
        .padding(.horizontal, Space.m)
    }

    private func canGoLine(_ b: Int64) -> String {
        switch app.junk.phase {
        case .ready where b > 0: return "\(Format.bytes(b)) can go without losing anything."
        case .ready where app.junk.found > 0: return "Nothing is ticked in Junk."
        case .ready: return "Nothing left that rebuilds by itself."
        case .failed: return "The rules could not run, so nothing is marked to go."
        default: return "Looking for what can go"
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
            Text(t.count > 1 ? "Esc or swipe right to go back" : "Press a block to go inside it")
                .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
        }
        .frame(height: Size.textRow)
        .padding(.horizontal, Space.m)
        .animation(Motion.curve(Motion.fade), value: t.map(\.id))
    }

    // MARK: the own-files line (SPEC section 7)

    /// One line when a person's own files are the largest part of the disk: the offer of oort with their true size.
    @ViewBuilder private var ownFilesLine: some View {
        if app.files.offerEnabled, let tree = map.tree {
            let own = tree.bytes(of: .yourFiles)
            let largest = MapKind.allCases.filter { $0 != .yourFiles }.map { tree.bytes(of: $0) }.max() ?? 0
            if own > 0 && own > largest {
                HStack(spacing: Space.s) {
                    Text("Your own files take the most room: \(Format.bytes(own)).")
                        .font(TypeStyle.body).monospacedDigit().foregroundStyle(Palette.secondaryText)
                    Spacer(minLength: Space.m)
                    QuietButton(title: OortOffer.title(own)) {
                        app.tab = .files
                        app.files.showOffer(own)
                    }
                    .onAppear { app.files.offerAppeared() }
                }
                .padding(.horizontal, Space.m)
            }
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
        .padding(.horizontal, Space.m)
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
        Button(action: action) {
            Text(title).font(TypeStyle.medium).foregroundStyle(Palette.press).lineLimit(1)
                .opacity(hover ? 0.8 : 1)
                .animation(Motion.curve(Motion.hover), value: hover)
        }
        .buttonStyle(PressStyle())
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
