// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// What the app and its menu bar part share: the small summary the app saves for the menu, the names of the switches,
// and the notice the app posts when one changes. The menu bar part links only this module, AppKit and Foundation:
// no scan engine, no rules, no view framework.

import Foundation

/// The few figures the menu shows from the app's last look, saved by the app in its own folder under Application
/// Support while "Show in the menu bar" is on. Small on purpose: the menu bar part never reads the saved Map.
public struct MenuSummary: Codable, Equatable, Sendable {
    public static let fileName = "menu-summary.json"
    /// Larger than this is not a summary the app wrote, and is not read.
    public static let maxBytes = 4096

    /// When the app saved it, seconds since 1970.
    public var savedAt: Double
    /// What Junk's ticks would free at the app's last read, or nil when Junk had not been read.
    public var canGo: Int64?
    /// The bytes of the person's own files when the offer of oort shows in the app (SPEC section 7), else nil.
    public var ownFilesOffer: Int64?

    public init(savedAt: Double, canGo: Int64?, ownFilesOffer: Int64?) {
        self.savedAt = savedAt; self.canGo = canGo; self.ownFilesOffer = ownFilesOffer
    }

    /// The same summary without the time, to tell whether it must be written again.
    public func sameFigures(_ o: MenuSummary?) -> Bool { o?.canGo == canGo && o?.ownFilesOffer == ownFilesOffer }

    public static func read(_ path: String) -> MenuSummary? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: path),
              (a[.size] as? NSNumber)?.intValue ?? Int.max <= maxBytes,
              let d = FileManager.default.contents(atPath: path) else { return nil }
        return try? JSONDecoder().decode(MenuSummary.self, from: d)
    }

    public func write(_ path: String) throws {
        let d = try JSONEncoder().encode(self)
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try d.write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}

/// The app's preference keys the menu bar part reads. Their one definition is `Prefs` in the core; a test checks
/// that these are the same strings.
public enum MenuKeys {
    public static let menuBar = "OortCleanMenuBar"
    public static let freeSpaceInBar = "OortCleanMenuBarFreeSpace"
    public static let showOortOffer = "OortCleanShowOortOffer"
    public static let lowDiskReminder = "OortCleanLowDiskReminder"
    public static let lowDiskGB = "OortCleanLowDiskGB"
    /// The threshold's choices in GB, and its default. The one definition the app's `Prefs` uses too.
    public static let lowDiskChoices = [5, 10, 20, 50]
    public static let lowDiskDefaultGB = 10
}

/// Which app the menu bar part belongs to: the released app or the Dev build, read from the app bundle it sits in
/// (`Contents/Library/LoginItems`).
public struct MenuOwner: Equatable, Sendable {
    /// The app's bundle id, which is also its preferences domain.
    public var bundleId: String
    /// The app's URL scheme (`AppLink`).
    public var scheme: String
    /// The app's folder name under Application Support.
    public var supportFolder: String
    /// The app bundle, when the menu bar part sits inside one.
    public var appURL: URL?

    public static let released = MenuOwner(bundleId: "com.oortdrive.clean", scheme: "oortclean", supportFolder: "oort clean", appURL: nil)

    /// The owner from the app bundle four levels above this one, or the released app's names when there is none
    /// (the agent run on its own, for a measurement).
    public static func from(agentBundle: URL) -> MenuOwner {
        let app = agentBundle.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        guard app.pathExtension == "app", agentBundle.deletingLastPathComponent().lastPathComponent == "LoginItems",
              let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any],
              let id = info["CFBundleIdentifier"] as? String else { return .released }
        let types = info["CFBundleURLTypes"] as? [[String: Any]]
        let scheme = (types?.first?["CFBundleURLSchemes"] as? [String])?.first ?? released.scheme
        let folder = (info["OortCleanSupportFolder"] as? String).flatMap { $0.isEmpty || $0.contains("/") ? nil : $0 }
        return MenuOwner(bundleId: id, scheme: scheme, supportFolder: folder ?? released.supportFolder, appURL: app)
    }

    /// The link that brings the app forward at a place: a tab of `AppLink`, or "settings".
    public func link(_ place: String) -> URL { URL(string: "\(scheme)://\(place)")! }

    /// The summary's path in the person's home folder.
    public func summaryPath(home: String) -> String {
        home + "/Library/Application Support/" + supportFolder + "/" + MenuSummary.fileName
    }

    /// The notice the app posts when a menu bar switch changes. Its name holds the app's id, so the Dev build and
    /// the released app do not hear each other. It carries nothing.
    public var notice: Notification.Name { MenuOwner.notice(appBundleId: bundleId) }

    public static func notice(appBundleId: String) -> Notification.Name { .init(appBundleId + ".menu-changed") }

    /// The menu bar part's own bundle id: the app's with `.menu`.
    public static func agentId(appBundleId: String) -> String { appBundleId + ".menu" }

    /// Reads one of the app's preferences, fresh, without writing anything.
    public func pref(_ key: String) -> Any? { CFPreferencesCopyAppValue(key as CFString, bundleId as CFString) }

    public func flag(_ key: String, default d: Bool) -> Bool { (pref(key) as? Bool) ?? d }
}
