// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The one place that registers oort clean's menu bar part as a login item (docs/MENU-BAR.md, SPEC section 3 rule 9).
// It is called from Settings, when the person turns "Show in the menu bar" on or off, and at the app's launch only
// while a menu bar switch is already on, to get this build's menu bar part running (`atLaunch`). Never before the
// switch. `scripts/budgets.tsv` allows the login item API in this file only.

import AppKit
import Foundation
import OortCleanMenu
import ServiceManagement

/// Registers and unregisters the menu bar part, and tells it when a switch changed. Tests give `.memory()`.
public struct MenuAgentControl: Sendable {
    public enum State: Sendable, Equatable {
        /// Registered and allowed to run.
        case on
        /// Not registered.
        case off
        /// Registered, but not running: quit from its menu, or macOS refused to start it (an ad-hoc signed copy
        /// replaced since it was registered fails macOS's launch constraint until it is registered again).
        case stopped
        /// Registered, but turned off in System Settings, Login Items.
        case needsApproval
        /// This copy of the app has no menu bar part (a build without it).
        case missing
    }

    public var state: @Sendable () -> State
    /// Registers (true) or unregisters (false). Throws when macOS refuses.
    public var set: @Sendable (Bool) throws -> Void
    public var openLoginItems: @Sendable () -> Void
    /// Tells a running menu bar part to read the switches again, and to quit when its own executable was replaced
    /// since it started (`OwnBuild`). Carries nothing.
    public var tell: @Sendable () -> Void
    /// True when a running menu bar part is not this copy's build: it runs from another copy of the app (another
    /// path), or it started before its executable file was last created or changed (OwnBuild.swift).
    public var runsOtherBuild: @Sendable () -> Bool

    public init(state: @escaping @Sendable () -> State, set: @escaping @Sendable (Bool) throws -> Void,
                openLoginItems: @escaping @Sendable () -> Void, tell: @escaping @Sendable () -> Void,
                runsOtherBuild: @escaping @Sendable () -> Bool = { false }) {
        self.state = state; self.set = set; self.openLoginItems = openLoginItems; self.tell = tell
        self.runsOtherBuild = runsOtherBuild
    }

    /// What `atLaunch` did.
    public enum LaunchOutcome: Sendable, Equatable {
        /// The running menu bar part is this build: nothing was changed.
        case current
        /// It was registered afresh (off, then on), which starts this build's menu bar part.
        case restarted
        /// macOS refused to register it; its answer.
        case refused(String)
        /// Turned off in Login Items, or this copy has no menu bar part: nothing is tried, Settings' line says so.
        case left(State)
    }

    /// Seconds a stale menu bar part gets to quit after it is told, before the state is read again.
    public static let launchSettle: Double = 3

    /// At the app's launch, with a menu bar switch on (docs/MENU-BAR.md, "After an update"). macOS starts the menu bar
    /// part once and keeps that process while the app is replaced under it. So: when it runs and looks like this
    /// build, it is told, and a part whose executable was replaced since it started quits (`OwnBuild`); when it then
    /// is not running, or was registered but not running, or not registered, or is another build, it is registered
    /// afresh once, which starts this build. A registration macOS refused after a new signature is fixed the same
    /// way. One attempt: the caller runs this once per launch and shows a refusal on Settings' line.
    @MainActor
    public func atLaunch(wait: (Double) async -> Void) async -> LaunchOutcome {
        var s = state()
        if s == .needsApproval || s == .missing { return .left(s) }
        if s == .on && !runsOtherBuild() {
            tell()
            await wait(Self.launchSettle)
            s = state()
            if s != .stopped && s != .off { return s == .on ? .current : .left(s) }
        }
        try? set(false)
        do { try set(true) } catch { return .refused(error.localizedDescription) }
        return .restarted
    }

    /// In memory, for tests, the renders and the Dev build's dummy mode: nothing is registered.
    public static func memory() -> MenuAgentControl {
        final class Box: @unchecked Sendable { var on = false; var calls: [Bool] = []; let lock = NSLock() }
        let b = Box()
        return MenuAgentControl(state: { b.lock.lock(); defer { b.lock.unlock() }; return b.on ? .on : .off },
                                set: { v in b.lock.lock(); b.on = v; b.calls.append(v); b.lock.unlock() },
                                openLoginItems: {}, tell: {}, runsOtherBuild: { false })
    }

    /// The login item in this app's `Contents/Library/LoginItems`, by its bundle id (the app's with `.menu`).
    public static func live(appBundleId: String) -> MenuAgentControl {
        let id = MenuOwner.agentId(appBundleId: appBundleId)
        let ownLoginItems = Bundle.main.bundleURL.appendingPathComponent("Contents/Library/LoginItems")
            .resolvingSymlinksInPath().standardizedFileURL.path
        let notice = MenuOwner.notice(appBundleId: appBundleId)
        return MenuAgentControl(
            state: {
                switch SMAppService.loginItem(identifier: id).status {
                case .enabled: NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty ? .stopped : .on
                case .requiresApproval: .needsApproval
                case .notFound: .missing
                default: .off
                }
            },
            set: { on in
                let s = SMAppService.loginItem(identifier: id)
                if on {
                    try s.register()
                } else if s.status != .notRegistered && s.status != .notFound {
                    try s.unregister()
                }
            },
            openLoginItems: { SMAppService.openSystemSettingsLoginItems() },
            tell: {
                DistributedNotificationCenter.default().postNotificationName(notice, object: nil, userInfo: nil,
                                                                            deliverImmediately: true)
            },
            runsOtherBuild: {
                NSRunningApplication.runningApplications(withBundleIdentifier: id).contains { app in
                    guard let u = app.bundleURL else { return false }
                    if u.resolvingSymlinksInPath().standardizedFileURL.deletingLastPathComponent().path != ownLoginItems {
                        return true
                    }
                    guard let exe = app.executableURL?.path, let started = processStart(pid: app.processIdentifier) else {
                        return false
                    }
                    return fileChanged(exe, after: started)
                }
            })
    }
}
