// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Tune up (docs/SPEC.md section 2, Overview): a short list of small things macOS can do, each run only on a person's
// press in the app's window. The tasks are a closed enum. What each one runs is fixed here, in code: absolute tool
// paths and constant arguments, through `ProcessCommandRunner`. The three that need an administrator go through
// `Elevation` (Elevation.swift), the one file that may ask for one. `maintenance.json` gives each task its words
// only: a title, one sentence, the button's name and what the row says when it is done. It can name no command.

import Foundation

/// One tool and its arguments, both fixed.
public struct FixedCommand: Equatable, Sendable {
    public let executable: String
    public let arguments: [String]
}

/// Every task Tune up knows. A task the data file names must be one of these, and every one of these must be in it.
public enum TuneUpTask: String, CaseIterable, Codable, Sendable {
    case restartFinder = "restart-finder"
    case restartDock = "restart-dock"
    case resetQuickLook = "reset-quick-look"
    case clearFontCaches = "clear-font-caches"
    case verifyDisk = "verify-disk"
    case flushDNS = "flush-dns"
    case emptyDiskCache = "empty-disk-cache"
    case rebuildSpotlight = "rebuild-spotlight"
    case openDiskUtility = "open-disk-utility"
    case openSpotlightSettings = "open-spotlight-settings"
    case openLoginItems = "open-login-items"

    public enum Kind: String, Sendable, CaseIterable {
        /// Runs as the person, no password.
        case plain
        /// Asks for an administrator through macOS's own dialog, every time.
        case administrator
        /// Opens macOS's own place for it and runs nothing.
        case guide
    }

    public var kind: Kind {
        switch self {
        case .restartFinder, .restartDock, .resetQuickLook, .clearFontCaches, .verifyDisk: .plain
        case .flushDNS, .emptyDiskCache, .rebuildSpotlight: .administrator
        case .openDiskUtility, .openSpotlightSettings, .openLoginItems: .guide
        }
    }

    /// What a plain task runs, in order. Empty for the others. Verified in a macOS 27.2 guest on 2026-12-05: none of
    /// these asks for a password, `diskutil verifyVolume` included (also as a standard user).
    public var commands: [FixedCommand] {
        switch self {
        case .restartFinder: [FixedCommand(executable: "/usr/bin/killall", arguments: ["Finder"])]
        case .restartDock: [FixedCommand(executable: "/usr/bin/killall", arguments: ["Dock"])]
        case .resetQuickLook: [FixedCommand(executable: "/usr/bin/qlmanage", arguments: ["-r"])]
        case .clearFontCaches: [FixedCommand(executable: "/usr/bin/atsutil", arguments: ["databases", "-removeUser"])]
        // The startup disk's system volume, then its data volume, where the person's files are. Read only.
        case .verifyDisk: [FixedCommand(executable: "/usr/sbin/diskutil", arguments: ["verifyVolume", "/"]),
                           FixedCommand(executable: "/usr/sbin/diskutil", arguments: ["verifyVolume", "/System/Volumes/Data"])]
        default: []
        }
    }

    /// The task that needs an administrator, or nil.
    public var elevated: ElevatedTask? {
        switch self {
        case .flushDNS: .flushDNS
        case .emptyDiskCache: .emptyDiskCache
        case .rebuildSpotlight: .rebuildSpotlight
        default: nil
        }
    }

    /// The place a guide opens, or nil.
    public var guide: URL? {
        switch self {
        case .openDiskUtility: URL(fileURLWithPath: "/System/Applications/Utilities/Disk Utility.app")
        case .openSpotlightSettings: URL(string: "x-apple.systempreferences:com.apple.Spotlight-Settings.extension")
        case .openLoginItems: URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")
        default: nil
        }
    }

    /// How long a plain tool may run before it is stopped with everything it started.
    public var timeout: TimeInterval { self == .verifyDisk ? 1800 : 60 }
}

// MARK: - The words

/// A task's words, from maintenance.json.
public struct TuneUpEntry: Codable, Equatable, Sendable, Identifiable {
    public var id: TuneUpTask
    public var title: String
    /// One true sentence (two at most): what it really does, and when it helps. No speed promise.
    public var sentence: String
    public var button: String
    /// What the row says after it ran without a problem. Guides have none.
    public var done: String?
    public var kind: TuneUpTask.Kind { id.kind }
}

public struct MaintenanceList: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var listVersion: String
    public var tasks: [TuneUpEntry]

    public func entries(_ k: TuneUpTask.Kind) -> [TuneUpEntry] { tasks.filter { $0.kind == k } }
}

/// Loads and checks maintenance.json. Any problem throws, and Tune up offers nothing.
public enum MaintenanceLoader {
    public static let supportedSchemaVersion = 1

    public static func bundledURL() -> URL? { Bundle.module.url(forResource: "maintenance", withExtension: "json") }

    public static func loadBundled() throws -> MaintenanceList {
        guard let url = bundledURL() else { throw RuleLoadError.unreadable("bundled maintenance.json is missing") }
        let data: Data
        do { data = try Data(contentsOf: url) } catch { throw RuleLoadError.unreadable("\(error)") }
        return try load(data: data)
    }

    static let topKeys: Set<String> = ["schemaVersion", "listVersion", "tasks"]
    static let taskKeys: Set<String> = ["id", "title", "sentence", "button", "done"]

    /// Words a task's text may not use: a promise of speed or a cleaner's padding (the lead's rule, 2026-12-05).
    static let forbiddenWords = ["optimi", "boost", "speed up", "speeds up", "turbo", "accelerat", "supercharg",
                                 "lightning", "blazing", "\u{2014}"]

    public static func load(data: Data) throws -> MaintenanceList {
        func bad(_ m: String) -> RuleLoadError { .invalid(m) }
        do {
            guard let top = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw RuleLoadError.malformed("not an object") }
            let extra = Set(top.keys).subtracting(topKeys)
            guard extra.isEmpty else { throw bad("unknown keys " + extra.sorted().joined(separator: ", ")) }
            for t in (top["tasks"] as? [Any]) ?? [] {
                guard let o = t as? [String: Any] else { throw bad("a task is not an object") }
                let extra = Set(o.keys).subtracting(taskKeys)
                // A task names no command, argument or path: its words only.
                guard extra.isEmpty else { throw bad("a task has unknown keys " + extra.sorted().joined(separator: ", ")) }
            }
        } catch let e as RuleLoadError { throw e } catch { throw RuleLoadError.malformed("\(error)") }
        let l: MaintenanceList
        do { l = try JSONDecoder().decode(MaintenanceList.self, from: data) } catch { throw RuleLoadError.malformed("\(error)") }
        guard l.schemaVersion == supportedSchemaVersion else { throw bad("schema version \(l.schemaVersion) is not \(supportedSchemaVersion)") }
        guard !l.listVersion.isEmpty else { throw bad("listVersion is empty") }
        var seen = Set<TuneUpTask>()
        for t in l.tasks {
            guard seen.insert(t.id).inserted else { throw bad("duplicate task \(t.id.rawValue)") }
            for (name, text) in [("title", t.title), ("sentence", t.sentence), ("button", t.button), ("done", t.done ?? "x")] {
                guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { throw bad("\(t.id.rawValue): \(name) is empty") }
                guard !text.contains("\n") else { throw bad("\(t.id.rawValue): \(name) has a line break") }
                let low = text.lowercased()
                if let w = forbiddenWords.first(where: { low.contains($0) }) { throw bad("\(t.id.rawValue): \(name) says \(w)") }
            }
            guard t.title.count <= 40, t.button.count <= 24, t.sentence.count <= 220, (t.done ?? "").count <= 120 else {
                throw bad("\(t.id.rawValue): a text is too long")
            }
            guard t.sentence.hasSuffix(".") else { throw bad("\(t.id.rawValue): the sentence ends without a full stop") }
            // A button that opens macOS's password dialog says so with an ellipsis, as a Mac button that asks more does.
            guard (t.kind == .administrator) == t.button.hasSuffix("\u{2026}") else {
                throw bad("\(t.id.rawValue): only a task that asks for a password ends its button with an ellipsis")
            }
            guard (t.kind == .guide) == (t.done == nil) else { throw bad("\(t.id.rawValue): a guide has no done line, a task has one") }
        }
        guard seen == Set(TuneUpTask.allCases) else {
            let missing = Set(TuneUpTask.allCases).subtracting(seen).map(\.rawValue).sorted()
            throw bad("tasks missing: " + missing.joined(separator: ", "))
        }
        return l
    }
}

// MARK: - Running

/// How a task ended, for its row.
public enum TuneUpOutcome: Equatable, Sendable {
    /// It ran. The words are the tool's own short answer where it has one worth showing.
    case done(String?)
    /// The person pressed Cancel in the password dialog: the row goes back to rest.
    case cancelled
    /// The tool's failure, in plain words.
    case failed(String)
}

/// Runs a task. A protocol so tests, renders and the Dev build's dummy mode never start a tool.
public protocol TuneUpRunning: Sendable {
    func run(_ t: TuneUpTask) -> TuneUpOutcome
}

/// Answers every ask with a refusal and shows nothing: the asker of a test process.
struct NeverAsks: ElevationAsking {
    func ask(_ t: ElevatedTask) -> ElevationAnswer { ElevationAnswer(errorNumber: -1, message: "A test never asks macOS for an administrator.") }
}

/// The live runner. One task at a time in this process: a second start while one runs is refused, not queued.
public struct TuneUpRunner: TuneUpRunning {
    public var runner: CommandRunner
    /// Asks macOS for the administrator tasks. In a test process it never asks, whatever a test forgets to pass.
    var asker: any ElevationAsking = RealHomeGuard.isTestProcess ? NeverAsks() : Elevation.live
    /// The plain tools' whole environment. Nothing of oort clean's own passes.
    static let environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]

    /// Where each task is written down (`CleanJournal`, SPEC section 10). Nil: no record.
    public var journal: CleanJournal?

    public init(runner: CommandRunner = ProcessCommandRunner(), journal: CleanJournal? = nil) {
        self.runner = runner; self.journal = journal
    }

    nonisolated(unsafe) private static var busy = false
    private static let lock = NSLock()

    static func begin() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if busy { return false }
        busy = true
        return true
    }

    static func end() { lock.lock(); busy = false; lock.unlock() }

    public func run(_ t: TuneUpTask) -> TuneUpOutcome {
        guard t.kind != .guide else { return .failed("A guide opens a place in macOS; it runs nothing.") }
        guard Self.begin() else { return .failed("Another task is running. Try again when it ends.") }
        defer { Self.end() }
        let rec = journal?.begin(operation: "tune-up", origin: "tune-up", task: t.rawValue, plannedItems: nil,
                                 plannedCommands: t.elevated == nil ? t.commands.count : 1)
        defer { rec?.finish(nil) }
        if let e = t.elevated {
            let outcome: TuneUpOutcome
            switch Elevation.run(e, asker: asker) {
            case .done:
                rec?.tool(executable: nil, arguments: nil, elevated: e.rawValue, outcome: "ran", exitStatus: nil, reasons: [])
                return .done(nil)
            case .cancelled:
                rec?.tool(executable: nil, arguments: nil, elevated: e.rawValue, outcome: "skipped", exitStatus: nil,
                          reasons: [Finding("cancelled", "The person pressed Cancel in macOS's password dialog.")])
                return .cancelled
            case .failed(let why):
                // The tool's own words go to the journal; the tile says what happened in plain words.
                rec?.tool(executable: nil, arguments: nil, elevated: e.rawValue, outcome: "failed", exitStatus: nil,
                          reasons: [Finding("toolFailed", why)])
                return .failed(Self.notFinished(t))
            }
        }
        var said: [String] = []
        for c in t.commands {
            let r: CommandResult
            do {
                r = try runner.run(executable: c.executable, arguments: c.arguments, environment: Self.environment, timeout: t.timeout)
            } catch CommandError.timedOut {
                rec?.tool(executable: c.executable, arguments: c.arguments, elevated: nil, outcome: "failed", exitStatus: nil,
                          reasons: [Finding("toolTimedOut", "It did not end in time and was stopped.")])
                return .failed("It did not end in time and was stopped.")
            } catch {
                rec?.tool(executable: c.executable, arguments: c.arguments, elevated: nil, outcome: "failed", exitStatus: nil,
                          reasons: [Finding("toolFailed", "It could not start: \(error)")])
                return .failed("It could not start, so nothing was changed.")
            }
            guard r.status == 0 else {
                // The tool's own words go to the journal; the tile says what happened in plain words.
                rec?.tool(executable: c.executable, arguments: c.arguments, elevated: nil, outcome: "failed", exitStatus: r.status,
                          reasons: [Finding("toolFailed", Self.why(t, r))])
                return .failed(Self.shown(t, r))
            }
            rec?.tool(executable: c.executable, arguments: c.arguments, elevated: nil, outcome: "ran", exitStatus: r.status, reasons: [])
            if let s = Self.answer(t, r) { said.append(s) }
        }
        return .done(said.isEmpty ? nil : said.joined(separator: " "))
    }

    /// The short answer worth showing on the row: what diskutil concluded for each volume.
    static func answer(_ t: TuneUpTask, _ r: CommandResult) -> String? {
        guard t == .verifyDisk, !r.stdout.contains("appears to be OK") else { return nil }
        return r.stdout.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.last { !$0.isEmpty }
            .map { String($0.prefix(300)) }
    }

    /// What a tile says when a task ended in a failure: one plain sentence, never a tool's own output. For the cases
    /// a tile can name (the Finder or the Dock not running, a problem the disk check found) the plain words of `why`.
    static func shown(_ t: TuneUpTask, _ r: CommandResult) -> String {
        let why = why(t, r)
        return why.hasPrefix("It stopped with code") ? notFinished(t) : why
    }

    /// A task that did not finish, in plain words: what did not happen, and that nothing was changed where that is
    /// sure. Emptying the disk cache is one call that either runs or not; the others may have done part of their work.
    public static func notFinished(_ t: TuneUpTask) -> String {
        switch t {
        case .emptyDiskCache: "The disk cache was not emptied. Nothing was changed."
        default: "It did not finish."
        }
    }

    /// A failure as the journal keeps it: the tool's last line, or what it means for the common cases.
    static func why(_ t: TuneUpTask, _ r: CommandResult) -> String {
        let out = (r.stderr + "\n" + r.stdout).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if (t == .restartFinder || t == .restartDock), out.contains(where: { $0.contains("No matching processes") }) {
            return t == .restartFinder ? "The Finder was not running." : "The Dock was not running."
        }
        if t == .verifyDisk, let l = out.last(where: { $0.lowercased().contains("error") || $0.contains("corrupt") }) {
            return "diskutil found a problem: \(l) Disk Utility's First Aid can repair it."
        }
        let last = out.last.map { String($0.prefix(300)) } ?? "no reason given"
        return "It stopped with code \(r.status): \(last)"
    }
}
