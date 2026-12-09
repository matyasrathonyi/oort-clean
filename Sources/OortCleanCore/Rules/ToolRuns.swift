// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation

/// When each tool's own cleanup last ran from this app, and its folder's size then (docs/SPEC.md section 2, "Junk",
/// 2026-12-09). A tool's cleanup that ran is not ticked by default again until it is due: 7 days have passed, or its
/// folder grew by a tenth and at least 100 MB since. It is kept in the app's own folder (`tool-runs.json`), so a
/// relaunch remembers it, and it is only ever a reason not to tick: never a basis for running anything.
public struct ToolRuns: Codable, Sendable, Equatable {
    /// One tool's last run that exited 0.
    public struct Run: Codable, Sendable, Equatable {
        /// When it ran, seconds since 1970.
        public var at: Double
        /// Its folder's size: as the read before the run measured it, then the smallest a later read measured, so it is
        /// the folder after the run. Nil: not known, and only the time counts.
        public var folderBytes: Int64?

        public init(at: Double, folderBytes: Int64?) { self.at = at; self.folderBytes = folderBytes }
    }

    /// By rule id.
    public var runs: [String: Run]

    public init(runs: [String: Run] = [:]) { self.runs = runs }

    /// The file's name in the app's own folder, without `.json` (`IndexStore.saveJSON`).
    public static let name = "tool-runs"
    /// Larger than this is not a file the app wrote, and is not read back.
    static let maxBytes = 1 << 20
    /// After this long a tool's cleanup is due again, whatever its folder did (decided by the builder 2026-12-09,
    /// revertible: what such a cleanup takes, simulators made unavailable by an update and old package versions,
    /// builds up over days, and a weekly clean then runs it as before).
    public static let window: TimeInterval = 7 * 86_400
    /// Growth that makes a tool's cleanup due again before the window ends: a tenth of its folder, and at least this.
    public static let growthFloor: Int64 = 100_000_000

    /// Whether a tool's cleanup is due: it never ran from this app, its window is over, or its folder (`folderBytes`,
    /// as a read measured it now) grew past its size after the run.
    public func isDue(_ ruleId: String, folderBytes: Int64?, now: Date) -> Bool {
        guard let r = runs[ruleId] else { return true }
        if now.timeIntervalSince1970 - r.at >= Self.window || now.timeIntervalSince1970 < r.at { return true }
        guard let then = r.folderBytes, let size = folderBytes else { return false }
        return size - then >= max(Self.growthFloor, then / 10)
    }

    /// A tool's cleanup ran and exited 0, with its folder's size as the read before it measured it.
    public mutating func ran(_ ruleId: String, folderBytes: Int64?, at: Date) {
        runs[ruleId] = Run(at: at.timeIntervalSince1970, folderBytes: folderBytes)
    }

    /// A read made after a run measured the tool's folder: a smaller size is its size after the run. True when it
    /// changed.
    public mutating func measured(_ ruleId: String, folderBytes: Int64?, readAt: Date) -> Bool {
        guard var r = runs[ruleId], let size = folderBytes, readAt.timeIntervalSince1970 >= r.at, size < (r.folderBytes ?? .max)
        else { return false }
        r.folderBytes = size
        runs[ruleId] = r
        return true
    }

    /// The record in the app's own folder (`folder`), or an empty one. Reads only that one small file, never a link.
    public static func load(folder: String) -> ToolRuns {
        guard let d = AgentShare.readSmall(folder + "/" + name + ".json", max: maxBytes),
              let r = try? JSONDecoder().decode(ToolRuns.self, from: d) else { return ToolRuns() }
        return r
    }

    /// Writes the record atomically in the app's own folder. Never this Mac's real `~/Library` from a test or a
    /// render (`RealHomeGuard`, through `IndexStore.saveJSON`).
    public func save(folder: String) throws { try IndexStore(directory: folder).saveJSON(self, name: Self.name) }
}
