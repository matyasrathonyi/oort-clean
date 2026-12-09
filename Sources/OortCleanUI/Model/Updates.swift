// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The updater as Settings and the menu see it (docs/RELEASE.md, "Updates"). The released app sets `shared` at launch,
// before its window shows, in a starting state; a moment later Sparkle starts and connects to it (App/Updater.swift).
// The Dev build, the tests and the renders leave it nil unless they make one, and Settings then says this copy does
// not update. This module never links Sparkle.
//
// Every value Settings shows is a stored property, so SwiftUI redraws when Sparkle changes it: the updater pushes
// each change in through `refresh`.

import Foundation
import Observation

@MainActor @Observable
public final class Updates {
    /// The running app's updater; nil where there is none.
    public static var shared: Updates?

    /// "Check for updates automatically": Sparkle's own setting, kept in this app's preferences. On by default.
    public private(set) var automatic: Bool
    /// When Sparkle last asked the feed; nil before the first check.
    public private(set) var lastChecked: Date?
    /// False until Sparkle has started, and while a check or an update is under way.
    public private(set) var canCheck: Bool = false

    @ObservationIgnored private var setAutomaticAction: ((Bool) -> Void)?
    @ObservationIgnored private var checkAction: (() -> Void)?
    /// The switch was moved before Sparkle started: the choice is handed over when it connects.
    @ObservationIgnored private var movedBeforeConnect = false

    /// The starting state: what the preferences say, nothing to press yet.
    public init(automatic: Bool, lastChecked: Date?) {
        self.automatic = automatic
        self.lastChecked = lastChecked
    }

    /// Sparkle has started. A switch moved before this is handed to it.
    public func connect(setAutomatic: @escaping (Bool) -> Void, check: @escaping () -> Void) {
        setAutomaticAction = setAutomatic
        checkAction = check
        if movedBeforeConnect { setAutomatic(automatic) }
    }

    /// Sparkle's current values. Assigns only what changed, so nothing redraws for nothing.
    public func refresh(automatic a: Bool, canCheck c: Bool, lastChecked d: Date?) {
        if automatic != a { automatic = a }
        if canCheck != c { canCheck = c }
        if lastChecked != d { lastChecked = d }
    }

    public func setAutomatic(_ on: Bool) {
        automatic = on
        if let set = setAutomaticAction { set(on) } else { movedBeforeConnect = true }
    }

    /// Asks the feed now; Sparkle's window shows the answer. Nothing happens before Sparkle has started.
    public func check() { checkAction?() }

    /// What the check sends, under the switch. The same words as SPEC section 7, "Updates", and the website.
    public static let promise = "oort clean asks oortclean.com once a day whether a new version is out. The request carries the app's version and your Mac's languages and internet address, nothing about your files. A new version downloads from github.com only when you press Install. You can turn this off in Settings."

    /// The line beside "Check now": when the feed was last asked, in words.
    public var checkedLine: String {
        guard let d = lastChecked else { return "Not checked yet." }
        let f = DateFormatter()
        f.doesRelativeDateFormatting = true
        f.dateStyle = .medium
        f.timeStyle = .short
        return "Last checked \(f.string(from: d))."
    }
}
