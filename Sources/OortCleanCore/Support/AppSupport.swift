// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation

/// The app's own folder under Application Support: the scan index and the holding folder live in it.
public enum AppSupport {
    /// "oort clean". The Dev build names its own folder in its Info.plist (`OortCleanSupportFolder`, "oort clean Dev"),
    /// so it never shares the index or the holding folder with a released copy on the same Mac.
    public static let folderName: String = {
        if let n = Bundle.main.object(forInfoDictionaryKey: "OortCleanSupportFolder") as? String, !n.isEmpty, !n.contains("/") { return n }
        return "oort clean"
    }()

    /// The folder relative to the home folder.
    public static var relative: String { "Library/Application Support/" + folderName }
}
