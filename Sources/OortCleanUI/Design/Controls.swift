// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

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

/// A section's heading, with an amount or a control at its end.
struct SectionHeading<Trailing: View>: View {
    var title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
            Text(title).font(TypeStyle.heading).foregroundStyle(Palette.text)
            Spacer(minLength: Space.m)
            trailing
        }
        .padding(.horizontal, Space.m)
    }
}

extension SectionHeading where Trailing == EmptyView {
    init(title: String) { self.init(title: title) { EmptyView() } }
}

/// A quiet button: a raised pill, one control high.
struct QuietButton: View {
    var title: String
    var enabled = true
    var action: () -> Void
    @Environment(\.onBox) private var onBox
    @State private var hover = false

    var body: some View {
        PressButton(action: action) {
            Text(title)
                .font(TypeStyle.body)
                .foregroundStyle(enabled ? Palette.text : Palette.disabledText)
                .padding(.horizontal, Space.s)
                .frame(height: Size.control)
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
            Text(title)
                .font(TypeStyle.emphasis)
                .monospacedDigit()
                // Its figure rolls as ticks change, like the headline's.
                .contentTransition(reduceMotion ? .opacity : .numericText())
                .animation(Motion.curve(Motion.roll), value: title)
                .foregroundStyle(enabled ? Palette.pressLabel : Palette.disabledText)
                .padding(.horizontal, Space.m)
                .frame(height: Size.control)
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
        HStack(spacing: Space.xs) {
            Circle()
                .fill(tone.map { AnyShapeStyle($0) } ?? AnyShapeStyle(Palette.track))
                .overlay(Circle().strokeBorder(Palette.quietEdgeBox, lineWidth: tone == nil ? 1 : 0))
                .frame(width: Size.swatch, height: Size.swatch)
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

/// A row in a box: a leading mark, a title with a second line, and an amount at the right.
struct ItemRow<Leading: View, Trailing: View>: View {
    var title: String
    var detail: String?
    var detailTone: Tone = Palette.secondaryText
    /// The detail is a sentence (why, or what a snapshot holds), not a place: cut short at its end, so its start
    /// stays whole. A place is cut in its middle, so both ends of the path stay.
    var detailIsSentence = false
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: Space.xs) {
            leading
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(TypeStyle.body).foregroundStyle(Palette.text).lineLimit(1).truncationMode(.middle)
                if let detail {
                    Text(detail).font(TypeStyle.body).foregroundStyle(detailTone).lineLimit(1)
                        .truncationMode(detailIsSentence ? .tail : .middle)
                }
            }
            Spacer(minLength: Space.m)
            trailing
        }
        .frame(minHeight: detail == nil ? Size.textRow : Size.row + Space.xs)
        // A name or a place cut short shows whole on hover.
        .help([title, detail].compactMap { $0 }.joined(separator: "\n"))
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
        let label = HStack(spacing: Space.xxs) {
            if let symbol { Icon(symbol, size: TypeStyle.bodySize - 1) }
            Text(title).font(TypeStyle.medium)
            if let detail { Text(detail).font(TypeStyle.amount).foregroundStyle(Palette.secondaryText) }
        }
        .foregroundStyle(action == nil ? Palette.text : Palette.press)
        .padding(.horizontal, Space.s)
        .frame(height: Size.control)
        .background(Capsule().fill(Palette.box))
        .opacity(hover ? 0.85 : 1)
        if let action {
            PressButton(action: action) { label }.onHover { hover = $0 }
        } else {
            label
        }
    }
}
