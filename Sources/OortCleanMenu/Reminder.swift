// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The low-disk reminder's rule (docs/MENU-BAR.md): one notification each time the free space falls below the
// person's threshold, and none again until it has come back above it, with a margin, and falls again. It asks; it
// never cleans. A notification is never an offer of oort.

import Foundation

public struct LowDiskWatch: Equatable, Sendable {
    /// Free space must come back this far above the threshold before a new fall counts, so a disk that hovers around
    /// the threshold does not notify again and again.
    public static let margin: Int64 = 2_000_000_000

    /// True from the notification until the free space has recovered. Kept by the menu bar part across restarts.
    public var told: Bool

    public init(told: Bool) { self.told = told }

    public enum Step: Equatable, Sendable {
        /// The free space fell below the threshold: notify, once.
        case notify
        /// It came back above the threshold and the margin: the next fall notifies again.
        case recovered
        case nothing
    }

    public mutating func check(free: Int64, threshold: Int64) -> Step {
        if free < threshold {
            guard !told else { return .nothing }
            told = true
            return .notify
        }
        if told && free >= threshold + Self.margin {
            told = false
            return .recovered
        }
        return .nothing
    }
}

public enum ReminderText {
    public static let title = "Your disk is nearly full"
    public static func body(free: Int64) -> String {
        "\(MenuFormat.bytes(free)) free. Open Junk in oort clean to see what can go."
    }
    public static let button = "Open Junk"
    /// The second button: the app comes forward at Junk, ready, with the Clean button in focus. The person's press
    /// there cleans; this button never does.
    public static let cleanButton = "Clean junk"
}

/// What a press on the reminder does: it only chooses where the app opens (`MenuOwner.link`). No press cleans, and a
/// press never posts another notification or changes the fall that was told, so there is one notification per fall.
public enum ReminderAction {
    public static let openJunk = "open-junk"
    public static let cleanJunk = "clean-junk"
    /// macOS's identifiers for a press on the notification itself and for closing it (`UNNotificationResponse`).
    static let defaultAction = "com.apple.UNNotificationDefaultActionIdentifier"
    static let dismissAction = "com.apple.UNNotificationDismissActionIdentifier"

    /// The place for a press: Junk for the notification and "Open Junk", Junk ready for "Clean junk", nothing for
    /// closing it or anything else.
    public static func place(for actionIdentifier: String) -> String? {
        switch actionIdentifier {
        case openJunk, defaultAction: return "junk"
        case cleanJunk: return "junk-ready"
        default: return nil
        }
    }
}
