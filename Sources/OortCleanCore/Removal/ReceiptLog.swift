// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The receipt's log (docs/SPEC.md section 3, rule 8; written 2026-12-07). A clean folder holds `receipt.json`, written
// once when the folder is made, and `receipt.log`, JSON lines appended while the engine works. The receipt a reader
// gets is the first with the second on top (`Receipt.read`). Receipts of earlier builds have their entries in
// `receipt.json` and no log; they read as before, and a later put-back or free appends to a new log beside them.
//
// Write-ahead: every move into the holding folder is preceded by a line naming the item (`intent`, `rehold`), pushed
// to the disk with a write barrier before the move starts, and followed by a line saying where it ended (`held`,
// `out`). A clean names up to 32 items ahead with one barrier (`RemovalEngine.writeAhead`); each is still checked just
// before its own move, and one that does not move gets `out`. So at most 32 moves are open at any instant, all in the
// log's last lines. A move out of the holding folder is preceded by `back?` and followed by `back`.
//
// A delete (2026-12-07, after a re-check found that recovery freed an item whose delete never started, even one the
// person had since put on the keep list). It is preceded by `freeing`, pushed to the disk with a barrier for up to 32
// items at once. Then, for one item at a time: the held item is renamed, inside the items folder, from its held name
// `n` to its second name `n-deleting` (`Receipt.deletingName`), and only then deleted. So whether a delete began is
// read from the disk, never from the log: the rename is atomic, and nothing is deleted from an item before it has its
// second name. A held item is in one of three states, and every reader (recovery, `Receipt.read`, put-back, free, the
// free after 7 days, the journal, `oortclean mcp`) tells them apart the same way:
// - held: under its held name. Listed, can be put back, freed only by a free that checks it again (keep list, swap).
//   An open `freeing` whose item is still under its held name never began: it is closed with `held`, unless it comes
//   before the log's first `format` line (below).
// - being freed: under its second name. Never offered for put-back, never counted as held space. Recovery and the next
//   free of the whole clean finish it whatever the keep list says now, because part of it may be gone, but only when
//   the object there is still the one its entry records (inode, and the device of the items folder). Another object
//   there is renamed back to the held name and marked swapped, or stays where it is if that name is taken; it is never
//   deleted. A delete that could not finish (a locked file) is closed with `notDeleted`: it stays in this state, read
//   as "could not be deleted", and a later free tries again. One exception: when a free's own delete fails before
//   anything of the item was deleted, the item is whole, and it is renamed back to its held name and closed with `held`.
// - gone: under neither name. A `gone` line closes it; without one (lost or not written), the items folder answers.
// A delete that could not finish is tried again by every free of its whole clean, by `RemovalEngine.finishDeletes`
// (which frees nothing held), and by the app's pass at every launch whatever the clean's date (2026-12-07).
//
// Logs without a format line (2026-12-07, after a third review). The writer puts a `format` line into the log each
// time it opens it (`ReceiptLogWriter.init`); every line after the first one follows the rules above. A build of PR 82
// deleted under the held name and closed a delete that failed with `held`; the build of PR 83 closed an open `freeing`
// over an item still under its held name with `held` too. Neither wrote a `format` line. So a `freeing` before the
// first `format` line, over an item still under its held name, open or closed by a `held` without `swap`, may be
// hollow: it is read as a delete that may have begun (`freeing` and `mayBeHollow` on its entry), never offered for
// put-back, never counted as held. Recovery closes an open one with a `hollow` line, which keeps it so for good. A free
// of its whole clean (or `finishDeletes`) checks it against the keep list: kept, it stays, and says so
// (`keptMayBeHollow`); otherwise it is named (`freeing`), renamed to its second name and deleted as any delete. An
// object under its held name that is not the one its entry records is not what may be hollow: it is marked swapped,
// held, and never freed. In a log of PR 83 the same shape means a delete that never began; the two cannot be told
// apart, so both are treated this way. No build of PR 82 or PR 83 was released. The `format` line is not synced by
// itself: the first synced line after it pushes it to the disk first, and only `freeing` depends on it.
// A line that opens a move and has no closing line is closed by looking at the items folder: the held name is there,
// so the item is held; it is not, so the item is where it was before that move (after `freeing`: under its second
// name, being freed; under neither, gone). A rename is atomic, so there is no other answer. `recover` writes that
// answer down at the next start of a clean, put-back or free, and finishes a delete a kill cut short; it reads only
// the log's last megabyte unless that shows an open move. After a power loss the rename to the second name and the
// unlinks after it reach the disk in the order they were made only if the file system keeps metadata changes in order
// (APFS commits them in transactions; this is assumed here, not measured).
//
// Lines: `t` is the kind, `n` the held name, always decimal digits (the engine counts from 0); the second name is
// never written, it is made from `n`. intent: `entry`, the whole receipt entry. held: `swap` true and `identity` for
// another object than the intent names, moved in a swap and unable to go back (builds of PR 78 wrote `identity` without
// `swap`; it means the same). notDeleted: a delete began and could not finish. hollow: a delete may have begun under
// the held name (above). freed: no name, every held item is deleted. format: no name, `v` the version of these rules
// (2).
//
// A swapped object is never freed, by any free (SPEC section 3 rule 7): the receipt lists it with `swapped`, every free
// skips it, and a free deletes only an object whose inode is the one its entry records, on the device of the items
// folder as just read. The device is never compared with the stored one: a volume can get another device number after
// a restart, and an object in the items folder is on its volume. The reader also marks as swapped an open move whose
// held name holds another inode than its entry names, so every reader agrees before recovery writes it down. Builds of
// PR 82 compared the stored device and could mark an item swapped when only the device number had changed; a swap line
// whose identity equals its entry's in inode, type, size and modification time and differs only in the device is read
// as no swap (an inode number is not reused on one volume while the receipt lists it, so it names the same object).
//
// Sync policy. A kill or crash of the app loses nothing a `write` returned: the kernel has it. Only a power loss or a
// kernel panic can lose written lines, so only the lines whose loss would leave an unlisted item in the holding folder,
// or a half-deleted one listed as held, are pushed to the disk before the change they name: `intent`, `rehold` and
// `freeing`, with F_BARRIERFSYNC (the drive writes them before anything issued after, so the rename or the delete never
// reaches the disk ahead of the line that names it), once per batch. Every other line can be lost without harm: a lost
// `held`, `out` or `gone` is answered again from the items folder; a lost `back?` or `back` leaves an item listed as
// held that is already at its place, which a put-back refuses and a free skips (it is not in the items folder).
// F_FULLFSYNC, a full flush of the drive's cache, measured 5.1 ms a call here, too slow per item; the first sync of a
// log is one, so the header and the folder are on the disk first.
//
// Damaged lines. After a power loss, lines that were appended and not yet synced can read back as NUL bytes (the file
// grew, its data did not reach the disk). The writer's JSON never holds a raw NUL (JSONEncoder writes U+0000 as an
// escape), so a stretch between two newlines that holds a NUL byte is not a line the writer wrote: it is skipped, with
// every line it may have covered. That is safe because a synced line is never in such a stretch (a sync writes every
// earlier byte of the file, so all bytes before a synced line are on the disk), and every line that is not synced is
// answered again without it:
// - `held`, `out`, `gone`, `notDeleted`, and the `held` after a delete that did not begin: the move or delete stays
//   open and the items folder answers it. A swap `held` lost: the open intent's held name holds another inode, and
//   the reader marks it swapped.
// - `back?`, `back`: the item stays listed as held; a put-back refuses it, a free skips it (it is not there).
// - `freed`: the clean's folder is empty and the clean lists nothing held.
// - `intent`, `rehold`, `freeing` that were not yet synced: their move or delete never started (it waits for the sync).
// If a synced line were lost anyway, a later line naming it makes the log unreadable, and an item in the items folder
// that no line names makes every free refuse the clean ("unknownHeldItem"): neither frees anything. Any other stretch
// that is not a log line, a held name that is not decimal digits, or a line longer than `maxLine` makes the receipt
// unreadable, and then nothing is freed.

import Darwin
import Foundation

/// One line of a clean's receipt log.
struct ReceiptLogLine: Codable, Equatable {
    enum Kind: String, Codable {
        /// An item is about to move into the holding folder for the first time. Carries its whole entry.
        case intent
        /// The item is in the holding folder.
        case held
        /// The item did not move, or was moved back: it is not held and never was.
        case out
        /// A held item is about to go back to its place.
        case backIntent = "back?"
        /// The item is back at its place.
        case back
        /// An item just put back is about to move into the holding folder again (its pair could not follow).
        case rehold
        /// A held item is about to be deleted for good.
        case freeing
        /// The held item is deleted.
        case gone
        /// The delete began (the item is under its second name) and could not finish. Never put back; a later free
        /// tries again.
        case notDeleted
        /// Every held item was deleted.
        case freed
        /// The writer's format (`v`), written each time a writer opens the log. Lines after the first one follow the
        /// semantics of this file: a delete begins with the rename to the second name. Builds of PR 82 and PR 83
        /// wrote none (see "Logs without a format line" at the top of this file).
        case format
        /// A delete may have begun while the item kept its held name (a log without a format line): never put back,
        /// never counted as held, freed by a later free unless it is on the keep list.
        case hollow
    }
    var t: Kind
    var n: String?
    var entry: ReceiptEntry?
    var identity: ItemIdentity?
    /// On `held`: the object in the holding folder is not the one the person chose (a swap during the move).
    var swap: Bool?
    /// On `format`: the version of the log's semantics.
    var v: Int?

    /// The format this build writes.
    static let formatVersion = 2

    /// True for a line that opens a move or a delete.
    var opensMove: Bool { t == .intent || t == .backIntent || t == .rehold || t == .freeing }
}

extension Receipt {
    public static let logFileName = "receipt.log"
    /// The longest line a log may hold. An entry is under 8 KB even with the longest path, every byte escaped.
    static let maxLine = 1 << 20

    /// The receipt of a clean folder: `receipt.json` with `receipt.log` on top. Reads at most `maxBytes` of each, a
    /// line at a time, never follows a link, and looks into the items folder only by name, for a move the log opened
    /// and did not close and for a delete that could not finish.
    public static func read(cleanFolder dir: String, maxBytes: Int = 256 << 20) throws -> Receipt {
        try fold(cleanFolder: dir, maxBytes: maxBytes).receipt
    }

    /// What a clean holds, by count and size, read a line at a time without keeping its paths. For a reader that
    /// must not hold a large receipt whole (`oortclean mcp`).
    public struct Totals: Sendable, Equatable {
        public var held: Int
        public var heldBytes: Int64
        public var putBack: Int
        /// Deleted one by one (gone).
        public var freed: Int
        /// Whose delete began and is not finished: under their second name, never put back (see the top of this file).
        public var notDeleted: Int
    }

    public static func totals(cleanFolder dir: String, maxBytes: Int = 256 << 20) throws -> (receipt: Receipt, totals: Totals) {
        let r = try fold(cleanFolder: dir, maxBytes: maxBytes, keepPaths: false).receipt
        let held = r.entries.filter { !$0.putBack }
        let begun = (r.freedEntries ?? []).filter { $0.freeing == true }.count
        let t = Totals(held: held.count, heldBytes: held.reduce(0) { $0 + $1.allocated },
                       putBack: r.entries.count - held.count, freed: (r.freedEntries?.count ?? 0) - begun, notDeleted: begun)
        var lean = r
        lean.entries = []; lean.freedEntries = nil
        return (lean, t)
    }

    /// The header with the log on top, and the moves the log left open.
    static func fold(cleanFolder dir: String, maxBytes: Int, keepPaths: Bool = true) throws -> (receipt: Receipt, open: [OpenMove]) {
        guard let head = readFile(dir + "/" + fileName, max: maxBytes) else {
            throw PosixError("receipt unreadable", errno == 0 ? EIO : errno)
        }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let header = try dec.decode(Receipt.self, from: head)
        var f = try ReceiptFold(header: header, keepPaths: keepPaths)
        var lst = stat()
        if lstat(dir + "/" + logFileName, &lst) == 0 {
            let fd = open(dir + "/" + logFileName, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { throw PosixError("receipt log unreadable", errno) }
            defer { close(fd) }
            var st = stat()
            guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size <= off_t(maxBytes) else {
                throw PosixError("receipt log unreadable", EIO)
            }
            try forEachLine(fd: fd) { try f.apply($0) }
        }
        let items = dir + "/" + itemsFolder
        return f.finish(itemsDevice: lstatItem(items)?.st_dev) { lstatItem(items + "/" + $0) }
    }

    /// The second name of a held item whose delete has begun (see the top of this file). Never written in the log,
    /// never a held name (those are digits only), and used for nothing else.
    static let deletingSuffix = "-deleting"
    public static func deletingName(_ n: String) -> String { n + deletingSuffix }

    static func readFile(_ path: String, max: Int) -> Data? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size <= off_t(max) else { return nil }
        var d = Data(count: Int(st.st_size))
        var off = 0
        let ok = d.withUnsafeMutableBytes { b -> Bool in
            while off < b.count {
                let n = Darwin.read(fd, b.baseAddress! + off, b.count - off)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { return false }
                off += n
            }
            return true
        }
        return ok ? d : nil
    }

    /// Splits log bytes into lines. A last stretch without its newline was cut short by a kill or a power loss before
    /// the move it would open started (the move waits for the whole line), so it is left out. A stretch holding a NUL
    /// byte is damage from a power loss and is skipped (see the top of this file). Any other stretch that is not a log
    /// line throws, and then nothing is freed. Returns how many damaged stretches were skipped.
    struct LineSplitter {
        private var pending: [UInt8] = []
        private var damaged = false
        private(set) var skipped = 0
        private let dec = JSONDecoder()

        mutating func feed(_ bytes: UnsafeRawBufferPointer, _ body: (ReceiptLogLine) throws -> Void) throws {
            guard let base = bytes.baseAddress else { return }
            var start = 0
            while start < bytes.count {
                guard let p = memchr(base + start, 0x0A, bytes.count - start) else {
                    try take(UnsafeRawBufferPointer(start: base + start, count: bytes.count - start))
                    return
                }
                let nl = UnsafeRawPointer(p) - base
                try take(UnsafeRawBufferPointer(start: base + start, count: nl - start))
                try endLine(body)
                start = nl + 1
            }
        }

        private mutating func take(_ part: UnsafeRawBufferPointer) throws {
            guard let b = part.baseAddress, part.count > 0 else { return }
            if memchr(b, 0, part.count) != nil { damaged = true; pending.removeAll(keepingCapacity: true); return }
            if damaged { return }
            guard pending.count + part.count <= Receipt.maxLine else {
                throw PosixError("receipt log: a line longer than \(Receipt.maxLine) bytes", EINVAL)
            }
            pending.append(contentsOf: part)
        }

        private mutating func endLine(_ body: (ReceiptLogLine) throws -> Void) throws {
            defer { pending.removeAll(keepingCapacity: true); damaged = false }
            if damaged { skipped += 1; return }
            if pending.isEmpty { return }
            try body(dec.decode(ReceiptLogLine.self, from: Data(pending)))
        }
    }

    /// Every whole line of the log open at `fd`, read from its start in chunks of 1 MB. Returns the damaged stretches
    /// skipped.
    @discardableResult
    static func forEachLine(fd: Int32, _ body: (ReceiptLogLine) throws -> Void) throws -> Int {
        var s = LineSplitter()
        var buf = [UInt8](repeating: 0, count: 1 << 20)
        var off: off_t = 0
        while true {
            let n = buf.withUnsafeMutableBytes { pread(fd, $0.baseAddress!, $0.count, off) }
            if n < 0 && errno == EINTR { continue }
            guard n >= 0 else { throw PosixError("read receipt log", errno) }
            if n == 0 { break }
            try buf.withUnsafeBytes { try s.feed(UnsafeRawBufferPointer(rebasing: $0[0..<n]), body) }
            off += off_t(n)
        }
        return s.skipped
    }

    /// The complete lines of a log held in memory (see `LineSplitter`).
    static func lines(_ log: Data) throws -> [ReceiptLogLine] {
        var out: [ReceiptLogLine] = []
        var s = LineSplitter()
        try log.withUnsafeBytes { try s.feed($0) { out.append($0) } }
        return out
    }

    /// A move the log opened and did not close, by held name.
    struct OpenMove: Equatable { var name: String; var line: ReceiptLogLine.Kind }

    /// True for a held name as the engine writes it: decimal digits. Anything else is never used as a path component.
    static func isHeldName(_ n: String) -> Bool {
        !n.isEmpty && n.utf8.count <= 20 && n.utf8.allSatisfy { $0 >= 0x30 && $0 <= 0x39 }
    }

    /// The header with the log's lines applied. `heldNow` answers, for a move the log opened and did not close, what is
    /// in the items folder under that name.
    static func folded(header: Receipt, log: Data, itemsDevice: Int32? = nil, heldNow: (String) -> stat?) throws -> (receipt: Receipt, open: [OpenMove]) {
        var f = try ReceiptFold(header: header)
        for l in try lines(log) { try f.apply(l) }
        return f.finish(itemsDevice: itemsDevice, heldNow: heldNow)
    }
}

/// Applies a receipt log's lines to its header, one at a time. The one place a log is interpreted: the app, the MCP,
/// recovery, put-back and free all read through it, so they agree on every entry.
struct ReceiptFold {
    enum State { case held, notHeld, opening(ReceiptLogLine.Kind), gone, notDeleted, hollow }
    private var r: Receipt
    private var order: [String] = []
    private var entries: [String: ReceiptEntry] = [:]
    private var state: [String: State] = [:]
    private var everHeld = Set<String>()
    private let keepPaths: Bool
    /// True after the log's first `format` line.
    private var formatted = false
    /// Names a `freeing` before the first `format` line named: a build of PR 82 may have deleted part of them under
    /// their held name, so they are never put back again (see the top of this file).
    private var mayBeHollow = Set<String>()

    init(header: Receipt, keepPaths: Bool = true) throws {
        r = header
        self.keepPaths = keepPaths
        for e in header.entries {
            guard Receipt.isHeldName(e.heldName), entries[e.heldName] == nil else { throw Self.bad("a held name that is not digits, or used twice") }
            order.append(e.heldName); entries[e.heldName] = keepPaths ? e : Self.lean(e)
            state[e.heldName] = e.putBack ? .notHeld : .held
            everHeld.insert(e.heldName)
        }
    }

    static func bad(_ why: String) -> PosixError { PosixError("receipt log: \(why)", EINVAL) }

    /// An entry without its path, for a reader that needs only counts and sizes.
    static func lean(_ e: ReceiptEntry) -> ReceiptEntry {
        var x = e
        x.originalPath = ""; x.ruleId = ""
        return x
    }

    mutating func apply(_ l: ReceiptLogLine) throws {
        if l.t == .freed { r.freed = true; return }
        if l.t == .format { formatted = true; return }
        guard let n = l.n else { throw Self.bad("a line without a name") }
        guard Receipt.isHeldName(n) else { throw Self.bad("a held name that is not digits") }
        if l.t == .intent {
            guard var e = l.entry, entries[n] == nil else { throw Self.bad("an intent without its entry, or a name used twice") }
            e.heldName = n; e.putBack = false; e.swapped = nil; e.freeing = nil; e.mayBeHollow = nil
            order.append(n); entries[n] = keepPaths ? e : Self.lean(e)
            state[n] = .opening(.intent)
            return
        }
        guard entries[n] != nil else { throw Self.bad("a line for a name with no entry") }
        switch l.t {
        case .held:
            everHeld.insert(n)
            // A swap: once marked, it stays marked, whatever later lines say of the entry. A mark that differs from
            // the entry only in the device is not a swap (a build of PR 82 compared a renumbered device).
            let swap = (l.swap == true || l.identity != nil) && !(l.identity.map { Self.onlyDeviceDiffers($0, entries[n]!.identity) } ?? false)
            if swap {
                entries[n]!.swapped = true
                if let id = l.identity { entries[n]!.identity = id }
                // Another object than the one whose delete may have begun: it is whole, held, never freed.
                mayBeHollow.remove(n)
            }
            // A build of PR 82 closed a delete that could not finish with `held`, and PR 83's recovery closed an
            // open `freeing` with `held`: neither says the item is whole.
            state[n] = mayBeHollow.contains(n) ? .hollow : .held
        case .out, .back: state[n] = .notHeld; mayBeHollow.remove(n)
        case .backIntent, .rehold: state[n] = .opening(l.t)
        case .freeing:
            state[n] = .opening(l.t)
            if !formatted { mayBeHollow.insert(n) }
        case .gone: state[n] = .gone
        case .notDeleted: state[n] = .notDeleted
        case .hollow: state[n] = .hollow; mayBeHollow.insert(n)
        case .intent, .freed, .format: break
        }
    }

    /// True when two identities name the same object and only its device number differs.
    static func onlyDeviceDiffers(_ a: ItemIdentity, _ b: ItemIdentity) -> Bool {
        a.device != b.device && a.inode == b.inode && a.type == b.type && a.size == b.size && a.mtimeNanos == b.mtimeNanos
    }

    /// True when `st`, found in the items folder, is the object `e` records: its inode, on the items folder's device
    /// (nil: not known, the inode alone).
    static func isRecorded(_ st: stat, _ e: ReceiptEntry, itemsDevice: Int32?) -> Bool {
        UInt64(st.st_ino) == e.identity.inode && (itemsDevice.map { st.st_dev == $0 } ?? true)
    }

    /// The receipt, and the moves and deletes left open. `itemsDevice`: the device of the items folder as just read.
    func finish(itemsDevice: Int32? = nil, heldNow: (String) -> stat?) -> (receipt: Receipt, open: [Receipt.OpenMove]) {
        var r = self.r
        var open: [Receipt.OpenMove] = []
        var result: [ReceiptEntry] = []
        var freed: [ReceiptEntry] = []
        var everHeld = self.everHeld
        for n in order {
            var e = entries[n]!
            var held: Bool
            switch state[n]! {
            case .held: held = true
            case .notHeld: held = false
            case .gone:
                e.putBack = false; e.freeing = nil
                freed.append(e); continue
            case .notDeleted:
                // A delete that could not finish: under its second name it is still being freed; under neither, gone.
                e.putBack = false; e.freeing = heldNow(Receipt.deletingName(n)) != nil ? true : nil
                freed.append(e); continue
            case .hollow:
                // Its delete may have begun under its held name: never put back. Under either name it waits for a free.
                e.putBack = false
                if heldNow(Receipt.deletingName(n)) != nil { e.freeing = true } else if heldNow(n) != nil { e.freeing = true; e.mayBeHollow = true } else { e.freeing = nil }
                freed.append(e); continue
            case .opening(let k):
                open.append(Receipt.OpenMove(name: n, line: k))
                if k == .freeing, heldNow(Receipt.deletingName(n)) != nil || heldNow(n) == nil {
                    // Begun (under its second name): being freed, never offered for put-back, finished by the next free
                    // or by recovery. Under neither name: gone. Still under its held name, it never began: held, below.
                    e.putBack = false
                    e.freeing = heldNow(Receipt.deletingName(n)) != nil ? true : nil
                    freed.append(e); continue
                }
                if k == .freeing, mayBeHollow.contains(n) {
                    // Under its held name, named by a log without a format line: a build of PR 82 may have deleted
                    // part of it there. Never put back (see the top of this file).
                    e.putBack = false; e.freeing = true; e.mayBeHollow = true
                    freed.append(e); continue
                }
                let now = heldNow(n)
                held = now != nil
                if let st = now {
                    everHeld.insert(n)
                    // Another object than the entry names, under its held name: swapped in during the move.
                    if !ReceiptFold.isRecorded(st, e, itemsDevice: itemsDevice) {
                        e.swapped = true
                        e.identity = ItemIdentity(st)
                    }
                }
            }
            guard everHeld.contains(n) else { continue }
            e.putBack = !held
            result.append(e)
        }
        r.entries = result
        r.freedEntries = freed.isEmpty ? nil : freed
        return (r, open)
    }
}

/// Appends lines to one clean's receipt log. Opened relative to the clean folder's descriptor, never through a link.
final class ReceiptLogWriter {
    private let fd: Int32
    private let enc = JSONEncoder()
    private var synced = false

    /// Opens (or makes) the log in an open clean folder. A last line cut short is removed first, so the next line
    /// starts on its own and the log stays readable.
    init(cleanFolderFd dfd: Int32) throws {
        let f = openat(dfd, Receipt.logFileName, O_RDWR | O_APPEND | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard f >= 0 else { throw PosixError("open receipt log", errno) }
        var st = stat()
        guard fstat(f, &st) == 0, st.st_mode & S_IFMT == S_IFREG else { close(f); throw PosixError("receipt log is not a file", EINVAL) }
        fd = f
        enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        if st.st_size > 0 { try dropCutLine(size: st.st_size) }
        // Every line after this one follows this file's semantics. Not synced by itself: the first line that is synced
        // (`intent`, `rehold`, `freeing`) pushes it to the disk first, and only those lines depend on it.
        try append(ReceiptLogLine(t: .format, v: ReceiptLogLine.formatVersion))
    }

    convenience init(cleanFolder: String) throws {
        let dfd = open(cleanFolder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard dfd >= 0 else { throw PosixError("open clean folder", errno) }
        defer { close(dfd) }
        try self.init(cleanFolderFd: dfd)
    }

    deinit { close(fd) }

    /// Truncates the file after its last newline when it does not end with one.
    private func dropCutLine(size: off_t) throws {
        var end = size
        var last: UInt8 = 0
        guard pread(fd, &last, 1, end - 1) == 1 else { throw PosixError("read receipt log", errno) }
        if last == 0x0A { return }
        var buf = [UInt8](repeating: 0, count: 4096)
        while end > 0 {
            let from = max(0, end - off_t(buf.count))
            let n = pread(fd, &buf, Int(end - from), from)
            guard n == Int(end - from) else { throw PosixError("read receipt log", errno) }
            if let k = buf[0..<n].lastIndex(of: 0x0A) {
                guard ftruncate(fd, from + off_t(k) + 1) == 0 else { throw PosixError("truncate receipt log", errno) }
                return
            }
            end = from
        }
        guard ftruncate(fd, 0) == 0 else { throw PosixError("truncate receipt log", errno) }
    }

    /// Writes one whole line. With `barrier`, the line reaches the disk before anything issued after this returns.
    /// A line that could not be written whole is taken out again, so the log never holds half a line in its middle.
    func append(_ line: ReceiptLogLine, barrier: Bool = false) throws {
        var d = try enc.encode(line)
        d.append(0x0A)
        var st = stat()
        guard fstat(fd, &st) == 0 else { throw PosixError("stat receipt log", errno) }
        let before = st.st_size
        let ok = d.withUnsafeBytes { b -> Bool in
            var off = 0
            while off < b.count {
                let n = Darwin.write(fd, b.baseAddress! + off, b.count - off)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { return false }
                off += n
            }
            return true
        }
        guard ok else {
            let e = errno
            _ = ftruncate(fd, before)
            throw PosixError("write receipt log", e)
        }
        if barrier { try sync() }
    }

    /// The first sync of a log is a full flush of the drive's cache, so the header and the folder are on the disk before
    /// any item moves; later ones are barriers.
    func sync() throws {
        if !synced {
            if fcntl(fd, F_FULLFSYNC) != 0 && fsync(fd) != 0 { throw PosixError("sync receipt log", errno) }
            synced = true
            return
        }
        if fcntl(fd, F_BARRIERFSYNC) != 0 && fsync(fd) != 0 { throw PosixError("sync receipt log", errno) }
    }

    /// Without `barrier`, the caller syncs (`sync`) before any of the items it named moves.
    func intent(_ e: ReceiptEntry, barrier: Bool = true) throws {
        var e = e
        e.swapped = nil; e.freeing = nil; e.mayBeHollow = nil
        try append(ReceiptLogLine(t: .intent, n: e.heldName, entry: e), barrier: barrier)
    }
    func mark(_ t: ReceiptLogLine.Kind, _ name: String, identity: ItemIdentity? = nil, swap: Bool? = nil) throws {
        try append(ReceiptLogLine(t: t, n: name, identity: identity, swap: swap), barrier: t == .rehold)
    }
    /// The held object under `name` is not the one the person chose: it stays held under its own identity, and no free
    /// deletes it.
    func swapped(_ name: String, identity: ItemIdentity) throws {
        try mark(.held, name, identity: identity, swap: true)
    }
    func freed() throws { try append(ReceiptLogLine(t: .freed)) }
}
