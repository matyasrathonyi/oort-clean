// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The one place that registers oort clean's menu bar part as a login item (docs/MENU-BAR.md, SPEC section 3 rule 9).
// It is called only from Settings, when the person turns "Show in the menu bar" on or off: never at launch, never
// before the switch. `scripts/budgets.tsv` allows the login item API in this file only.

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
    /// Tells a running menu bar part to read the switches again. Carries nothing.
    public var tell: @Sendable () -> Void

    public init(state: @escaping @Sendable () -> State, set: @escaping @Sendable (Bool) throws -> Void,
                openLoginItems: @escaping @Sendable () -> Void, tell: @escaping @Sendable () -> Void) {
        self.state = state; self.set = set; self.openLoginItems = openLoginItems; self.tell = tell
    }

    /// In memory, for tests, the renders and the Dev build's dummy mode: nothing is registered.
    public static func memory() -> MenuAgentControl {
        final class Box: @unchecked Sendable { var on = false; var calls: [Bool] = []; let lock = NSLock() }
        let b = Box()
        return MenuAgentControl(state: { b.lock.lock(); defer { b.lock.unlock() }; return b.on ? .on : .off },
                                set: { v in b.lock.lock(); b.on = v; b.calls.append(v); b.lock.unlock() },
                                openLoginItems: {}, tell: {})
    }

    /// The login item in this app's `Contents/Library/LoginItems`, by its bundle id (the app's with `.menu`).
    public static func live(appBundleId: String) -> MenuAgentControl {
        let id = MenuOwner.agentId(appBundleId: appBundleId)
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
            })
    }
}
