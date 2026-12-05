// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The dev window and the marks the Dev build puts on the main window. Every control applies at once.

import AppKit
import OortCleanUI
import SwiftUI

/// The main window's content in the Dev build: the app itself, with a quiet mark of the mode, the last thing dummy
/// mode did instead of something real, and the frame counter when it is shown.
public struct DevRootView: View {
    var model: AppModel
    @Bindable var dev: DevSettings

    public init(model: AppModel, dev: DevSettings) { self.model = model; self.dev = dev }

    public var body: some View {
        // A dummy app has no bundle on disk, so the system would give each the generic document icon: sample icons
        // stand in, as each real app shows its own.
        let root = AppRoot(model: model)
            .environment(\.appIcons, dev.mode == .dummy ? SampleAppIcons.source : .workspace)
            .overlay(alignment: .topLeading) {
                // In the sidebar panel's top strip, right of the traffic lights and centred on their row: always in
                // view, never over a control or a button.
                modeMark.frame(height: TrafficLights.side)
                    .padding(.leading, TrafficLights.afterButtons)
                    .padding(.top, TrafficLights.rowMiddle - TrafficLights.side / 2)
            }
            // With the touch experiment on only: records every touch the window receives, for the dev window's "Last
            // input" line. Off, nothing of ours sits in a touch's path (clicks are recorded by an event monitor).
            .background { if dev.touchGestures { TouchProbe() } }
            .overlay(alignment: .bottomLeading) {
                // In the sidebar's empty room above Settings' row, so the marks never cover a control.
                marks.frame(width: Size.pane - 2 * Space.xs, alignment: .leading).padding(.leading, Space.xs * 2)
                    .padding(.bottom, Space.s + Size.sidebarRow + Space.xs)
            }
        switch dev.reduceMotion {
        case .system: root
        case .on: root.environment(\._accessibilityReduceMotion, true)
        case .off: root.environment(\._accessibilityReduceMotion, false)
        }
    }

    private var modeMark: some View {
        Text(dev.mode == .dummy ? "Dummy data" : "Real files")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(dev.mode == .dummy ? Palette.secondaryText : Palette.orange)
            .padding(.horizontal, Space.xs).padding(.vertical, 2)
            // A pill: the one corner shape the design allows to be round.
            .background(Capsule().strokeBorder(Palette.secondaryText.opacity(0.4)))
            .allowsHitTesting(false)
    }

    private var marks: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            if dev.showFrames { FrameOverlay(report: dev.lastFrame) }
            if let n = dev.notice, dev.mode == .dummy {
                Text(n).font(.system(size: 11)).foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Space.xs).padding(.vertical, Space.xxs)
                    .background(RoundedRectangle(cornerRadius: Radius.small, style: .continuous).fill(Palette.box))
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}

/// The Map's frame counter: the last transition's frame interval and main-thread time per frame.
struct FrameOverlay: View {
    var report: MapFrameReport?
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let r = report {
                Text(String(format: "%d frames, %d blocks", r.frames, r.blocks))
                Text(String(format: "interval %.1f, p99 %.1f, max %.1f ms", r.intervalMedian, r.intervalP99, r.intervalMax))
                Text(String(format: "main %.2f, p99 %.2f, max %.2f ms", r.mainMedian, r.mainP99, r.mainMax))
                Text("\(r.late) late frames")
            } else {
                Text("No Map transition yet")
            }
        }
        .font(.system(size: 10).monospacedDigit())
        .foregroundStyle(Palette.text)
        .padding(Space.xs)
        .background(RoundedRectangle(cornerRadius: Radius.small, style: .continuous).fill(Palette.box.opacity(0.92)))
    }
}

/// The dev window's content, grouped by what a person wants to do: the mode, what to show, how it feels, touch and
/// input. It scrolls inside the window and never sizes it (`DevWindowController`).
public struct DevPanel: View {
    @Bindable var dev: DevSettings
    public init(dev: DevSettings) { self.dev = dev }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                mode
                whatToShow
                howItFeels
                touchAndInput
            }
            .padding(Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: TypeStyle.bodySize))
        .foregroundStyle(Palette.text)
        .background(Palette.windowGround)
    }

    // MARK: 1. Mode

    private var mode: some View {
        DevCard("Mode") {
            Picker("Mode", selection: Binding(get: { dev.mode }, set: { dev.setMode($0) })) {
                Text("Dummy").tag(DevMode.dummy)
                Text("Real").tag(DevMode.real)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                // A pill: the one corner shape the design allows to be round.
                Text(dev.mode == .dummy ? "Active: Dummy" : "Active: Real")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(dev.mode == .dummy ? Palette.text : Palette.orange)
                    .padding(.horizontal, Space.xs).padding(.vertical, 2)
                    .background(Capsule().strokeBorder(dev.mode == .dummy ? Palette.secondaryText : Palette.orange))
                Text(dev.mode == .dummy ? "A made-up Mac. Nothing on this Mac is read, moved or deleted."
                                        : "This Mac's real files, with the released app's engine and undo.")
                    .helpLine()
            }
        }
    }

    // MARK: 2. What to show

    private var whatToShow: some View {
        DevCard("What to show") {
            if dev.mode == .dummy {
                Picker("Scenario", selection: Binding(get: { dev.scenario }, set: { dev.setScenario($0) })) {
                    ForEach(DummyScenario.Kind.Group.allCases) { g in
                        Section(g.rawValue) {
                            ForEach(g.kinds) { Text($0.title).tag($0) }
                        }
                    }
                }
                .pickerStyle(.menu)
                Text(dev.scenario.detail).helpLine()
                Divider()
                Text("Jump to").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.secondaryText)
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(spacing: Space.xs) { jumps([.freed, .kept, .filesReview]) }
                    HStack(spacing: Space.xs) { jumps([.recentlyRemoved, .oortOffer]) }
                }
                .disabled(dev.busy)
                Divider()
                HStack(spacing: Space.xs) {
                    Button("Reset the dummy disk") { dev.reset() }
                    Text("Starts the made-up Mac again.").helpLine()
                }
            } else {
                Text("Real mode shows this Mac as it is. Scenarios and jumps work in Dummy mode only.").helpLine()
            }
        }
    }

    private func jumps(_ list: [DevJump]) -> some View {
        ForEach(list) { j in Button(j.title) { Task { await dev.jump(j) } } }
    }

    // MARK: 3. How it feels

    private var howItFeels: some View {
        DevCard("How it feels") {
            DevRow("Delays") {
                Picker("Delays", selection: $dev.timing) {
                    ForEach(DummyTiming.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                .disabled(dev.mode != .dummy)
            }
            if dev.mode != .dummy { Text("Delays are made up in Dummy mode only.").helpLine() }
            DevRow("Animation speed") {
                Picker("Animation speed", selection: $dev.animationSpeed) {
                    Text("1x").tag(1.0); Text("0.5x").tag(0.5); Text("0.25x").tag(0.25); Text("0.1x").tag(0.1)
                }
                .pickerStyle(.segmented).labelsHidden()
            }
            DevRow("Reduce Motion") {
                Picker("Reduce Motion", selection: $dev.reduceMotion) {
                    Text("System").tag(DevReduceMotion.system); Text("On").tag(DevReduceMotion.on); Text("Off").tag(DevReduceMotion.off)
                }
                .pickerStyle(.segmented).labelsHidden()
            }
            DevRow("Look") {
                Picker("Look", selection: $dev.appearance) {
                    Text("System").tag(DevAppearance.system); Text("Light").tag(DevAppearance.light); Text("Dark").tag(DevAppearance.dark)
                }
                .pickerStyle(.segmented).labelsHidden()
            }
            DevRow("Frame counter") {
                Toggle("Frame counter", isOn: $dev.showFrames).toggleStyle(.switch).labelsHidden()
            }
            HStack(spacing: Space.xs) {
                Button("Re-run the last Map animation") { Task { await dev.rerunLastAnimation() } }
                Button("Reset detail level") { dev.resetDetailLevel() }
            }
        }
    }

    // MARK: 4. Touch and input

    private var touchAndInput: some View {
        DevCard("Touch and input") {
            LastInputView(log: dev.input)
            Divider()
            DevRow("Touch gestures") {
                Toggle("Touch gestures", isOn: $dev.touchGestures).toggleStyle(.switch).labelsHidden()
            }
            Text("Experiment, unconfirmed on a touchscreen. Off is the safe default: a tap works as a click.").helpLine()
            Button("Replay last press as a tap") { dev.replayLastPress() }
                .disabled(dev.mode != .dummy || dev.input.replay == nil)
                .help("Plays the last press again with zero length, as a tap on a touchscreen arrives: the same press and the same action.")
            if dev.mode != .dummy { Text("Replay works in Dummy mode only, so it never acts on real files.").helpLine() }
        }
    }
}

/// One group of the dev window: a heading and a box with continuous corners.
private struct DevCard<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content
    init(_ title: String, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(title).font(.system(size: TypeStyle.headingSize, weight: .semibold))
            VStack(alignment: .leading, spacing: Space.xs) { content }
                .padding(Space.s)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Radius.small, style: .continuous).fill(Palette.box))
        }
    }
}

/// A label on the left, its control on the right.
private struct DevRow<Control: View>: View {
    var label: String
    @ViewBuilder var control: Control
    init(_ label: String, @ViewBuilder control: () -> Control) { self.label = label; self.control = control() }

    var body: some View {
        HStack(spacing: Space.s) {
            Text(label)
            Spacer(minLength: Space.xs)
            control.fixedSize()
        }
    }
}

private extension Text {
    /// One line of help under a control.
    func helpLine() -> some View {
        font(.system(size: 11)).foregroundStyle(Palette.secondaryText).fixedSize(horizontal: false, vertical: true)
    }
}

/// What the app last saw of an input and what it drew, read-only: to read out when a press looks wrong.
struct LastInputView: View {
    var log: InputLog

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Text("Last input").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.secondaryText)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Space.xs, verticalSpacing: Space.xxs) {
                line("Event", log.event)
                line("Touch", log.touch)
                line("Press", log.press)
                line("Then", log.then)
                line("Action ran", log.action)
            }
        }
        .textSelection(.enabled)
    }

    private func line(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.secondaryText)
                .gridColumnAlignment(.trailing)
            Text(value).font(.system(size: 11).monospacedDigit()).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The dev window: beside the main one, opened at launch and from the Dev menu. Like the main window its size is the
/// person's: the panel scrolls inside it, and the window stays inside the screen's visible frame.
@MainActor public final class DevWindowController: NSObject {
    public let dev: DevSettings
    private var window: NSWindow?
    private var screenTokens: [NSObjectProtocol] = []

    /// The default size and the least size of the dev window's content.
    public static let defaultSize = CGSize(width: 460, height: 640)
    public static let leastSize = CGSize(width: 400, height: 320)
    /// The name its frame is saved under. "dev" was written by builds whose panel sized the window; it is not read.
    public static let autosaveName = "dev-2"

    public init(dev: DevSettings) { self.dev = dev }

    /// The dev window, sized and placed: the saved frame when there is one, else the default size beside `main`;
    /// either way inside the screen's visible frame.
    public static func makeWindow(dev: DevSettings, beside main: NSWindow?, screen: NSScreen? = NSScreen.main,
                                  restore: Bool = true) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: defaultSize),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.title = "oort clean Dev settings"
        w.isReleasedWhenClosed = false
        w.contentMinSize = leastSize
        w.contentView = WindowShell.host(DevPanel(dev: dev))
        w.setFrameAutosaveName(autosaveName)
        if !(restore && w.setFrameUsingName(autosaveName)) {
            if let main {
                w.setFrameTopLeftPoint(NSPoint(x: main.frame.maxX + Space.s, y: main.frame.maxY))
            } else {
                w.center()
            }
        }
        WindowShell.clampToScreen(w, screen: screen, margin: Space.s)
        return w
    }

    @objc public func show() {
        if window == nil {
            let main = NSApp.windows.first(where: { $0.isVisible && $0.frameAutosaveName == WindowShell.autosaveName })
            let w = Self.makeWindow(dev: dev, beside: main)
            screenTokens = WindowShell.followScreens(w, margin: Space.s)
            window = w
        }
        window?.orderFront(nil)
    }

    /// Adds the Dev menu to the app's menu bar.
    public func addMenu(to main: NSMenu) {
        let item = NSMenuItem()
        let menu = NSMenu(title: "Dev")
        menu.addItem(withTitle: "Dev settings", action: #selector(show), keyEquivalent: "D").target = self
        item.submenu = menu
        // Before Help, which stays the last menu.
        let help = main.items.firstIndex { $0.submenu?.title == "Help" } ?? main.numberOfItems
        main.insertItem(item, at: help)
    }
}
