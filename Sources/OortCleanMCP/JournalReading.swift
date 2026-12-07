// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Reads the journal of cleans (`CleanJournal` in the core, docs/SPEC.md section 10) for the `journal` tool. Here and
// not in the core, so the app, which only writes the journal, does not carry the reader. Read only.

import Darwin
import Foundation
import OortCleanCore

/// A count and its bytes.
public struct JournalCount: Encodable, Sendable, Equatable {
    public var items: Int
    public var bytes: Int64
    public init(items: Int = 0, bytes: Int64 = 0) { self.items = items; self.bytes = bytes }
}

/// Why an item or a command was skipped or failed: the engine's code, its words, and the names it gave as data.
public struct JournalReason: Encodable, Sendable, Equatable {
    public var code: String
    public var text: String
    public var data: [String]?
}

/// Reads the journal. Read only: it opens files to read, never through a link, at most `maxFileBytes` each.
extension JournalReader {
    public static let maxFileBytes = 32 << 20

    /// The lines of one file that parse as JSON objects with a run and a type. A line cut short is left out.
    public static func lines(file: String) -> [[String: Any]] {
        let fd = open(file, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return [] }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size <= off_t(maxFileBytes) else { return [] }
        var d = Data(count: Int(st.st_size))
        let n = d.withUnsafeMutableBytes { read(fd, $0.baseAddress, Int(st.st_size)) }
        guard n == Int(st.st_size) else { return [] }
        return d.split(separator: 0x0A).compactMap { line in
            guard let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  o["run"] is String, o["type"] is String else { return nil }
            return o
        }
    }

    /// The last runs, newest first. With `items`, each run lists its items, at most `maxItems` per run.
    public static func runs(folder: String, limit: Int, items: Bool, maxItems: Int = 500) -> [JournalRunSummary] {
        var out: [JournalRunSummary] = []
        // A run's lines are all in one file: the current file is set aside only when a run starts.
        for f in files(folder: folder).reversed() {
            var order: [String] = []
            var byRun: [String: [[String: Any]]] = [:]
            for l in lines(file: f) {
                let r = l["run"] as! String
                if byRun[r] == nil { order.append(r) }
                byRun[r, default: []].append(l)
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
public struct JournalRunSummary: Encodable, Sendable, Equatable {
    public struct Item: Encodable, Sendable, Equatable {
        public var rule: String?
        public var path: String?
        public var bytes: Int64?
        public var outcome: String
        public var reasons: [JournalReason]?
    }
    public struct Command: Encodable, Sendable, Equatable {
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

    static func int64(_ v: Any?) -> Int64? { (v as? NSNumber)?.int64Value }

    static func reasons(_ v: Any?) -> [JournalReason]? {
        (v as? [[String: Any]]).map { $0.map { JournalReason(code: $0["code"] as? String ?? "", text: $0["text"] as? String ?? "",
                                                              data: $0["data"] as? [String]) } }
    }

    init?(lines: [[String: Any]], items wantItems: Bool, maxItems: Int) {
        guard let s = lines.first(where: { $0["type"] as? String == "start" }) else { return nil }
        run = s["run"] as? String ?? ""; operation = s["operation"] as? String ?? ""; origin = s["origin"] as? String ?? ""
        task = s["task"] as? String; mode = s["mode"] as? String ?? "real"
        app = s["app"] as? String; version = s["version"] as? String; build = s["build"] as? String
        startedAt = s["at"] as? String ?? ""; freeBefore = Self.int64(s["freeBefore"])
        let end = lines.last(where: { $0["type"] as? String == "end" })
        endedAt = end?["at"] as? String; finished = end != nil; freeAfter = Self.int64(end?["freeAfter"])
        itemsNotListed = end?["itemsNotListed"] as? Int
        var its: [Int: Item] = [:]
        var order: [Int] = []
        commands = []
        for l in lines {
            switch l["type"] as? String {
            case "item":
                guard let i = l["i"] as? Int, let o = l["outcome"] as? String else { continue }
                if var it = its[i] {
                    it.outcome = o; it.reasons = Self.reasons(l["reasons"])
                    its[i] = it
                } else {
                    its[i] = Item(rule: l["rule"] as? String, path: l["path"] as? String, bytes: Self.int64(l["bytes"]), outcome: o,
                                  reasons: Self.reasons(l["reasons"]))
                    order.append(i)
                }
            case "command":
                commands.append(Command(rule: l["rule"] as? String, executable: l["executable"] as? String,
                                        arguments: l["arguments"] as? [String], elevated: l["elevated"] as? String,
                                        outcome: l["outcome"] as? String ?? "", exitStatus: (l["exitStatus"] as? NSNumber)?.int32Value,
                                        reasons: Self.reasons(l["reasons"])))
            default: break
            }
        }
        let list = order.map { its[$0]! }
        var t: [String: [String: JournalCount]] = [:]
        if let saved = end?["totals"] as? [String: [String: [String: Any]]] {
            for (r, byOutcome) in saved {
                for (o, c) in byOutcome { t[r, default: [:]][o] = JournalCount(items: c["items"] as? Int ?? 0, bytes: Self.int64(c["bytes"]) ?? 0) }
            }
        } else {
            for it in list {
                var c = t[it.rule ?? "(none)", default: [:]][it.outcome, default: JournalCount()]
                c.items += 1; c.bytes += it.bytes ?? 0
                t[it.rule ?? "(none)", default: [:]][it.outcome] = c
            }
            for c in commands {
                t[c.rule ?? c.elevated ?? "(none)", default: [:]]["command-" + c.outcome, default: JournalCount()].items += 1
            }
        }
        rules = t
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
