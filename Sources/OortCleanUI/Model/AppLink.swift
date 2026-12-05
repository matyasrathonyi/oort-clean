// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The app's URL: `oortclean://junk` (the Dev build: `oortclean-dev://junk`) brings the window forward at a tab, so
// an agent can hand the person to the app (`hand_to_person` in docs/MCP.md). A link only chooses a tab. It never
// ticks, reviews, cleans, frees or puts back anything, and it takes no path.

import Foundation

public enum AppLink {
    /// The tab a link asks for, or nil when the link is not one of this app's: another scheme, any user, password,
    /// port, path, query or fragment, or an unknown tab.
    public static func tab(_ url: URL, scheme: String) -> Tab? {
        guard url.scheme?.lowercased() == scheme, url.user == nil, url.password == nil, url.port == nil,
              url.query == nil, url.fragment == nil, url.path.isEmpty || url.path == "/",
              let host = url.host?.lowercased() else { return nil }
        return Tab(rawValue: host)
    }
}
