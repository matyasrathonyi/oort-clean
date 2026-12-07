// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation

/// Junk's last read, saved beside the saved Map so the app can show its result, with its age, without reading the
/// disk at launch (the owner, 2026-12-07: nothing scans until the person asks). It is only ever shown. It is never
/// a basis for a removal: a Clean pressed on it reads the rules again first and cleans only what that fresh read
/// finds of what was ticked (`JunkModel.clean`), and the removal engine checks every item again (SPEC section 3).
public struct SavedJunkRead: Codable, Sendable {
    /// The file's name in the index folder, without `.json` (`IndexStore.saveJSON`).
    public static let name = "junk-read"
    /// Larger than this is not a read the app wrote, and is not read back.
    public static let maxBytes = 32 << 20

    /// When the read was made, seconds since 1970.
    public var scannedAt: Double
    /// The report as the rules ticked it, before the person's defaults.
    public var report: JunkReport
    /// What removing each item gives back at once, by path, for the items a person may remove.
    public var frees: [String: Int64]
    public var heldByOtherNames: [String: Int64]
    public var heldBySnapshots: [String: Int64]
    public var heldByOtherSnapshots: [String: Int64]

    public init(scannedAt: Double, report: JunkReport, frees: [String: Int64], heldByOtherNames: [String: Int64] = [:],
                heldBySnapshots: [String: Int64] = [:], heldByOtherSnapshots: [String: Int64] = [:]) {
        self.scannedAt = scannedAt; self.report = report; self.frees = frees; self.heldByOtherNames = heldByOtherNames
        self.heldBySnapshots = heldBySnapshots; self.heldByOtherSnapshots = heldByOtherSnapshots
    }

    /// The read saved in an index folder, or nil. Reads only that one small file, never a link.
    public static func load(indexFolder: String) -> SavedJunkRead? {
        guard let d = AgentShare.readSmall(indexFolder + "/" + name + ".json", max: maxBytes) else { return nil }
        return try? JSONDecoder().decode(SavedJunkRead.self, from: d)
    }
}
