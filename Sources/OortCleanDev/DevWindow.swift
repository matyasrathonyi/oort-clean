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
                // In the title bar, right of the traffic lights: always in view, never over a control.
                modeMark.padding(.leading, 84).padding(.top, 15)
            }
            // With the touch experiment on only: records every touch the window receives, for the dev window's "Last
            // input" line. Off, nothing of ours sits in a touch's path (clicks are recorded by an event monitor).
            .background { if dev.touchGestures { TouchProbe() } }
            .overlay(alignment: .bottomLeading) {
                // In the sidebar's empty foot, so the marks never cover a control of the page.
                marks.frame(width: Size.pane - 2 * Space.xs, alignment: .leading).padding(.leading, Space.xs * 2).padding(.bottom, Space.s)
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

/// The dev window's content: plain rows of controls.
public struct DevPanel: View {
    @Bindable var dev: DevSettings
    public init(dev: DevSettings) { self.dev = dev }

    public var body: some View {
        Form {
            Section("Mode") {
                Picker("Mode", selection: Binding(get: { dev.mode }, set: { dev.setMode($0) })) {
                    Text("Dummy").tag(DevMode.dummy)
                    Text("Real").tag(DevMode.real)
                }
                .pickerStyle(.segmented)
                Text(dev.mode == .dummy ? "A made-up Mac. Nothing on this Mac is read, moved or deleted."
                                        : "This Mac's real files, with the released app's engine and undo.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Scenario") {
                Picker("Scenario", selection: Binding(get: { dev.scenario }, set: { dev.setScenario($0) })) {
                    ForEach(DummyScenario.Kind.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.radioGroup)
                .disabled(dev.mode != .dummy)
            }
            Section("Timing") {
                Picker("Delays", selection: $dev.timing) {
                    ForEach(DummyTiming.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(dev.mode != .dummy)
                Picker("Animation", selection: $dev.animationSpeed) {
                    Text("1x").tag(1.0); Text("0.5x").tag(0.5); Text("0.25x").tag(0.25); Text("0.1x").tag(0.1)
                }
                .pickerStyle(.segmented)
                Toggle("Frame counter", isOn: $dev.showFrames)
            }
            Section("Appearance") {
                Picker("Look", selection: $dev.appearance) {
                    Text("System").tag(DevAppearance.system); Text("Light").tag(DevAppearance.light); Text("Dark").tag(DevAppearance.dark)
                }
                .pickerStyle(.segmented)
                Picker("Reduce Motion", selection: $dev.reduceMotion) {
                    Text("System").tag(DevReduceMotion.system); Text("On").tag(DevReduceMotion.on); Text("Off").tag(DevReduceMotion.off)
                }
                .pickerStyle(.segmented)
                Button("Reset detail level") { dev.resetDetailLevel() }
            }
            Section("State") {
                HStack {
                    Button("Reset dummy disk") { dev.reset() }.disabled(dev.mode != .dummy)
                    Button("Re-run last animation") { Task { await dev.rerunLastAnimation() } }
                    Button("Replay last press as a tap") { dev.replayLastPress() }
                        .disabled(dev.mode != .dummy || dev.input.replay == nil)
                        .help("Plays the last press again with zero length, as a tap on a touchscreen arrives: the same press and the same action.")
                }
                LastInputView(log: dev.input)
                Toggle("Touch gestures (experiment, unconfirmed)", isOn: $dev.touchGestures)
                    .help("Off by default. On adds touch gestures that start a press at contact and show a peek; the lift then runs the action too, once.")
                HStack {
                    ForEach(DevJump.allCases) { j in
                        Button(j.title) { Task { await dev.jump(j) } }
                    }
                }
                .disabled(dev.mode != .dummy || dev.busy)
            }
        }
        .formStyle(.grouped)
        .frame(width: 600)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// What the app last saw of an input and what it drew, read-only: to read out when a press looks wrong.
struct LastInputView: View {
    var log: InputLog

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Last input").font(.caption.weight(.semibold))
            Text("Event: \(log.event)")
            Text("Touch: \(log.touch)")
            Text("Press: \(log.press)")
            Text("Then: \(log.then)")
            Text("Action ran: \(log.action)")
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The dev window: a small window beside the main one, opened at launch and from the Dev menu.
@MainActor public final class DevWindowController: NSObject {
    public let dev: DevSettings
    private var window: NSWindow?

    public init(dev: DevSettings) { self.dev = dev }

    @objc public func show() {
        if window == nil {
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "oort clean Dev settings"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: DevPanel(dev: dev))
            w.setFrameAutosaveName("dev")
            if !w.setFrameUsingName("dev"), let main = NSApp.windows.first(where: { $0 !== w && $0.isVisible }) {
                w.setFrameTopLeftPoint(NSPoint(x: main.frame.maxX + 12, y: main.frame.maxY))
            }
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
        main.addItem(item)
    }
}
