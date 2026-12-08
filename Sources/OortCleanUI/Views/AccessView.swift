// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The first-launch choice (SPEC section 8, the owner's decision of 2026-12-04): full access, or folder by folder,
// as two choices of equal weight. Its waiting state shows a picture of oort clean's row in System Settings and
// moves on by itself when access appears. Also the line under the Map that returns here, and the section in Settings.

import AppKit
import OortCleanMenu
import SwiftUI

/// The window's content: the choice when it is up, the tabs otherwise.
public struct AppRoot: View {
    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: AppModel) { self.model = model }

    public var body: some View {
        ZStack {
            if model.access.screen == .none {
                RootView(model: model).transition(.opacity)
            } else {
                AccessView(model: model.access).transition(.opacity)
            }
        }
        .animation(Motion.reveal(reduceMotion: reduceMotion), value: model.access.screen == .none)
        // The menu bar part's summary follows the figures it shows, only while its switch is on (docs/MENU-BAR.md).
        .onChange(of: model.menuFigures) { model.settings.saveMenuSummary() }
    }
}

/// The choice and its waiting state, as states of one pane.
public struct AccessView: View {
    var model: AccessModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.stageProbe) private var probe
    @Environment(\.live) private var live

    public init(model: AccessModel) { self.model = model }

    public var body: some View {
        let column = VStack(alignment: .leading, spacing: Space.l) {
            switch model.screen {
            case .waiting: waiting.transition(.opacity)
            default: choice.transition(.opacity)
            }
        }
        // A least width as well, so the text never wraps into a column taller than the window. The window takes no
        // size from its content at all (WindowShell.swift); a seen case grew it far taller than the screen.
        .frame(minWidth: Size.windowMin.width - 2 * Space.xxl, maxWidth: Self.column, alignment: .leading)
        .padding(Space.xxl)
        .probed(probe, .pictureContent)
        Group {
            if live {
                // In a short window the choice scrolls; it is centred when it fits.
                GeometryReader { g in
                    ScrollView {
                        column.frame(maxWidth: .infinity, minHeight: g.size.height)
                    }
                    .scrollIndicators(.automatic)
                }
            } else {
                column
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .probed(probe, .picture)
        .background(Palette.windowGround)
        .foregroundStyle(Palette.text)
        .ignoresSafeArea()
        .focusEffectDisabled()
        .animation(Motion.reveal(reduceMotion: reduceMotion), value: model.screen)
        .animation(Motion.curve(Motion.fade), value: model.relaunchHint)
    }

    static let column: CGFloat = 640 // off-scale: the choice's column

    // MARK: the choice

    private var choice: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Let oort clean see your disk").font(TypeStyle.title)
                Text("Nothing leaves this Mac, and nothing is removed until you press a button.")
                    .font(TypeStyle.sentence).foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .top, spacing: Space.m) {
                option(symbol: .drive, title: "Full access",
                       line: "See the whole disk, with no more questions. Take it back any time in System Settings.",
                       button: "Allow full access") { model.chooseFull() }
                foldersOption
            }
            if model.canClose {
                HStack {
                    Spacer()
                    QuietButton(title: "Not now") { model.close() }
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
    }

    @ViewBuilder private var foldersOption: some View {
        let refused = model.record.refused
        if model.record.choice == .folders && model.notAsked.isEmpty && !refused.isEmpty {
            // macOS asks once per folder; a refused one is allowed in System Settings, never asked again by the app.
            option(symbol: .folder, title: "Folder by folder",
                   line: AccessModel.refusedLine(refused),
                   button: "Allow \(refused[0])") { model.allowLater(refused[0]) }
        } else {
            option(symbol: .folder, title: "Folder by folder", line: model.foldersLine,
                   button: "Ask me folder by folder") { model.chooseFolders() }
        }
    }

    private func option(symbol: OortIcon, title: String, line: String, button: String, action: @escaping () -> Void) -> some View {
        Box {
            VStack(alignment: .leading, spacing: Space.s) {
                Icon(symbol, size: TypeStyle.titleSize - 6) // alone: the option's picture, above its words; off-scale
                    .foregroundStyle(Palette.press)
                    .frame(height: Space.xl, alignment: .leading)
                    .accessibilityHidden(true)
                Text(title).font(TypeStyle.heading)
                // Two lines reserved in each box, so the two boxes stay the same height without stretching. A
                // stretching box made the window's hosting view ask for a window thousands of points tall.
                Text(line).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                    .lineLimit(2, reservesSpace: true)
                QuietButton(title: button, action: action)
            }
            .padding(.vertical, Space.xs)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: waiting for full access

    private var waiting: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Turn on full access").font(TypeStyle.title)
                Text("System Settings is open. This page moves on by itself.")
                    .font(TypeStyle.sentence).foregroundStyle(Palette.secondaryText)
            }
            // The steps are the picture: the list in System Settings, oort clean's row with its switch on.
            FullAccessListPicture()
                .frame(maxWidth: .infinity)
                .accessibilityElement()
                .accessibilityLabel("In the list, find oort clean and turn its switch on.")
            // One button row. The waiting dot stands where the filled button comes; when macOS may need the app to
            // open again, the dot becomes that sentence and "Open again", the one filled button, at the lower right.
            HStack(spacing: Space.xs) {
                QuietButton(title: "Back") { model.back() }
                    .keyboardShortcut(.cancelAction)
                QuietButton(title: "Open System Settings") { model.openFullAccessSettings() }
                Spacer(minLength: Space.m)
                ZStack(alignment: .trailing) {
                    if model.relaunchHint {
                        HStack(spacing: Space.s) {
                            Text("macOS may need oort clean to open again.")
                                .font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                                .lineLimit(1)
                            FilledButton(title: "Open again") { model.relaunch() }
                                .fixedSize()
                        }
                        .transition(.opacity)
                    } else {
                        HStack(spacing: Space.xs) {
                            WaitingDot()
                            Text("Waiting for full access").font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                                .lineLimit(1)
                        }
                        .transition(.opacity)
                    }
                }
            }
            .frame(height: Size.control)
        }
    }
}

/// A small dot that breathes while the page waits: opacity only (docs/DESIGN.md section 4). Still with Reduce Motion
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
