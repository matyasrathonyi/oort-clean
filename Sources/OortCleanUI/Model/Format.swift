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

    /// The bytes a size stands for as `bytes` shows it: rounded as the Finder rounds it (powers of 1000, whole
    /// kilobytes, megabytes to one place, larger units to two), so `bytes(shown(b)) == bytes(b)`.
    public static func shown(_ b: Int64) -> Int64 { rounded(b).bytes }

    /// A size rounded as `bytes` shows it, and its unit (0: bytes, 1: KB, 2: MB, 3: GB, ...).
    static func rounded(_ b: Int64) -> (bytes: Int64, unit: Int) {
        let b = max(0, b)
        // Under a kilobyte the Finder says the bytes themselves; nothing at all is "Zero KB".
        if b < 1000 { return (b, b == 0 ? 1 : 0) }
        let units: [(size: Double, places: Double)] = [(1e3, 1), (1e6, 10), (1e9, 100), (1e12, 100), (1e15, 100)]
        var i = 0
        while i + 1 < units.count && Double(b) >= units[i + 1].size { i += 1 }
        var u = units[i]
        var v = (Double(b) / u.size * u.places).rounded() / u.places
        // 999.6 KB reads "1 MB": a figure that rounds up to the next unit is said in that unit.
        if v >= 1000, i + 1 < units.count { i += 1; u = units[i]; v = (Double(b) / u.size * u.places).rounded() / u.places }
        return (Int64((v * u.size).rounded()), i + 1)
    }

    /// A total as a person adds it up from the rows that show its parts: when every row is in the total's own unit,
    /// the sum of the rows as shown (34 KB and 30 KB make 64 KB, though the bytes make 63.5 KB); when the rows mix
    /// units (31.5 MB, 950 KB, 4 KB), nobody adds them digit by digit, and the total is the bytes', so it stays the
    /// figure the app's tile and the result say.
    public static func total(_ parts: [Int64]) -> Int64 {
        let exact = parts.reduce(0) { $0 + max(0, $1) }
        let unit = rounded(exact).unit
        guard parts.allSatisfy({ rounded($0).unit == unit }) else { return exact }
        return parts.reduce(0) { $0 + shown($1) }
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
