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

    /// This process's bundle: its identifier, "0.1.0 (1)", and the commit the build scripts set in the Info.plist key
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

/// A count and its bytes.
public struct JournalCount: Codable, Sendable, Equatable {
    public var items: Int
    public var bytes: Int64
    public init(items: Int = 0, bytes: Int64 = 0) { self.items = items; self.bytes = bytes }
}

/// Why an item or a command was skipped or failed: the engine's code, its words, and the names it gave as data.
public struct JournalReason: Codable, Sendable, Equatable {
    public var code: String
    public var text: String
    public var data: [String]?
}

/// One line of the journal.
public struct JournalLine: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable { case start, item, command, end }
    public static let schemaVersion = 1

    public var v: Int = JournalLine.schemaVersion
    public var run: String
    public var type: Kind
    /// When the line was written, ISO 8601 with milliseconds, UTC.
    public var at: String

    // start
    /// `clean`, `putBack`, `free` or `tune-up`.
    public var operation: String?
    /// What started it: `junk` (Junk and the Overview's Clean), `files`, `apps` or `tune-up` (a Tune up task).
    public var origin: String?
    /// The Tune up task.
    public var task: String?
    /// Always `real`: only the real engine writes. Dummy mode writes nothing.
    public var mode: String?
    public var app: String?
    public var version: String?
    public var build: String?
    public var plannedItems: Int?
    public var plannedCommands: Int?
    /// The volume's free bytes when the run started, and in the end line when it ended.
    public var freeBefore: Int64?

    // item
    /// The item's place in the run, from 0. A later line with the same `i` changes its outcome.
    public var i: Int?
    public var rule: String?
    /// Where the item was. Left out for an item on the person's keep or skip list.
    public var path: String?
    public var bytes: Int64?
    /// Items: `freed`, `held`, `putBack`, `skipped`, `failed`. Commands: `ran`, `skipped`, `failed`.
    public var outcome: String?
    public var reasons: [JournalReason]?

    // command
    public var executable: String?
    public var arguments: [String]?
    /// An administrator task of Tune up, by name: its command is a constant in Elevation.swift.
    public var elevated: String?
    public var exitStatus: Int32?

    // end
    public var freeAfter: Int64?
    /// Per rule, per outcome. Commands count under their rule too, with no bytes.
    public var totals: [String: [String: JournalCount]]?
    /// Items past the per-run cap: counted in the totals, not listed.
    public var itemsNotListed: Int?

    init(run: String, type: Kind, at: String) { self.run = run; self.type = type; self.at = at }
}

/// Where the journal is and how much it may keep. Writes only in its own folder.
public struct CleanJournal: Sendable {
    public static let folderName = "Journal"
    public static let currentName = "journal.jsonl"
    static let rotatedPrefix = "journal-"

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
    /// render would write this Mac's real `~/Library`): the work goes on without a record.
    public func begin(operation: String, origin: String, task: String? = nil, plannedItems: Int?, plannedCommands: Int) -> JournalRun? {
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
        let run = JournalRun(journal: self, fd: fd)
        var l = run.line(.start)
        l.operation = operation; l.origin = origin; l.task = task; l.mode = "real"
        l.app = info.app; l.version = info.version; l.build = info.build
        l.plannedItems = plannedItems; l.plannedCommands = plannedCommands
        l.freeBefore = run.freeBytes()
        run.write(l)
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
        let files = JournalReader.files(folder: folder)
        var sizes: [(name: String, size: Int64, mtime: Date)] = files.compactMap { p in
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
    private var fd: Int32
    private let lock = NSLock()
    private let encoder: JSONEncoder = {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]; return e
    }()
    private let clock = ISO8601DateFormatter()
    /// The last outcome and reasons written for each item, by its place in the run.
    private var written: [Int: (outcome: String, reasons: [Finding])] = [:]
    private var itemLines = 0
    private var notListed = Set<Int>()
    private var commandsWritten = 0
    private var operation = ""

    init(journal: CleanJournal, fd: Int32) {
        self.journal = journal; self.fd = fd
        self.id = CleanJournal.stamp(journal.now()) + "-" + UUID().uuidString.prefix(8).lowercased()
        clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }

    deinit { if fd >= 0 { close(fd) } }

    func line(_ k: JournalLine.Kind) -> JournalLine { JournalLine(run: id, type: k, at: clock.string(from: journal.now())) }

    func freeBytes() -> Int64? {
        var s = statfs()
        guard statfs(journal.folder, &s) == 0 else { return nil }
        return Int64(s.f_bavail) * Int64(s.f_bsize)
    }

    /// One line, in one `write`, so a process that dies leaves whole lines. Not synced line by line: the end line
    /// syncs the file.
    func write(_ l: JournalLine) {
        if l.type == .start { operation = l.operation ?? "" }
        guard fd >= 0, var d = try? encoder.encode(l) else { return }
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

    /// An item on the person's keep or skip list (SPEC section 3, rule 11) is written without its path or the entry
    /// that kept it: the journal never names a place the person asked the app to leave alone.
    static func kept(_ reasons: [Finding]) -> Bool { reasons.contains { $0.code == "keptByYou" } }

    static func reasons(_ f: [Finding]) -> [JournalReason]? {
        guard !f.isEmpty else { return nil }
        let hide = kept(f)
        return f.map { JournalReason(code: $0.code, text: $0.message, data: hide || $0.data.isEmpty ? nil : $0.data) }
    }

    /// The item at place `i` ended as `o`. A first line names it whole; a later one only its new outcome.
    public func item(_ i: Int, _ o: ItemOutcome) {
        lock.lock(); defer { lock.unlock() }
        record(i, o)
    }

    private func record(_ i: Int, _ o: ItemOutcome) {
        let out = Self.outcome(o.status)
        if let w = written[i] {
            guard w.outcome != out || w.reasons != o.reasons else { return }
            written[i] = (out, o.reasons)
            if notListed.contains(i) { return }
            var l = line(.item)
            l.i = i; l.outcome = out; l.reasons = Self.reasons(o.reasons)
            write(l)
            return
        }
        written[i] = (out, o.reasons)
        guard itemLines < journal.maxItemLinesPerRun else { notListed.insert(i); return }
        itemLines += 1
        var l = line(.item)
        l.i = i; l.rule = o.ruleId.isEmpty ? nil : o.ruleId; l.bytes = o.allocated; l.outcome = out
        l.path = Self.kept(o.reasons) ? nil : o.path
        l.reasons = Self.reasons(o.reasons)
        write(l)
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
        var l = line(.command)
        l.rule = rule; l.executable = executable; l.arguments = arguments; l.elevated = elevated
        l.outcome = outcome; l.exitStatus = exitStatus; l.reasons = Self.reasons(reasons)
        write(l)
    }

    /// Ends the run: every item and command of the final report that the lines do not yet say, then the end line
    /// with the totals, a sync, and one log line with counts and bytes per rule and no path.
    public func finish(_ report: RemovalReport?) {
        lock.lock(); defer { lock.unlock() }
        guard fd >= 0 else { return }
        var totals: [String: [String: JournalCount]] = [:]
        func add(_ rule: String, _ outcome: String, _ bytes: Int64) {
            let r = rule.isEmpty ? "(none)" : rule
            var c = totals[r, default: [:]][outcome, default: JournalCount()]
            c.items += 1; c.bytes += bytes
            totals[r, default: [:]][outcome] = c
        }
        if let report {
            for (i, o) in report.items.enumerated() {
                record(i, o)
                add(o.ruleId, Self.outcome(o.status), o.allocated)
            }
            for c in report.commands.dropFirst(commandsWritten) {
                writeCommand(rule: c.ruleId, executable: c.executable, arguments: c.arguments, elevated: nil,
                             outcome: Self.outcome(c.status), exitStatus: c.exitStatus, reasons: c.reasons)
            }
            for c in report.commands { add(c.ruleId, "command-" + Self.outcome(c.status), 0) }
        }
        var l = line(.end)
        l.freeAfter = freeBytes()
        l.totals = totals
        l.itemsNotListed = notListed.isEmpty ? nil : notListed.count
        write(l)
        fsync(fd)
        close(fd)
        fd = -1
        if journal.logsSummary { Self.log(operation: operation, totals: totals) }
    }

    static let logger = Logger(subsystem: "com.oortdrive.clean", category: "clean")

    /// One line in the unified log: counts and bytes per outcome, then per rule. Rule ids only, never a path.
    static func log(operation: String, totals: [String: [String: JournalCount]]) {
        var all: [String: JournalCount] = [:]
        for (_, byOutcome) in totals {
            for (o, c) in byOutcome { all[o, default: JournalCount()].items += c.items; all[o, default: JournalCount()].bytes += c.bytes }
        }
        func say(_ m: [String: JournalCount]) -> String {
            m.keys.sorted().map { k in "\(k) \(m[k]!.items) (\(m[k]!.bytes) B)" }.joined(separator: ", ")
        }
        let rules = totals.keys.sorted().map { "\($0): " + say(totals[$0]!) }.joined(separator: "; ")
        let text = "\(operation): " + (all.isEmpty ? "nothing" : say(all)) + (rules.isEmpty ? "" : " | " + rules)
        logger.notice("\(text, privacy: .public)")
    }
}

/// Reads the journal. Read only: it opens files to read, never through a link, at most `maxFileBytes` each.
public enum JournalReader {
    public static let maxFileBytes = 32 << 20

    /// The journal's files, oldest first: the set-aside ones by name (their names start with the time), then the
    /// current one.
    public static func files(folder: String) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        let rotated = names.filter { $0.hasPrefix(CleanJournal.rotatedPrefix) && $0.hasSuffix(".jsonl") }.sorted()
        return (rotated + (names.contains(CleanJournal.currentName) ? [CleanJournal.currentName] : [])).map { folder + "/" + $0 }
    }

    /// The lines of one file that parse. A line cut short is left out.
    public static func lines(file: String) -> [JournalLine] {
        let fd = open(file, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return [] }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size <= off_t(maxFileBytes) else { return [] }
        var d = Data(count: Int(st.st_size))
        let n = d.withUnsafeMutableBytes { read(fd, $0.baseAddress, Int(st.st_size)) }
        guard n == Int(st.st_size) else { return [] }
        let dec = JSONDecoder()
        return d.split(separator: 0x0A).compactMap { try? dec.decode(JournalLine.self, from: Data($0)) }
    }

    /// The last runs, newest first. With `items`, each run lists its items, at most `maxItems` per run.
    public static func runs(folder: String, limit: Int, items: Bool, maxItems: Int = 500) -> [JournalRunSummary] {
        var out: [JournalRunSummary] = []
        // A run's lines are all in one file: the current file is set aside only when a run starts.
        for f in files(folder: folder).reversed() {
            let ls = lines(file: f)
            var order: [String] = []
            var byRun: [String: [JournalLine]] = [:]
            for l in ls {
                if byRun[l.run] == nil { order.append(l.run) }
                byRun[l.run, default: []].append(l)
            }
            for id in order.reversed() {
                if let s = JournalRunSummary(lines: byRun[id]!, items: items, maxItems: maxItems) { out.append(s) }
                if out.count >= limit { return out }
            }
        }
        return out
    }
}

/// One run, as the journal tells it.
public struct JournalRunSummary: Codable, Sendable, Equatable {
    public struct Item: Codable, Sendable, Equatable {
        public var rule: String?
        public var path: String?
        public var bytes: Int64?
        public var outcome: String
        public var reasons: [JournalReason]?
    }
    public struct Command: Codable, Sendable, Equatable {
        public var rule: String?
        public var executable: String?
        public var arguments: [String]?
        public var elevated: String?
        public var outcome: String
        public var exitStatus: Int32?
        public var reasons: [JournalReason]?
    }

    public var run: String
    public var operation: String
    public var origin: String
    public var task: String?
    public var mode: String
    public var app: String?
    public var version: String?
    public var build: String?
    public var startedAt: String
    public var endedAt: String?
    /// False: no end line. The process stopped midway (or still runs); each item's outcome is the last one written.
    public var finished: Bool
    public var freeBefore: Int64?
    public var freeAfter: Int64?
    /// Items per outcome: freed, held, putBack, skipped, failed.
    public var outcomes: [String: JournalCount]
    /// Per rule, per outcome. Commands count as `command-ran`, `command-failed`, `command-skipped`.
    public var rules: [String: [String: JournalCount]]
    public var commands: [Command]
    /// Skipped and failed items with their reasons, at most 20, even without `items`: what went wrong.
    public var problems: [Item]
    public var items: [Item]?
    public var itemsNotListed: Int?

    init?(lines: [JournalLine], items wantItems: Bool, maxItems: Int) {
        guard let s = lines.first(where: { $0.type == .start }) else { return nil }
        run = s.run; operation = s.operation ?? ""; origin = s.origin ?? ""; task = s.task; mode = s.mode ?? "real"
        app = s.app; version = s.version; build = s.build; startedAt = s.at; freeBefore = s.freeBefore
        let end = lines.last(where: { $0.type == .end })
        endedAt = end?.at; finished = end != nil; freeAfter = end?.freeAfter; itemsNotListed = end?.itemsNotListed
        var its: [Int: Item] = [:]
        var order: [Int] = []
        commands = []
        for l in lines {
            switch l.type {
            case .item:
                guard let i = l.i, let o = l.outcome else { continue }
                if var it = its[i] {
                    it.outcome = o; it.reasons = l.reasons
                    its[i] = it
                } else {
                    its[i] = Item(rule: l.rule, path: l.path, bytes: l.bytes, outcome: o, reasons: l.reasons)
                    order.append(i)
                }
            case .command:
                commands.append(Command(rule: l.rule, executable: l.executable, arguments: l.arguments, elevated: l.elevated,
                                        outcome: l.outcome ?? "", exitStatus: l.exitStatus, reasons: l.reasons))
            case .start, .end: break
            }
        }
        let list = order.map { its[$0]! }
        if let t = end?.totals {
            rules = t
        } else {
            var t: [String: [String: JournalCount]] = [:]
            for it in list {
                var c = t[it.rule ?? "(none)", default: [:]][it.outcome, default: JournalCount()]
                c.items += 1; c.bytes += it.bytes ?? 0
                t[it.rule ?? "(none)", default: [:]][it.outcome] = c
            }
            for c in commands {
                t[c.rule ?? c.elevated ?? "(none)", default: [:]]["command-" + c.outcome, default: JournalCount()].items += 1
            }
            rules = t
        }
        var o: [String: JournalCount] = [:]
        for (_, byOutcome) in rules {
            for (k, c) in byOutcome where !k.hasPrefix("command-") {
                o[k, default: JournalCount()].items += c.items; o[k, default: JournalCount()].bytes += c.bytes
            }
        }
        outcomes = o
        problems = Array(list.filter { $0.outcome == "skipped" || $0.outcome == "failed" }.prefix(20))
        self.items = wantItems ? Array(list.prefix(maxItems)) : nil
    }
}
