// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// What the app and its menu bar part share: the small summary the app saves for the menu, the names of the switches,
// and the notice the app posts when one changes. The menu bar part links only this module, its panel, AppKit and Foundation:
// no scan engine, no rules, no view framework.

import Darwin
import Foundation

/// A small file another process may have written: opened without following a link at its last part and without
/// waiting, checked with `fstat` on that same descriptor (a regular file, at most `max` bytes, and when `owner` is
/// given, owned by that user), and read from it, never more than `max` bytes. The menu bar part links no scan engine,
/// so this is its own copy of the core's `SmallFile`.
public enum MenuFile {
    public static func read(_ path: String, max: Int, owner: uid_t? = nil) -> Data? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size >= 0, st.st_size <= Int64(max) else { return nil }
        if let owner, st.st_uid != owner { return nil }
        let want = Int(st.st_size)
        var buf = [UInt8](repeating: 0, count: want + 1)
        var got = 0
        while got <= want {
            let n = buf.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress! + got, want + 1 - got) }
            if n < 0 { if errno == EINTR { continue }; return nil }
            if n == 0 { break }
            got += n
        }
        // A file that grew past its size since fstat is not the file that was checked.
        return got <= want ? Data(buf[0..<got]) : nil
    }
}

/// The offer's rule the app and the menu bar part share (SPEC section 7).
public enum MenuOffer {
    /// "Little can be cleaned" (the owner, 2026-12-05; the figure is suggested): what can go is under this share of
    /// the used space. The cleaner helps first; the offer comes when it cannot.
    public static let littleJunkShare = 0.05
}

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
    /// When the read behind `canGo` was made, seconds since 1970. The panel says its age. Nil in a summary of an
    /// earlier build: then `savedAt` stands for it.
    public var scannedAt: Double?

    public init(savedAt: Double, canGo: Int64?, ownFilesOffer: Int64?, scannedAt: Double? = nil) {
        self.savedAt = savedAt; self.canGo = canGo; self.ownFilesOffer = ownFilesOffer; self.scannedAt = scannedAt
    }

    /// The same summary without the time it was saved, to tell whether it must be written again.
    public func sameFigures(_ o: MenuSummary?) -> Bool {
        o?.canGo == canGo && o?.ownFilesOffer == ownFilesOffer && o?.scannedAt == scannedAt
    }

    /// When the figures were read: the scan's time, or the save's in a summary of an earlier build.
    public var readAt: Double { scannedAt ?? savedAt }

    /// Read only from a regular file of this user, not a link, of at most `maxBytes` (`MenuFile`).
    public static func read(_ path: String) -> MenuSummary? {
        guard let d = MenuFile.read(path, max: maxBytes, owner: getuid()) else { return nil }
        return try? JSONDecoder().decode(MenuSummary.self, from: d)
    }

    /// Older than this, the app's last look is not shown (decided by the builder 2026-12-05, revertible).
    public static let maxAge: TimeInterval = 7 * 24 * 3600
    /// A clock a little ahead of the file's time is not a summary from the future.
    public static let clockSlack: TimeInterval = 300

    /// The summary as the menu may show it, checked against the menu bar part's own reading of the disk: nil when
    /// it was saved in the future or more than `maxAge` ago, or when a figure is below zero or above the space in
    /// use. Any process of this user can write the file; this bounds what a forged one can show, it does not stop it.
    public func checked(now: Date, disk: DiskSpace?) -> MenuSummary? {
        let t = now.timeIntervalSince1970
        guard savedAt.isFinite, savedAt <= t + Self.clockSlack, readAt.isFinite, readAt <= t + Self.clockSlack, t - readAt <= Self.maxAge,
              let disk else { return nil }
        let used = max(0, disk.total - disk.free)
        for v in [canGo, ownFilesOffer].compactMap({ $0 }) where v < 0 || v > used { return nil }
        return self
    }

    public func write(_ path: String) throws {
        let d = try JSONEncoder().encode(self)
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try d.write(to: URL(fileURLWithPath: path), options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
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
              let d = MenuFile.read(app.appendingPathComponent("Contents/Info.plist").path, max: 4 << 20),
              let info = (try? PropertyListSerialization.propertyList(from: d, format: nil)) as? [String: Any],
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
