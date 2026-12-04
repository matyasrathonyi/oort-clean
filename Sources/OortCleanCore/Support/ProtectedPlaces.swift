// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation

/// Folders macOS guards with a privacy prompt or with Full Disk Access. Reading one of the prompting folders makes
/// macOS ask the person, and the read waits for the answer. The first scan runs with no permission and asks for
/// nothing (SPEC section 8), so without Full Disk Access these folders are not entered.
public enum ProtectedPlaces {
    /// Relative to the home folder. In a test guest on macOS 27.2 a scan of the whole volume raised prompts for
    /// Documents, Downloads and the Apple Music media library. The rest are guarded by Full Disk Access or by their
    /// own prompt; which of them prompt rather than refuse is not confirmed, so none is entered.
    public static let underHome = [
        "Desktop", "Documents", "Downloads",
        "Library/Mobile Documents", "Library/CloudStorage",
        "Library/Containers", "Library/Group Containers", "Library/Mail", "Library/Messages", "Library/Safari",
        "Library/Biome", "Library/Trial", "Library/Metadata", "Library/Calendars", "Library/Reminders",
        "Library/Application Support/AddressBook", "Library/Application Support/CallHistoryDB",
        "Library/Application Support/com.apple.TCC", "Pictures/Photos Library.photoslibrary", ".Trash",
        "Music/Music", "Music/iTunes", "Movies/TV",
    ]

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
