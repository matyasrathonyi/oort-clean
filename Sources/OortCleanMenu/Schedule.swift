// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// When the menu bar part reads, and what it redraws (docs/MENU-BAR.md). Setting a status item's title costs about 50
// times what the readings cost, even when the text does not change, so the bar is redrawn only when its text changes.

import Foundation

/// What the agent reads and how often, for one state of the menu.
public struct PollPlan: Equatable, Sendable {
    /// Seconds between readings. Nil: no timer at all.
    public var interval: Double?
    /// How late the system may fire the timer, so its wakeups can be grouped with others.
    public var tolerance: Double
    /// True: every reading (the menu is open). False: only the free space.
    public var readsAll: Bool
}

public enum Poll {
    /// The menu is open: every reading once a second.
    public static let open = PollPlan(interval: 1, tolerance: 0.1, readsAll: true)
    /// The menu is closed and the bar shows the free space: one `statfs` a minute, nothing else.
    public static let closedWithFigure = PollPlan(interval: 60, tolerance: 10, readsAll: false)
    /// The menu is closed and the bar shows only the icon: nothing to read, so no timer.
    public static let closedIconOnly = PollPlan(interval: nil, tolerance: 0, readsAll: false)
    /// The low-disk reminder alone: one `statfs` an hour.
    public static let reminderOnly = PollPlan(interval: 3600, tolerance: 300, readsAll: false)

    /// The reminder checks the free space at every reading the plan makes anyway, and at least once an hour.
    public static func plan(menuOpen: Bool, figureInBar: Bool, reminder: Bool = false) -> PollPlan {
        menuOpen ? open : figureInBar ? closedWithFigure : reminder ? reminderOnly : closedIconOnly
    }
}

/// The text in the bar beside the icon. `change` answers whether it must be set: only when it differs from what is shown.
public struct BarText: Sendable {
    public private(set) var shown: String?
    public init() {}

    /// Records `text` and returns true when the status item's title must be set.
    public mutating func change(to text: String?) -> Bool {
        guard text != shown else { return false }
        shown = text
        return true
    }
}

public enum MenuFormat {
    /// The same figure the app shows (`ByteCountFormatter`, file style).
    public static func bytes(_ b: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, b), countStyle: .file)
    }

    /// The free space in the bar: whole GB from 10 GB up, one decimal below, so the text changes rarely.
    public static func barFigure(_ b: Int64) -> String {
        let gb = Double(max(0, b)) / 1e9
        if gb >= 1000 { return String(format: "%.1f TB", gb / 1000) }
        if gb >= 10 { return "\(Int(gb.rounded(.down))) GB" }
        if gb >= 1 { return String(format: "%.1f GB", (gb * 10).rounded(.down) / 10) }
        return "\(Int((Double(max(0, b)) / 1e6).rounded(.down))) MB"
    }

    /// A rate: "0 KB/s" when nothing moves, never "Zero KB/s".
    public static func rate(_ perSecond: Double) -> String {
        let b = Int64(max(0, perSecond).rounded())
        return (b < 1000 ? "\(b == 0 ? 0 : 1) KB" : bytes(b)) + "/s"
    }

    public static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }

    /// "21.3 GB of 32 GB" style.
    public static func of(_ part: Int64, _ whole: Int64) -> String { "\(bytes(part)) of \(bytes(whole))" }
}

/// The menu's lines, from the readings, as words. Kept apart from AppKit so they can be tested.
public struct MenuLines: Equatable, Sendable {
    public var disk: String
    public var memory: String
    public var cpu: String
    /// Nil on a Mac with no battery: the line is hidden.
    public var battery: String?
    public var network: String

    public static let reading = "Reading…"

    public static func make(disk: DiskSpace?, memory: MemoryUse?, pressure: MemoryPressure?, cpu: Double?,
                            heat: ProcessInfo.ThermalState, battery: Battery?, network: NetworkReader.Rate?) -> MenuLines {
        let d = disk.map { "\(MenuFormat.bytes($0.free)) free of \(MenuFormat.bytes($0.total))" } ?? "Not readable"
        var m = memory.map { MenuFormat.of($0.used, $0.total) } ?? "Not readable"
        if let pressure { m += ", pressure \(pressure.words)" }
        var c = cpu.map(MenuFormat.percent) ?? reading
        if let h = Heat.words(heat) { c += ", \(h)" }
        let b = battery.map { b -> String in
            let state = b.charging ? "charging" : b.onPower ? (b.charged || b.percent >= 100 ? "charged" : "on power") : "on battery"
            return "\(b.percent)%, \(state)"
        }
        let n = network.map { "In \(MenuFormat.rate($0.inPerSecond)), out \(MenuFormat.rate($0.outPerSecond))" } ?? reading
        return MenuLines(disk: d, memory: m, cpu: c, battery: b, network: n)
    }
}

/// How long ago a scan was, in plain words: "just now", "5 minutes ago", "2 hours ago", "3 days ago". The app and the
/// menu bar part say a figure's age the same way wherever a figure from an earlier scan is shown (the owner,
/// 2026-12-07: nothing scans until the person asks, so a figure may be old).
public enum ScanAge {
    public static func ago(_ seconds: TimeInterval) -> String {
        let s = max(0, seconds.isFinite ? seconds : 0)
        func n(_ v: Int, _ unit: String) -> String { "\(v) \(unit)\(v == 1 ? "" : "s") ago" }
        if s < 60 { return "just now" }
        if s < 3600 { return n(Int(s / 60), "minute") }
        if s < 86_400 { return n(Int(s / 3600), "hour") }
        return n(Int(s / 86_400), "day")
    }

    /// "Scanned 2 hours ago."
    public static func sentence(_ seconds: TimeInterval) -> String { "Scanned \(ago(seconds))." }
}

/// The menu's lines from the app's last look.
public enum MenuText {
    /// The Junk line: what the app's last read of Junk would free, and how long ago that read was when it is known.
    /// It opens the app at Junk; the person cleans there.
    public static func junk(_ canGo: Int64?, scannedAgo: TimeInterval? = nil) -> String {
        guard let canGo else { return "Look for junk…" }
        let age = scannedAgo.map { ", scanned " + ScanAge.ago($0) } ?? ""
        return canGo > 0 ? "Junk: \(MenuFormat.bytes(canGo)) can go\(age)…" : "Junk: nothing to clean\(age)"
    }

    /// The one quiet line of the offer of oort, only when the app shows it beside the person's own files (SPEC
    /// section 7) and its switch is on. Never a badge, never a notification. The file alone never shows it: the
    /// menu bar part's own reading of the disk must agree that the disk is nearly full (less free space than
    /// `nearlyFullGB`, the reminder's threshold) and that little can be cleaned (the app's own rule,
    /// `MenuOffer.littleJunkShare`, against the space in use it reads itself).
    public static func offer(_ s: MenuSummary?, disk: DiskSpace?, nearlyFullGB: Int, offerSwitch: Bool) -> String? {
        guard offerSwitch, let s, let b = s.ownFilesOffer, b > 0, let c = s.canGo, let disk else { return nil }
        let used = max(0, disk.total - disk.free)
        guard disk.free < Int64(nearlyFullGB) * 1_000_000_000, used > 0, b <= used,
              Double(c) < Double(used) * MenuOffer.littleJunkShare else { return nil }
        return "Your own files take \(MenuFormat.bytes(b)). Keep them in oort…"
    }
}
