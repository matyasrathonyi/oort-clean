// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The app's URL: `oortclean://junk` (the Dev build: `oortclean-dev://junk`) brings the window forward at a tab, so
// an agent can hand the person to the app (`hand_to_person` in docs/MCP.md). A link only chooses a tab, or Settings
// (`oortclean://settings`, from the menu bar part's "Settings…"), or Junk ready to clean (`oortclean://junk-ready`,
// from the low-disk reminder's "Clean junk": the person's own press cleans), or the Overview's Details at the list of
// the person's own files (`oortclean://files`, the Files tab's link before 2026-12-07: Old, or Largest when nothing is
// old). It never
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

    /// The place a link asks for: a tab, or Settings. Nil as for `tab`.
    public static func place(_ url: URL, scheme: String) -> Place? {
        if case .place(let p) = target(url, scheme: scheme) { return p }
        return nil
    }

    /// Where a link brings the app: a tab, Settings, Junk ready to clean (`junk-ready`), or the list of the person's own
    /// files (`files`). Nil as for `tab`.
    public static func target(_ url: URL, scheme: String) -> LinkTarget? {
        if let t = tab(url, scheme: scheme) { return .place(.tab(t)) }
        guard url.scheme?.lowercased() == scheme, url.user == nil, url.password == nil, url.port == nil,
              url.query == nil, url.fragment == nil, url.path.isEmpty || url.path == "/" else { return nil }
        switch url.host?.lowercased() {
        case "settings": return .place(.settings)
        case "junk-ready": return .junkReady
        case "files": return .files
        default: return nil
        }
    }
}
