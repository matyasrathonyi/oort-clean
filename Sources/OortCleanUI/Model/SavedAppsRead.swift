// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation
import OortCleanCore

/// The Apps tab's last read, saved in the index folder beside Junk's (`SavedJunkRead`), so a launch shows the apps at
/// once with the read's age. Never a basis for a removal: a removal pressed on it reads the apps again first
/// (`AppsModel.askToRemoveApp`), and the engine checks every item again as for any removal.
public struct SavedAppsRead: Codable, Sendable {
    /// The file's name in the index folder, without `.json` (`IndexStore.saveJSON`).
    public static let name = "apps-read"
    /// Larger than this is not a read the app wrote, and is not read back.
    public static let maxBytes = 32 << 20

    /// When the read was made, seconds since 1970.
    public var scannedAt: Double
    public var report: AppsReport
    /// When each app was last opened, as the read knew it (seconds since 1970, by app path), so the kept read shows
    /// what the fresh one showed ("Last opened 3 December"). Nil in a file written before 2026-12-08.
    public var lastUsed: [String: Double]?

    public init(scannedAt: Double, report: AppsReport, lastUsed: [String: Double]? = nil) {
        self.scannedAt = scannedAt; self.report = report; self.lastUsed = lastUsed
    }

    /// The read saved in an index folder, or nil. Reads only that one small file, never a link.
    public static func load(indexFolder: String) -> SavedAppsRead? {
        guard let d = AgentShare.readSmall(indexFolder + "/" + name + ".json", max: maxBytes) else { return nil }
        return try? JSONDecoder().decode(SavedAppsRead.self, from: d)
    }
}
