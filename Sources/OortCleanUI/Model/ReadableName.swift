// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The name a list row shows for a path (docs/DESIGN.md section 8, "One row for every list"). A raw folder name is
// never a row's title when a better one can be read without a new permission: a cache named for an app's identifier
// takes the app's name (Launch Services knows it, `Services.appURL`), a build folder takes its project's name without
// the hash Xcode adds, and an identifier with no app on this Mac reads as a tidy form of its last parts. The raw
// path stays one hover away.

import Foundation

public struct ReadableName: Equatable, Sendable {
    /// What the row shows.
    public var name: String
    /// The app the item belongs to, when its identifier names an app on this Mac: its icon leads the row.
    public var app: URL?
    public var bundleId: String?

    @MainActor static var cache: [String: ReadableName] = [:]

    /// The readable name of a path's last part.
    @MainActor public static func of(_ path: String, appURL: (String) -> URL?) -> ReadableName {
        if let c = cache[path] { return c }
        let r = make(path, appURL: appURL)
        cache[path] = r
        return r
    }

    static func make(_ path: String, appURL: (String) -> URL?) -> ReadableName {
        let last = (path as NSString).lastPathComponent
        let parent = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
        if parent == "DerivedData", let project = buildProject(last) { return ReadableName(name: project) }
        // An app itself: its name without the extension, and its own icon.
        if last.hasSuffix(".app"), last.count > 4 { return ReadableName(name: String(last.dropLast(4)), app: URL(fileURLWithPath: path)) }
        if let id = bundleId(last) {
            if let url = appURL(id) {
                let shown = FileManager.default.displayName(atPath: url.path)
                let name = shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown
                return ReadableName(name: name.isEmpty ? LeftoverName.name(id) : name, app: url, bundleId: id)
            }
            return ReadableName(name: LeftoverName.name(id), bundleId: id)
        }
        return ReadableName(name: last)
    }

    /// `WeatherApp-fxzqhcrdabcdefghijklmnopqrst` -> "WeatherApp": Xcode names a project's build folder after the project
    /// with a dash and a hash of lowercase letters.
    static func buildProject(_ s: String) -> String? {
        guard let dash = s.lastIndex(of: "-") else { return nil }
        let hash = s[s.index(after: dash)...]
        guard hash.count >= 6, hash.allSatisfy({ $0.isASCII && $0.isLowercase }), dash > s.startIndex else { return nil }
        return String(s[..<dash])
    }

    /// A reverse-DNS identifier (`com.example.browser`): three or more parts, no spaces, a lowercase first part.
    static func bundleId(_ s: String) -> String? {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, !s.contains(" "), parts.allSatisfy({ !$0.isEmpty }),
              let first = parts.first, first.allSatisfy({ $0.isASCII && $0.isLowercase }) else { return nil }
        return s
    }
}
