// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The first open (SPEC section 8; the owner's decisions of 2026-12-04 and 2026-12-09): a card over the app explains
// Full Disk Access and offers it as the one filled button, with folder by folder as the quiet one. Its waiting state
// shows a picture of oort clean's row in System Settings and closes by itself when access appears. Also the line
// under the Map that brings the card back, and the pictures it uses.

import AppKit
import OortCleanMenu
import SwiftUI

/// The window's content: the tabs, and over them the card while the access choice is up.
public struct AppRoot: View {
    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: AppModel) { self.model = model }

    public var body: some View {
        let gate = model.access.screen != .none
        ZStack {
            // Under the card the app shows and does nothing: no click, no key and no VoiceOver element reaches it.
            RootView(model: model)
                .disabled(gate)
                .allowsHitTesting(!gate)
                .accessibilityHidden(gate)
            if gate {
                AccessVeil().transition(.opacity)
                AccessCard(model: model.access)
                    .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.opacity.combined(with: .scale(scale: Motion.pressScale)))
            }
        }
        // The whole window, so the card is centred in it and not in the room under the title bar.
        .ignoresSafeArea()
        .animation(Motion.reveal(reduceMotion: reduceMotion), value: gate)
        // The menu bar part's summary follows the figures it shows, only while its switch is on (docs/MENU-BAR.md).
        .onChange(of: model.menuFigures) { model.settings.saveMenuSummary() }
    }
}

/// The veil between the app and the card. It takes every click, so nothing under it is pressed; its top band moves
/// the window, as the stage's header does.
struct AccessVeil: View {
    @Environment(\.live) private var live

    var body: some View {
        Rectangle().fill(Palette.veil)
            .overlay(alignment: .top) {
                if live { WindowDragArea().frame(height: Size.titleBar) }
            }
            .accessibilityHidden(true)
    }
}

/// The card: why oort clean asks for Full Disk Access, what stays true, and the two choices; then its waiting state.
/// Both are states of the one card.
public struct AccessCard: View {
    var model: AccessModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.stageProbe) private var probe

    public init(model: AccessModel) { self.model = model }

    static let width: CGFloat = 520 // off-scale: the card

    public var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            if model.screen == .waiting { waiting.transition(.opacity) } else { choice.transition(.opacity) }
        }
        .padding(Space.l)
        .frame(width: Self.width, alignment: .leading)
        .background(Palette.lifted, in: RoundedRectangle(cornerRadius: Radius.box, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.box, style: .continuous).strokeBorder(Palette.quietEdgeWindow, lineWidth: 1))
        .shadow(color: .black.opacity(0.22), radius: 28, y: 12) // off-scale: the card's shadow
        .probed(probe, .card)
        .foregroundStyle(Palette.text)
        .focusEffectDisabled()
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .animation(Motion.reveal(reduceMotion: reduceMotion), value: model.screen)
        .animation(Motion.curve(Motion.fade), value: model.relaunchHint)
    }

    private func headline(_ title: String, _ sentence: String) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(title).font(TypeStyle.title).accessibilityAddTraits(.isHeader)
            Text(sentence).font(TypeStyle.sentence).foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: the choice

    @ViewBuilder private var choice: some View {
        headline(AccessModel.title, AccessModel.why)
        VStack(alignment: .leading, spacing: Space.xs) {
            ForEach(AccessModel.promises, id: \.words) { p in
                MarkText(p.mark, face: .body, tone: Palette.press, column: Icon.box(TypeStyle.bodySize)) {
                    Text(p.words).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        VStack(alignment: .leading, spacing: Space.m) {
            let refused = model.record.refused
            let allowLater = model.record.choice == .folders && model.notAsked.isEmpty && !refused.isEmpty
            // Folder by folder: how many questions macOS will ask and for what, or what to do after a refusal.
            Text(allowLater ? AccessModel.refusedLine(refused) : model.foldersLine)
                .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Space.xs) {
                if allowLater {
                    // macOS asks once per folder; a refused one is allowed in System Settings, never asked again by the app.
                    QuietButton(title: "Allow \(refused[0])") { model.allowLater(refused[0]) }
                } else {
                    QuietButton(title: "Ask me folder by folder") { model.chooseFolders() }
                }
                Spacer(minLength: Space.m)
                // Only when the card was opened again later: at the first open one of the two choices is the way in.
                if model.canClose {
                    QuietButton(title: "Not now") { model.close() }
                        .keyboardShortcut(.cancelAction)
                }
                // The one filled button; Return presses it.
                FilledButton(title: "Allow full access") { model.chooseFull() }
                    .fixedSize()
            }
            .frame(height: Size.control)
        }
    }

    // MARK: waiting for full access

    @ViewBuilder private var waiting: some View {
        headline(AccessModel.waitingTitle, AccessModel.waitingLine)
        // The steps are the picture: the list in System Settings, oort clean's row with its switch on.
        FullAccessListPicture()
            .frame(maxWidth: .infinity)
            .accessibilityElement()
            .accessibilityLabel(AccessModel.pictureLabel)
        VStack(alignment: .leading, spacing: Space.s) {
            // One line, always there: the waiting dot and its words, or the sentence about opening again, so the
            // filled button appearing moves nothing.
            ZStack(alignment: .leading) {
                if model.relaunchHint {
                    Text(AccessModel.relaunchLine).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                        .lineLimit(1)
                        .transition(.opacity)
                } else {
                    HStack(spacing: Space.xs) {
                        WaitingDot()
                        Text(AccessModel.waitingWords).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                            .lineLimit(1)
                    }
                    .transition(.opacity)
                }
            }
            .frame(height: Size.icon)
            HStack(spacing: Space.xs) {
                QuietButton(title: "Back") { model.back() }
                    .keyboardShortcut(.cancelAction)
                QuietButton(title: "Open System Settings") { model.openFullAccessSettings() }
                Spacer(minLength: Space.m)
                // When macOS may need the app to open again: the one filled button, at the lower right.
                if model.relaunchHint {
                    FilledButton(title: "Open again") { model.relaunch() }
                        .fixedSize()
                        .transition(.opacity)
                }
            }
            .frame(height: Size.control)
        }
    }
}

/// A small dot that breathes while the card waits: opacity only (docs/DESIGN.md section 4). Still with Reduce Motion
/// and off screen. A circle, the corner rule's exception.
struct WaitingDot: View {
    @State private var dim = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.live) private var live

    var body: some View {
        Circle().fill(Palette.press)
            .frame(width: Space.xs, height: Space.xs)
            .opacity(dim ? 0.3 : 1)
            .frame(width: Size.icon, height: Size.icon)
            .onAppear {
                guard live, !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { dim = true } // off-scale: a breath, not a step
            }
            .accessibilityHidden(true)
    }
}

/// A picture of the list in System Settings' Full Disk Access: oort clean's row, with the app's own icon, its name and
/// its switch on, between two rows that stand for other apps, drawn as quiet shapes so only oort clean's row reads.
/// A picture of a piece of macOS, so its shapes follow macOS's own (the corner rule's exception for a picture of
/// macOS; the switch's track and knob are also a pill and a circle). No lines between the rows.
struct FullAccessListPicture: View {
    static let width: CGFloat = 360 // off-scale: the list picture's width
    static let switchSize = CGSize(width: 26, height: 15) // off-scale: macOS's small switch

    var body: some View {
        VStack(spacing: 0) {
            otherApp(name: 92)
            oortRow
            otherApp(name: 64)
        }
        .padding(.vertical, Space.xxs)
        .frame(width: Self.width)
        // macOS's grouped list box. Continuous, as the rule asks, and as close to macOS's own as SwiftUI draws.
        .background(Palette.lifted, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
            .strokeBorder(Palette.quietEdgeBox, lineWidth: 1))
        .accessibilityHidden(true)
    }

    private var oortRow: some View {
        HStack(spacing: Space.xs) {
            Image(nsImage: NSApplication.shared.applicationIconImage ?? NSImage())
                .resizable().interpolation(.high)
                .frame(width: Self.iconSide, height: Self.iconSide)
            Text("oort clean").font(TypeStyle.body).foregroundStyle(Palette.text)
            Spacer(minLength: Space.xs)
            Self.toggle(on: true)
        }
        .padding(.horizontal, Space.s)
        .frame(height: Size.row)
        // The row to find: the selection's quiet tint, as macOS marks a row.
        .background(Palette.selectionQuiet, in: RoundedRectangle(cornerRadius: Radius.small - Space.xxs, style: .continuous))
        .padding(.horizontal, Space.xxs)
    }

    /// Another app's row: an icon's place, a name's place and a switch that is off, all faint.
    private func otherApp(name: CGFloat) -> some View {
        HStack(spacing: Space.xs) {
            RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Palette.quietEdgeBox) // off-scale: an icon's corner at this size
                .frame(width: Self.iconSide - 2, height: Self.iconSide - 2)
                .frame(width: Self.iconSide, height: Self.iconSide)
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Palette.quietEdgeBox) // off-scale: a name's bar
                .frame(width: name, height: 8)
            Spacer(minLength: Space.xs)
            Self.toggle(on: false)
        }
        .padding(.horizontal, Space.s)
        .frame(height: Size.row)
        .padding(.horizontal, Space.xxs)
    }

    static let iconSide = Size.icon + 4 // off-scale: the list's icon

    static func toggle(on: Bool) -> some View {
        ZStack(alignment: on ? .trailing : .leading) {
            Capsule().fill(on ? AnyShapeStyle(Palette.press) : AnyShapeStyle(Palette.checkEdge.opacity(0.35)))
            Circle().fill(Color.white).padding(1.5) // off-scale: macOS's knob inset
                .shadow(color: .black.opacity(0.2), radius: 0.5, y: 0.5) // off-scale: a shadow
        }
        .frame(width: switchSize.width, height: switchSize.height)
    }
}

/// The line under the Map while part of the disk is not looked at: one sentence and the way back to the choice.
struct AccessLine: View {
    var access: AccessModel

    /// Whether the line has something to say. The Overview's own-files line takes its place otherwise.
    static func shows(_ access: AccessModel) -> Bool { access.asking != nil || access.mapLine != nil }

    var body: some View {
        // While macOS's question waits, the scan reads everything else: the line says both.
        if let line = access.asking.map({ "macOS is asking about \($0). The scan goes on without it." }) ?? access.mapLine {
            HStack(spacing: Space.s) {
                Text(line).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                    .contentTransition(.opacity)
                Spacer(minLength: Space.m)
                if access.asking == nil {
                    QuietButton(title: "See more") { access.reopen() }
                }
            }
            .frame(height: Size.control)
            .padding(.horizontal, Space.m)
            .animation(Motion.curve(Motion.fade), value: line)
        }
    }
}
