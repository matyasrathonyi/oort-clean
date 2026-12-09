// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import AppKit
import OortCleanCore
import SwiftUI

extension EnvironmentValues {
    /// True inside a box, so quiet controls take the box's tones.
    @Entry var onBox: Bool = false
    /// False when a page is drawn off screen: no scroll views and no system material.
    @Entry var live: Bool = true
}

/// The tonal box: radius 16, side padding 16, top and bottom 12, no border.
struct Box<Content: View>: View {
    var tone: Tone = Palette.box
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tone, in: RoundedRectangle(cornerRadius: Radius.box, style: .continuous))
            .environment(\.onBox, true)
    }
}

/// A section's heading, with an amount or a control at its end. Over a box its words line up with the rows' words
/// inside it (`Space.m` in); over cards or blocks, which carry their words on their own fill, it lines up with
/// their edges (`inset: 0`).
struct SectionHeading<Trailing: View>: View {
    var title: String
    var inset: CGFloat = Space.m
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
            Text(title).font(TypeStyle.heading).foregroundStyle(Palette.text)
            Spacer(minLength: Space.m)
            trailing
        }
        .padding(.horizontal, inset)
    }
}

extension SectionHeading where Trailing == EmptyView {
    init(title: String, inset: CGFloat = Space.m) { self.init(title: title, inset: inset) { EmptyView() } }
}

/// A quiet button: a raised pill, one control high.
struct QuietButton: View {
    var title: String
    var enabled = true
    var action: () -> Void
    @Environment(\.onBox) private var onBox
    @Environment(\.stageProbe) private var probe
    @State private var hover = false
    @State private var probeKey = UUID()

    var body: some View {
        PressButton(action: action) {
            Text(title)
                .font(TypeStyle.body)
                .foregroundStyle(enabled ? Palette.text : Palette.disabledText)
                .padding(.horizontal, Space.s)
                .capsCentred(.body, height: Size.control)
                .background(Capsule().fill(onBox ? Palette.quietFillBox : Palette.quietFillWindow))
                .overlay(Capsule().strokeBorder(onBox ? Palette.quietEdgeBox : Palette.quietEdgeWindow, lineWidth: 1))
                // A shadow's blur and offset, not gaps.
                .shadow(color: Palette.quietShadow.color(.light).opacity(enabled ? 1 : 0), radius: 1, y: 1)
                .opacity(hover && enabled ? 0.85 : 1)
                .animation(Motion.curve(Motion.hover), value: hover)
                .contentShape(Capsule())
        }
        .focusEffectDisabled()
        .disabled(!enabled)
        .onHover { hover = $0 }
        .modifier(QuietButtonProbe(probe: probe, key: probeKey, title: title, enabled: enabled))
    }
}

/// A quiet button as the tests' probe saw it drawn: its title, its frame in window points and whether it can be pressed.
public struct QuietButtonSample: Sendable {
    public var title: String
    public var frame: CGRect
    public var enabled: Bool
}

/// Reports a quiet button to the tests' probe. Nothing in the app.
private struct QuietButtonProbe: ViewModifier {
    var probe: StageProbe?
    var key: UUID
    var title: String
    var enabled: Bool
    @State private var frame: CGRect?
    func body(content: Content) -> some View {
        if let probe {
            content
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { r in
                    MainActor.assumeIsolated {
                        frame = r
                        probe.recordButton(key, QuietButtonSample(title: title, frame: r, enabled: enabled))
                    }
                }
                .onChange(of: enabled) { _, e in
                    if let frame { probe.recordButton(key, QuietButtonSample(title: title, frame: frame, enabled: e)) }
                }
                .onDisappear { probe.forgetButton(key) }
        } else {
            content
        }
    }
}

/// The one filled blue button of a screen. Return presses it (DESIGN.md section 9), except where one press removes
/// files at once with no list before it (Junk's and the Overview's Clean): there `returnKey` is false.
struct FilledButton: View {
    var title: String
    var enabled = true
    var returnKey = true
    var action: () -> Void
    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        PressButton(action: action) {
            // Its figure rolls as ticks change, like the headline's; a new name ("Clean" to "Done") swaps (`Swap`).
            Swap(title, key: SwapKey.title) { t in
                Text(t)
                    .font(TypeStyle.emphasis)
                    .monospacedDigit()
                    .contentTransition(reduceMotion ? .opacity : .numericText())
                    .animation(Motion.curve(Motion.roll), value: t)
            }
                .foregroundStyle(enabled ? Palette.pressLabel : Palette.disabledText)
                .padding(.horizontal, Space.m)
                .capsCentred(.emphasis, height: Size.control)
                .background(Capsule().fill(enabled ? Palette.press : Palette.disabledFill))
                .opacity(hover && enabled ? 0.9 : 1)
                .animation(Motion.curve(Motion.hover), value: hover)
                .contentShape(Capsule())
        }
        .focusEffectDisabled()
        .disabled(!enabled)
        .onHover { hover = $0 }
        .keyboardShortcut(returnKey && enabled ? .defaultAction : nil)
    }
}

/// A checkbox on its own: off, on, or partly on. A row with a tick is a `TickRow`, where the whole row is the
/// target; this is for a tick beside another control (a group's header, whose name opens the group). Its target is
/// a full control high and wide, never only the 14 pt box.
struct CheckBox: View {
    enum State { case off, on, mixed }
    var state: State
    var enabled = true
    /// What VoiceOver reads: what the tick is for.
    var label: String = ""
    var refusal: String? = nil
    var action: () -> Void
    @State private var hover = false

    var body: some View {
        PressButton(target: .standard, action: action) {
            CheckMark(state: state, enabled: enabled)
                .frame(width: Size.control, height: Size.control)
                .background(RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
                    .fill(Palette.text).opacity(hover && enabled ? 0.06 : 0))
                .contentShape(Rectangle())
        }
        .focusEffectDisabled()
        .disabled(!enabled)
        .onHover { hover = $0 }
        .helpIfAny(enabled ? nil : refusal)
        .accessibilityLabel(label.isEmpty ? "Tick" : label)
        .accessibilityValue(state.spoken)
        .accessibilityAddTraits(.isToggle)
    }
}

/// One part of a bar.
struct BarSegment: Identifiable {
    var id: String
    var tone: Tone
    var bytes: Int64
}

/// A pill bar: a track with round fills set 3 inside it. The last part may be the track itself (free space).
struct PillBar: View {
    var parts: [BarSegment]
    var total: Int64
    var height: CGFloat = Size.bar

    var body: some View {
        GeometryReader { geo in
            let inner = max(0, geo.size.width - 2 * Radius.barInset)
            HStack(spacing: 0) {
                ForEach(parts) { p in
                    Rectangle().fill(p.tone)
                        .frame(width: total > 0 ? inner * CGFloat(Double(p.bytes) / Double(total)) : 0)
                }
                Spacer(minLength: 0)
            }
            .frame(width: inner, height: max(0, height - 2 * Radius.barInset))
            .clipShape(Capsule())
            .padding(Radius.barInset)
        }
        .frame(height: height)
        .background(Capsule().fill(Palette.track))
    }
}

/// A legend line: a swatch, a name and a size at the right.
struct LegendRow: View {
    var tone: Tone?
    var title: String
    var amount: String

    var body: some View {
        TextLine(face: .body, spacing: Space.xs) {
            Circle()
                .fill(tone.map { AnyShapeStyle($0) } ?? AnyShapeStyle(Palette.track))
                .overlay(Circle().strokeBorder(Palette.quietEdgeBox, lineWidth: tone == nil ? 1 : 0))
                .frame(width: Size.swatch, height: Size.swatch)
                .markBeside(.body)
            Text(title).font(TypeStyle.body).foregroundStyle(Palette.text)
            Spacer(minLength: Space.m)
            Text(amount).font(TypeStyle.amount).foregroundStyle(Palette.text)
        }
        .frame(height: Size.textRow - Space.xxs)
    }
}

/// A page: its title at the left with actions at the right, then the content in one column.
struct Page<Actions: View, Content: View, Footer: View>: View {
    var title: String
    @ViewBuilder var actions: Actions
    @ViewBuilder var content: Content
    /// The page's buttons, anchored at the bottom: always in the window, whatever scrolls above them.
    @ViewBuilder var footer: Footer
    @Environment(\.live) private var live
    @Environment(\.stageProbe) private var probe

    var body: some View {
        let column = VStack(alignment: .leading, spacing: Space.xl) { content }
            .frame(maxWidth: Size.column, alignment: .leading)
            .padding(.horizontal, Space.xxl)
            .padding(.bottom, Space.l)
            .frame(maxWidth: .infinity)
        VStack(alignment: .leading, spacing: Space.l) {
            HStack(alignment: .center, spacing: Space.xs) {
                Text(title).font(TypeStyle.title).foregroundStyle(Palette.text)
                Spacer(minLength: Space.m)
                actions
            }
            .frame(height: Size.titleBar)
            .frame(maxWidth: Size.column)
            .padding(.horizontal, Space.xxl)
            .padding(.top, Space.s)
            .frame(maxWidth: .infinity)
            // The title row is the window's title bar: drag to move, double click to zoom (WindowDrag.swift).
            .background { if live { WindowDragArea() } }
            .layoutPriority(1)
            .probed(probe, .header)
            Group {
                if live {
                    ScrollView { column }.scrollIndicators(.automatic)
                } else {
                    // Off screen the column keeps its own height, as in the scroll view, and the window cuts it.
                    GeometryReader { _ in column.fixedSize(horizontal: false, vertical: true) }.clipped()
                }
            }
            .frame(minHeight: 0, maxHeight: .infinity)
            if Footer.self != EmptyView.self {
                HStack(spacing: Space.xs) { footer }
                    .frame(height: Size.control)
                    .frame(maxWidth: Size.column)
                    .padding(.horizontal, Space.xxl)
                    .padding(.bottom, Space.l)
                    .frame(maxWidth: .infinity)
                    .layoutPriority(1)
                    .probed(probe, .buttons)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

extension Page where Footer == EmptyView {
    init(title: String, @ViewBuilder actions: () -> Actions, @ViewBuilder content: () -> Content) {
        self.init(title: title, actions: actions, content: content, footer: { EmptyView() })
    }
}

extension EnvironmentValues {
    /// True while the pointer is on the row around this content (`TickRow` sets it): an `ItemRow` shows its place.
    @Entry var rowHovered = false
}

/// A row's share of its list: a thin bar to the scale of the list's largest row, the chosen part in the colour of
/// what goes, the rest a lighter step of it.
struct RowShare: Equatable {
    var bytes: Int64
    var chosen: Int64
    var largest: Int64

    /// Bars only where sizes differ: more than one row, and the largest at least twice the smallest. Rows of one size
    /// would all draw the same bar, which says nothing.
    static func shows(_ sizes: [Int64]) -> Bool {
        guard sizes.count > 1, let lo = sizes.min(), let hi = sizes.max() else { return false }
        return hi >= 2 * max(lo, 1)
    }
}

extension EnvironmentValues {
    /// True in a list where rows carry a sentence (what a snapshot holds, why an item stays): every bar of the list is
    /// shorter, the same length in each row, so the sentence keeps its key figures.
    @Entry var rowsSpeak = false
}

extension RowShare {
    /// The bar's length in a list whose rows carry sentences: a quarter of the room, between the same least and most.
    static func speakingLength(_ room: CGFloat) -> CGFloat { min(160, max(48, (room * 0.25).rounded())) } // off-scale
}

/// One row of a list, on one line, so rows never overlap at any window size (docs/DESIGN.md section 8, "One row for
/// every list"): a leading mark or app icon, a readable name, quiet words beside it, a share bar where sizes differ,
/// and the amount at the right. `detail` always shows (a reason, what a snapshot holds, a date). `place` (the raw
/// path or identifier behind the name) shows in the same spot only while the pointer is on the row, and whole in the
/// tooltip; the spot is always laid out, so nothing moves when it shows.
struct ItemRow<Leading: View, Trailing: View>: View {
    var title: String
    var detail: String?
    var detailTone: Tone = Palette.secondaryText
    /// The detail is a sentence (why, or what a snapshot holds), not a place: cut short at its end, so its start
    /// stays whole. A place is cut in its middle, so both ends of the path stay.
    var detailIsSentence = false
    var place: String? = nil
    var share: RowShare? = nil
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    @Environment(\.rowHovered) private var rowHovered
    @Environment(\.rowsSpeak) private var rowsSpeak
    @State private var hover = false

    /// The share bar's length for the room of the name and the bar: none without a share, shorter where rows speak.
    private var barLength: (CGFloat) -> CGFloat {
        guard share != nil else { return { _ in 0 } }
        if rowsSpeak { return { room in RowShare.speakingLength(room) } }
        return { room in ShareLine.length(room) }
    }

    var body: some View {
        let quiet = detail ?? ((hover || rowHovered) ? place : nil)
        let tip: String = [title, detail, place].compactMap { $0 }.joined(separator: "\n")
        // One line on the name's baseline: the leading mark centred on its capitals in the icon's column, the size and
        // any control at the end on the same baseline (MarkText.swift).
        TextLine(face: .body, spacing: Space.xs) {
            leading.markBeside(.body, column: Size.icon)
            NameAndBar(bar: barLength) {
                HStack(spacing: Space.xs) {
                    Text(title).font(TypeStyle.body).foregroundStyle(Palette.text).lineLimit(1).truncationMode(.middle)
                        .layoutPriority(1)
                    Text(quiet ?? " ").font(TypeStyle.body).foregroundStyle(detail == nil ? Palette.secondaryText : detailTone)
                        .lineLimit(1).truncationMode(detail != nil && detailIsSentence ? .tail : .middle)
                        .opacity(quiet == nil ? 0 : 1)
                        .animation(Motion.curve(Motion.hover), value: quiet == nil)
                    Spacer(minLength: 0)
                }
                if let share { ShareLine(found: share.bytes, chosen: share.chosen, total: share.largest) }
            }
            trailing
        }
        .frame(minHeight: Size.textRow)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        // A name or a place cut short shows whole on hover.
        .help(tip)
    }
}

/// The head of a group in a list: the group's mark, its name, and its place once, for every row under it.
struct ListGroupHeader: View {
    var mark: OortIcon?
    var title: String
    var place: String? = nil
    var placeTone: Tone = Palette.secondaryText

    var body: some View {
        TextLine(face: .medium, spacing: Space.xs) {
            if let mark {
                MarkGlyph(icon: mark, face: .body, tone: Palette.text).markBeside(.body, column: Size.icon)
            }
            Text(title).font(TypeStyle.medium).foregroundStyle(Palette.text).lineLimit(1).layoutPriority(1)
            if let place {
                Text(place).font(TypeStyle.body).foregroundStyle(placeTone).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .frame(height: Size.textRow)
        .help(place ?? "")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A row's leading mark: the app's own icon when the row belongs to an app on this Mac, else a quiet glyph.
struct RowMark: View {
    var name: ReadableName? = nil
    var glyph: OortIcon? = nil
    var tone: Tone = Palette.secondaryText
    @Environment(\.appIcons) private var icons

    var body: some View {
        Group {
            if let n = name, let url = n.app, let image = icons.icon(Self.bundle(n, url)) {
                Image(nsImage: image).resizable().interpolation(.high)
            } else if let glyph {
                MarkGlyph(icon: glyph, face: .body, tone: tone)
            } else {
                Color.clear
            }
        }
        .frame(width: Size.icon, height: Size.icon)
        .accessibilityHidden(true)
    }

    /// What the icon source needs to find an app's icon: its place and its name.
    static func bundle(_ n: ReadableName, _ url: URL) -> AppBundle {
        AppBundle(path: url.path, bundleId: n.bundleId ?? "", name: n.name, version: nil, teamId: nil, groupIds: [], nestedIds: [],
                  executables: [], fromAppStore: false, hasSystemExtension: false, movable: false, moveBlock: nil,
                  identity: ItemIdentity(device: 0, inode: 0, type: .directory, size: 0, mtimeNanos: 0))
    }
}

extension View {
    /// Draws the view as it will be drawn off screen: no scroll views and no system material.
    public func drawnOffscreen() -> some View { environment(\.live, false) }
}

/// A quiet chip: a name with an optional figure, and an optional press. A pill (the pill exception of the corner
/// rule). Made for the simple state of a page, where a folder or a filter is one chip, not a row of a list.
struct Chip: View {
    var title: String
    var detail: String? = nil
    var symbol: OortIcon? = nil
    var action: (() -> Void)? = nil
    @State private var hover = false

    var body: some View {
        let label = TextLine(face: .medium, spacing: Space.xxs) {
            if let symbol { MarkText(symbol, title, face: .medium) } else { Text(title) }
            if let detail { Text(detail).font(TypeStyle.amount).foregroundStyle(Palette.secondaryText) }
        }
        .foregroundStyle(action == nil ? Palette.text : Palette.press)
        .padding(.horizontal, Space.s)
        .capsCentred(.medium, height: Size.control)
        .background(Capsule().fill(Palette.box))
        .opacity(hover ? 0.85 : 1)
        if let action {
            PressButton(action: action) { label }.onHover { hover = $0 }
        } else {
            label
        }
    }
}
