// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation

public enum Format {
    /// Bytes as the Finder shows them (powers of 1000).
    public static func bytes(_ b: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, b), countStyle: .file)
    }

    public static func bytes(_ b: Int64?, unknown: String) -> String {
        b.map(bytes) ?? unknown
    }

    /// The data volume's mount prefix, which macOS hides in the Finder.
    static let dataVolume = "/System/Volumes/Data"

    /// A path as a person reads it: without the data volume's prefix, and with the home folder as "~".
    public static func path(_ p: String, home: String) -> String {
        var s = p
        if s.hasPrefix(dataVolume + "/") { s = String(s.dropFirst(dataVolume.count)) }
        if s == home { return "~" }
        if s.hasPrefix(home + "/") { return "~" + s.dropFirst(home.count) }
        return s
    }

    /// The last part of a path.
    public static func name(_ p: String) -> String { (p as NSString).lastPathComponent }

    /// The folder a path is in, as a person reads it.
    public static func folder(_ p: String, home: String) -> String {
        path((p as NSString).deletingLastPathComponent, home: home)
    }

    public static func date(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: d)
    }

    public static func day(_ d: Date) -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("d MMMM")
        return f.string(from: d)
    }

    /// When an earlier scan was: the time today, otherwise the day and time.
    public static func when(_ d: Date, now: Date) -> String {
        let f = DateFormatter()
        if Calendar.current.isDate(d, inSameDayAs: now) { f.timeStyle = .short; f.dateStyle = .none } else { f.setLocalizedDateFormatFromTemplate("d MMMM HH:mm") }
        return f.string(from: d)
    }

    /// "1 item", "3 items".
    public static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }

    /// Names as words: "Chrome", "Chrome and Edge", "Chrome, Edge and Brave".
    public static func list(_ names: [String]) -> String {
        names.count <= 2 ? names.joined(separator: " and ") : names.dropLast().joined(separator: ", ") + " and " + names.last!
    }
}
