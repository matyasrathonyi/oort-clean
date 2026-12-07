// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The offer of oort (SPEC section 7). It appears only next to a person's own files, with a true size, never in Junk
// or Apps, never as a pop-up, badge, notification or countdown, and it can be turned off in Settings. The app counts
// three events with no identifier, keeps the counts on this Mac, and sends nothing.

import AppKit
import Foundation
import OortCleanCore
import OortCleanMenu

public enum OortOffer {
    /// oort's website, tagged so its own count can tell a visit came from here. The one place the address lives.
    public static let website = URL(string: "https://oortdrive.com/?from=oortclean")!
    /// oort's bundle id, to tell through Launch Services whether oort is on this Mac. Read-only: it opens nothing.
    public static let bundleId = "com.oortdrive.app"
    /// The Settings switch is `Prefs.showOortOffer`, read through `Services.prefs`.

    /// Where oort is installed, if it is. Launch Services answers from its own database; no folder is read.
    public static func installedURL() -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId)
    }

    /// The offer with its true size: the button beside "Remove", and the title of the offer's pane.
    public static func title(_ bytes: Int64) -> String { "Keep these \(Format.bytes(bytes)) in oort instead" }

    /// "Little can be cleaned": one definition, shared with the menu bar part (`MenuOffer`).
    public static let littleJunkShare = MenuOffer.littleJunkShare

    /// The Overview's own-files line: the bytes of the person's own files when they are the largest part of the
    /// disk and what can go (`canGo`, the ticked Junk total) is under `littleJunkShare` of `used`, or nil. Counted
    /// below the root, as `DiskBand.from` does: the root block ("Whole disk") carries the system kind itself, so
    /// counting from it would compare the own files with the whole disk.
    public static func ownFilesLine(in tree: MapNode, canGo: Int64, used: Int64) -> Int64? {
        guard used > 0, Double(canGo) < Double(used) * littleJunkShare else { return nil }
        func total(_ k: MapKind) -> Int64 { tree.children.reduce(0) { $0 + $1.bytes(of: k) } }
        let own = total(.yourFiles)
        let largest = MapKind.allCases.filter { $0 != .yourFiles }.map(total).max() ?? 0
        return own > 0 && own > largest ? own : nil
    }

    /// The pane's three marks, from what oort's own website says: files are encrypted on the Mac before they leave
    /// it, they stay in Finder and come back as they are opened, and oort clean stays free whether oort is used or
    /// not. The owner chose these three marks over sentences on 2026-12-07 (SPEC section 7).
    public static let marks: [(icon: OortIcon, text: String)] = [
        (.encrypted, "Encrypted on this Mac"),
        (.cloud, "Still in Finder"),
        (.done, "oort clean stays free"),
    ]

    /// The pane's one button when oort is not on this Mac. It opens `website` in the default browser.
    public static let learnTitle = "Learn about oort in your browser"
    /// The same button when oort is on this Mac. It opens oort.
    public static let openTitle = "Open oort"

    /// The disk's Map with the person's own files lit and everything else set aside, for the offer that came from the
    /// Overview's line. Each block of own files keeps its place; what is not own files beside them becomes one quiet
    /// block per folder. The own files' bytes are unchanged, so the Map lights exactly `ownFilesLine`'s amount.
    public static func ownFilesLit(_ root: MapNode) -> MapNode {
        func lit(_ n: MapNode) -> MapNode {
            var kids: [MapNode] = []
            var other = max(0, n.bytes - n.children.reduce(0) { $0 + $1.bytes })
            for c in n.children {
                if c.kind == .yourFiles { kids.append(c) }
                else if c.bytes(of: .yourFiles) > 0 { kids.append(lit(c)) }
                else { other += c.bytes }
            }
            if other > 0 {
                kids.append(MapNode(id: mapID("offer-aside:\(n.id)"), name: otherName, bytes: other, kind: n.kind,
                                    place: "Not part of this amount.", tint: Category.FileTint.setAside.rawValue, label: "Other"))
            }
            kids.sort { $0.bytes > $1.bytes }
            var out = n
            out.children = kids
            return out
        }
        return lit(root)
    }

    /// The quiet block of what is not the person's own files on the disk's Map: apps, the system, what can go.
    public static let otherName = "Everything else"
}

extension AppModel {
    /// The Overview's own-files line (SPEC section 7): the bytes it offers to keep in oort, or nil when it does not
    /// show. It shows only when the person's own files are the largest part of the disk and little can be cleaned,
    /// with a finished scan and a finished Junk read, while the Settings switch is on, and never during a clean, the
    /// first-launch choice or the first-ever scan's session.
    public var ownFilesOffer: Int64? {
        guard files.offerShows, junk.step == .none, junk.phase == .ready, access.screen == .none,
              !overview.firstEverScan, let used = overview.overview?.used, let tree = map.tree else { return nil }
        return OortOffer.ownFilesLine(in: tree, canGo: junk.total, used: used)
    }
}

extension AppModel {
    /// What the menu bar part shows from this look (`MenuSummary`), while its switch is on, Junk's read is finished
    /// and no clean runs. Nil otherwise, and nothing is saved.
    public var menuFigures: MenuSummary? {
        guard settings.menuBar, junk.phase == .ready, junk.step == .none else { return nil }
        return MenuSummary(savedAt: 0, canGo: junk.total, ownFilesOffer: ownFilesOffer, scannedAt: junk.readAt?.timeIntervalSince1970)
    }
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
    /// Settings' "Set to zero": every count back to 0.
    func reset()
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

    public func reset() {
        lock.lock(); defer { lock.unlock() }
        for e in OfferEvent.allCases { write(Self.keyPrefix + e.rawValue, 0) }
    }

    public func payload(_ e: OfferEvent) -> String { #"{"event":"\#(e.rawValue)"}"# }
}
