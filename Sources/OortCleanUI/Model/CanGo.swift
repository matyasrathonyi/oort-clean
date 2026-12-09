// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation
import OortCleanCore
import OortCleanMenu

/// What can go, as every surface says it: the Overview's headline, Junk's headline, the Clean button and the
/// sidebar (SPEC promise 2: one total, the same on every screen). Each reads `JunkModel.total` here and nowhere else,
/// so they cannot disagree (`ScanOnRequestTests`). Since 2026-12-07 (the owner) the Overview's headline is what can go, with
/// the free space as the quiet line under it.
@MainActor enum CanGo {
    /// Junk's figure on its pile and on the Overview: what can go, or calm words when nothing is ticked.
    static func figure(_ j: JunkModel) -> StageFigure {
        if j.running != nil { return soFar(j) }
        // Found, and nothing of it ticked (after a clean, or the person's own choice): a calm headline, not "Zero KB
        // can go" over a pile of what stays.
        if j.nothingTicked { return StageFigure(text: "Nothing ticked", value: 0) }
        // Only tools' own cleanups ticked: words, never their folders' size, which the tools may not free at all
        // (2026-12-09, after a second run of two tools freed nothing under "1.68 GB for its own tool to clean").
        if j.onlyToolsTicked { return toolsOnly(j.tickedToolTitles.count) }
        return StageFigure(text: Format.bytes(j.total), value: Double(j.total), qualifier: "can go")
    }

    /// The headline when only tools' own cleanups are ticked: what Clean will run, counted, "1 tool cleanup" or "2 tool
    /// cleanups". Each tool decides what goes of its folder, so no size is promised (the owner, 2026-12-09; it replaces
    /// "Nothing on the pile", which contradicted the filled Clean).
    static func toolsOnly(_ n: Int) -> StageFigure {
        StageFigure(text: Format.count(n, "tool cleanup", "tool cleanups"), value: Double(n))
    }

    /// The headline when nothing that rebuilds by itself was found.
    static let nothingLeft = StageFigure(text: "Nothing left", value: 0, qualifier: "that rebuilds by itself")

    /// While a read rule by rule runs (docs/DESIGN.md section 4, "A scan"): what can go of what was read so far, rising
    /// as each rule is read and never falling, with "so far" beside it; "Looking…" until something that can go is found.
    /// Never a figure of the read before. When the read ends the figure stays and "so far" goes.
    static func soFar(_ j: JunkModel) -> StageFigure {
        j.total > 0 ? StageFigure(text: Format.bytes(j.total), value: Double(j.total), qualifier: "can go so far")
            : StageFigure(text: "Looking…", value: 0)
    }

    /// The line under the headline while a read rule by rule runs: what is read now ("Reading app caches…").
    static func readingLine(_ j: JunkModel) -> String? {
        guard j.running != nil else { return nil }
        return j.readingLine ?? "Reading the rules…"
    }

    /// The figure of Review: what is chosen of what was found, or, when only tools' own cleanups are ticked, the
    /// pile's words (never "Zero KB chosen" over a ticked tool, and never a tool's folder as what goes).
    static func reviewFigure(_ j: JunkModel) -> StageFigure {
        if j.onlyToolsTicked { return toolsOnly(j.tickedToolTitles.count) }
        return StageFigure(text: Format.bytes(j.total), value: Double(j.total), qualifier: "chosen of \(Format.bytes(j.found)) found")
    }

    /// True when Junk has a result to show: read in this run, saved by an earlier one, or being read again over one.
    static func hasResult(_ j: JunkModel) -> Bool {
        switch j.phase {
        case .ready: true
        case .scanning: j.report != nil
        case .idle, .failed: false
        }
    }

    /// The Overview's headline. What can go once Junk has a result; while the first read runs, "Looking…"; before
    /// any scan (and when Junk's rules could not run) the free space, the one true figure there is then. Never a zero
    /// or a made-up figure.
    static func overviewFigure(_ app: AppModel) -> StageFigure? {
        let j = app.junk
        if j.running != nil { return soFar(j) }
        if hasResult(j) {
            // Nothing that rebuilds by itself was found: Junk's own words for it, never a large "Zero KB".
            if j.found == 0 && !j.onlyToolsTicked { return nothingLeft }
            return figure(j)
        }
        if j.phase == .scanning { return StageFigure(text: "Looking…", value: 0) }
        return freeFigure(app)
    }

    /// The sentence before any scan, on the Overview, Junk and Apps: a promise, under the headline (the lead, 2026-12-07).
    static let beforeScan = "Nothing is scanned until you ask."

    /// Junk's and Apps' headline before any scan: words in the page's own voice, set as "Looking…" is, never a
    /// figure. The free space is about the disk, so it is the Overview's alone.
    static let notScanned = StageFigure(text: "Not scanned yet", value: 0)

    /// What each page's quiet box says before any scan, with the page's mark.
    enum Press {
        static let overview = "Press Scan to see where your space went."
        static let junk = "Press Scan to find what can go."
        static let apps = "Press Scan to list your apps."
    }

    /// The free space as the figure, with the volume's size beside it.
    static func freeFigure(_ app: AppModel) -> StageFigure? {
        guard let free = free(app), let size = capacity(app) else { return nil }
        return StageFigure(text: Format.bytes(free), value: Double(free), qualifier: "free of \(Format.bytes(size))")
    }

    /// "9.4 GB free of 245.11 GB.", the quiet line under what can go.
    static func freeLine(_ app: AppModel) -> String? {
        guard let free = free(app), let size = capacity(app) else { return nil }
        return "\(Format.bytes(free)) free of \(Format.bytes(size))."
    }

    /// "This Mac's disk" in Details, in the headline's terms: used is the whole disk less the free space the headline
    /// says, macOS's own volume included, and the parts add up to the disk. The free space is read now; the named
    /// parts are the scan's, and "macOS and other volumes" is what is left of the used space.
    static func disk(_ app: AppModel) -> (used: Int64, capacity: Int64, parts: [OverviewModel.BarPart])? {
        guard let o = app.overview.overview else { return nil }
        let size = Self.capacity(app) ?? o.volume.totalCapacity
        let freeNow = min(size, Self.free(app) ?? o.volume.available)
        let used = size - freeNow
        var parts = app.overview.barParts
        let named = parts.filter { $0.kind == .named || $0.kind == .remainder }.reduce(0) { $0 + $1.bytes }
        for i in parts.indices {
            switch parts[i].kind {
            case .otherVolumes: parts[i].bytes = max(0, used - named)
            case .free: parts[i].bytes = freeNow
            default: break
            }
        }
        return (used, size, parts)
    }

    /// The free space now: a fact of the file system, read at any time, never from an old scan.
    static func free(_ app: AppModel) -> Int64? { app.map.free ?? app.overview.overview?.volume.available }
    static func capacity(_ app: AppModel) -> Int64? { app.map.capacity ?? app.overview.overview?.volume.totalCapacity }

    /// The Clean button's words: "Clean 12.45 GB", or "Clean" when nothing is ticked.
    static func cleanTitle(_ j: JunkModel) -> String { j.total > 0 ? "Clean \(Format.bytes(j.total))" : "Clean" }

    /// The sidebar's figure beside Junk: what can go, the same figure as Junk's headline and the Clean button, from
    /// this run's read or an earlier run's, also while it is read again. The row has no room for the age; the Overview
    /// and Junk say it (the lead, 2026-12-07: a sidebar without the figure the page shows read as a disagreement). A
    /// tool's own cleanup alone has no figure here, as it has none on the Clean button: the tool decides what goes.
    static func sidebar(_ j: JunkModel) -> String? {
        guard hasResult(j), j.total > 0 else { return nil }
        return Format.bytes(j.total)
    }

    /// "Scanned 2 hours ago." for a result from an earlier run, with "Updating." while it is read again. Nil for a
    /// result of this run. `app.minute` is read so the words follow the clock.
    static func age(_ app: AppModel, of date: Date?) -> String? {
        guard let date else { return nil }
        _ = app.minute
        let s = ScanAge.sentence(app.overview.services.now().timeIntervalSince(date))
        return app.isScanning ? s + " Updating." : s
    }

    /// The age of what the Overview shows: the older of its Map and Junk's read, when either is from an earlier run.
    static func overviewAge(_ app: AppModel) -> String? {
        let dates = [app.overview.savedAt, app.junk.savedAt].compactMap { $0 }
        return age(app, of: dates.min())
    }
}
