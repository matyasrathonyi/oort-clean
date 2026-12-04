// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation
import os

/// Folders macOS guards with a privacy prompt or with Full Disk Access. Reading one of the prompting folders makes
/// macOS ask the person, and the read waits for the answer. The first scan runs with no permission and asks for
/// nothing (SPEC section 8), so without Full Disk Access these folders are not entered.
public enum ProtectedPlaces {
    /// Relative to the home folder.
    ///
    /// Measured in a test guest on macOS 27.2 (2026-12-04): a walk that opened every folder of the home folder, with
    /// Apple's own apps opened once beforehand, found nine folders whose open waits for a prompt: Desktop, Documents,
    /// Downloads, `Music/Music`, `Movies/TV`, `Pictures/Photos Library.photoslibrary`, `Library/Photos`, and the
    /// caches of Music and TV (`Library/Caches/com.apple.Music`, `Library/Caches/com.apple.TV`, the media library
    /// prompt). The last three were missing before, and Junk's user-caches rule waited on the media library prompt.
    /// The rest are guarded by Full Disk Access or by their own prompt and refuse without asking in that guest;
    /// whether any of them prompts on another Mac is not confirmed, so none is entered.
    public static let underHome = [
        "Desktop", "Documents", "Downloads",
        "Library/Mobile Documents", "Library/CloudStorage",
        "Library/Containers", "Library/Group Containers", "Library/Mail", "Library/Messages", "Library/Safari",
        "Library/Biome", "Library/Trial", "Library/Metadata", "Library/Calendars", "Library/Reminders",
        "Library/Application Support/AddressBook", "Library/Application Support/CallHistoryDB",
        "Library/Application Support/com.apple.TCC", "Pictures/Photos Library.photoslibrary", ".Trash",
        "Music/Music", "Music/iTunes", "Movies/TV",
        "Library/Photos", "Library/Caches/com.apple.Music", "Library/Caches/com.apple.TV",
    ]

    /// Packages that Photos, Music and TV keep their libraries in. macOS asks before an app reads the system photo
    /// library, wherever the person moved it, so a scan never enters a folder with one of these extensions unless
    /// it has Full Disk Access (`ScanOptions.enterLibraries`).
    public static let libraryExtensions: Set<String> = ["photoslibrary", "photolibrary", "musiclibrary", "tvlibrary", "aplibrary"]

    /// True when a folder name ends in one of `libraryExtensions`, compared without regard to case.
    public static func isLibrary(name: some StringProtocol) -> Bool {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
        return libraryExtensions.contains(name[name.index(after: dot)...].lowercased())
    }

    /// True when `path` is a protected place of `home`, lies inside one, or has a library package on its way.
    public static func isProtected(_ path: String, home: String) -> Bool {
        if underHome.contains(where: { isSameOrUnder(path, home + "/" + $0) }) { return true }
        return path.split(separator: "/").contains { isLibrary(name: $0) }
    }

    /// A file only a process with Full Disk Access can open. Opening it never raises a prompt.
    static let probe = "/Library/Application Support/com.apple.TCC/TCC.db"

    /// True when this process has Full Disk Access. Asks for nothing.
    public static func fullDiskAccessGranted() -> Bool {
        let fd = open(probe, O_RDONLY | O_CLOEXEC)
        if fd >= 0 { close(fd); return true }
        return false
    }

    /// The places not to enter for a home folder: none with Full Disk Access, all of them without.
    public static func toAvoid(home: String, fullDiskAccess: Bool = fullDiskAccessGranted()) -> [String] {
        fullDiskAccess ? [] : underHome.map { home + "/" + $0 }
    }
}

/// Every folder the scanners and the rule matcher open is named here first. Nothing listens in the app. A test
/// listens, to prove that no scan and no rule opens a protected place the person did not choose (SPEC section 8).
public enum FolderOpens {
    private static let listeners = OSAllocatedUnfairLock<[Int: @Sendable (String) -> Void]>(initialState: [:])
    private static let nextId = OSAllocatedUnfairLock(initialState: 0)

    /// Starts listening. Returns a token for `stopListening`.
    public static func listen(_ f: @escaping @Sendable (String) -> Void) -> Int {
        let id = nextId.withLock { v -> Int in v += 1; return v }
        listeners.withLock { $0[id] = f }
        return id
    }

    public static func stopListening(_ id: Int) { _ = listeners.withLock { $0.removeValue(forKey: id) } }

    /// Called just before a folder is opened.
    @inline(__always) static func willOpen(_ path: String) {
        let fs = listeners.withLock { $0.isEmpty ? nil : Array($0.values) }
        guard let fs else { return }
        for f in fs { f(path) }
    }
}
