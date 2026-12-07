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
// log's last lines. A move out of the holding folder is preceded by `back?` and followed by `back`. A line that opens a
// move and has no closing line is closed by looking at the items folder: the held name is there, so the item is held;
// it is not, so the item is where it was before that move. A rename is atomic, so there is no third answer. `recover`
// writes that answer down at the next start of a clean, put-back or free; it reads only the log's last megabyte unless
// that shows an open move.
//
// Lines: `t` is the kind, `n` the held name. intent: `entry`, the whole receipt entry. held: `identity` only for
// another object than the intent names, moved in a swap and unable to go back. freed: no name.
//
// Sync policy. A kill or crash of the app loses nothing a `write` returned: the kernel has it. Only a power loss or a
// kernel panic can lose written lines, so only the lines whose loss would leave an unlisted item in the holding folder
// are pushed to the disk before the move: `intent` and `rehold`, with F_BARRIERFSYNC (the drive writes them before
// anything issued after, so the rename never reaches the disk ahead of the line that names it), once per batch of
// intents. Every other line can be lost without harm: a lost `held` or `out` is answered again from the items folder; a
// lost `back?` or `back` leaves an item listed as held that is already at its place, which a put-back refuses and a
// free skips (it is not in the items folder). F_FULLFSYNC, a full flush of the drive's cache, measured 5.1 ms a call
// here, too slow per item; the first sync of a log is one, so the header and the folder are on the disk first.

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
        /// Every held item was deleted.
        case freed
    }
    var t: Kind
    var n: String?
    var entry: ReceiptEntry?
    var identity: ItemIdentity?

    /// True for a line that opens a move.
    var opensMove: Bool { t == .intent || t == .backIntent || t == .rehold }
}

extension Receipt {
    public static let logFileName = "receipt.log"

    /// The receipt of a clean folder: `receipt.json` with `receipt.log` on top. Reads at most `maxBytes` of each, never
    /// follows a link, and looks into the items folder only by name, for a move the log opened and did not close.
    public static func read(cleanFolder dir: String, maxBytes: Int = 256 << 20) throws -> Receipt {
        guard let head = readFile(dir + "/" + fileName, max: maxBytes) else {
            throw PosixError("receipt unreadable", errno == 0 ? EIO : errno)
        }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let header = try dec.decode(Receipt.self, from: head)
        var lst = stat()
        guard lstat(dir + "/" + logFileName, &lst) == 0 else { return header }
        guard let log = readFile(dir + "/" + logFileName, max: maxBytes) else { throw PosixError("receipt log unreadable", EIO) }
        let items = dir + "/" + itemsFolder + "/"
        return try folded(header: header, log: log) { lstatItem(items + $0) }.receipt
    }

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

    /// The complete lines of a log. A last line without its newline was cut short by a kill or a power loss before
    /// the move it would open started (the move waits for the whole line), so it is left out. Any other line that is
    /// not a log line makes the log unreadable, and then nothing is freed.
    static func lines(_ log: Data) throws -> [ReceiptLogLine] {
        let dec = JSONDecoder()
        var out: [ReceiptLogLine] = []
        var start = log.startIndex
        while let nl = log[start...].firstIndex(of: 0x0A) {
            if nl > start { out.append(try dec.decode(ReceiptLogLine.self, from: log[start..<nl])) }
            start = log.index(after: nl)
        }
        return out
    }

    /// A move the log opened and did not close, by held name.
    struct OpenMove: Equatable { var name: String; var line: ReceiptLogLine.Kind }

    /// The header with the log's lines applied. `heldNow` answers, for a move the log opened and did not close, what is
    /// in the items folder under that name.
    static func folded(header: Receipt, log: Data, heldNow: (String) -> stat?) throws -> (receipt: Receipt, open: [OpenMove]) {
        enum State { case held, notHeld, opening(ReceiptLogLine.Kind) }
        var r = header
        var order: [String] = []
        var entries: [String: ReceiptEntry] = [:]
        var state: [String: State] = [:]
        var everHeld = Set<String>()
        for e in header.entries {
            order.append(e.heldName); entries[e.heldName] = e
            state[e.heldName] = e.putBack ? .notHeld : .held
            everHeld.insert(e.heldName)
        }
        func bad(_ why: String) -> PosixError { PosixError("receipt log: \(why)", EINVAL) }
        for l in try lines(log) {
            if l.t == .freed { r.freed = true; continue }
            guard let n = l.n else { throw bad("a line without a name") }
            if l.t == .intent {
                guard var e = l.entry, entries[n] == nil else { throw bad("an intent without its entry, or a name used twice") }
                e.heldName = n; e.putBack = false
                order.append(n); entries[n] = e
                state[n] = .opening(.intent)
                continue
            }
            guard entries[n] != nil else { throw bad("a line for a name with no entry") }
            switch l.t {
            case .held:
                state[n] = .held; everHeld.insert(n)
                if let id = l.identity { entries[n]!.identity = id }
            case .out, .back: state[n] = .notHeld
            case .backIntent, .rehold: state[n] = .opening(l.t)
            case .intent, .freed: break
            }
        }
        var open: [OpenMove] = []
        var result: [ReceiptEntry] = []
        for n in order {
            var held: Bool
            switch state[n]! {
            case .held: held = true
            case .notHeld: held = false
            case .opening(let k):
                open.append(OpenMove(name: n, line: k))
                held = heldNow(n) != nil
                if held { everHeld.insert(n) }
            }
            guard everHeld.contains(n) else { continue }
            var e = entries[n]!
            e.putBack = !held
            result.append(e)
        }
        r.entries = result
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
        try append(ReceiptLogLine(t: .intent, n: e.heldName, entry: e), barrier: barrier)
    }
    func mark(_ t: ReceiptLogLine.Kind, _ name: String, identity: ItemIdentity? = nil) throws {
        try append(ReceiptLogLine(t: t, n: name, identity: identity), barrier: t == .rehold)
    }
    func freed() throws { try append(ReceiptLogLine(t: .freed)) }
}
