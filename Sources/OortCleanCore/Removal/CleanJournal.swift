// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The journal (docs/SPEC.md section 10): a record of every clean, free and put-back the removal engine runs, and of
// every Tune up task, written line by line while the work goes, so a process that dies midway still leaves what it
// did. JSON lines in the app's own folder, beside the holding folder and never inside it. Local only: nothing here
// opens a connection, and nothing offers the file to anyone. People read it, and `oortclean mcp` reads it (`journal`).
//
// A run is several lines that share a `run` id: one `start`, one `item` line per item as it ends, an `item` line
// again when a later step changes that item's outcome (a held item freed, or put back), one `command` line per
// command, and one `end` line with the totals. A run with no `end` stopped midway; its items' last lines say what
// was done. The Dev build's dummy mode never writes one: it does not use the removal engine at all.
//
// The lines are made with JSONSerialization, not Codable, and read only by `oortclean mcp` (JournalReading.swift
// there): with Codable and the reader in the app, the journal added 59,058 bytes to the download; this way 25,921
// (measured 2026-12-07 against `main` at b30894b), under the 3.5 MB budget.
//
// Fields of a line: `v` (1), `run`, `type` (start, item, command, end), `at` (ISO 8601, milliseconds, UTC).
// start: `operation` (clean, putBack, free, tune-up), `origin` (junk for Junk and the Overview's Clean, files, apps,
// tune-up), `task` (the Tune up task), `mode` (always real), `app`, `version`, `build` (the commit), `plannedItems`,
// `plannedCommands`, `freeBefore`. item: `i` (its place in the run, from 0; a later line with the same `i` changes its
// outcome), `rule`, `path` (left out for an item the person keeps out), `bytes`, `outcome` (freed, held, putBack,
// skipped, failed), `reasons` ([{code, text, data}]). command: `rule`, `executable`, `arguments`, `elevated` (an
// administrator task of Tune up, by name), `outcome` (ran, skipped, failed), `exitStatus`, `reasons`. end:
// `freeAfter`, `totals` ({rule: {outcome: {items, bytes}}}; commands count as command-ran and the like),
// `itemsNotListed`.

import Darwin
import Foundation
import os

/// Who wrote a run: the app, its version and the commit it was built from.
public struct JournalInfo: Sendable, Equatable {
    public var app: String
    public var version: String
    public var build: String

    public init(app: String, version: String, build: String) {
        self.app = app; self.version = version; self.build = build
    }

    /// This process's bundle: its identifier, "1.0.0 (1)", and the commit the build scripts set in the Info.plist key
    /// `OortCleanCommit` ("not recorded" for a build made without them).
    public static let main: JournalInfo = {
        let b = Bundle.main
        let short = b.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let number = b.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        let commit = (b.object(forInfoDictionaryKey: "OortCleanCommit") as? String).flatMap { $0.isEmpty ? nil : $0 }
        return JournalInfo(app: b.bundleIdentifier ?? ProcessInfo.processInfo.processName,
                           version: short.map { v in number.map { "\(v) (\($0))" } ?? v } ?? "not recorded",
                           build: commit ?? "not recorded")
    }()
}

/// Where the journal is and how much it may keep. Writes only in its own folder.
public struct CleanJournal: Sendable {
    public static let folderName = "Journal"
    public static let currentName = "journal.jsonl"
    public static let rotatedPrefix = "journal-"

    /// The journal's folder for a home folder: `~/Library/Application Support/oort clean/Journal`.
    public static func folder(home: String, supportRelative: String = AppSupport.relative) -> String {
        home + "/" + supportRelative + "/" + folderName
    }

    public var folder: String
    public var info: JournalInfo
    /// The current file is set aside when a run starts and it holds this much or more.
    public var maxFileBytes: Int64 = 1_000_000
    /// Set-aside files are deleted, oldest first, while all the files together hold more than this.
    public var maxTotalBytes: Int64 = 10_000_000
    /// Set-aside files last changed longer ago than this are deleted.
    public var maxAge: TimeInterval = 180 * 86_400
    /// Item lines one run writes at most. Items past it are counted in the end line's totals, not listed.
    public var maxItemLinesPerRun = 20_000
    /// The unified log line at the end of a run (subsystem `com.oortdrive.clean`, category `clean`).
    public var logsSummary = true
    public var now: @Sendable () -> Date = { Date() }

    public init(folder: String, info: JournalInfo = .main) {
        self.folder = folder; self.info = info
    }

    /// Starts a run. Nil when the journal cannot be written (its folder cannot be made, is a link, or a test or a
    /// render would write this Mac's real `~/Library`): the work goes on without a record. `freeBefore`: the free space
    /// read before the work began, for a run started once the work changed something (`LateJournalRun`).
    public func begin(operation: String, origin: String, task: String? = nil, plannedItems: Int?, plannedCommands: Int,
                      freeBefore: Int64? = nil) -> JournalRun? {
        guard RealHomeGuard.allows(folder) else { return nil }
        guard (try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])) != nil else { return nil }
        let dfd = open(folder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard dfd >= 0 else { return nil }
        defer { close(dfd) }
        rotate(dirFd: dfd)
        // Read and write: the last byte is read to end a line a crash cut short.
        let fd = openat(dfd, Self.currentName, O_RDWR | O_APPEND | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return nil }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG else { close(fd); return nil }
        // A line cut short by a crash or a power loss ends here, so the next line starts on its own.
        if st.st_size > 0 {
            var last: UInt8 = 0
            if pread(fd, &last, 1, st.st_size - 1) == 1, last != 0x0A { _ = Darwin.write(fd, "\n", 1) }
        }
        let run = JournalRun(journal: self, fd: fd, operation: operation)
        var l: [String: Any] = ["operation": operation, "origin": origin, "mode": "real", "app": info.app,
                                "version": info.version, "build": info.build, "plannedCommands": plannedCommands]
        l["task"] = task
        l["plannedItems"] = plannedItems
        l["freeBefore"] = freeBefore ?? run.freeBytes()
        run.write("start", l)
        return run
    }

    /// Sets the current file aside when it is full, then deletes set-aside files past the age and size caps, oldest
    /// first. The current file is never deleted here.
    func rotate(dirFd: Int32) {
        var st = stat()
        if fstatat(dirFd, Self.currentName, &st, AT_SYMLINK_NOFOLLOW) == 0, st.st_mode & S_IFMT == S_IFREG, Int64(st.st_size) >= maxFileBytes {
            let name = Self.rotatedPrefix + Self.stamp(now()) + "-" + UUID().uuidString.prefix(6).lowercased() + ".jsonl"
            _ = renameatx_np(dirFd, Self.currentName, dirFd, name, UInt32(RENAME_EXCL))
        }
        var sizes: [(name: String, size: Int64, mtime: Date)] = JournalReader.files(folder: folder).compactMap { p in
            let n = (p as NSString).lastPathComponent
            var s = stat()
            guard fstatat(dirFd, n, &s, AT_SYMLINK_NOFOLLOW) == 0, s.st_mode & S_IFMT == S_IFREG else { return nil }
            return (n, Int64(s.st_size), Date(timeIntervalSince1970: TimeInterval(s.st_mtimespec.tv_sec)))
        }
        var total = sizes.reduce(0) { $0 + $1.size }
        let cutoff = now().addingTimeInterval(-maxAge)
        while let first = sizes.first, first.name != Self.currentName, total > maxTotalBytes || first.mtime < cutoff {
            if unlinkat(dirFd, first.name, 0) != 0 { break }
            total -= first.size
            sizes.removeFirst()
        }
    }

    static func stamp(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return f.string(from: d)
    }
}

/// One run being written. One thread at a time writes it; a lock keeps that so.
public final class JournalRun: @unchecked Sendable {
    public let id: String
    let journal: CleanJournal
    let operation: String
    private var fd: Int32
    private let lock = NSLock()
    private let clock = ISO8601DateFormatter()
    /// The last outcome and reasons written for each item, by its place in the run.
    private var written: [Int: (outcome: String, reasons: [Finding])] = [:]
    private var itemLines = 0
    private var notListed = Set<Int>()
    private var commandsWritten = 0

    init(journal: CleanJournal, fd: Int32, operation: String) {
        self.journal = journal; self.fd = fd; self.operation = operation
        self.id = CleanJournal.stamp(journal.now()) + "-" + UUID().uuidString.prefix(8).lowercased()
        clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }

    deinit { if fd >= 0 { close(fd) } }

    func freeBytes() -> Int64? {
        var s = statfs()
        guard statfs(journal.folder, &s) == 0 else { return nil }
        return Int64(s.f_bavail) * Int64(s.f_bsize)
    }

    /// One line, in one `write`, so a process that dies leaves whole lines. Not synced line by line: the end line
    /// syncs the file.
    func write(_ type: String, _ fields: [String: Any]) {
        guard fd >= 0 else { return }
        var l = fields
        l["v"] = 1; l["run"] = id; l["type"] = type; l["at"] = clock.string(from: journal.now())
        guard var d = try? JSONSerialization.data(withJSONObject: l, options: [.sortedKeys, .withoutEscapingSlashes]) else { return }
        d.append(0x0A)
        d.withUnsafeBytes { b in
            var off = 0
            while off < b.count {
                let n = Darwin.write(fd, b.baseAddress! + off, b.count - off)
                if n <= 0 { if n < 0 && errno == EINTR { continue }; return }
                off += n
            }
        }
    }

    static func outcome(_ s: OutcomeStatus) -> String {
        switch s {
        case .moved: "held"
        case .freed: "freed"
        case .putBack: "putBack"
        case .skipped, .wouldMove, .wouldRun, .wouldPutBack, .wouldFree: "skipped"
        case .failed: "failed"
        case .ran: "ran"
        }
    }

    /// An item's outcome. An object that took the item's place during the move and stays held, never freed (codes
    /// `changedHeld` and `notChosen`, SPEC section 3 rule 7), is written as held.
    static func outcome(_ o: ItemOutcome) -> String {
        if o.reasons.contains(where: { $0.code == "changedHeld" || $0.code == "notChosen" }) { return "held" }
        return outcome(o.status)
    }

    /// An item on the person's keep or skip list (SPEC section 3, rule 11) is written without its path or the entry
    /// that kept it: the journal never names a place the person asked the app to leave alone. That includes a kept item
    /// whose delete may have begun (`keptMayBeHollow`).
    static func kept(_ reasons: [Finding]) -> Bool { reasons.contains { $0.code == "keptByYou" || $0.code == "keptMayBeHollow" } }

    static func reasons(_ f: [Finding]) -> [[String: Any]]? {
        guard !f.isEmpty else { return nil }
        let hide = kept(f)
        return f.map { r in
            var o: [String: Any] = ["code": r.code, "text": r.message]
            if !hide && !r.data.isEmpty { o["data"] = r.data }
            return o
        }
    }

    /// The item at place `i` ended as `o`. A first line names it whole; a later one only its new outcome.
    public func item(_ i: Int, _ o: ItemOutcome) {
        lock.lock(); defer { lock.unlock() }
        record(i, o)
    }

    private func record(_ i: Int, _ o: ItemOutcome) {
        let out = Self.outcome(o)
        if let w = written[i] {
            guard w.outcome != out || w.reasons != o.reasons else { return }
            written[i] = (out, o.reasons)
            if notListed.contains(i) { return }
            var l: [String: Any] = ["i": i, "outcome": out]
            l["reasons"] = Self.reasons(o.reasons)
            write("item", l)
            return
        }
        written[i] = (out, o.reasons)
        guard itemLines < journal.maxItemLinesPerRun else { notListed.insert(i); return }
        itemLines += 1
        var l: [String: Any] = ["i": i, "bytes": o.allocated, "outcome": out]
        if !o.ruleId.isEmpty { l["rule"] = o.ruleId }
        if !Self.kept(o.reasons) { l["path"] = o.path }
        l["reasons"] = Self.reasons(o.reasons)
        write("item", l)
    }

    public func command(_ c: CommandOutcome) {
        lock.lock(); defer { lock.unlock() }
        writeCommand(rule: c.ruleId, executable: c.executable, arguments: c.arguments, elevated: nil,
                     outcome: Self.outcome(c.status), exitStatus: c.exitStatus, reasons: c.reasons)
    }

    /// A Tune up command: a plain tool with its exit status, or an administrator task by name.
    public func tool(executable: String?, arguments: [String]?, elevated: String?, outcome: String, exitStatus: Int32?, reasons: [Finding]) {
        lock.lock(); defer { lock.unlock() }
        writeCommand(rule: nil, executable: executable, arguments: arguments, elevated: elevated, outcome: outcome,
                     exitStatus: exitStatus, reasons: reasons)
    }

    private func writeCommand(rule: String?, executable: String?, arguments: [String]?, elevated: String?, outcome: String,
                              exitStatus: Int32?, reasons: [Finding]) {
        commandsWritten += 1
        var l: [String: Any] = ["outcome": outcome]
        l["rule"] = rule; l["executable"] = executable; l["arguments"] = arguments; l["elevated"] = elevated
        l["exitStatus"] = exitStatus; l["reasons"] = Self.reasons(reasons)
        write("command", l)
    }

    /// Ends the run: every item and command of the final report that the lines do not yet say, then the end line
    /// with the totals, a sync, and one log line with counts and bytes per rule and no path.
    public func finish(_ report: RemovalReport?) {
        lock.lock(); defer { lock.unlock() }
        guard fd >= 0 else { return }
        var totals: [String: [String: (items: Int, bytes: Int64)]] = [:]
        func add(_ rule: String, _ outcome: String, _ bytes: Int64) {
            let r = rule.isEmpty ? "(none)" : rule
            var c = totals[r, default: [:]][outcome, default: (0, 0)]
            c.items += 1; c.bytes += bytes
            totals[r, default: [:]][outcome] = c
        }
        if let report {
            for (i, o) in report.items.enumerated() {
                record(i, o)
                add(o.ruleId, Self.outcome(o), o.allocated)
            }
            for c in report.commands.dropFirst(commandsWritten) {
                writeCommand(rule: c.ruleId, executable: c.executable, arguments: c.arguments, elevated: nil,
                             outcome: Self.outcome(c.status), exitStatus: c.exitStatus, reasons: c.reasons)
            }
            for c in report.commands { add(c.ruleId, "command-" + Self.outcome(c.status), 0) }
        }
        var l: [String: Any] = ["totals": totals.mapValues { $0.mapValues { ["items": $0.items, "bytes": $0.bytes] } }]
        l["freeAfter"] = freeBytes()
        if !notListed.isEmpty { l["itemsNotListed"] = notListed.count }
        write("end", l)
        fsync(fd)
        close(fd)
        fd = -1
        if journal.logsSummary { Self.log(operation: operation, totals: totals) }
    }

    static let logger = Logger(subsystem: "com.oortdrive.clean", category: "clean")

    /// One line in the unified log: counts and bytes per outcome, then per rule. Rule ids only, never a path.
    static func log(operation: String, totals: [String: [String: (items: Int, bytes: Int64)]]) {
        var all: [String: (items: Int, bytes: Int64)] = [:]
        for (_, byOutcome) in totals {
            for (o, c) in byOutcome { let a = all[o, default: (0, 0)]; all[o] = (a.items + c.items, a.bytes + c.bytes) }
        }
        func say(_ m: [String: (items: Int, bytes: Int64)]) -> String {
            m.keys.sorted().map { k in "\(k) \(m[k]!.items) (\(m[k]!.bytes) B)" }.joined(separator: ", ")
        }
        let rules = totals.keys.sorted().map { "\($0): " + say(totals[$0]!) }.joined(separator: "; ")
        let text = "\(operation): " + (all.isEmpty ? "nothing" : say(all)) + (rules.isEmpty ? "" : " | " + rules)
        logger.notice("\(text, privacy: .public)")
    }
}

/// A run started only once the work changed something on the disk: until then its item lines wait, and when
/// nothing changed no run is written at all (`RemovalEngine.finishDeletes`). One thread at a time uses it.
final class LateJournalRun: @unchecked Sendable {
    private var started = false
    private var run: JournalRun?
    private var waiting: [(Int, ItemOutcome)] = []

    func item(_ i: Int, _ o: ItemOutcome) {
        if started { run?.item(i, o) } else { waiting.append((i, o)) }
    }

    /// Starts the run with `make`, once, and writes the item lines that waited.
    func begin(_ make: () -> JournalRun?) {
        guard !started else { return }
        started = true
        run = make()
        for (i, o) in waiting { run?.item(i, o) }
        waiting = []
    }

    func finish(_ report: RemovalReport) { if started { run?.finish(report) } }
}

/// The journal's files. Reading their lines is `oortclean mcp`'s (`JournalReading.swift` there): the app itself
/// never reads the journal, so the reader is not in it.
public enum JournalReader {
    /// The journal's files, oldest first: the set-aside ones by name (their names start with the time), then the
    /// current one.
    public static func files(folder: String) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        let rotated = names.filter { $0.hasPrefix(CleanJournal.rotatedPrefix) && $0.hasSuffix(".jsonl") }.sorted()
        return (rotated + (names.contains(CleanJournal.currentName) ? [CleanJournal.currentName] : [])).map { folder + "/" + $0 }
    }
}
