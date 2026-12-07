// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The sidebar and the change of tab (docs/DESIGN.md section 8). Each tab's glyph sits on a small squircle in the
// colour of what the tab is about; Junk carries what can go, live, at the right of its row. The selection is one
// block that slides between rows on the stage spring. A tab change moves the new stage 12 pt into place while the
// old one fades; with Reduce Motion both only fade.

import SwiftUI

extension Tab {
    /// The colour of the tab's squircle: the category the tab shows. The Overview is the whole disk, drawn in the
    /// system colour.
    var category: MapKind {
        switch self {
        case .overview: .system
        case .junk: .canGo
        case .files: .yourFiles
        case .apps: .apps
        }
    }

    var index: Int { Tab.allCases.firstIndex(of: self) ?? 0 }
}

extension EnvironmentValues {
    /// A fixed moment of a tab change for the offscreen renders: the tab before, and seconds since the press.
    @Entry var tabStill: TabStill? = nil
}

public struct TabStill: Equatable, Sendable {
    public var from: Tab
    public var t: Double
    public init(from: Tab, t: Double) { self.from = from; self.t = t }
}

struct Sidebar: View {
    @Bindable var model: AppModel
    @Environment(\.live) private var live
    @Environment(\.tabStill) private var still
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static let glyphBlock: CGFloat = 22 // off-scale: the tab's squircle
    static let glyphRadius: CGFloat = 6 // off-scale: its corner, continuous

    private var rowStep: CGFloat { Size.sidebarRow + Space.xxs }

    var body: some View {
        // The tabs at the top; Settings alone at the panel's foot, set apart by the room between (as in oort).
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                // The selection: one block that slides between rows, Settings' row included.
                RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
                    .fill(Palette.sidebarSelected)
                    .frame(height: Size.sidebarRow)
                    .offset(y: selectionY(height: geo.size.height))
                    .animation(reduceMotion ? .easeOut(duration: Motion.fade)
                               : .interpolatingSpring(mass: 1, stiffness: SceneMotion.omega * SceneMotion.omega / (Motion.slowdown * Motion.slowdown),
                                                      damping: 2 * SceneMotion.omega / Motion.slowdown),
                               value: model.place)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    ForEach(Tab.allCases) { t in row(.tab(t)) }
                    Spacer(minLength: 0)
                    row(.settings)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .padding(.horizontal, Space.xs)
        .padding(.top, Size.titleBar)
        .padding(.bottom, Space.xs)
        .frame(maxHeight: .infinity, alignment: .top)
        .background {
            if live {
                SidebarMaterial().clipShape(RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: Radius.small, style: .continuous).fill(Palette.sidebarMaterial)
            }
        }
    }

    /// Where the selection is: at its row, or between rows at a still's moment.
    private func selectionY(height: CGFloat) -> CGFloat {
        if model.settingsOpen { return max(0, height - Size.sidebarRow) }
        let to = CGFloat(model.tab.index) * rowStep
        guard let s = still else { return to }
        let from = CGFloat(s.from.index) * rowStep
        if reduceMotion { return to }
        return CGFloat(SceneMotion.spring(Double(from), 0, Double(to), s.t).0)
    }

    private func row(_ p: Place) -> some View {
        SidebarRow(place: p, model: model) {
            withAnimation(Motion.curve(Motion.glide)) {
                switch p {
                case .tab(let t): model.select(t)
                case .settings: model.openSettings()
                }
            }
            InputLog.shared.followed(reduceMotion ? String(format: "Tab change: the pages fade, %.0f ms (Reduce Motion)", Motion.fade * 1000)
                                     : String(format: "Tab change: the selection slides on the spring, the page rises over %.0f ms", Motion.glide * 1000))
        }
    }
}

extension Place {
    var title: String {
        switch self {
        case .tab(let t): t.title
        case .settings: "Settings"
        }
    }
    var symbol: OortIcon {
        switch self {
        case .tab(let t): t.symbol
        case .settings: .settings
        }
    }
    /// The squircle's colour. Settings is about no part of the disk, so it takes the neutral graphite of the bars.
    var squircle: Tone {
        switch self {
        case .tab(let t): MapTones.swatch(t.category)
        case .settings: Palette.graphite
        }
    }
    /// The glyph's colour on the squircle.
    var glyphTone: Tone {
        switch self {
        case .tab(let t): Tone(Category.label(on: Category.fill(t.category, step: 0, dark: false)),
                               Category.label(on: Category.fill(t.category, step: 0, dark: true)))
        case .settings: Palette.pressLabel
        }
    }
    var filmID: String {
        switch self {
        case .tab(let t): "tab-\(t.rawValue)"
        case .settings: "settings"
        }
    }
}

/// One row of the sidebar: its squircle, its name, and for Junk what can go. Pressed by a finger over the whole row
/// and half the gap to the next.
struct SidebarRow: View {
    var place: Place
    var model: AppModel
    var action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hover = false

    var body: some View {
        let p = place
        let selected = model.place == p
        PressButton(target: .rows(gap: Space.xxs), action: action) {
            TextLine(face: .medium, spacing: Space.xs) {
                // The plate is the mark beside the name; its glyph is centred in it by its ink.
                ZStack {
                    RoundedRectangle(cornerRadius: Sidebar.glyphRadius, style: .continuous).fill(p.squircle)
                    Icon(p.symbol, size: TypeStyle.bodySize - 1) // alone: a glyph centred in its plate
                        .foregroundStyle(p.glyphTone)
                }
                .frame(width: Sidebar.glyphBlock, height: Sidebar.glyphBlock)
                .markBeside(.medium)
                Text(p.title).foregroundStyle(Palette.text)
                Spacer(minLength: 0)
                if p == .tab(.junk), model.junk.phase == .ready, model.junk.total > 0 {
                    // What can go, live: the same figure as Junk's headline and the Clean button.
                    Text(Format.bytes(model.junk.total)).font(TypeStyle.amount).foregroundStyle(Palette.secondaryText)
                        .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(model.junk.total)))
                        .animation(Motion.curve(Motion.roll), value: model.junk.total)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, Space.xxs + 1) // the squircle sits as far from the row's edge as from its text
            .capsCentred(.medium, height: Size.sidebarRow, horizontal: .leading)
            // Hover: a quiet plate under a row that is not the selected one (the selection block is its own).
            .background(RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
                .fill(Palette.text).opacity(hover && !selected ? 0.05 : 0)
                .animation(Motion.curve(Motion.hover), value: hover))
            .contentShape(Rectangle())
        }
        .onHover { hover = $0 }
        .environment(\.pressFilmID, p.filmID)
        .accessibilityLabel(p == .tab(.junk) && model.junk.total > 0 ? "Junk, \(Format.bytes(model.junk.total)) can go" : p.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The page of the selected place. A new stage rises 12 pt into place while the old one fades.
struct TabPages<Page: View>: View {
    var place: Place
    @ViewBuilder var page: (Place) -> Page
    @Environment(\.tabStill) private var still
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let s = still, .tab(s.from) != place {
            // A still moment: both stages, the old fading out and the new moving in.
            let k = Motion.ease(min(1, s.t / 0.240))
            let dir: CGFloat = 1 // the new stage always rises into place, as in the app
            ZStack(alignment: .top) {
                page(.tab(s.from)).opacity(1 - min(1, 2 * k)).offset(y: reduceMotion ? 0 : -dir * StageMetrics.tabShift * CGFloat(k))
                page(place).opacity(k).offset(y: reduceMotion ? 0 : dir * StageMetrics.tabShift * CGFloat(1 - k))
            }
        } else {
            page(place)
                .id(place)
                .transition(reduceMotion ? .opacity
                            : .asymmetric(insertion: .opacity.combined(with: .offset(y: StageMetrics.tabShift)),
                                         // The old stage leaves in half the time, so the two pictures barely overlap.
                                         removal: .opacity.animation(.easeOut(duration: Motion.glide / 2))))
        }
    }
}

extension Motion {
    /// The ease-out curve cubic-bezier(.16, 1, .3, 1) at `x` (0 to 1), for still moments.
    static func ease(_ x: Double) -> Double {
        let x = min(1, max(0, x))
        if x == 0 || x == 1 { return x }
        let (x1, y1, x2, y2) = (0.16, 1.0, 0.3, 1.0)
        func bx(_ t: Double) -> Double { 3 * (1 - t) * (1 - t) * t * x1 + 3 * (1 - t) * t * t * x2 + t * t * t }
        func by(_ t: Double) -> Double { 3 * (1 - t) * (1 - t) * t * y1 + 3 * (1 - t) * t * t * y2 + t * t * t }
        var lo = 0.0, hi = 1.0
        for _ in 0..<40 { let m = (lo + hi) / 2; if bx(m) < x { lo = m } else { hi = m } }
        return by((lo + hi) / 2)
    }
}
