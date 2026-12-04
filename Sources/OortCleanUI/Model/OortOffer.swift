// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The offer of oort (SPEC section 7). It appears only next to a person's own files, with a true size, never in Junk
// or Apps, never as a pop-up, badge, notification or countdown, and it can be turned off in Settings. The app counts
// three events with no identifier, keeps the counts on this Mac, and sends nothing.

import AppKit
import Foundation
import OortCleanCore

public enum OortOffer {
    /// oort's website, tagged so its own count can tell a visit came from here. The one place the address lives.
    public static let website = URL(string: "https://oortdrive.com/?from=oortclean")!
    /// oort's bundle id, to tell through Launch Services whether oort is on this Mac. Read-only: it opens nothing.
    public static let bundleId = "com.oortdrive.app"
    /// The Settings switch, stored in the app's preferences. On unless the person turns it off.
    public static let enabledKey = "OortCleanShowOortOffer"

    public static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    /// Where oort is installed, if it is. Launch Services answers from its own database; no folder is read.
    public static func installedURL() -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId)
    }

    /// The offer with its true size: the button beside "Remove", and the title of the offer's pane.
    public static func title(_ bytes: Int64) -> String { "Keep these \(Format.bytes(bytes)) in oort instead" }

    /// The offer's sentences, from what oort's own website says.
    public static let sentences = [
        "oort backs up your files, encrypted on your Mac before they leave it. Only your recovery key unlocks them.",
        "It frees up space on this Mac by keeping files only in storage until you need them. They stay in Finder and stream back as you open them.",
        "oort is a separate app. oort clean stays free whether you use it or not.",
    ]
}

/// The three events the app counts. None carries an identifier, a size, a path or a time.
public enum OfferEvent: String, CaseIterable, Sendable, Codable {
    /// A "Keep in oort" control appeared, once per launch of the app.
    case shown
    /// The person pressed "Keep in oort".
    case pressed
    /// A purchase followed. oort clean cannot see this itself; it would come from oort's website, and no such link
    /// exists yet, so it stays 0.
    case purchased

    public var title: String {
        switch self {
        case .shown: "The offer of oort was shown"
        case .pressed: "The offer was pressed"
        case .purchased: "It led to a purchase"
        }
    }
}

/// Counts the offer's events. The app holds one; tests give their own.
public protocol OfferCounting: AnyObject, Sendable {
    func record(_ e: OfferEvent)
    func count(_ e: OfferEvent) -> Int
    /// Exactly what a sender would send for an event, as text. Nothing is sent.
    func payload(_ e: OfferEvent) -> String
}

/// Keeps the three counts in the app's preferences and sends nothing.
///
/// A network sender is not built: there is no endpoint, and none is invented here. When one exists, it is a second
/// type that conforms to `OfferCounting`, sends exactly `payload(_:)` for each event, and is named in SPEC section 7
/// and the Settings text before it ships.
public final class LocalOfferCounter: OfferCounting, @unchecked Sendable {
    private let read: @Sendable (String) -> Int
    private let write: @Sendable (String, Int) -> Void
    private let lock = NSLock()
    private var shownThisLaunch = false
    public static let keyPrefix = "OortCleanOfferCount."

    /// Kept in the app's preferences unless a test gives its own store.
    public init(read: @escaping @Sendable (String) -> Int = { UserDefaults.standard.integer(forKey: $0) },
                write: @escaping @Sendable (String, Int) -> Void = { k, v in
                    guard RealHomeGuard.allowsPreferences(k) else { return }
                    UserDefaults.standard.set(v, forKey: k)
                }) {
        self.read = read; self.write = write
    }

    public func record(_ e: OfferEvent) {
        lock.lock(); defer { lock.unlock() }
        if e == .shown {
            if shownThisLaunch { return }
            shownThisLaunch = true
        }
        write(Self.keyPrefix + e.rawValue, read(Self.keyPrefix + e.rawValue) + 1)
    }

    public func count(_ e: OfferEvent) -> Int { read(Self.keyPrefix + e.rawValue) }

    public func payload(_ e: OfferEvent) -> String { #"{"event":"\#(e.rawValue)"}"# }
}
