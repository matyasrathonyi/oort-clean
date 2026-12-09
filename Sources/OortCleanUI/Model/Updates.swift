// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The updater as Settings and the menu see it (docs/RELEASE.md, "Updates"). The released app sets `shared` once
// Sparkle has started (App/Updater.swift); the Dev build, the tests and the renders leave it nil, and Settings then
// says this copy does not update. This module never links Sparkle.

import Foundation
import Observation

@MainActor @Observable
public final class Updates {
    /// The running app's updater; nil where there is none.
    public static var shared: Updates?

    /// "Check for updates automatically": Sparkle's own setting, kept in this app's preferences. On by default.
    public private(set) var automatic: Bool
    /// When Sparkle last asked the feed; nil before the first check.
    public var lastChecked: Date? { lastCheckedRead() }
    /// False while a check or an update is under way.
    public var canCheck: Bool { canCheckRead() }

    private let setAutomaticAction: (Bool) -> Void
    private let canCheckRead: () -> Bool
    private let lastCheckedRead: () -> Date?
    private let checkAction: () -> Void

    public init(automatic: Bool, setAutomatic: @escaping (Bool) -> Void, canCheck: @escaping () -> Bool,
                lastChecked: @escaping () -> Date?, check: @escaping () -> Void) {
        self.automatic = automatic
        setAutomaticAction = setAutomatic
        canCheckRead = canCheck
        lastCheckedRead = lastChecked
        checkAction = check
    }

    public func setAutomatic(_ on: Bool) {
        automatic = on
        setAutomaticAction(on)
    }

    /// Asks the feed now; Sparkle's window shows the answer.
    public func check() { checkAction() }

    /// What the check sends, under the switch. The same words as SPEC section 7 and the website's privacy page.
    public static let promise = "Once a day it asks oortclean.com whether a new version is out. Nothing about your Mac or your files is sent."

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
