// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// How far a scan is, for the progress indicator under the headline (docs/DESIGN.md section 4, "A scan"; the owner,
// 2026-12-08). Every measure is a count of what is done out of what there is, never a time: Junk counts its rules,
// Apps the apps whose size is final out of the apps listed, the Overview's walk the bytes read out of the volume's used
// bytes. The Overview's scan reads up to three of them at once; each read that is part of it is an equal share.

import Foundation

/// What a page's indicator shows: how far its scan is, or that it ended. Nothing reads while `idle`.
public enum ScanReading: Equatable, Sendable {
    case idle
    case reading(Double)
    /// The scan ended with a result: the indicator fills and fades.
    case done
    /// The scan failed: the indicator fades where it is, it does not fill.
    case failed
}

/// The Overview's scan: the reads that are part of it and how far each is. A read that joins counts until the whole
/// scan is over, at 1 once it ended, so a read that ends first never takes its share away.
struct ScanMeter {
    enum Part: Hashable { case walk, rules, apps }
    private(set) var joined: [Part: Double] = [:]

    /// Takes the reads running now, each with how far it is, and returns how far the whole scan is: the mean of every
    /// read that joined it. Nil when none runs; the scan is then over and the next one starts from nothing.
    mutating func take(_ running: [Part: Double]) -> Double? {
        if running.isEmpty { joined = [:]; return nil }
        for k in joined.keys where running[k] == nil { joined[k] = 1 }
        for (k, v) in running { joined[k] = max(joined[k] ?? 0, min(1, max(0, v))) }
        return joined.values.reduce(0, +) / Double(joined.count)
    }
}

extension ScanReading {
    /// Junk's page: the rules read out of the rules to read.
    @MainActor static func junk(_ j: JunkModel) -> ScanReading {
        if let f = j.readFraction { return .reading(f) }
        if case .failed = j.phase { return .failed }
        return .done
    }

    /// Apps' page: the apps whose size is final out of the apps listed.
    @MainActor static func apps(_ a: AppsModel) -> ScanReading {
        if let f = a.readFraction { return .reading(f) }
        if case .failed = a.phase { return .failed }
        return .done
    }
}
