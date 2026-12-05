// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// What an agent may leave for a person: a proposal of a clean (SPEC section 5). An agent may read and may propose.
// Only a person, in the app's own window, can run a clean. Nothing in this file removes anything: a proposal is a
// file in the app's proposals folder, and its status is a file the app writes next to it. Every name in a proposal
// is data, and the app checks every item again, against its own fresh read, before it shows the review.

import CryptoKit
import Darwin
import Foundation

/// Where the app and an agent's server meet: folders under the app's own folder in Application Support.
public struct AgentShare: Sendable, Equatable {
    public var home: String
    /// The app's folder relative to the home folder: `AppSupport.relative`, or the Dev build's.
    public var supportRelative: String

    public init(home: String, supportRelative: String = AppSupport.relative) {
        self.home = home; self.supportRelative = supportRelative
    }

    public var support: String { home + "/" + supportRelative }
    public var proposals: String { support + "/Proposals" }
    /// The folders the person chose in Files, written by the app when they change.
    public var chosenFoldersFile: String { support + "/Agents/chosen-folders.json" }
    /// The Files tab's saved read.
    public var filesIndex: String { support + "/Index/files.ocfiles" }
    public var index: String { support + "/Index" }
    public var held: String { support + "/Held" }

    /// The folders the person chose in Files, as the app last wrote them. Empty when none, or unreadable.
    public func chosenFolders() -> [String] {
        guard let d = Self.readSmall(chosenFoldersFile, max: 64 * 1024),
              let v = try? JSONDecoder().decode(ChosenFoldersFile.self, from: d), v.schemaVersion == 1 else { return [] }
        return v.folders.filter { strictComponents($0).map { !$0.isEmpty } ?? false }.prefix(64).map { $0 }
    }

    /// Written by the app only.
    public func writeChosenFolders(_ folders: [String]) throws {
        try RealHomeGuard.check(chosenFoldersFile)
        let dir = (chosenFoldersFile as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let d = try JSONEncoder().encode(ChosenFoldersFile(schemaVersion: 1, folders: folders))
        try d.write(to: URL(fileURLWithPath: chosenFoldersFile), options: .atomic)
    }

    struct ChosenFoldersFile: Codable { var schemaVersion: Int; var folders: [String] }

    /// Reads a regular file, not through a symlink, of at most `max` bytes. Nil otherwise.
    public static func readSmall(_ path: String, max: Int) -> Data? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size <= off_t(max) else { return nil }
        var d = Data(count: Int(st.st_size))
        let n = d.withUnsafeMutableBytes { read(fd, $0.baseAddress, Int(st.st_size)) }
        return n == Int(st.st_size) ? d : nil
    }
}

/// Stable ids for what a read shows, so an agent names items by id and never by path. An id is a hash of what the
/// item is; the same item in a fresh read has the same id, and an item that changed has another.
public enum AgentItemID {
    /// A Junk item: "j-" and 16 hex digits.
    public static func junk(ruleId: String, path: String, identity: ItemIdentity) -> String {
        "j-" + hash(["junk", ruleId, path, String(identity.device), String(identity.inode)])
    }
    /// A file of the Files read: "f-". A file that changed (size or last change) has another id. A Junk folder's id
    /// leaves those out, since a cache folder changes all the time; the engine checks its identity at removal.
    public static func file(path: String, identity: ItemIdentity) -> String {
        "f-" + hash(["file", path, String(identity.device), String(identity.inode), String(identity.size), String(identity.mtimeNanos)])
    }
    /// A copy in a group of duplicates: "d-".
    public static func duplicate(path: String, identity: ItemIdentity) -> String {
        "d-" + hash(["dup", path, String(identity.device), String(identity.inode), String(identity.size), String(identity.mtimeNanos)])
    }

    static func hash(_ parts: [String]) -> String {
        let d = SHA256.hash(data: Data(parts.joined(separator: "\u{0}").utf8))
        return d.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// True when a string has the shape of an id: a kind letter, a hyphen, 16 lowercase hex digits.
    public static func isWellFormed(_ s: String) -> Bool {
        let u = Array(s.utf8)
        guard u.count == 18, [UInt8(ascii: "j"), UInt8(ascii: "f"), UInt8(ascii: "d")].contains(u[0]), u[1] == UInt8(ascii: "-") else { return false }
        return u.dropFirst(2).allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102) }
    }
}

/// A clean an agent proposes. Written by the server, read by the app. Untrusted: anyone who can write in the
/// proposals folder can write one, so the app trusts nothing in it but the ids, and checks those again.
public struct Proposal: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable { case junk, files }

    public struct Item: Codable, Sendable, Equatable {
        public var id: String
        public var ruleId: String
        /// The path, as data.
        public var path: String
        public var allocated: Int64
        /// What the server read it frees. The app reads it again.
        public var frees: Int64
        /// A duplicate: the copy that stays, as data.
        public var keeps: KeptCopy?
        public init(id: String, ruleId: String, path: String, allocated: Int64, frees: Int64, keeps: KeptCopy? = nil) {
            self.id = id; self.ruleId = ruleId; self.path = path; self.allocated = allocated; self.frees = frees; self.keeps = keeps
        }
    }

    public struct Client: Codable, Sendable, Equatable {
        /// As the client reported it. A claim, never checked.
        public var name: String
        public var version: String?
        public init(name: String, version: String?) { self.name = name; self.version = version }
    }

    public static let schemaVersion = 1
    public var schemaVersion: Int
    public var id: String
    public var createdAt: Date
    public var expiresAt: Date
    public var kind: Kind
    public var client: Client
    /// The agent's note for the person: plain text, at most `ProposalLimits.noteLength` characters. Data.
    public var note: String?
    public var items: [Item]

    public init(id: String = UUID().uuidString, createdAt: Date, kind: Kind, client: Client, note: String?, items: [Item]) {
        self.schemaVersion = Self.schemaVersion; self.id = id; self.createdAt = createdAt
        self.expiresAt = createdAt.addingTimeInterval(ProposalLimits.lifetime); self.kind = kind
        self.client = client; self.note = note; self.items = items
    }

    public var frees: Int64 { items.reduce(0) { $0 + $1.frees } }
    public func isExpired(at now: Date) -> Bool { now >= expiresAt }
}

public enum ProposalLimits {
    /// A proposal waits a day, then expires.
    public static let lifetime: TimeInterval = 24 * 3600
    /// Proposals waiting at once. A new one past this is refused.
    public static let waiting = 20
    public static let items = 500
    public static let fileBytes = 512 * 1024
    public static let noteLength = 500
    public static let clientNameLength = 64
    /// The app reads at most this many files of the folder, newest first, and never one larger than `fileBytes`.
    public static let filesRead = 64

    /// Plain text for the person: control characters and line breaks become spaces, bidirectional and invisible
    /// format characters go, runs of spaces become one, and it is cut to `max` characters.
    public static func plain(_ s: String, max: Int) -> String {
        var out = ""
        var lastSpace = false
        for u in s.unicodeScalars {
            let p = u.properties
            if p.generalCategory == .control || p.generalCategory == .lineSeparator || p.generalCategory == .paragraphSeparator
                || u == "\t" || u == "\n" || u == "\r" {
                if !lastSpace { out.unicodeScalars.append(" "); lastSpace = true }
                continue
            }
            if p.generalCategory == .format { continue }
            if u == " " { if lastSpace { continue }; lastSpace = true } else { lastSpace = false }
            out.unicodeScalars.append(u)
            if out.count >= max { break }
        }
        return String(out.trimmingCharacters(in: .whitespaces).prefix(max))
    }
}

/// What happened to a proposal, as the app wrote it.
public struct ProposalStatus: Codable, Sendable, Equatable {
    public enum State: String, Codable, Sendable {
        /// The person opened its review.
        case opened
        /// The person pressed the clean button; the engine runs.
        case approved
        /// The clean ran.
        case done
        /// The person cancelled its review or dismissed it.
        case declined
    }
    public var state: State
    public var at: Date
    /// After `done`: what the volume gained, read before and after, and what moved.
    public var gained: Int64?
    public var moved: Int?
    public var notMoved: Int?
    public init(state: State, at: Date, gained: Int64? = nil, moved: Int? = nil, notMoved: Int? = nil) {
        self.state = state; self.at = at; self.gained = gained; self.moved = moved; self.notMoved = notMoved
    }
}

/// The proposals folder. Reads fail closed: a file that is too large, not plain, not whole or not valid is skipped
/// and reported, never trusted.
public struct ProposalStore: Sendable {
    public var share: AgentShare
    public var now: @Sendable () -> Date = { Date() }
    public init(share: AgentShare) { self.share = share }

    public var folder: String { share.proposals }

    static func encoder() -> JSONEncoder {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys]; return e
    }
    static func decoder() -> JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }

    /// True for a proposal id: a UUID, so it can never name another file.
    public static func isProposalId(_ s: String) -> Bool { UUID(uuidString: s)?.uuidString == s }

    func path(_ id: String) -> String { folder + "/" + id + ".proposal.json" }
    func statusPath(_ id: String) -> String { folder + "/" + id + ".status.json" }

    public enum WriteError: Error, CustomStringConvertible, Equatable {
        case tooMany, tooLarge, badId
        public var description: String {
            switch self {
            case .tooMany: "\(ProposalLimits.waiting) proposals are already waiting for a person. Wait until they are reviewed or expire."
            case .tooLarge: "The proposal is too large."
            case .badId: "Not a proposal id."
            }
        }
    }

    /// Writes a proposal for the app. Refused when too many wait, or when it is too large.
    public func write(_ p: Proposal) throws {
        guard Self.isProposalId(p.id) else { throw WriteError.badId }
        try RealHomeGuard.check(folder)
        guard p.items.count <= ProposalLimits.items else { throw WriteError.tooLarge }
        let data = try Self.encoder().encode(p)
        guard data.count <= ProposalLimits.fileBytes else { throw WriteError.tooLarge }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard waitingCount() < ProposalLimits.waiting else { throw WriteError.tooMany }
        try data.write(to: URL(fileURLWithPath: path(p.id)), options: .atomic)
        chmod(path(p.id), 0o600)
    }

    /// Proposals that wait for a person: not expired, with no final status.
    public func waitingCount() -> Int {
        let (ps, _) = load()
        return ps.filter { p in
            guard !p.isExpired(at: now()) else { return false }
            let s = status(p.id)?.state
            return s == nil || s == .opened
        }.count
    }

    /// Every proposal that reads whole and valid, newest first, with the files that did not and why.
    public func load() -> (proposals: [Proposal], skipped: [(file: String, why: String)]) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return ([], []) }
        var skipped: [(String, String)] = []
        var dated: [(String, Double)] = []
        for n in names where n.hasSuffix(".proposal.json") {
            var st = stat()
            guard lstat(folder + "/" + n, &st) == 0 else { continue }
            dated.append((n, Double(st.st_mtimespec.tv_sec)))
        }
        dated.sort { $0.1 > $1.1 }
        if dated.count > ProposalLimits.filesRead {
            for (n, _) in dated.dropFirst(ProposalLimits.filesRead) { skipped.append((n, "more files than are read")) }
            dated = Array(dated.prefix(ProposalLimits.filesRead))
        }
        var out: [Proposal] = []
        for (n, _) in dated {
            switch Self.parse(file: folder + "/" + n, name: n) {
            case .success(let p): out.append(p)
            case .failure(let why): skipped.append((n, why.message))
            }
        }
        return (out, skipped)
    }

    public struct Invalid: Error { public var message: String }

    /// Reads one proposal file. Every limit is checked; anything else is refused with the reason.
    public static func parse(file: String, name: String) -> Result<Proposal, Invalid> {
        guard let d = AgentShare.readSmall(file, max: ProposalLimits.fileBytes) else {
            return .failure(Invalid(message: "not a plain file of at most \(ProposalLimits.fileBytes) bytes"))
        }
        return parse(data: d, name: name)
    }

    public static func parse(data d: Data, name: String) -> Result<Proposal, Invalid> {
        guard d.count <= ProposalLimits.fileBytes else { return .failure(Invalid(message: "too large")) }
        guard let p = try? decoder().decode(Proposal.self, from: d) else { return .failure(Invalid(message: "does not parse")) }
        guard p.schemaVersion == Proposal.schemaVersion else { return .failure(Invalid(message: "unknown schema version")) }
        guard isProposalId(p.id), name == p.id + ".proposal.json" else { return .failure(Invalid(message: "its id does not match its name")) }
        guard !p.items.isEmpty, p.items.count <= ProposalLimits.items else { return .failure(Invalid(message: "no items, or too many")) }
        guard p.expiresAt > p.createdAt, p.expiresAt.timeIntervalSince(p.createdAt) <= ProposalLimits.lifetime + 1 else {
            return .failure(Invalid(message: "its lifetime is not a day"))
        }
        if let n = p.note, n.count > ProposalLimits.noteLength { return .failure(Invalid(message: "its note is too long")) }
        guard p.client.name.count <= ProposalLimits.clientNameLength, (p.client.version?.count ?? 0) <= ProposalLimits.clientNameLength else {
            return .failure(Invalid(message: "its client name is too long"))
        }
        for i in p.items {
            guard AgentItemID.isWellFormed(i.id) else { return .failure(Invalid(message: "an item id is not well formed")) }
            let kindOK = p.kind == .junk ? i.id.hasPrefix("j-") : (i.id.hasPrefix("f-") || i.id.hasPrefix("d-"))
            guard kindOK else { return .failure(Invalid(message: "an item is of another kind")) }
            guard strictComponents(i.path).map({ !$0.isEmpty }) ?? false, i.path.utf8.count <= 4096 else {
                return .failure(Invalid(message: "an item path is not a plain absolute path"))
            }
            guard i.allocated >= 0, i.frees >= 0 else { return .failure(Invalid(message: "a negative size")) }
        }
        // Copies of duplicates ("d-", each naming the copy that stays) and plain files ("f-") never mix: the review
        // says "one copy of each file stays" only of a proposal of copies.
        if p.kind == .files, Set(p.items.map { $0.id.prefix(2) }).count > 1 {
            return .failure(Invalid(message: "it mixes copies of duplicates and other files"))
        }
        return .success(p)
    }

    public func status(_ id: String) -> ProposalStatus? {
        guard Self.isProposalId(id), let d = AgentShare.readSmall(statusPath(id), max: 16 * 1024) else { return nil }
        return try? Self.decoder().decode(ProposalStatus.self, from: d)
    }

    /// Written by the app only.
    public func setStatus(_ id: String, _ s: ProposalStatus) throws {
        guard Self.isProposalId(id) else { throw WriteError.badId }
        try RealHomeGuard.check(folder)
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Self.encoder().encode(s).write(to: URL(fileURLWithPath: statusPath(id)), options: .atomic)
    }

    /// A proposal as an agent sees it: waiting, approved, done, declined or expired.
    public func state(_ id: String) -> (state: String, proposal: Proposal?, status: ProposalStatus?)? {
        guard Self.isProposalId(id) else { return nil }
        guard case .success(let p) = Self.parse(file: path(id), name: id + ".proposal.json") else { return nil }
        let s = status(id)
        switch s?.state {
        case .done: return ("done", p, s)
        case .declined: return ("declined", p, s)
        case .approved: return ("approved", p, s)
        case .opened, nil: return (p.isExpired(at: now()) ? "expired" : "waiting", p, s)
        }
    }

    /// Removes proposal and status files a week past their expiry, so the folder stays small. Only files of this
    /// folder with a proposal's name; nothing else.
    public func prune() {
        guard RealHomeGuard.allows(folder), let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return }
        let cutoff = now().addingTimeInterval(-7 * 86_400 - ProposalLimits.lifetime)
        for n in names where n.hasSuffix(".proposal.json") || n.hasSuffix(".status.json") {
            let id = n.replacingOccurrences(of: ".proposal.json", with: "").replacingOccurrences(of: ".status.json", with: "")
            guard Self.isProposalId(id) else { continue }
            var st = stat()
            guard lstat(folder + "/" + n, &st) == 0, st.st_mode & S_IFMT == S_IFREG,
                  Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec)) < cutoff else { continue }
            unlink(folder + "/" + n)
        }
    }
}

/// The app's check of a proposal, against its own fresh read. What it accepts is what the review shows; the rest
/// is named with the reason.
public enum ProposalCheck {
    public struct Refused: Sendable, Equatable {
        /// The path, as data.
        public var path: String
        public var why: String
        public init(path: String, why: String) { self.path = path; self.why = why }
    }

    /// Junk: only items of the fresh report whose id the proposal names, that a person could tick there.
    public static func junk(_ p: Proposal, report: JunkReport, denyList: DenyList?, home: String) -> (keys: Set<String>, refused: [Refused]) {
        var byId: [String: JunkItem] = [:]
        for g in report.groups { for i in g.items { byId[AgentItemID.junk(ruleId: i.ruleId, path: i.path, identity: i.identity)] = i } }
        var keys = Set<String>()
        var refused: [Refused] = []
        for it in p.items {
            guard let i = byId[it.id] else { refused.append(Refused(path: it.path, why: "Not in oort clean's own list now.")); continue }
            if let d = denyList?.denial(for: i.path, home: home, allowing: .none) {
                refused.append(Refused(path: i.path, why: "On the deny list: \(d.reason)")); continue
            }
            guard i.blockers.isEmpty else { refused.append(Refused(path: i.path, why: "oort clean cannot remove it now.")); continue }
            keys.insert(i.ruleId + "\u{0}" + i.path)
        }
        return (keys, refused)
    }

    /// Files: only files of the app's own fresh read of the folders the person chose (`index`), found there by the id
    /// the agent gave, never by the path the proposal file names. Nothing of a proposal's paths is opened, read or
    /// even looked up on the disk before its id matched a file of that read, so a proposal file can never make
    /// macOS ask the person about a folder. Then: not on the deny list, not in a library or a cloud folder, not kept,
    /// a single local file whose identity now is the one read. A duplicate keeps the copy it names only when that
    /// copy is a file of the same read, in the chosen folders, with the same contents; the engine checks it once more
    /// before the move.
    public static func files(_ p: Proposal, index: FilesIndex, chosen: [String], denyList: DenyList?, home: String,
                             lists: PersonalLists? = nil) -> (items: [PlanItem], refused: [Refused]) {
        let roots = chosen.compactMap { resolvedPath($0) }
        var items: [PlanItem] = []
        var refused: [Refused] = []
        // A proposal of copies and other files never mixes (ProposalStore.parse); refused whole if one reaches here.
        if Set(p.items.map { $0.id.prefix(2) }).count > 1 {
            return ([], p.items.map { Refused(path: $0.path, why: "The proposal mixes copies of duplicates and other files.") })
        }
        let wanted = Set(p.items.map(\.id))
        var byId: [String: (String, FileRecord)] = [:]
        var byPath: [String: FileRecord] = [:]
        for i in index.files.indices {
            let f = index.files[i], path = index.path(file: i)
            let fid = AgentItemID.file(path: path, identity: f.identity), did = AgentItemID.duplicate(path: path, identity: f.identity)
            if wanted.contains(fid) { byId[fid] = (path, f) }
            if wanted.contains(did) { byId[did] = (path, f) }
            byPath[path] = f
        }
        func inRoots(_ c: String) -> Bool { roots.contains { c != $0 && isSameOrUnder(c, $0) } }
        var seen = Set<String>()
        for it in p.items {
            // The path the proposal names is data only: shown, never looked up.
            guard let (path, rec) = byId[it.id] else { refused.append(Refused(path: it.path, why: "Not in oort clean's own read of the folders you chose, or it changed.")); continue }
            guard seen.insert(path).inserted else { continue }
            guard strictComponents(path) != nil, let c = resolvedPath(path), inRoots(c) else {
                refused.append(Refused(path: path, why: "Not inside a folder you chose in Files.")); continue
            }
            if c.split(separator: "/").contains(where: { ProtectedPlaces.isLibrary(name: $0) }) || CloudPlaces.containsCloudComponent(c) {
                refused.append(Refused(path: c, why: "In a library or a cloud folder.")); continue
            }
            if let d = denyList?.denial(for: c, home: home, allowing: .ownFiles) {
                refused.append(Refused(path: c, why: "On the deny list: \(d.reason)")); continue
            }
            if let l = lists, l.protecting(c) != nil || l.isSkipped(c) {
                refused.append(Refused(path: c, why: "On your keep or skip list.")); continue
            }
            guard let st = lstatItem(c), st.st_mode & S_IFMT == S_IFREG, st.st_nlink == 1, st.st_flags & sfDataless == 0,
                  ItemIdentity(st) == rec.identity else {
                refused.append(Refused(path: c, why: "Not a single local file, or it changed.")); continue
            }
            var keeps: KeptCopy? = nil
            if it.id.hasPrefix("d-") {
                // The copy that stays, too, only as a file of the same read.
                guard let k = it.keeps, let krec = byPath[k.path], krec.identity == k.identity, k.path != c,
                      let kc = resolvedPath(k.path), kc != c, inRoots(kc), let kst = lstatItem(kc), kst.st_mode & S_IFMT == S_IFREG,
                      ItemIdentity(kst) == k.identity, DuplicateFinder.sameContents(c, rec.identity, kc, k.identity) else {
                    refused.append(Refused(path: c, why: "The copy that would stay is not the same file now.")); continue
                }
                keeps = KeptCopy(path: kc, identity: k.identity)
            }
            items.append(PlanItem(ruleId: "own-files", path: c, identity: rec.identity, allocated: Int64(st.st_blocks) * 512, keeps: keeps))
        }
        // Two files of the proposal with the same contents, neither naming a copy that stays: both are refused, as the
        // engine would refuse them (an agent's proposal never takes the last copy). Where contents cannot be
        // compared, refused too.
        let plain = items.filter { $0.keeps == nil }
        var twins = Set<String>()
        for (i, a) in plain.enumerated() {
            for b in plain.dropFirst(i + 1) where a.identity.size == b.identity.size
                && !(a.identity.device == b.identity.device && a.identity.inode == b.identity.inode) {
                if DuplicateFinder.compareContents(a.path, a.identity, b.path, b.identity) != false { twins.insert(a.path); twins.insert(b.path) }
            }
        }
        items.removeAll { i in
            guard twins.contains(i.path) else { return false }
            refused.append(Refused(path: i.path, why: "An identical copy is in the same proposal, and none is named to stay."))
            return true
        }
        // A copy that stays is never in the same plan.
        let planned = Set(items.map(\.path))
        items.removeAll { i in
            guard let k = i.keeps, planned.contains(k.path) else { return false }
            refused.append(Refused(path: i.path, why: "The copy that would stay is in the same proposal."))
            return true
        }
        return (items, refused)
    }
}
