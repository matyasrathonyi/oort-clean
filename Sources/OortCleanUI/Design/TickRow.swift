// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// A row with a tick (docs/DESIGN.md, "Interaction rules"). The whole row is the target, edge to edge and full height,
// the empty space between the text and the size included. It shows a hover plate with continuous corners, darkens
// while pressed, and its tick animates. A row that cannot be ticked says why on hover and to VoiceOver, and draws no
// plate. Space ticks the focused row, the arrow keys move between rows, Shift with a click or an arrow ticks a range,
// Command-A ticks every row of the list that can be ticked. VoiceOver reads the row as one checkbox. A path in the row
// is text, never a second target: "Show in Finder" and "Copy Path" are in the row's context menu.

import AppKit
import SwiftUI

/// The tick's look, with no press of its own: the row around it is the control.
struct CheckMark: View {
    var state: CheckBox.State
    var enabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let on = state != .off && enabled
        let shape = RoundedRectangle(cornerRadius: Space.xxs, style: .continuous)
        ZStack {
            shape.fill(Palette.quietFillBox)
            shape.strokeBorder(Palette.checkEdge, lineWidth: 1)
            // Ticked: the filled box fades in over the empty one and the mark grows into place (opacity and size
            // only, DESIGN.md section 4).
            shape.fill(Palette.press).opacity(on ? 1 : 0)
            Icon(state == .mixed ? .minus : .check, size: 9) // alone: a glyph inside the 14 pt box; off-scale
                .foregroundStyle(Palette.pressLabel)
                .scaleEffect(on || reduceMotion ? 1 : 0.4)
                .opacity(on ? 1 : 0)
        }
        .opacity(enabled ? 1 : 0.4)
        .frame(width: Size.check, height: Size.check)
        .frame(width: Size.icon, height: Size.icon)
        .animation(Motion.curve(Motion.hover), value: state)
        .animation(Motion.curve(Motion.hover), value: enabled)
        .accessibilityHidden(true)
    }
}

/// A switch's look, at the end of a Settings row, with no press of its own: the row around it is the control, as
/// with a tick. A pill with a circle (the shapes the corner rule allows to be round).
struct SwitchMark: View {
    var on: Bool
    var enabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    nonisolated static let width: CGFloat = 40 // off-scale: the switch's track
    nonisolated static let height: CGFloat = 24 // off-scale: the track's height, a control's line
    static let knobInset: CGFloat = 2 // off-scale: the knob inside the track

    var body: some View {
        let knob = Self.height - 2 * Self.knobInset
        ZStack(alignment: .leading) {
            // Pill: the allowed exception to continuous corners.
            Capsule().fill(Palette.checkEdge).opacity(0.6)
            Capsule().fill(Palette.press).opacity(on ? 1 : 0)
            // Circle: the allowed exception.
            Circle().fill(Palette.pressLabel)
                .frame(width: knob, height: knob)
                .shadow(color: Palette.quietShadow.color(.light), radius: 1, y: 1) // a shadow's blur and offset, not gaps
                .offset(x: on ? Self.width - knob - Self.knobInset : Self.knobInset)
        }
        .frame(width: Self.width, height: Self.height)
        .opacity(enabled ? 1 : 0.4)
        .animation(reduceMotion ? nil : Motion.curve(Motion.glide), value: on)
        .accessibilityHidden(true)
    }
}

extension EnvironmentValues {
    /// Set by the window: "Never Touch This" in a row's menu adds the row's path to Settings' keep list.
    @Entry var neverTouch: (@MainActor (String) -> Void)? = nil
}

extension CheckBox.State {
    /// What VoiceOver says for the state.
    var spoken: String {
        switch self {
        case .on: "ticked"
        case .off: "not ticked"
        case .mixed: "partly ticked"
        }
    }
}

/// What a list of tick rows can do as a whole: move focus, tick a range, tick everything.
@MainActor @Observable
final class TickListContext {
    struct Actions {
        /// Every row of the list, top to bottom, as drawn.
        var ids: () -> [String]
        var isTicked: (String) -> Bool
        var canTick: (String) -> Bool
        var toggle: (String) -> Void
    }

    /// Asks the row with this id to take the keyboard focus.
    struct FocusRequest: Equatable {
        var id: String
        var serial: Int
    }

    @ObservationIgnored var actions: Actions?
    /// The row a Shift range starts from: the last row ticked or moved to without Shift.
    @ObservationIgnored var anchor: String?
    @ObservationIgnored private var serial = 0
    /// True after a key moved or ticked in this list, false after a click: the focus ring shows only for the keyboard.
    var keyboard = false
    var request: FocusRequest?

    /// A press on a row: with Shift, every row from the anchor to this one takes the anchor's state; else this row
    /// toggles and becomes the anchor.
    func press(_ id: String, shift: Bool, keyboard: Bool, toggle: () -> Void) {
        self.keyboard = keyboard
        if shift, let a = anchor, a != id, let act = actions, let range = range(a, id) {
            set(range, to: act.isTicked(a), act)
        } else {
            toggle()
            anchor = id
        }
    }

    /// The arrow keys: the focus moves to the next row that can be ticked. With Shift the rows passed take the
    /// anchor's state.
    func move(from id: String, by step: Int, extend: Bool) {
        guard let act = actions else { return }
        let rows = act.ids().filter(act.canTick)
        guard let i = rows.firstIndex(of: id) else { return }
        let j = i + step
        guard rows.indices.contains(j) else { return }
        let next = rows[j]
        keyboard = true
        if extend {
            let a = anchor ?? id
            anchor = a
            set([id, next], to: act.isTicked(a), act)
        } else {
            anchor = next
        }
        serial += 1
        request = FocusRequest(id: next, serial: serial)
    }

    /// Command-A: every row that can be ticked is ticked.
    func tickAll() {
        guard let act = actions else { return }
        set(act.ids(), to: true, act)
    }

    func range(_ a: String, _ b: String) -> [String]? {
        guard let ids = actions?.ids(), let i = ids.firstIndex(of: a), let j = ids.firstIndex(of: b) else { return nil }
        return Array(ids[min(i, j)...max(i, j)])
    }

    private func set(_ ids: [String], to on: Bool, _ act: Actions) {
        for r in ids where act.canTick(r) && act.isTicked(r) != on { act.toggle(r) }
    }
}

/// A fixed look of tick rows for the offscreen renders, which cannot hover, focus or press: the row with each id
/// is drawn as hovered, focused by the keyboard, or pressed this far in. Nil in the app.
public struct RowStill: Equatable, Sendable {
    public var hover: String?
    public var focus: String?
    public var pressed: String?
    public var amount: Double
    public init(hover: String? = nil, focus: String? = nil, pressed: String? = nil, amount: Double = 1) {
        self.hover = hover; self.focus = focus; self.pressed = pressed; self.amount = amount
    }
}

extension EnvironmentValues {
    @Entry public var rowStill: RowStill? = nil
    /// The list a tick row belongs to. Nil: a row on its own (Settings).
    @Entry var tickList: TickListContext? = nil
}

private struct TickListModifier: ViewModifier {
    var actions: TickListContext.Actions
    var follow: ((String) -> Void)?
    @State private var context = TickListContext()

    func body(content: Content) -> some View {
        // Read at the moment of a press, never observed: the closures reach the model itself.
        context.actions = actions
        return content
            .environment(\.tickList, context)
            // Edit > Select All (Command-A) ticks every row that can be ticked, while a row of this list has focus.
            .onCommand(#selector(NSResponder.selectAll(_:))) { context.tickAll() }
            // A list that builds only the rows in view scrolls the row the arrow keys moved to into view.
            .onChange(of: context.request) { _, r in if let r { follow?(r.id) } }
    }
}

extension View {
    /// Makes the tick rows inside one list: arrows, Shift ranges and Command-A.
    func tickList(ids: @escaping () -> [String], isTicked: @escaping (String) -> Bool,
                  canTick: @escaping (String) -> Bool, toggle: @escaping (String) -> Void,
                  follow: ((String) -> Void)? = nil) -> some View {
        modifier(TickListModifier(actions: .init(ids: ids, isTicked: isTicked, canTick: canTick, toggle: toggle), follow: follow))
    }

    /// A tooltip only when there is something to say.
    @ViewBuilder func helpIfAny(_ text: String?) -> some View {
        if let text, !text.isEmpty { help(text) } else { self }
    }
}

/// The row's plate: nothing at rest, a quiet fill on hover, darker while pressed, and the focus ring for the
/// keyboard. Continuous corners, concentric with the box around the row (its radius 16, the row 8 in).
struct RowPlate: View {
    var hover: Bool
    var ring: Bool
    /// A fixed press for the renders; nil: the press drawn from the row's own timeline.
    var pressed: Double? = nil
    @Environment(\.pressAmount) private var timeline

    var body: some View {
        let amount = pressed ?? timeline
        let shape = RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
        ZStack {
            shape.fill(Palette.text).opacity(hover ? 0.06 : 0)
            shape.fill(Palette.text).opacity(0.08 * amount)
            shape.strokeBorder(Palette.press, lineWidth: 2).opacity(ring ? 1 : 0)
        }
        .animation(Motion.curve(Motion.hover), value: hover)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Every point of the row, corners included, is the target.
        .contentShape(Rectangle())
    }
}

/// Reports a row's frame to the tests' probe. Nothing in the app.
private struct RowProbe: ViewModifier {
    var probe: StageProbe?
    var id: String
    var enabled: Bool
    var target = false
    func body(content: Content) -> some View {
        if let probe {
            content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { r in
                MainActor.assumeIsolated {
                    if target { probe.recordTarget(id, r) } else { probe.recordRow(id, r, enabled: enabled) }
                }
            }
        } else {
            content
        }
    }
}

/// A choice in a row's context menu.
struct RowChoice: Identifiable {
    var title: String
    var action: () -> Void
    var id: String { title }
}

/// One row with a tick. `content` is the row's text and its size; it is drawn, never hit: the row takes every press.
struct TickRow<Content: View>: View {
    var id: String
    var state: CheckBox.State
    /// Why the row cannot be ticked, said on hover and to VoiceOver. Nil: it can be.
    var refusal: String? = nil
    /// False for a row with no tick (a duplicate's kept copy): the tick's place stays empty.
    var mark = true
    /// What VoiceOver reads: the name, the reason, the place and the size.
    var label: String
    /// The item's path: the tooltip, and "Copy Path" in the context menu.
    var path: String? = nil
    /// Shows the item in the Finder, from the context menu and, when `revealButton`, a quiet button at the end.
    var reveal: (() -> Void)? = nil
    var revealButton = false
    /// More choices for the context menu, after Tick and before Show in Finder.
    var more: [RowChoice] = []
    /// A Settings row: a switch at the row's end instead of a tick at its start. The row is the target all the same.
    var switchStyle = false
    var toggle: () -> Void
    @ViewBuilder var content: Content

    @Environment(\.tickList) private var list
    @Environment(\.neverTouch) private var neverTouch
    @Environment(\.stageProbe) private var probe
    @Environment(\.rowStill) private var still
    @State private var hover = false
    @State private var keyed = false
    @FocusState private var focused: Bool

    private var enabled: Bool { refusal == nil && mark }

    var body: some View {
        inset
        .frame(maxWidth: .infinity, minHeight: Size.row, alignment: .leading)
        .background { target }
        .modifier(RowProbe(probe: probe, id: id, enabled: enabled))
        // The plate reaches 8 pt into the box's side padding, so the text stays where the box puts it.
        .padding(.horizontal, -Space.xs)
        .onHover { hover = $0 }
        .focusable(enabled)
        .focused($focused)
        .onKeyPress(.space) { press(keyboard: true); return .handled }
        .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { k in
            guard let list else { return .ignored }
            list.move(from: id, by: k.key == .upArrow ? -1 : 1, extend: k.modifiers.contains(.shift))
            return .handled
        }
        .onChange(of: list?.request) { _, r in if r?.id == id { focused = true } }
        // A list that reuses its rows (LensList) gives this row another file: hover and focus stay with the old one.
        .onChange(of: id) { hover = false; focused = false }
        .contextMenu { menu }
        .helpIfAny(refusal ?? path)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(switchStyle ? (state == .on ? "on" : "off") : mark ? state.spoken : "")
        .accessibilityHint(refusal ?? "")
        .accessibilityAddTraits(mark ? .isToggle : [])
        .accessibilityAction { press(keyboard: true) }
        // Only a row with a place offers "Show in Finder"; a switch offers only its own action.
        .accessibilityActions { if let reveal { Button("Show in Finder", action: reveal) } }
        .accessibilityIdentifier("tick-row")
    }

    /// The row's line inside the plate. A tick row: 4 pt above and below. A switch row: the switch in the middle of
    /// the plate, 8 pt from its right, and the words centred by their ink with at least 4 pt above and below
    /// (`SwitchRowLayout`).
    @ViewBuilder private var inset: some View {
        if switchStyle {
            SwitchRowLayout {
                content.frame(maxWidth: .infinity, alignment: .leading)
                SwitchMark(on: state == .on, enabled: enabled).modifier(SwitchProbe(probe: probe, id: id))
            }
            .padding(.horizontal, Space.xs)
            .allowsHitTesting(false)
            .environment(\.rowHovered, still.map { $0.hover == id } ?? hover)
        } else {
            line.padding(.horizontal, Space.xs).padding(.vertical, Space.xxs)
        }
    }

    private var line: some View {
        HStack(spacing: Space.xs) {
            // The tick is centred on the capitals of the content's first line (MarkText.swift).
            TextLine(face: .body, spacing: Space.xs) {
                if mark {
                    CheckMark(state: state, enabled: enabled).markBeside(.body)
                } else {
                    Color.clear.frame(width: Size.icon, height: Size.icon).markBeside(.body)
                }
                content.frame(maxWidth: .infinity, alignment: .leading)
            }
            .allowsHitTesting(false)
            // The row's text shows its place while the pointer is on the row (ItemRow).
            .environment(\.rowHovered, still.map { $0.hover == id } ?? hover)
            if revealButton, let reveal {
                QuietButton(title: "Show in Finder", action: reveal)
            }
        }
    }

    private var ring: Bool { still.map { $0.focus == id } ?? (focused && (list?.keyboard ?? keyed)) }

    private var target: some View {
        PressButton(target: .none, action: { press(keyboard: false) }) {
            RowPlate(hover: (still.map { $0.hover == id } ?? hover) && enabled, ring: ring,
                     pressed: still.map { $0.pressed == id ? $0.amount : 0 })
                .modifier(RowProbe(probe: probe, id: id, enabled: enabled, target: true))
        }
        .environment(\.pressLook, .fill)
        .disabled(!enabled)
        .focusable(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var menu: some View {
        if enabled {
            Button(switchStyle ? (state == .on ? "Turn Off" : "Turn On") : state == .on ? "Untick" : "Tick") { press(keyboard: false) }
        }
        ForEach(more) { c in Button(c.title, action: c.action) }
        if let reveal { Button("Show in Finder", action: reveal) }
        if let path {
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(path, forType: .string)
            }
            if let neverTouch {
                Divider()
                // Joins Settings' keep list: never offered and never removed (SPEC section 3, rule 11).
                Button("Never Touch This") { neverTouch(path) }
            }
        }
    }

    /// A press from the pointer, the keyboard or VoiceOver. Shift with the pointer ticks a range.
    func press(keyboard: Bool) {
        guard enabled else { return }
        let shift = !keyboard && NSEvent.modifierFlags.contains(.shift)
        if let list {
            list.press(id, shift: shift, keyboard: keyboard, toggle: toggle)
        } else {
            keyed = keyboard
            toggle()
        }
        if !keyboard { focused = true }
    }
}

/// A switch row inside its plate (docs/DESIGN.md section 10, the owner, 2026-12-08: the switch "in the middle"). The
/// switch is in the middle of the plate, 8 pt from its right edge. The words are centred by their ink, from the first
/// line's capitals to the last line's baseline, as a picture beside a block of lines is (MarkText.swift, `MarkBlock`),
/// with at least 4 pt over and under their box, as in a tick row. The plate is at least the switch's height plus 8 pt
/// above and below, in whole points, so the plate and the row it is drawn behind snap to the same pixels.
struct SwitchRowLayout: Layout {
    static let least = SwitchMark.height + 2 * Space.xs

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let d = subviews[0].dimensions(in: Self.wordsProposal(proposal.width))
        return CGSize(width: d.width + Space.xs + SwitchMark.width, height: max(Self.least, (d.height + 2 * Space.xxs).rounded(.up)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let p = Self.wordsProposal(bounds.width)
        let d = subviews[0].dimensions(in: p)
        let ink = (d[.firstTextBaseline] - 2 * TextFace.body.capMiddle + d[.lastTextBaseline]) / 2
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY - ink), anchor: .topLeading, proposal: p)
        subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing,
                          proposal: ProposedViewSize(width: SwitchMark.width, height: SwitchMark.height))
    }

    /// The words get the row's width less the switch and the gap before it.
    private static func wordsProposal(_ width: CGFloat?) -> ProposedViewSize {
        ProposedViewSize(width: width.map { max(0, $0 - Space.xs - SwitchMark.width) }, height: nil)
    }
}

/// Reports a switch's frame to the tests' probe (`SwitchRoomInThePlate`). Nothing in the app.
private struct SwitchProbe: ViewModifier {
    var probe: StageProbe?
    var id: String
    func body(content: Content) -> some View {
        if let probe {
            content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { r in
                MainActor.assumeIsolated { probe.recordSwitch(id, r) }
            }
        } else {
            content
        }
    }
}

/// A row that opens or shows something (a rule's header, a held clean): the whole row is the target, with the same
/// plate, hover and press as a tick row, and the text never moves.
struct PlateButton<Label: View>: View {
    var help: String? = nil
    var action: () -> Void
    @ViewBuilder var label: Label
    @State private var hover = false

    var body: some View {
        PressButton(target: .none, action: action) {
            label
                .padding(.horizontal, Space.xs)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { RowPlate(hover: hover, ring: false) }
                .padding(.horizontal, -Space.xs)
                .contentShape(Rectangle())
        }
        .environment(\.pressLook, .fill)
        .onHover { hover = $0 }
        .helpIfAny(help)
    }
}
