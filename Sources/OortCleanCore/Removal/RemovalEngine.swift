// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation

public enum RemovalMode: String, Codable, Sendable {
    /// Every check runs and nothing changes on disk. The default everywhere.
    case dryRun
    /// Items move into the holding folder and owner's commands run.
    case remove
}

/// Which rules an engine serves. The two never mix, so a Junk engine cannot remove a person's file and the Files
/// engine cannot remove by a Junk rule.
public enum RemovalScope: String, Codable, Sendable {
    /// Junk: the allowed roots are the folders the rules name. A `chosenFiles` rule is refused.
    case rules
    /// Files: the allowed roots are exactly the folders the person chose. Only a `chosenFiles` rule is accepted, a
    /// regular file or a whole folder as one item (since 2026-12-07, for a block of the Map), and the deny list's
    /// own-files folders do not deny an item inside them.
    case chosenFolders
    /// Apps: the allowed roots are `/Applications`, `~/Applications` and the folders the app rules name. Only the
    /// app rules (`app-rules.json`) are accepted, and each item's evidence is checked again before it moves.
    case apps
}

/// Everything the removal engine needs. There is no default for any path: the caller names the allowed roots,
/// the holding folder and the home folder.
public struct RemovalEnvironment: Sendable {
    public var allowedRoots: [String]
    public var holdingRoot: String
    public var home: String
    public var rules: RuleSet
    public var denyList: DenyList
    /// Nil means live state cannot be read, and then nothing is removed.
    public var liveState: LiveStateChecking?
    public var runner: CommandRunner
    /// The device of a path, without following a symlink. Tests inject a fake to stand for a mount point.
    /// The real lstat check runs as well; this can only add refusals.
    public var deviceOf: @Sendable (String) -> Int32?
    /// The effective user id. Injected only so a test can prove the engine refuses to run as root.
    public var effectiveUserId: @Sendable () -> uid_t = { geteuid() }
    public var scope: RemovalScope = .rules
    /// The app rules. Needed, and used, only by an engine with the `apps` scope.
    public var appRules: AppRuleSet?
    /// The person's keep and skip lists, read again at the start of every run (SPEC section 3, rule 11). The app's
    /// own preferences unless a test names another store. If they cannot be read, nothing is removed.
    public var personal: PersonalListsStore = .preferences()
    /// How long an owner's command may run before it and every process it started are stopped. It runs while the
    /// one-removal lock is held, so a hang must not block every clean, put-back and free. Generous: a package
    /// manager's cleanup of a large cache can take minutes. Decided 2026-12-05.
    public var ownerCommandTimeout: TimeInterval = 900
    /// Where a clean, a free and a put-back are written down as they go (`CleanJournal`, SPEC section 10). Nil: no
    /// record, as in most tests. Dry runs are never written. Its folder is never removed, like the holding folder.
    public var journal: CleanJournal?
    /// Kill tests only: called with the name of each step of a move into or out of the holding folder
    /// (`ReceiptLog.swift`), so a test can stop the process at that exact step. Nil everywhere else.
    public var testStep: (@Sendable (String) -> Void)? = nil

    /// The device of a path from lstat.
    public static let realDevice: @Sendable (String) -> Int32? = { path in
        var st = stat()
        return lstat(path, &st) == 0 ? st.st_dev : nil
    }

    public init(allowedRoots: [String], holdingRoot: String, home: String, rules: RuleSet, denyList: DenyList,
                liveState: LiveStateChecking?, runner: CommandRunner,
                deviceOf: @escaping @Sendable (String) -> Int32? = RemovalEnvironment.realDevice) {
        self.allowedRoots = allowedRoots; self.holdingRoot = holdingRoot; self.home = home; self.rules = rules
        self.denyList = denyList; self.liveState = liveState; self.runner = runner; self.deviceOf = deviceOf
    }
}

public enum RemovalSetupError: Error, CustomStringConvertible, Equatable {
    case noAllowedRoots
    case badRoot(String, String)
    case badHolding(String, String)
    case badHome(String)
    case runningAsRoot
    public var description: String {
        switch self {
        case .noAllowedRoots: return "no allowed roots were given"
        case .badRoot(let p, let why): return "allowed root \(p) refused: \(why)"
        case .badHolding(let p, let why): return "holding folder \(p) refused: \(why)"
        case .badHome(let p): return "home folder \(p) cannot be resolved"
        case .runningAsRoot: return "the removal engine never runs as root"
        }
    }
}

public enum OutcomeStatus: String, Codable, Sendable {
    case wouldMove, moved, wouldRun, ran, failed, skipped, wouldPutBack, putBack, wouldFree, freed
}

public struct ItemOutcome: Codable, Sendable, Equatable {
    public var ruleId: String
    /// The path, as data.
    public var path: String
    public var status: OutcomeStatus
    public var reasons: [Finding]
    public var allocated: Int64
}

public struct CommandOutcome: Codable, Sendable, Equatable {
    public var ruleId: String
    public var executable: String
    public var arguments: [String]
    public var status: OutcomeStatus
    public var reasons: [Finding]
    public var exitStatus: Int32?
}

public struct RemovalReport: Codable, Sendable {
    public var mode: RemovalMode
    public var planId: String
    public var items: [ItemOutcome]
    public var commands: [CommandOutcome]
    /// The holding folder of this clean, as data. Nil in a dry run or when nothing moved.
    public var holdingFolder: String?
    public var receiptPath: String?
    public var availableBefore: Int64?
    public var availableAfter: Int64?
}

/// One entry of a receipt: where an item was and where it is held.
public struct ReceiptEntry: Codable, Sendable, Equatable {
    public var ruleId: String
    public var originalPath: String
    /// Device and inode of the folder the item was in, to refuse a put-back into a folder that was swapped.
    public var parentDevice: Int32
    public var parentInode: UInt64
    public var heldName: String
    public var identity: ItemIdentity
    public var allocated: Int64
    public var putBack: Bool
    /// True for an object that is not the one the person chose: it took the item's place during the move and could not
    /// go back (SPEC section 3 rule 7). It is listed as held and can be put back; no free ever deletes it.
    public var swapped: Bool? = nil
    /// True for an entry whose delete began and did not finish: it is under its second name in the items folder (a
    /// kill landed inside the delete, or a part could not be deleted). It is in `freedEntries`, never offered for
    /// put-back, never counted as held, and finished by the next free or by recovery (`ReceiptLog.swift`).
    public var freeing: Bool? = nil
    /// True, with `freeing`, for an entry still under its held name whose delete may have begun there (a log without a
    /// format line, `ReceiptLog.swift`). Never put back; a free deletes it unless it is on the keep list.
    public var mayBeHollow: Bool? = nil
}

/// The record of one clean, kept next to the held items.
public struct Receipt: Codable, Sendable, Equatable {
    public static let fileName = "receipt.json"
    public static let itemsFolder = "items"
    public var schemaVersion: Int
    public var cleanId: String
    public var planId: String
    public var createdAt: Date
    /// The person is asked to keep held items for 7 days or free the space now (SPEC section 3 rule 8).
    public var keepUntil: Date
    /// Held and put-back entries. An entry that was freed, or whose delete started, is in `freedEntries` instead.
    public var entries: [ReceiptEntry]
    public var freed: Bool
    /// Entries deleted for good one by one (a `gone` line), or whose delete began and did not finish (`freeing` true:
    /// under their second name, never put back). Nil when none. Never written
    /// to `receipt.json`; receipts of earlier builds list freed items in `entries`, with `freed` set.
    public var freedEntries: [ReceiptEntry]? = nil
}

/// Moves the items of a plan into a holding folder, puts them back, and frees the space. Every safety rule of
/// SPEC section 3 is checked here, for every item, at the moment of removal.
public final class RemovalEngine: @unchecked Sendable {
    public let env: RemovalEnvironment
    let roots: [String]
    let holding: String
    let home: String

    public init(_ env: RemovalEnvironment) throws {
        self.env = env
        // Rule 9: never run as root.
        guard env.effectiveUserId() != 0 else { throw RemovalSetupError.runningAsRoot }
        guard !env.allowedRoots.isEmpty else { throw RemovalSetupError.noAllowedRoots }
        guard strictComponents(env.home) != nil, let h = resolvedPath(env.home) else { throw RemovalSetupError.badHome(env.home) }
        home = h
        var rs: [String] = []
        for r in env.allowedRoots {
            guard let comps = strictComponents(r), !comps.isEmpty else { throw RemovalSetupError.badRoot(r, "not a plain absolute path") }
            guard let c = resolvedPath(r) else { throw RemovalSetupError.badRoot(r, "does not exist") }
            guard let st = lstatItem(c), st.st_mode & S_IFMT == S_IFDIR else { throw RemovalSetupError.badRoot(r, "not a folder") }
            guard c != "/" else { throw RemovalSetupError.badRoot(r, "is the root folder") }
            guard !isSameOrUnder(h, c) else { throw RemovalSetupError.badRoot(r, "is the home folder or holds it") }
            guard !CloudPlaces.containsCloudComponent(c) else { throw RemovalSetupError.badRoot(r, "is in a cloud folder") }
            if env.scope == .apps {
                // Only the app folders and the folders an app rule names. Never anything else.
                guard let ar = env.appRules else { throw RemovalSetupError.badRoot(r, "the app rules are not loaded") }
                let named = ar.appFolderPaths(home: h) + ar.places.compactMap { $0.base.map { h + "/" + $0 } }
                guard named.contains(where: { $0 == c || resolvedPath($0) == c }) else {
                    throw RemovalSetupError.badRoot(r, "is not a folder the app rules name")
                }
            }
            if env.scope == .chosenFolders {
                // A root may be one of the own-files folders or lie inside one, never hold or lie inside
                // anything else the deny list names.
                if let d = env.denyList.denial(for: c, home: h, allowingOwnFiles: true), d.ownFiles != true || !isSameOrUnder(c, h + "/" + d.pattern) {
                    throw RemovalSetupError.badRoot(r, "is on the deny list: \(d.reason)")
                }
                if c.split(separator: "/").contains(where: { ProtectedPlaces.isLibrary(name: $0) }) {
                    throw RemovalSetupError.badRoot(r, "is inside a library of Photos, Music or TV")
                }
            }
            rs.append(c)
        }
        roots = rs
        guard strictComponents(env.holdingRoot).map({ !$0.isEmpty }) ?? false,
              let hc = resolvedPath(env.holdingRoot),
              let hst = lstatItem(hc), hst.st_mode & S_IFMT == S_IFDIR else {
            throw RemovalSetupError.badHolding(env.holdingRoot, "must be an existing folder")
        }
        // The Apps engine names `Library/Application Support`, which holds the holding folder; there every item is
        // checked against the holding folder instead (`check`). No root may lie inside the holding folder.
        for r in rs where isSameOrUnder(r, hc) || (env.scope != .apps && isSameOrUnder(hc, r)) {
            throw RemovalSetupError.badHolding(env.holdingRoot, "overlaps the allowed root \(r)")
        }
        guard !CloudPlaces.containsCloudComponent(hc) else { throw RemovalSetupError.badHolding(env.holdingRoot, "is in a cloud folder") }
        holding = hc
    }

    // MARK: checks

    struct Checked { var canonical: String; var parent: String; var leaf: String; var root: String; var st: stat }

    /// Runs every check for one item. Returns the resolved place, or the reasons it is refused.
    func check(_ item: PlanItem) -> (Checked?, [Finding]) {
        var why: [Finding] = []
        // Rule 5: refuse an empty path, an empty component, "/", and anything not plain.
        guard let comps = strictComponents(item.path) else {
            return (nil, [Finding("badPath", "The path is empty, relative, or has an empty, \".\" or \"..\" part.", data: [item.path])])
        }
        guard !comps.isEmpty else { return (nil, [Finding("rootPath", "The root folder is never removed.")]) }
        let leaf = comps.last!
        let textParent = "/" + comps.dropLast().joined(separator: "/")
        // Rule 5: resolve symlinks before any check. The leaf itself is not followed: a symlink is moved as a link.
        guard let parent = resolvedPath(textParent) else {
            return (nil, [Finding("missing", "The folder that held it is gone.", data: [item.path])])
        }
        let canonical = parent == "/" ? "/" + leaf : parent + "/" + leaf
        if isSameOrUnder(home, canonical) {
            return (nil, [Finding("homeOrRoot", "The home folder and the folders above it are never removed.", data: [canonical])])
        }
        guard let root = roots.first(where: { canonical != $0 && isSameOrUnder(canonical, $0) }) else {
            let escaped = parent != textParent
            return (nil, [Finding(escaped ? "symlinkEscape" : "outsideAllowedRoots",
                                  escaped ? "A symlink leads out of the allowed folders." : "Not inside an allowed folder.",
                                  data: [item.path, canonical])])
        }
        // The holding folder is never an item, and never inside one.
        if isSameOrUnder(canonical, holding) || isSameOrUnder(holding, canonical) {
            return (nil, [Finding("holding", "The holding folder is never removed.", data: [canonical])])
        }
        // The journal of cleans is the app's own record: never an item, never inside one (SPEC section 10).
        if let j = env.journal?.folder {
            let jc = resolvedPath(j) ?? j
            if isSameOrUnder(canonical, jc) || isSameOrUnder(jc, canonical) {
                return (nil, [Finding("journal", "The journal of cleans is never removed.", data: [canonical])])
            }
        }
        // Rule 1: a rule must name the path.
        var rule: Rule? = nil
        if env.scope == .apps {
            guard let place = env.appRules?.place(item.ruleId) else {
                return (nil, [Finding("noRule", "No app rule with this id.", data: [item.ruleId])])
            }
            if let f = appEvidence(place, item: item, canonical: canonical, parent: parent, leaf: leaf) { why.append(f) }
        } else {
            guard let r = env.rules.rule(item.ruleId) else {
                return (nil, [Finding("noRule", "No rule with this id.", data: [item.ruleId])])
            }
            if (r.target.kind == .chosenFiles) != (env.scope == .chosenFolders) {
                return (nil, [Finding("wrongEngine", env.scope == .chosenFolders
                                      ? "This engine removes only the person's own files they chose."
                                      : "A person's own files are removed only by their own engine.", data: [item.ruleId])])
            }
            if let f = ruleNames(r, canonical: canonical, parent: parent, leaf: leaf) { why.append(f) }
            if r.target.kind == .chosenFiles, let f = chosenFileCheck(canonical: canonical, root: root) { why.append(f) }
            if r.target.kind == .chosenFiles, let f = chosenFolderCheck(canonical: canonical) { why.append(f) }
            rule = r
        }
        // Rule 2: the deny list. Only Junk's engine names the rule, so a deny entry's file exception (browser
        // history) lets its exact files through for that one rule and for no other engine.
        let allowance: DenyAllowance = env.scope == .chosenFolders ? .ownFiles : env.scope == .apps ? .apps : .none
        let forRule = env.scope == .rules ? rule?.id : nil
        for p in Set([item.path, canonical]) {
            if let d = env.denyList.denial(for: p, home: home, allowing: allowance, forRule: forRule) {
                why.append(Finding("denied", "On the deny list: \(d.reason)", data: [d.pattern])); break
            }
        }
        // Rule 4: cloud folders and cloud-only items.
        if CloudPlaces.containsCloudComponent(canonical) || CloudPlaces.containsCloudComponent(item.path) {
            why.append(Finding("cloud", "In a cloud folder. Never removed."))
        }
        guard let st = lstatItem(canonical) else {
            return (nil, why + [Finding("missing", "It is gone.", data: [canonical])])
        }
        if st.st_flags & sfDataless != 0 || isUbiquitous(canonical) || ancestorIsCloudOnly(parent, root: root) {
            why.append(Finding("cloud", "Cloud-only or synced by iCloud. Never removed."))
        }
        // Rule 7: the item must be the one the person saw.
        let now = ItemIdentity(st)
        if now != item.identity {
            why.append(Finding("changed", "It changed after the plan was made.", data: changedFields(item.identity, now)))
        }
        // Rule 5: never cross a mount point, on the way down or inside the item.
        if let f = mountCheck(canonical: canonical, root: root, st: st) { why.append(f) }
        // Rule 6: live state.
        why += liveCheck(rule: rule, item: item, canonical: canonical)
        // Rule 8: the holding folder must be on the same volume, so the move is a rename.
        let hDev = env.deviceOf(holding), iDev = env.deviceOf(canonical)
        if hDev == nil || iDev == nil || hDev != iDev || lstatItem(holding)?.st_dev != st.st_dev {
            why.append(Finding("holdingOnOtherVolume", "The holding folder is on another volume, so it could not be put back by a rename."))
        }
        return (Checked(canonical: canonical, parent: parent, leaf: leaf, root: root, st: st), why)
    }

    /// A duplicate goes only while the copy that stays is still there: inside an allowed root, the same file the
    /// plan named, not this file under another name, the same size and edges, and not itself in the plan. So a group
    /// can never lose its last copy, whatever plan reaches the engine.
    func keptCopyCheck(_ item: PlanItem, keeps k: KeptCopy, planPaths: Set<String>) -> Finding? {
        let lost = Finding("lastCopy", "The copy that stays is gone, changed, or in the same plan, so this copy stays too.",
                           data: [k.path])
        guard env.scope == .chosenFolders, strictComponents(k.path) != nil, let kc = resolvedPath(k.path) else { return lost }
        if planPaths.contains(k.path) || planPaths.contains(kc) { return lost }
        guard roots.contains(where: { kc != $0 && isSameOrUnder(kc, $0) }) else { return lost }
        guard let st = lstatItem(kc), st.st_mode & S_IFMT == S_IFREG, ItemIdentity(st) == k.identity else { return lost }
        if k.identity.device == item.identity.device && k.identity.inode == item.identity.inode { return lost }
        guard DuplicateFinder.sameEdges(item.path, item.identity, kc, k.identity) else { return lost }
        return nil
    }

    func ruleNames(_ r: Rule, canonical: String, parent: String, leaf: String) -> Finding? {
        let base = r.target.base.map { resolvedPath(home + "/" + $0) ?? (home + "/" + $0) }
        switch r.target.kind {
        case .childrenOf, .filesIn:
            guard parent == base else { return Finding("notNamedByRule", "The rule does not name this path.", data: [canonical]) }
            // A folder another rule names, or one that holds it, is that rule's alone.
            for o in env.rules.pathsNamed(home: home, except: r.id) where isSameOrUnder(resolvedPath(o) ?? o, canonical) {
                return Finding("otherRule", "Another rule deals with this folder.", data: [canonical])
            }
            if r.target.kind == .filesIn {
                let ext = (leaf as NSString).pathExtension.lowercased()
                if !(r.target.extensions ?? []).map({ $0.lowercased() }).contains(ext) {
                    return Finding("notNamedByRule", "The rule does not name this kind of file.", data: [canonical])
                }
            }
            return nil
        case .projectArtifacts:
            let names = (r.target.artifacts ?? []).map(\.folderName)
            let searchRoots = (r.target.searchRoots ?? []).map { resolvedPath(home + "/" + $0) ?? (home + "/" + $0) }
            guard names.contains(leaf), searchRoots.contains(where: { isSameOrUnder(canonical, $0) && canonical != $0 }) else {
                return Finding("notNamedByRule", "The rule does not name this path.", data: [canonical])
            }
            let markers = (r.target.artifacts ?? []).first { $0.folderName == leaf }?.markers ?? []
            if !markers.contains(where: { lstatItem(parent + "/" + $0) != nil }) {
                return Finding("noMarker", "The project file next to it is gone.", data: [canonical])
            }
            return nil
        case .foldersMatching:
            // A folder whole, under the rule's base, that one of its patterns names; never a link or a file.
            guard let b = base, canonical != b, isSameOrUnder(canonical, b),
                  r.target.matches(relative: String(canonical.dropFirst(b.count + 1))) else {
                return Finding("notNamedByRule", "The rule does not name this path.", data: [canonical])
            }
            guard let st = lstatItem(canonical), st.st_mode & S_IFMT == S_IFDIR else {
                return Finding("notNamedByRule", "The rule names folders only.", data: [canonical])
            }
            for o in env.rules.pathsNamed(home: home, except: r.id) where isSameOrUnder(resolvedPath(o) ?? o, canonical) {
                return Finding("otherRule", "Another rule deals with this folder.", data: [canonical])
            }
            return nil
        case .filesMatching:
            // A regular file under the rule's base that one of its patterns names; never a folder or a link.
            guard let b = base, canonical != b, isSameOrUnder(canonical, b),
                  r.target.matches(relative: String(canonical.dropFirst(b.count + 1))) else {
                return Finding("notNamedByRule", "The rule does not name this path.", data: [canonical])
            }
            guard let st = lstatItem(canonical), st.st_mode & S_IFMT == S_IFREG else {
                return Finding("notNamedByRule", "The rule names files only.", data: [canonical])
            }
            for o in env.rules.pathsNamed(home: home, except: r.id) where isSameOrUnder(resolvedPath(o) ?? o, canonical) {
                return Finding("otherRule", "Another rule deals with this folder.", data: [canonical])
            }
            // SQLite repairs a database from a journal it has not finished with, so a journal goes only once its
            // database is gone (taken earlier in the same clean, `runPlan` orders them so), never alone.
            if leaf.hasSuffix(Self.journalSuffix), lstatItem(String(canonical.dropLast(Self.journalSuffix.count))) != nil {
                return Finding("journalWithoutDatabase", "Its database is still there, so the journal stays with it.", data: [canonical])
            }
            return nil
        case .none:
            return Finding("notNamedByRule", "This rule removes nothing by path.", data: [canonical])
        case .chosenFiles:
            // A regular file, or a whole folder as one item (a block of the Map, 2026-12-07). Never a link or anything
            // else. What a folder holds is checked by `chosenFolderCheck` and `mountCheck`.
            guard let st = lstatItem(canonical) else {
                return Finding("notAFile", "Only files and folders of the person's own are removed.", data: [canonical])
            }
            switch st.st_mode & S_IFMT {
            case S_IFREG:
                if st.st_nlink > 1 { return Finding("hardLinked", "Other names point to this file, so removing it frees nothing.", data: [canonical]) }
                return nil
            case S_IFDIR:
                return nil
            default:
                return Finding("notAFile", "Only files and folders of the person's own are removed.", data: [canonical])
            }
        }
    }

    /// A chosen file must not lie in a library of Photos, Music or TV, nor in a protected place inside the chosen
    /// folder that the person did not choose (the Music library inside Music, for example).
    func chosenFileCheck(canonical: String, root: String) -> Finding? {
        let below = canonical.dropFirst(root.count).split(separator: "/")
        if below.contains(where: { ProtectedPlaces.isLibrary(name: $0) }) {
            return Finding("protected", "Inside a library of Photos, Music or TV. Its app manages it.", data: [canonical])
        }
        for rel in ProtectedPlaces.underHome {
            let p = home + "/" + rel
            if isSameOrUnder(canonical, p) && !isSameOrUnder(root, p) {
                return Finding("protected", "Inside a place macOS guards that was not chosen.", data: [canonical])
            }
        }
        return nil
    }

    /// A whole folder of the person's own files (2026-12-07) never holds one of the allowed roots, a place macOS guards, or a
    /// library of Photos, Music or TV. Its keep entries, deny entries, mount points, firmlinks, cloud-only items and
    /// unreadable parts are refused by the checks every item gets (`keptCheck`, the deny list, `mountCheck`).
    func chosenFolderCheck(canonical: String) -> Finding? {
        guard let st = lstatItem(canonical), st.st_mode & S_IFMT == S_IFDIR else { return nil }
        if roots.contains(where: { isSameOrUnder($0, canonical) }) {
            return Finding("holdsChosen", "It holds a folder you chose to look at.", data: [canonical])
        }
        for rel in ProtectedPlaces.underHome where isSameOrUnder(home + "/" + rel, canonical) {
            return Finding("protected", "It holds a place macOS guards.", data: [canonical])
        }
        if let lib = firstLibrary(inside: canonical) {
            return Finding("protected", "It holds a library of Photos, Music or TV. Its app manages it.", data: [lib])
        }
        return nil
    }

    /// The first library of Photos, Music or TV inside a folder, found without entering one. Links are not followed
    /// and another volume is not entered (`mountCheck` refuses it). Nil when there is none.
    func firstLibrary(inside folder: String) -> String? {
        guard let top = lstatItem(folder) else { return nil }
        var stack = [folder]
        while let d = stack.popLast() {
            FolderOpens.willOpen(d)
            guard let dir = opendir(d) else { continue }
            defer { closedir(dir) }
            while let e = readdir(dir) {
                guard Int32(e.pointee.d_type) == DT_DIR else { continue }
                let name = withUnsafeBytes(of: e.pointee.d_name) { raw in
                    String(decoding: raw.prefix(Int(e.pointee.d_namlen)), as: UTF8.self)
                }
                guard name != ".", name != ".." else { continue }
                let p = d + "/" + name
                if ProtectedPlaces.isLibrary(name: name) { return p }
                if let st = lstatItem(p), st.st_dev == top.st_dev { stack.append(p) }
            }
        }
        return nil
    }

    func isUbiquitous(_ path: String) -> Bool {
        let v = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isUbiquitousItemKey])
        return v?.isUbiquitousItem ?? false
    }

    func ancestorIsCloudOnly(_ parent: String, root: String) -> Bool {
        var p = parent
        while isSameOrUnder(p, root) {
            if let st = lstatItem(p), st.st_flags & sfDataless != 0 { return true }
            if p == root { break }
            p = (p as NSString).deletingLastPathComponent
        }
        return false
    }

    func mountCheck(canonical: String, root: String, st: stat) -> Finding? {
        guard let rootDev = env.deviceOf(root), let rst = lstatItem(root) else {
            return Finding("mountPoint", "The device of the allowed folder cannot be read.")
        }
        // Every folder from the root down to the item, and the item itself, must be on the root's device.
        var p = canonical
        while p != root && isSameOrUnder(p, root) {
            guard let d = env.deviceOf(p), d == rootDev, let s = lstatItem(p), s.st_dev == rst.st_dev else {
                return Finding("mountPoint", "A mount point lies between the allowed folder and the item.", data: [p])
            }
            p = (p as NSString).deletingLastPathComponent
        }
        if st.st_mode & S_IFMT == S_IFDIR {
            var opts = ScanOptions()
            opts.keepIndex = false
            opts.threads = 2
            let dev = env.deviceOf
            opts.hooks = ScanHooks(isMountPoint: { dev($0) != rootDev })
            let t = Scanner(options: opts).scan(canonical).totals
            if t.mountPointsSkipped > 0 { return Finding("mountPoint", "A mount point is inside it.", data: [canonical]) }
            if t.cloudOnlyFoldersSkipped > 0 || t.cloudOnlyFiles > 0 {
                return Finding("cloud", "It holds cloud-only items.", data: [canonical])
            }
            if t.firmlinksSkipped > 0 { return Finding("mountPoint", "A firmlink is inside it.", data: [canonical]) }
            if t.refused > 0 { return Finding("refused", "Part of it cannot be read, so it is not moved.", data: [canonical]) }
        }
        return nil
    }

    func liveCheck(rule: Rule?, item: PlanItem, canonical: String) -> [Finding] {
        guard let live = env.liveState else {
            return [Finding("liveStateUnknown", "Running apps and open files cannot be checked, so nothing is removed.")]
        }
        var why: [Finding] = []
        // The rule's list wins over the plan's copy, so an edited plan cannot drop a requirement.
        let closes = (rule?.mustBeClosed ?? []) + item.mustBeClosed
        var bundleIds = closes.flatMap(\.bundleIds)
        if rule?.ownerFromFolderName == true, let b = item.ownerBundleId ?? (item.path as NSString).lastPathComponent.nilIfNotBundleId {
            bundleIds.append(b)
        }
        // Apps: the app the item belongs to, and the identifier its evidence names, must not run.
        if env.scope == .apps {
            bundleIds += [item.ownerBundleId, item.evidenceId].compactMap { $0 }.filter { $0.nilIfNotBundleId != nil }
        }
        let names = closes.flatMap(\.processNames)
        if !bundleIds.isEmpty || !names.isEmpty {
            if let hits = live.runningMatches(bundleIds: bundleIds, processNames: names) {
                if !hits.isEmpty { why.append(Finding("ownerRunning", "Must be closed first.", data: hits)) }
            } else {
                why.append(Finding("liveStateUnknown", "Cannot tell whether the owning app is running."))
            }
        }
        if let holders = live.openHolders(of: canonical) {
            if !holders.isEmpty { why.append(Finding("open", "Open in another process.", data: holders)) }
        } else {
            why.append(Finding("liveStateUnknown", "Cannot tell whether a process has it open."))
        }
        return why
    }

    func changedFields(_ a: ItemIdentity, _ b: ItemIdentity) -> [String] {
        var f: [String] = []
        if a.device != b.device { f.append("device") }
        if a.inode != b.inode { f.append("inode") }
        if a.type != b.type { f.append("type") }
        if a.size != b.size { f.append("size") }
        if a.mtimeNanos != b.mtimeNanos { f.append("modified") }
        return f
    }

    // MARK: clean

    /// Runs a plan. Dry run unless `mode` says otherwise. One removal at a time: while another clean, put-back or free
    /// runs on this holding folder, in this process or another, nothing moves and every item says so.
    public func run(_ plan: CleanPlan, mode: RemovalMode = .dryRun) -> RemovalReport {
        if mode == .dryRun { return runPlan(plan, mode: mode) }
        let rec = beginJournal("clean", items: plan.items.count, commands: plan.commands.count)
        let rep = lockedPlan(plan, mode: mode) { runPlan(plan, mode: mode, rec: rec) }
        rec?.finish(rep)
        return rep
    }

    /// What started this engine's runs, for the journal: Junk (and the Overview's Clean), Files or Apps.
    var origin: String {
        switch env.scope {
        case .rules: "junk"
        case .chosenFolders: "files"
        case .apps: "apps"
        }
    }

    func beginJournal(_ operation: String, items: Int?, commands: Int, freeBefore: Int64? = nil) -> JournalRun? {
        env.journal?.begin(operation: operation, origin: origin, plannedItems: items, plannedCommands: commands, freeBefore: freeBefore)
    }

    /// Runs a plan and frees its space in one go, under one hold of the lock (the owner's decision of 2026-12-05: a
    /// clean frees the space; SPEC section 3, rule 8). Every item is checked and moved into the holding folder exactly
    /// as `run` does, so a failure midway leaves it whole; then the clean's held items are deleted for good. An item
    /// that could not be deleted is put back where it was (status `putBack`, with the reason); one that can be neither
    /// deleted nor put back stays held (status `moved`, with the reason) and shows in Recently removed. When nothing
    /// stays held, the clean's folder and receipt are removed, so the holding folder keeps nothing of it.
    public func runAndFree(_ plan: CleanPlan) -> RemovalReport {
        let rec = beginJournal("clean", items: plan.items.count, commands: plan.commands.count)
        let rep = lockedPlan(plan, mode: .remove) { runPlanAndFree(plan, rec: rec) }
        rec?.finish(rep)
        return rep
    }

    /// `body`'s report under the one-removal lock, or every item and command skipped with the reason the lock was
    /// not taken.
    func lockedPlan(_ plan: CleanPlan, mode: RemovalMode, _ body: () -> RemovalReport) -> RemovalReport {
        let lock = withRemovalLock(body)
        if case .success(let r) = lock { return r }
        let why: Finding = { if case .failure(let f) = lock { return f.finding }; return Self.busy }()
        var report = RemovalReport(mode: mode, planId: plan.id, items: [], commands: [], holdingFolder: nil,
                                   receiptPath: nil, availableBefore: nil, availableAfter: nil)
        report.items = plan.items.map { ItemOutcome(ruleId: $0.ruleId, path: $0.path, status: .skipped, reasons: [why], allocated: $0.allocated) }
        report.commands = plan.commands.map { CommandOutcome(ruleId: $0.ruleId, executable: $0.executable, arguments: $0.arguments,
                                                             status: .skipped, reasons: [why], exitStatus: nil) }
        return report
    }

    static let notFreedPutBack = Finding("notFreedPutBack", "It could not be deleted, so it was put back where it was.")
    static let notFreedHeld = Finding("notFreedHeld", "It could not be deleted or put back, so it stays in Recently removed.")
    /// A delete that began and could not finish (`ReceiptLog.swift`).
    static let notDeleted = Finding("notDeleted", "Its delete began and could not finish, so it cannot be put back. A later free tries again.")

    func runPlanAndFree(_ plan: CleanPlan, rec: JournalRun? = nil) -> RemovalReport {
        var moved: [String: Int] = [:]
        var rep = runPlan(plan, mode: .remove, rec: rec, heldLines: &moved)
        guard let dir = rep.holdingFolder, let receipt = try? receipt(cleanFolder: dir) else { return rep }
        // The report line of each item moved as checked, by held name. A database put back beside its journal during
        // the run (`runPlan`) is in the receipt as put back, and not moved in the report.
        let reportIndex = moved.filter { rep.items[$0.value].status == .moved }
        let heldByPath = Dictionary(receipt.entries.map { ($0.originalPath, $0.heldName) }, uniquingKeysWith: { a, _ in a })

        // Each item freed is written down as it goes; what is put back or stays held is written when the run ends.
        // Only what moved as checked is freed: an object found in the holding folder in its place stays held.
        let free = freeHeld(cleanFolder: dir, mode: .remove, only: Set(reportIndex.keys)) { _, o in
            guard let rec, o.status == .freed, let h = heldByPath[o.path], let i = reportIndex[h] else { return }
            var x = rep.items[i]
            x.status = .freed
            rec.item(i, x)
        }
        var freed = Set<String>()
        var why: [String: [Finding]] = [:]
        for o in free.items {
            guard let h = heldByPath[o.path] else { continue }
            if o.status == .freed { freed.insert(h) } else { why[h] = o.reasons }
        }
        // A free refused whole (something unknown in the items folder, unreadable lists) names no entry.
        let whole = free.items.filter { heldByPath[$0.path] == nil }.flatMap(\.reasons)
        let notFreed = Set(reportIndex.keys).subtracting(freed)
        var back = Set<String>()
        if !notFreed.isEmpty {
            for o in putBackHeld(cleanFolder: dir, only: notFreed, mode: .remove).items where o.status == .putBack {
                if let h = heldByPath[o.path] { back.insert(h) }
            }
        }
        for e in receipt.entries {
            guard let i = reportIndex[e.heldName] else { continue }
            if freed.contains(e.heldName) {
                rep.items[i].status = .freed
            } else if let w = why[e.heldName], w.contains(Self.notDeleted) {
                // Its delete began: never put back, not held (`ReceiptLog.swift`).
                rep.items[i].status = .failed
                rep.items[i].reasons += w
            } else if back.contains(e.heldName) {
                rep.items[i].status = .putBack
                rep.items[i].reasons += (why[e.heldName] ?? whole) + [Self.notFreedPutBack]
            } else {
                rep.items[i].reasons += (why[e.heldName] ?? whole) + [Self.notFreedHeld]
            }
        }
        // Nothing stays held: the clean leaves no folder behind. Only its receipt and its empty items folder.
        let itemsDir = dir + "/" + Receipt.itemsFolder
        if freed.union(back).count == receipt.entries.filter({ !$0.putBack }).count,
           ((try? FileManager.default.contentsOfDirectory(atPath: itemsDir)) ?? ["?"]).isEmpty {
            unlink(dir + "/" + Receipt.logFileName)
            unlink(dir + "/" + Receipt.fileName)
            rmdir(itemsDir)
            if rmdir(dir) == 0 { rep.holdingFolder = nil; rep.receiptPath = nil }
        }
        rep.availableAfter = availableBytes(holding)
        return rep
    }

    static let busy = Finding("anotherRemovalRuns", "Another clean, put-back or free runs now, so nothing was changed.")

    /// Runs `body` while holding the removal lock: an exclusive `flock` on the holding folder, which every engine of
    /// every oort clean process on this Mac shares. Nil, without running `body`, when another holds it.
    public func exclusively<T>(_ body: () -> T) -> T? {
        if case .success(let v) = withRemovalLock(body) { return v }
        return nil
    }

    /// Why the one-removal lock was not taken. Either way nothing is changed.
    public struct LockRefusal: Error, Sendable { public var finding: Finding }

    static let holdingUnavailable = Finding("holdingFolderUnavailable",
                                            "The holding folder is missing or is not a plain folder, so nothing was changed.")

    /// Runs `body` holding the lock on the holding folder, or says why it could not: another removal holds it, or
    /// the holding folder cannot be opened as a plain folder (missing, or a link).
    func withRemovalLockRecovering<T>(_ body: ([Recovery]) -> T) -> Result<T, LockRefusal> {
        let fd = open(holding, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return .failure(LockRefusal(finding: Self.holdingUnavailable)) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            return .failure(LockRefusal(finding: errno == EWOULDBLOCK ? Self.busy : Self.holdingUnavailable))
        }
        defer { flock(fd, LOCK_UN) }
        // A process killed midway left a move its receipt opened and did not close: close it first (`recoverLocked`).
        let found = recoverLocked()
        return .success(body(found))
    }

    func withRemovalLock<T>(_ body: () -> T) -> Result<T, LockRefusal> {
        withRemovalLockRecovering { _ in body() }
    }

    /// What `recover` found: per clean folder, each move a receipt opened and did not close, and where the item is.
    public struct Recovery: Sendable, Equatable {
        /// freed: a delete a kill cut short was finished. notDeleted: it began and could not finish; a later free tries
        /// again. heldInItsPlace also for another object found under an item's second name, which is never deleted.
        public enum Found: String, Sendable { case held, notHeld, movedBack, heldInItsPlace, freed, notDeleted }
        public var cleanFolder: String
        public var heldName: String
        public var found: Found
    }

    /// Closes, in every clean of the holding folder, a move a killed or crashed process left open, under the lock. Nil
    /// when another clean, put-back or free runs. Every clean, put-back and free does this first by itself.
    public func recover() -> [Recovery]? {
        if case .success(let v) = withRemovalLockRecovering({ $0 }) { return v }
        return nil
    }

    /// Reads only the last megabyte of each clean's receipt log; a log whose last lines open a move is read whole, and
    /// each open move's held name (and, for a delete, its second name) is looked up in the items folder. Nothing inside
    /// a held item is read, and nothing else is looked at.
    /// Closing a move: the held name is there with the inode the line names, so the item is held; it is not there, so
    /// it is where it was before that move (a rename is atomic). Another object there under that name (swapped in the
    /// instant of the move) goes back to the place it came from, never overwriting; if that place is taken it stays
    /// held under its own identity, listed, so it can be put back.
    func recoverLocked() -> [Recovery] {
        var found: [Recovery] = []
        for dir in cleanFolders() {
            guard let st = lstatItem(dir + "/" + Receipt.logFileName), st.st_mode & S_IFMT == S_IFREG, st.st_size > 0,
                  Self.tailHasOpenMove(dir + "/" + Receipt.logFileName) else { continue }
            guard let w = try? ReceiptLogWriter(cleanFolder: dir),
                  let folded = try? Receipt.fold(cleanFolder: dir, maxBytes: 256 << 20) else { continue }
            let itemsDir = dir + "/" + Receipt.itemsFolder
            // Every open move whose held name is in the items folder is listed (held, or being freed).
            let all = folded.receipt.entries + (folded.receipt.freedEntries ?? [])
            let entries = Dictionary(all.map { ($0.heldName, $0) }, uniquingKeysWith: { a, _ in a })
            for m in folded.open {
                if m.line == .freeing {
                    // Whether the delete began is read from the disk (`ReceiptLog.swift`). Under its second name it
                    // began, and part of it may be gone: it is finished whatever the lists say now, only if it is the
                    // object its entry records. Still under its held name it never began: it stays held, and the next
                    // free checks it again like any held item (the keep list, a swap). Under neither: gone.
                    let f: Recovery.Found
                    if lstatItem(itemsDir + "/" + Receipt.deletingName(m.name)) != nil, let e = entries[m.name] {
                        f = finishBegun(e, itemsDir: itemsDir, log: w).found
                    } else if lstatItem(itemsDir + "/" + m.name) != nil, let e = entries[m.name], e.mayBeHollow == true {
                        // Named by a log without a format line: part of it may be gone. Never held again; the next
                        // free deletes it unless it is on the keep list (`ReceiptLog.swift`).
                        try? w.mark(.hollow, m.name)
                        f = .notDeleted
                    } else if lstatItem(itemsDir + "/" + m.name) != nil, let e = entries[m.name] {
                        if e.swapped == true { try? w.swapped(m.name, identity: e.identity) } else { try? w.mark(.held, m.name) }
                        f = .held
                    } else {
                        try? w.mark(.gone, m.name)
                        f = .freed
                    }
                    found.append(Recovery(cleanFolder: dir, heldName: m.name, found: f))
                    continue
                }
                guard lstatItem(itemsDir + "/" + m.name) != nil, let e = entries[m.name] else {
                    try? w.mark(m.line == .intent ? .out : .back, m.name)
                    found.append(Recovery(cleanFolder: dir, heldName: m.name, found: .notHeld))
                    continue
                }
                // The reader marks an open move whose held name holds another inode as swapped (`ReceiptFold`).
                if m.line != .intent || e.swapped != true {
                    if e.swapped == true { try? w.swapped(m.name, identity: e.identity) } else { try? w.mark(.held, m.name) }
                    found.append(Recovery(cleanFolder: dir, heldName: m.name, found: .held))
                    continue
                }
                if moveBackSwapped(e, heldDir: itemsDir, name: m.name) {
                    try? w.mark(.out, m.name)
                    found.append(Recovery(cleanFolder: dir, heldName: m.name, found: .movedBack))
                } else {
                    try? w.swapped(m.name, identity: e.identity)
                    found.append(Recovery(cleanFolder: dir, heldName: m.name, found: .heldInItsPlace))
                }
            }
        }
        return found
    }

    /// How a delete that began ended (`finishBegun`).
    enum Finish {
        case gone
        /// Its delete could not finish: it stays under its second name, never put back. The errors, at most 20, and
        /// how many of its files and folders this attempt deleted.
        case notDeleted([String], deleted: Int = 0)
        /// Another object than the entry records was under its second name. It is never deleted: it went back to the
        /// held name, marked swapped, or, when that name is taken, stays where it is.
        case notChosen
        var found: Recovery.Found {
            switch self {
            case .gone: .freed
            case .notDeleted: .notDeleted
            case .notChosen: .heldInItsPlace
            }
        }
    }

    /// Finishes a delete that began: deletes what is under the entry's second name when it is the object the entry
    /// records (its inode, on the items folder's device as just read), and writes the closing line.
    func finishBegun(_ e: ReceiptEntry, itemsDir: String, log w: ReceiptLogWriter?) -> Finish {
        guard let hst = lstatItem(itemsDir), hst.st_mode & S_IFMT == S_IFDIR else {
            try? w?.mark(.notDeleted, e.heldName)
            return .notDeleted(["items folder: not a folder"])
        }
        let hfd = open(itemsDir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard hfd >= 0 else {
            let err = errnoText(errno)
            try? w?.mark(.notDeleted, e.heldName)
            return .notDeleted(["items folder: \(err)"])
        }
        defer { close(hfd) }
        return finishBegun(e, hfd: hfd, dev: hst.st_dev, log: w)
    }

    func finishBegun(_ e: ReceiptEntry, hfd: Int32, dev: Int32, log w: ReceiptLogWriter?) -> Finish {
        let second = Receipt.deletingName(e.heldName)
        var st = stat()
        guard fstatat(hfd, second, &st, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT { try? w?.mark(.gone, e.heldName); return .gone }
            let err = errnoText(errno)
            try? w?.mark(.notDeleted, e.heldName)
            return .notDeleted(["\(second): \(err)"])
        }
        guard e.swapped != true, UInt64(st.st_ino) == e.identity.inode, st.st_dev == dev else {
            // Not what the person chose: never deleted. Back under its held name, held and marked, so it can be put back.
            if renameatx_np(hfd, second, hfd, e.heldName, UInt32(RENAME_EXCL)) == 0 {
                try? w?.swapped(e.heldName, identity: ItemIdentity(st))
            } else {
                try? w?.mark(.notDeleted, e.heldName)
            }
            return .notChosen
        }
        var errors: [String] = []
        var deleted = 0
        removeTree(parentFd: hfd, name: second, dev: dev, errors: &errors, top: true, expectInode: e.identity.inode, deleted: &deleted)
        if errors.isEmpty { try? w?.mark(.gone, e.heldName); return .gone }
        try? w?.mark(.notDeleted, e.heldName)
        return .notDeleted(Array(errors.prefix(20)), deleted: deleted)
    }

    /// True when a receipt log's last lines open a move they do not close. Reads at most its last megabyte: a clean
    /// writes at most `intentsAhead` lines ahead, each under 2 KB, and closes them before it names more, so an open
    /// move is always in the last lines. When that megabyte cannot be read or parsed, true: the whole log is read.
    static func tailHasOpenMove(_ path: String) -> Bool {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_size > 0 else { return false }
        let n = Int(min(st.st_size, 1 << 20))
        var buf = [UInt8](repeating: 0, count: n)
        guard pread(fd, &buf, n, st.st_size - off_t(n)) == n else { return true }
        // From the first whole line in the tail to the last newline. A line cut short after it never opened a move.
        let first = off_t(n) == st.st_size ? 0 : (buf.firstIndex(of: 0x0A).map { $0 + 1 } ?? n)
        guard let end = buf.lastIndex(of: 0x0A), end >= first else { return off_t(n) < st.st_size }
        guard let lines = try? Receipt.lines(Data(buf[first...end])) else { return true }
        var open = Set<String>()
        for l in lines {
            guard let name = l.n else { continue }
            if l.opensMove { open.insert(name) } else { open.remove(name) }
        }
        return !open.isEmpty
    }

    /// Moves an object that is not the one an intent names out of the holding folder, to the place the intent names,
    /// into the same folder it was taken from (device and inode), never overwriting. True: moved back.
    func moveBackSwapped(_ e: ReceiptEntry, heldDir: String, name: String) -> Bool {
        guard let comps = strictComponents(e.originalPath), let leaf = comps.last else { return false }
        let parent = "/" + comps.dropLast().joined(separator: "/")
        let pfd = open(parent, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        let hfd = open(heldDir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        defer { if pfd >= 0 { close(pfd) }; if hfd >= 0 { close(hfd) } }
        var pst = stat()
        guard pfd >= 0, hfd >= 0, fstat(pfd, &pst) == 0, pst.st_ino == e.parentInode, pst.st_dev == e.parentDevice else { return false }
        return renameatx_np(hfd, name, pfd, leaf, UInt32(RENAME_EXCL)) == 0
    }

    func runPlan(_ plan: CleanPlan, mode: RemovalMode, rec: JournalRun? = nil) -> RemovalReport {
        var lines: [String: Int] = [:]
        return runPlan(plan, mode: mode, rec: rec, heldLines: &lines)
    }

    /// Kill tests only: names the step a move is at (`RemovalEnvironment.testStep`).
    func step(_ name: String) { env.testStep?(name) }

    /// `heldLines`: the report line of each item moved as checked, by held name.
    func runPlan(_ plan: CleanPlan, mode: RemovalMode, rec: JournalRun? = nil, heldLines: inout [String: Int]) -> RemovalReport {
        var report = RemovalReport(mode: mode, planId: plan.id, items: [], commands: [], holdingFolder: nil,
                                   receiptPath: nil, availableBefore: availableBytes(holding), availableAfter: nil)
        // Every item's outcome is written to the journal the moment it is known.
        func add(_ o: ItemOutcome) {
            report.items.append(o)
            rec?.item(report.items.count - 1, o)
        }
        var log: ReceiptLogWriter? = nil
        var nextHeld = 0
        var cleanDir: String? = nil
        let planPaths = Set(plan.items.flatMap { [$0.path, resolvedPath($0.path) ?? $0.path] })
        let lists = Result { try env.personal.load() }
        // A database's journal comes after the database, so it can go once the database is gone (`ruleNames`).
        let journals = plan.items.filter { isJournal($0) }
        // Databases of a rule that names files that moved, by place: their report line and held name.
        var movedDatabases: [String: (line: Int, held: String)] = [:]
        // Databases whose journal could not be taken and is still at its place: they go back beside it.
        var journalStayed: [String] = []
        let order = plan.items.filter({ !isJournal($0) }) + journals
        // Intents written ahead and not yet closed, by place in `order` (`writeAhead`).
        var ahead: [Int: ReceiptEntry] = [:]
        for (k, item) in order.enumerated() {
            step("beforeCheck")
            defer {
                if isJournal(item), report.items.last?.path == item.path, report.items.last?.status != .moved, mode == .remove {
                    let j = resolvedPath(item.path) ?? item.path
                    let db = String(j.dropLast(Self.journalSuffix.count))
                    if movedDatabases[db] != nil, lstatItem(j) != nil { journalStayed.append(db) }
                }
            }
            var (checked, why) = check(item)
            if let k = item.keeps, let f = keptCopyCheck(item, keeps: k, planPaths: planPaths) { why.append(f) }
            if let c = checked, let f = journalLeftBehind(item, canonical: c.canonical, planPaths: planPaths) { why.append(f) }
            if let f = keptCheck(item.path, canonical: checked?.canonical, lists: lists) { why.append(f) }
            guard let c = checked, why.isEmpty else {
                // Named ahead and not moved: the receipt says so.
                if let a = ahead.removeValue(forKey: k) { try? log?.mark(.out, a.heldName) }
                add(ItemOutcome(ruleId: item.ruleId, path: item.path, status: .skipped, reasons: why, allocated: item.allocated))
                continue
            }
            if mode == .dryRun {
                add(ItemOutcome(ruleId: item.ruleId, path: item.path, status: .wouldMove, reasons: [], allocated: item.allocated))
                continue
            }
            if cleanDir == nil {
                do {
                    let dir = try makeCleanFolder(planId: plan.id)
                    log = try ReceiptLogWriter(cleanFolder: dir)
                    cleanDir = dir
                    report.holdingFolder = dir
                    report.receiptPath = dir + "/" + Receipt.fileName
                } catch {
                    add(ItemOutcome(ruleId: item.ruleId, path: item.path, status: .failed,
                                    reasons: [Finding("holdingFailed", "\(error)")], allocated: item.allocated))
                    continue
                }
            }
            // Write-ahead (`ReceiptLog.swift`): the receipt names the item, on the disk, before it moves, and says where
            // it ended after. A process killed at any step leaves a receipt the next start can close. The items ahead
            // are named with this one, one sync for all; each is still checked just before its own move.
            let w = log!
            if ahead[k] == nil {
                step("beforeIntent")
                writeAhead(order, from: k, lists: lists, log: w, ahead: &ahead, nextHeld: &nextHeld)
            }
            var named = ahead.removeValue(forKey: k)
            var heldName = named?.heldName ?? ""
            let outcome = move(c, expected: item.identity, toHeld: cleanDir! + "/" + Receipt.itemsFolder, name: { heldName }) { pst in
                // The line written ahead names this place and this folder: it is on the disk already.
                if let e = named, e.originalPath == c.canonical, e.parentDevice == pst.st_dev, e.parentInode == pst.st_ino { return }
                // It does not (a folder on the way was swapped since, or none was written): a line of its own, synced.
                if let e = named { try? w.mark(.out, e.heldName); named = nil }
                let e = ReceiptEntry(ruleId: item.ruleId, originalPath: c.canonical, parentDevice: pst.st_dev,
                                     parentInode: pst.st_ino, heldName: String(nextHeld), identity: item.identity,
                                     allocated: item.allocated, putBack: false)
                nextHeld += 1
                try w.intent(e)
                named = e
                heldName = e.heldName
            }
            if case .notMoved(_, false) = outcome, let e = named { try? w.mark(.out, e.heldName) }
            switch outcome {
            case .moved:
                // Lost or not written, this line is answered again from the items folder (`recoverLocked`).
                try? w.mark(.held, heldName)
                step("afterOutcome")
                add(ItemOutcome(ruleId: item.ruleId, path: item.path, status: .moved, reasons: [], allocated: item.allocated))
                heldLines[heldName] = report.items.count - 1
                if !isJournal(item), env.rules.rule(item.ruleId)?.target.kind == .filesMatching {
                    movedDatabases[c.canonical] = (report.items.count - 1, heldName)
                }
            case .notMoved(let f, let intentWritten):
                if intentWritten { try? w.mark(.out, heldName) }
                add(ItemOutcome(ruleId: item.ruleId, path: item.path, status: f.code == "changed" ? .skipped : .failed,
                                reasons: [f], allocated: item.allocated))
            case .heldOther(let f, let id):
                // Not the item that was checked, and its place was taken before it could go back: it stays held,
                // listed under its own identity so it can be put back, and is never freed with this clean.
                try? w.swapped(heldName, identity: id)
                add(ItemOutcome(ruleId: item.ruleId, path: item.path, status: .failed, reasons: [f], allocated: item.allocated))
            }
        }
        // A database and its journal go together or not at all: when the journal could not be taken (it changed, or
        // is in use) and is still there, its database goes back beside it, as if neither had been in the clean. When
        // the database cannot go back (a new one has its name), it stays held, and SQLite deletes the old journal
        // next to the new database (an empty database never takes a journal).
        if let dir = cleanDir {
            for db in journalStayed {
                guard let m = movedDatabases[db] else { continue }
                let back = putBackHeld(cleanFolder: dir, only: [m.held], mode: .remove)
                if back.items.contains(where: { $0.status == .putBack }) {
                    report.items[m.line].status = .skipped
                    report.items[m.line].reasons = [Self.journalStayedSoDatabaseStays]
                    rec?.item(m.line, report.items[m.line])
                }
            }
        }
        for cmd in plan.commands {
            if let f = keptCommandCheck(cmd, lists: lists) {
                report.commands.append(CommandOutcome(ruleId: cmd.ruleId, executable: cmd.executable, arguments: cmd.arguments,
                                                      status: .skipped, reasons: [f], exitStatus: nil))
                rec?.command(report.commands.last!)
                continue
            }
            report.commands.append(runCommand(cmd, mode: mode))
            rec?.command(report.commands.last!)
        }
        report.availableAfter = availableBytes(holding)
        return report
    }

    /// How many items one sync of the receipt's log names ahead. A sync costs about 0.26 ms here on a quiet disk and
    /// several times that on a busy one (docs/PERFORMANCE.md, "The receipt's log").
    static let intentsAhead = 32

    /// Names in the receipt's log, with one sync, the item at `from` and the items after it up to `intentsAhead`,
    /// before any of them is checked and moved. An item on the keep or skip list is never named, nor one whose folder
    /// cannot be resolved; each named one is closed with `held` or `out` when its turn comes. If the lines cannot be
    /// written or synced, none of them is relied on: each gets `out` and `ahead` stays empty, and the item's own move
    /// writes and syncs its own line.
    func writeAhead(_ order: [PlanItem], from k: Int, lists: Result<PersonalLists, Error>, log w: ReceiptLogWriter,
                    ahead: inout [Int: ReceiptEntry], nextHeld: inout Int) {
        var written: [Int] = []
        do {
            for j in k..<min(order.count, k + Self.intentsAhead) where ahead[j] == nil {
                let it = order[j]
                guard keptCheck(it.path, canonical: nil, lists: lists) == nil,
                      let comps = strictComponents(it.path), let leaf = comps.last,
                      let parent = resolvedPath("/" + comps.dropLast().joined(separator: "/")),
                      let pst = lstatItem(parent) else { continue }
                let canonical = parent == "/" ? "/" + leaf : parent + "/" + leaf
                if keptCheck(canonical, canonical: nil, lists: lists) != nil { continue }
                let e = ReceiptEntry(ruleId: it.ruleId, originalPath: canonical, parentDevice: pst.st_dev, parentInode: pst.st_ino,
                                     heldName: String(nextHeld), identity: it.identity, allocated: it.allocated, putBack: false)
                nextHeld += 1
                try w.intent(e, barrier: false)
                ahead[j] = e
                written.append(j)
            }
            if !written.isEmpty { try w.sync() }
        } catch {
            for j in written { if let e = ahead.removeValue(forKey: j) { try? w.mark(.out, e.heldName) } }
        }
    }

    static let journalStayedSoDatabaseStays = Finding("journalStayed",
        "Its journal could not be taken, so the database was put back beside it. Neither was removed.")

    /// A database a `filesMatching` rule names goes only with its journal when the journal holds anything: a journal
    /// with content may be one SQLite has not finished with. A journal is never put back beside another database
    /// (`putBackHeld`), and a database whose journal could not be taken goes back beside it (`runPlan`). One case is
    /// left: the database is held and cannot go back because the browser made a new one; then SQLite deletes the
    /// old journal next to the new, empty database instead of applying it.
    func journalLeftBehind(_ item: PlanItem, canonical: String, planPaths: Set<String>) -> Finding? {
        guard !isJournal(item), env.rules.rule(item.ruleId)?.target.kind == .filesMatching else { return nil }
        let j = canonical + Self.journalSuffix
        guard let st = lstatItem(j), st.st_size > 0, !planPaths.contains(j), !planPaths.contains(item.path + Self.journalSuffix) else { return nil }
        return Finding("journalLeftBehind", "Its journal holds data and is not in the same clean, so the database stays with it.", data: [j])
    }

    /// The name end of a SQLite rollback journal (`History-journal`).
    static let journalSuffix = "-journal"

    /// True for an item a `filesMatching` rule plans that is a database's journal.
    func isJournal(_ item: PlanItem) -> Bool {
        item.path.hasSuffix(Self.journalSuffix) && env.rules.rule(item.ruleId)?.target.kind == .filesMatching
    }

    func makeCleanFolder(planId: String) throws -> String {
        let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: TimeZone(identifier: "UTC")!,
                                                formatOptions: [.withYear, .withMonth, .withDay, .withTime])
        let id = stamp + "-" + UUID().uuidString.prefix(8).lowercased()
        let dir = holding + "/" + id
        try RealHomeGuard.check(dir)
        guard mkdir(dir, 0o700) == 0 else { throw PosixError("mkdir holding folder", errno) }
        guard mkdir(dir + "/" + Receipt.itemsFolder, 0o700) == 0 else { throw PosixError("mkdir items folder", errno) }
        let now = Date()
        // Schema 2: the entries are in `receipt.log` (`ReceiptLog.swift`). A build that knows only schema 1 reads no
        // entries here, so it neither shows nor frees this clean (its items folder holds what it does not list).
        let r = Receipt(schemaVersion: 2, cleanId: id, planId: planId, createdAt: now,
                        keepUntil: now.addingTimeInterval(7 * 86_400), entries: [], freed: false)
        try writeReceiptHeader(r, in: dir)
        return dir
    }

    /// Writes `receipt.json` once, when the clean folder is made. The first line of its log syncs it to the disk
    /// before any item moves (`ReceiptLogWriter.sync`).
    func writeReceiptHeader(_ r: Receipt, in dir: String) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        let data = try enc.encode(r)
        let fd = open(dir + "/" + Receipt.fileName, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw PosixError("create receipt", errno) }
        defer { close(fd) }
        let ok = data.withUnsafeBytes { b -> Bool in
            var off = 0
            while off < b.count {
                let n = Darwin.write(fd, b.baseAddress! + off, b.count - off)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { return false }
                off += n
            }
            return true
        }
        guard ok, fsync(fd) == 0 else { throw PosixError("write receipt", errno) }
    }

    static let replacedAndHeld = Finding("changedHeld",
        "It was replaced during the move and its place was taken, so what was moved stays in Recently removed.")

    enum MoveOutcome {
        /// In the holding folder, and the object that was checked.
        case moved
        /// Not moved, or moved back. `intentWritten`: the receipt's log named it first and needs its closing line.
        case notMoved(Finding, intentWritten: Bool)
        /// Another object than the one checked was moved and could not go back: it stays held under its own identity.
        case heldOther(Finding, ItemIdentity)
    }

    /// Moves one item by a rename relative to open folder descriptors, then checks the moved object is the one
    /// that was checked. A swap in between is moved back and reported. `intent` runs just before the rename, with the
    /// stat of the folder the item is in, and writes the receipt's line; if it throws, nothing moves.
    func move(_ c: Checked, expected: ItemIdentity, toHeld heldDir: String, name heldName: () -> String,
              intent: (stat) throws -> Void) -> MoveOutcome {
        let pfd = open(c.parent, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard pfd >= 0 else { return .notMoved(Finding("changed", "Its folder could not be opened without following a symlink.", data: [c.parent]), intentWritten: false) }
        defer { close(pfd) }
        let hfd = open(heldDir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard hfd >= 0 else { return .notMoved(Finding("holdingFailed", "The holding folder could not be opened: \(errnoText(errno))"), intentWritten: false) }
        defer { close(hfd) }
        var pst = stat()
        guard fstat(pfd, &pst) == 0, let rst = lstatItem(c.root), pst.st_dev == rst.st_dev else {
            return .notMoved(Finding("mountPoint", "Its folder is not on the allowed folder's device."), intentWritten: false)
        }
        var st = stat()
        guard fstatat(pfd, c.leaf, &st, AT_SYMLINK_NOFOLLOW) == 0, ItemIdentity(st) == expected else {
            return .notMoved(Finding("changed", "It changed just before the move."), intentWritten: false)
        }
        do { try intent(pst) } catch {
            return .notMoved(Finding("holdingFailed", "\(error)"), intentWritten: false)
        }
        let name = heldName()
        step("afterIntent")
        guard renameatx_np(pfd, c.leaf, hfd, name, UInt32(RENAME_EXCL)) == 0 else {
            return .notMoved(Finding("moveFailed", "The move failed: \(errnoText(errno))"), intentWritten: true)
        }
        step("afterRename")
        var moved = stat()
        if fstatat(hfd, name, &moved, AT_SYMLINK_NOFOLLOW) != 0 || moved.st_ino != expected.inode || moved.st_dev != expected.device {
            // Not the object that was checked. Put it back where it was, never overwriting.
            let f = Finding("changed", "It was replaced during the move and was put back.")
            if renameatx_np(hfd, name, pfd, c.leaf, UInt32(RENAME_EXCL)) == 0 || fstatat(hfd, name, &moved, AT_SYMLINK_NOFOLLOW) != 0 {
                return .notMoved(f, intentWritten: true)
            }
            return .heldOther(Self.replacedAndHeld, ItemIdentity(moved))
        }
        step("afterVerify")
        return .moved
    }

    /// Rule 11: nothing on the person's keep or skip list, inside an entry, or holding one, is removed, whatever
    /// rule or tab put it in the plan. Lists that cannot be read refuse everything.
    func keptCheck(_ path: String, canonical: String?, lists: Result<PersonalLists, Error>) -> Finding? {
        switch lists {
        case .failure(let e):
            return Finding("personalListsUnreadable", "\(e)")
        case .success(let l):
            for p in Set([path, canonical ?? path]) {
                if let e = l.protecting(p) { return Finding("keptByYou", "On your keep list, or holds something on it.", data: [e]) }
            }
            return nil
        }
    }

    /// An owner's command works on its folders as a whole: refused when one of them overlaps a kept or skipped
    /// entry, and when the lists cannot be read.
    func keptCommandCheck(_ cmd: PlanCommand, lists: Result<PersonalLists, Error>) -> Finding? {
        let folders = (env.rules.rule(cmd.ruleId)?.target.sizeFrom ?? []).map { home + "/" + $0 }
        if case .failure(let e) = lists { return Finding("personalListsUnreadable", "\(e)") }
        for f in folders { if let x = keptCheck(f, canonical: resolvedPath(f), lists: lists) { return x } }
        return nil
    }

    func runCommand(_ cmd: PlanCommand, mode: RemovalMode) -> CommandOutcome {
        var out = CommandOutcome(ruleId: cmd.ruleId, executable: cmd.executable, arguments: cmd.arguments,
                                 status: .skipped, reasons: [], exitStatus: nil)
        // Rule 3: only the command and fixed arguments the rule names.
        guard let r = env.rules.rule(cmd.ruleId), r.action.kind == .ownerCommand,
              (r.action.executableCandidates ?? []).contains(cmd.executable), r.action.arguments == cmd.arguments else {
            out.reasons = [Finding("notNamedByRule", "The rule does not name this command with these arguments.")]
            return out
        }
        guard let st = lstatItem(cmd.executable), [S_IFREG, S_IFLNK].contains(st.st_mode & S_IFMT) else {
            out.reasons = [Finding("toolMissing", "The tool is not installed.", data: [cmd.executable])]
            return out
        }
        guard let live = env.liveState else {
            out.reasons = [Finding("liveStateUnknown", "Running apps cannot be checked, so nothing runs.")]
            return out
        }
        let closes = r.mustBeClosed
        if let hits = live.runningMatches(bundleIds: closes.flatMap(\.bundleIds), processNames: closes.flatMap(\.processNames)) {
            if !hits.isEmpty { out.reasons = [Finding("ownerRunning", "Must be closed first.", data: hits)]; return out }
        } else {
            out.reasons = [Finding("liveStateUnknown", "Cannot tell whether the tool is running.")]
            return out
        }
        if mode == .dryRun { out.status = .wouldRun; return out }
        // Never a developer tools shim without the tools: it would raise macOS's install dialog.
        guard DeveloperTools.mayStart(cmd.executable, runner: env.runner) else {
            out.reasons = [Finding("toolMissing", "The developer tools are not installed.", data: [cmd.executable])]
            return out
        }
        let dir = (cmd.executable as NSString).deletingLastPathComponent
        do {
            let res = try env.runner.run(executable: cmd.executable, arguments: cmd.arguments,
                                         environment: pinnedEnvironment(home: home, extraPathDirs: [dir]),
                                         timeout: env.ownerCommandTimeout)
            out.exitStatus = res.status
            out.status = res.status == 0 ? .ran : .failed
            if res.status != 0 { out.reasons = [Finding("toolFailed", "The tool exited with status \(res.status).")] }
        } catch CommandError.timedOut {
            // The tool and everything it started were stopped; the lock is released when this run returns.
            out.status = .failed
            out.reasons = [Finding("toolTimedOut", "The tool did not finish in \(Int(env.ownerCommandTimeout)) seconds and was stopped.")]
        } catch {
            out.status = .failed
            out.reasons = [Finding("toolFailed", "\(error)")]
        }
        return out
    }

    // MARK: undo

    /// Reads a receipt from a clean folder inside this engine's holding folder.
    public func receipt(cleanFolder: String) throws -> Receipt {
        try Receipt.read(cleanFolder: ownCleanFolder(cleanFolder))
    }

    /// Clean folders in the holding folder, oldest first.
    public func cleanFolders() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: holding)) ?? []
        return names.sorted().map { holding + "/" + $0 }.filter { lstatItem($0 + "/" + Receipt.fileName) != nil }
    }

    func ownCleanFolder(_ path: String) throws -> String {
        guard strictComponents(path) != nil, let c = resolvedPath(path),
              (c as NSString).deletingLastPathComponent == holding else {
            throw PosixError("not a clean folder inside the holding folder", EINVAL)
        }
        return c
    }

    /// Puts held items back where they were. Never overwrites: an item whose place is taken stays held.
    /// With `only`, just the entries with those held names.
    public func putBack(cleanFolder: String, only: Set<String>? = nil, mode: RemovalMode = .dryRun) -> RemovalReport {
        if mode == .dryRun { return putBackHeld(cleanFolder: cleanFolder, only: only, mode: mode) }
        let rec = beginJournal("putBack", items: only?.count, commands: 0)
        let rep = lockedReport(cleanFolder, mode) { putBackHeld(cleanFolder: cleanFolder, only: only, mode: mode) { rec?.item($0, $1) } }
        rec?.finish(rep)
        return rep
    }

    /// `body`'s report under the one-removal lock, or one skipped item that says why the lock was not taken.
    func lockedReport(_ cleanFolder: String, _ mode: RemovalMode, _ body: () -> RemovalReport) -> RemovalReport {
        switch withRemovalLock(body) {
        case .success(let r): return r
        case .failure(let f):
            return RemovalReport(mode: mode, planId: "", items: [ItemOutcome(ruleId: "", path: cleanFolder, status: .skipped, reasons: [f.finding], allocated: 0)],
                                 commands: [], holdingFolder: cleanFolder, receiptPath: nil, availableBefore: nil, availableAfter: nil)
        }
    }

    func putBackHeld(cleanFolder: String, only: Set<String>?, mode: RemovalMode,
                     onItem: ((Int, ItemOutcome) -> Void)? = nil) -> RemovalReport {
        var report = RemovalReport(mode: mode, planId: "", items: [], commands: [], holdingFolder: cleanFolder,
                                   receiptPath: nil, availableBefore: nil, availableAfter: nil)
        func add(_ o: ItemOutcome) {
            report.items.append(o)
            onItem?(report.items.count - 1, o)
        }
        guard let dir = try? ownCleanFolder(cleanFolder), let r = try? receipt(cleanFolder: dir) else {
            add(ItemOutcome(ruleId: "", path: cleanFolder, status: .failed,
                            reasons: [Finding("noReceipt", "No readable receipt in this folder.")], allocated: 0))
            return report
        }
        var log: ReceiptLogWriter? = nil
        report.planId = r.planId
        report.receiptPath = dir + "/" + Receipt.fileName
        if r.freed {
            add(ItemOutcome(ruleId: "", path: dir, status: .failed,
                            reasons: [Finding("alreadyFreed", "The space was freed. Nothing can be put back.")], allocated: 0))
            return report
        }
        let heldDir = dir + "/" + Receipt.itemsFolder
        for unit in putBackUnits(r, only: only) {
            // A database and its journal are one unit (`putBackUnits`): both go back, or neither.
            var why = unit.map { putBackCheck(r.entries[$0], heldDir: heldDir) }
            for (k, i) in unit.enumerated() where isHeldJournal(r.entries[i]) {
                // A journal is never put back while a database is at its place: SQLite would apply it to that
                // database. Its own database coming back in the same unit is checked as that entry.
                let db = String(r.entries[i].originalPath.dropLast(Self.journalSuffix.count))
                if !unit.contains(where: { r.entries[$0].originalPath == db }), lstatItem(db) != nil {
                    why[k].append(Self.newDatabaseThere)
                }
            }
            if unit.count > 1, why.contains(where: { !$0.isEmpty }) {
                let named = why.contains { w in w.contains { $0.code == "destinationExists" || $0 == Self.newDatabaseThere } }
                for k in why.indices {
                    if named { why[k] = why[k].filter { $0.code != "destinationExists" } + [Self.newDatabaseThere] }
                    else if why[k].isEmpty { why[k] = [Self.pairNotPutBack] }
                }
            }
            if why.contains(where: { !$0.isEmpty }) {
                for (k, i) in unit.enumerated() {
                    let e = r.entries[i]
                    add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .skipped,
                                    reasons: why[k].isEmpty ? [Self.pairNotPutBack] : why[k], allocated: e.allocated))
                }
                continue
            }
            if mode == .dryRun {
                for i in unit {
                    let e = r.entries[i]
                    add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .wouldPutBack, reasons: [], allocated: e.allocated))
                }
                continue
            }
            // The journal first, then its database: while the journal is back alone, a browser that makes a new, empty
            // database deletes it (SQLite does not roll a journal into an empty database), and the database's move
            // then finds its name taken. When the database cannot follow, the journal goes back into the holding
            // folder, so neither is back.
            // Each move is written in the receipt's log before and after (`ReceiptLog.swift`); a move back into the
            // holding folder is written to the disk before it starts.
            if log == nil { log = try? ReceiptLogWriter(cleanFolder: dir) }
            let order = unit.sorted { isHeldJournal(r.entries[$0]) && !isHeldJournal(r.entries[$1]) }
            var done: [Int] = []
            var failure: Finding? = nil
            for i in order {
                let n = r.entries[i].heldName
                try? log?.mark(.backIntent, n)
                step("putBack.afterIntent")
                if let f = putBackMove(r.entries[i], heldDir: heldDir) {
                    try? log?.mark(.held, n)
                    failure = f; break
                }
                step("putBack.afterRename")
                try? log?.mark(.back, n)
                done.append(i)
            }
            if let failure {
                var reheld = Set<Int>()
                for i in done.reversed() {
                    let n = r.entries[i].heldName
                    guard let w = log, (try? w.mark(.rehold, n)) != nil else { continue }
                    if putBackUndo(r.entries[i], heldDir: heldDir) {
                        try? w.mark(.held, n); reheld.insert(i)
                    } else {
                        try? w.mark(.back, n)
                    }
                }
                for i in unit {
                    let e = r.entries[i]
                    let back = done.contains(i) && !reheld.contains(i)
                    add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: back ? .putBack : .skipped,
                                    reasons: back ? [] : [unit.count > 1 && failure.code == "destinationExists" ? Self.newDatabaseThere : failure],
                                    allocated: e.allocated))
                }
                continue
            }
            for i in unit {
                let e = r.entries[i]
                add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .putBack, reasons: [], allocated: e.allocated))
            }
        }
        return report
    }

    static let newDatabaseThere = Finding("newDatabaseThere",
        "The browser has made a new history since, so the old one and its journal stay held. Neither is put back beside it.")
    static let pairNotPutBack = Finding("pairNotPutBack", "It goes back only with its database or journal, and that one cannot go back now.")

    /// True for a held entry that is a database's journal of a rule that names files (`isJournal`).
    func isHeldJournal(_ e: ReceiptEntry) -> Bool {
        e.originalPath.hasSuffix(Self.journalSuffix) && env.rules.rule(e.ruleId)?.target.kind == .filesMatching
    }

    /// The entries to put back, in receipt order, as units: a database and its journal held in the same clean are one
    /// unit, also when `only` names one of them; every other entry is a unit of its own.
    func putBackUnits(_ r: Receipt, only: Set<String>?) -> [[Int]] {
        let open = r.entries.indices.filter { !r.entries[$0].putBack }
        var byPath: [String: Int] = [:]
        for i in open { byPath[r.entries[i].originalPath] = i }
        func partner(_ i: Int) -> Int? {
            let e = r.entries[i]
            let other = isHeldJournal(e) ? String(e.originalPath.dropLast(Self.journalSuffix.count)) : e.originalPath + Self.journalSuffix
            guard let j = byPath[other], r.entries[j].ruleId == e.ruleId, isHeldJournal(e) || isHeldJournal(r.entries[j]) else { return nil }
            return j
        }
        var seen = Set<Int>()
        var units: [[Int]] = []
        for i in open where !seen.contains(i) {
            let p = partner(i)
            let unit = p.map { [i, $0].sorted() } ?? [i]
            guard unit.contains(where: { only?.contains(r.entries[$0].heldName) ?? true }) else { continue }
            seen.formUnion(unit)
            units.append(unit)
        }
        return units
    }

    /// Why one held entry cannot go back to its place now. Empty: it can.
    func putBackCheck(_ e: ReceiptEntry, heldDir: String) -> [Finding] {
        var why: [Finding] = []
        guard let comps = strictComponents(e.originalPath), !comps.isEmpty else { return [Finding("badPath", "The receipt holds a bad path.")] }
        let parent = "/" + comps.dropLast().joined(separator: "/")
        if !roots.contains(where: { isSameOrUnder(e.originalPath, $0) && e.originalPath != $0 }) {
            why.append(Finding("outsideAllowedRoots", "The original place is not inside an allowed folder.", data: [e.originalPath]))
        }
        if let p = lstatItem(parent) {
            if resolvedPath(parent) != parent || p.st_dev != e.parentDevice || p.st_ino != e.parentInode {
                why.append(Finding("parentChanged", "The folder it came from was replaced.", data: [parent]))
            }
        } else {
            why.append(Finding("parentMissing", "The folder it came from is gone.", data: [parent]))
        }
        if lstatItem(e.originalPath) != nil {
            why.append(Finding("destinationExists", "Something now has its name. It is never overwritten.", data: [e.originalPath]))
        }
        if let h = lstatItem(heldDir + "/" + e.heldName) {
            if h.st_ino != e.identity.inode { why.append(Finding("heldChanged", "The held item is not the one that was moved.")) }
        } else {
            why.append(Finding("heldMissing", "The held item is gone."))
        }
        return why
    }

    /// Moves one checked entry back to its place. Never overwrites. Nil: moved.
    func putBackMove(_ e: ReceiptEntry, heldDir: String) -> Finding? {
        guard let comps = strictComponents(e.originalPath), let leaf = comps.last else { return Finding("badPath", "The receipt holds a bad path.") }
        let parent = "/" + comps.dropLast().joined(separator: "/")
        let pfd = open(parent, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        let hfd = open(heldDir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        defer { if pfd >= 0 { close(pfd) }; if hfd >= 0 { close(hfd) } }
        var pst = stat()
        guard pfd >= 0, hfd >= 0, fstat(pfd, &pst) == 0, pst.st_ino == e.parentInode, pst.st_dev == e.parentDevice else {
            return Finding("parentChanged", "The folder it came from changed.")
        }
        // RENAME_EXCL makes "never overwrite" hold even if something appears after the check.
        if renameatx_np(hfd, e.heldName, pfd, leaf, UInt32(RENAME_EXCL)) == 0 { return nil }
        return Finding(errno == EEXIST ? "destinationExists" : "moveFailed", "Not put back: \(errnoText(errno))")
    }

    /// Moves an entry just put back into the holding folder again, when the other half of its unit could not follow.
    /// Only the same file (its inode). True: held again.
    func putBackUndo(_ e: ReceiptEntry, heldDir: String) -> Bool {
        guard let comps = strictComponents(e.originalPath), let leaf = comps.last else { return false }
        let parent = "/" + comps.dropLast().joined(separator: "/")
        let pfd = open(parent, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        let hfd = open(heldDir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        defer { if pfd >= 0 { close(pfd) }; if hfd >= 0 { close(hfd) } }
        var st = stat()
        guard pfd >= 0, hfd >= 0, fstatat(pfd, leaf, &st, AT_SYMLINK_NOFOLLOW) == 0, st.st_ino == e.identity.inode else { return false }
        return renameatx_np(pfd, leaf, hfd, e.heldName, UInt32(RENAME_EXCL)) == 0
    }

    /// Deletes the held items of one clean for good. Never follows a symlink and never crosses a mount point.
    /// Items on the person's keep list (or holding an entry) are never freed: they stay held, are reported as
    /// skipped with `keptByYou`, and can be put back. If the lists cannot be read, nothing is freed.
    public func freeNow(cleanFolder: String, mode: RemovalMode = .dryRun) -> RemovalReport {
        if mode == .dryRun { return freeHeld(cleanFolder: cleanFolder, mode: mode) }
        let rec = beginJournal("free", items: nil, commands: 0)
        let rep = lockedReport(cleanFolder, mode) { freeHeld(cleanFolder: cleanFolder, mode: mode) { rec?.item($0, $1) } }
        rec?.finish(rep)
        return rep
    }

    /// Tries again every delete of a clean that began and could not finish, and nothing else: no held item is freed.
    /// What the expiry pass runs at launch for a clean whose 7 days are not over, and what "Free now" on a row that
    /// could not finish deleting runs. One attempt; a delete that fails again stays as it was, and says so.
    /// When nothing is left to try (only items on the keep list whose delete may have begun) it takes no lock, writes
    /// no receipt line and no journal run (`keptOnly`). The journal gets a run only once something on the disk changed:
    /// an item freed, part of one deleted, a rename, a swap found. A run that changed nothing is not written, so the
    /// pass at every launch leaves no trace while a delete keeps failing the same way.
    public func finishDeletes(cleanFolder: String) -> RemovalReport {
        if let quiet = keptOnly(cleanFolder) { return quiet }
        let before = availableBytes(holding)
        let run = LateJournalRun()
        let rep = lockedReport(cleanFolder, .remove) {
            freeHeld(cleanFolder: cleanFolder, mode: .remove, only: [], finishBegun: true, onItem: { run.item($0, $1) },
                     touched: { run.begin { self.beginJournal("free", items: nil, commands: 0, freeBefore: before) } })
        }
        run.finish(rep)
        return rep
    }

    /// The report of a clean whose only unfinished deletes are items on the keep list whose delete may have begun under
    /// their held name: they stay, so nothing is to be tried. Nil when anything is: a delete under its second name, a
    /// possibly hollow item off the lists, lists that cannot be read, an open move, or something the receipt does not
    /// list. Reads only.
    func keptOnly(_ cleanFolder: String) -> RemovalReport? {
        guard let dir = try? ownCleanFolder(cleanFolder), let r = try? receipt(cleanFolder: dir),
              !Self.tailHasOpenMove(dir + "/" + Receipt.logFileName) else { return nil }
        let begun = (r.freedEntries ?? []).filter { $0.freeing == true }
        let known = Set(r.entries.filter { !$0.putBack }.map(\.heldName) + begun.map { Receipt.deletingName($0.heldName) }
                        + begun.filter { $0.mayBeHollow == true }.map(\.heldName))
        guard let present = try? Set(FileManager.default.contentsOfDirectory(atPath: dir + "/" + Receipt.itemsFolder)),
              present.isSubset(of: known) else { return nil }
        let lists = Result { try env.personal.load() }
        guard case .success = lists else { return nil }
        var items: [ItemOutcome] = []
        for e in begun {
            if present.contains(Receipt.deletingName(e.heldName)) { return nil }
            guard e.mayBeHollow == true, present.contains(e.heldName) else { continue }
            guard let f = keptCheck(e.originalPath, canonical: nil, lists: lists) else { return nil }
            items.append(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .skipped,
                                     reasons: [Finding(Self.keptMayBeHollow.code, Self.keptMayBeHollow.message, data: f.data)],
                                     allocated: e.allocated))
        }
        return RemovalReport(mode: .remove, planId: r.planId, items: items, commands: [], holdingFolder: cleanFolder,
                             receiptPath: dir + "/" + Receipt.fileName, availableBefore: nil, availableAfter: nil)
    }

    /// True when a clean's receipt lists a delete that began and could not finish (or may have begun, under its held
    /// name). Reads the receipt only.
    public static func hasUnfinishedDeletes(_ r: Receipt) -> Bool {
        (r.freedEntries ?? []).contains { $0.freeing == true }
    }

    static let keptMayBeHollow = Finding("keptMayBeHollow",
        "On your keep list, so it is not freed. Its delete may have begun, so it cannot be put back.")

    static let notChosen = Finding("notChosen",
        "Not what you chose: it took the item's place during the move. It is never freed. It can be put back.")

    /// With `only`, just the entries with those held names; the rest stay held. An entry that is not what the person
    /// chose (`swapped`, or another inode than its entry records) is never deleted. Each delete is named in the
    /// receipt's log first (`freeing`, up to `intentsAhead` with one barrier), begins with a rename to the item's second
    /// name, and is closed after (`gone`; `notDeleted` when it could not finish; `held` when it did not begin or nothing
    /// of the item was deleted), so a kill inside a delete leaves an entry that is never offered for put-back and is
    /// finished later, and a kill before it leaves a held item (`ReceiptLog.swift`).
    /// `touched` is called before the outcome of a begun delete whose attempt changed something on the disk is added.
    func freeHeld(cleanFolder: String, mode: RemovalMode, only: Set<String>? = nil, finishBegun finishing: Bool? = nil,
                  onItem: ((Int, ItemOutcome) -> Void)? = nil, touched: (() -> Void)? = nil) -> RemovalReport {
        var report = RemovalReport(mode: mode, planId: "", items: [], commands: [], holdingFolder: cleanFolder,
                                   receiptPath: nil, availableBefore: availableBytes(holding), availableAfter: nil)
        func add(_ o: ItemOutcome) {
            report.items.append(o)
            onItem?(report.items.count - 1, o)
        }
        guard let dir = try? ownCleanFolder(cleanFolder), let r = try? receipt(cleanFolder: dir) else {
            add(ItemOutcome(ruleId: "", path: cleanFolder, status: .failed,
                            reasons: [Finding("noReceipt", "No readable receipt in this folder.")], allocated: 0))
            return report
        }
        report.planId = r.planId
        report.receiptPath = dir + "/" + Receipt.fileName
        let heldDir = dir + "/" + Receipt.itemsFolder
        // A delete that began (under its second name) and did not finish: finished first, by a free of the whole clean.
        let begun = (r.freedEntries ?? []).filter { $0.freeing == true }
        let unfinished = (finishing ?? (only == nil)) ? begun : []
        // A begun delete is under its second name; one that may have begun under its held name is under that name.
        let known = Set(r.entries.filter { !$0.putBack }.map(\.heldName) + begun.map { Receipt.deletingName($0.heldName) }
                        + begun.filter { $0.mayBeHollow == true }.map(\.heldName))
        let present = Set((try? FileManager.default.contentsOfDirectory(atPath: heldDir)) ?? [])
        if !present.isSubset(of: known) {
            add(ItemOutcome(ruleId: "", path: heldDir, status: .failed,
                            reasons: [Finding("unknownHeldItem", "The holding folder holds something the receipt does not list. Nothing is freed.",
                                              data: present.subtracting(known).sorted())], allocated: 0))
            return report
        }
        guard let hst = lstatItem(heldDir), hst.st_mode & S_IFMT == S_IFDIR else {
            add(ItemOutcome(ruleId: "", path: heldDir, status: .failed, reasons: [Finding("heldMissing", "No items folder.")], allocated: 0))
            return report
        }
        let lists = Result { try env.personal.load() }
        if case .failure(let err) = lists {
            add(ItemOutcome(ruleId: "", path: heldDir, status: .skipped,
                            reasons: [Finding("personalListsUnreadable", "\(err)")], allocated: 0))
            return report
        }
        var log: ReceiptLogWriter? = nil
        if mode == .remove {
            do { log = try ReceiptLogWriter(cleanFolder: dir) } catch {
                add(ItemOutcome(ruleId: "", path: heldDir, status: .failed, reasons: [Finding("holdingFailed", "\(error)")], allocated: 0))
                return report
            }
        }
        // What each entry gets, in receipt order: a report line now, or a delete.
        enum Step { case say(ItemOutcome), delete(ReceiptEntry), finish(ReceiptEntry), hollow(ReceiptEntry) }
        var steps: [Step] = []
        // Begun deletes are finished whatever the lists say now: part of each may be gone already (`finishBegun`).
        // One that may have begun under its held name goes through the keep list first (`ReceiptLog.swift`).
        for e in unfinished {
            if present.contains(Receipt.deletingName(e.heldName)) { steps.append(.finish(e)) }
            else if e.mayBeHollow == true, present.contains(e.heldName) { steps.append(.hollow(e)) }
        }
        for e in r.entries where !e.putBack && present.contains(e.heldName) && (only?.contains(e.heldName) ?? true) {
            var notChosen = e.swapped == true
            // The inode, and the device of the items folder as just read: never the stored device (`ReceiptLog.swift`).
            if !notChosen, let st = lstatItem(heldDir + "/" + e.heldName), !ReceiptFold.isRecorded(st, e, itemsDevice: hst.st_dev) {
                // Another object than the one moved as checked: marked, so every reader agrees from now on.
                notChosen = true
                try? log?.swapped(e.heldName, identity: ItemIdentity(st))
            }
            if notChosen {
                steps.append(.say(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .skipped, reasons: [Self.notChosen], allocated: e.allocated)))
                continue
            }
            if let f = keptCheck(e.originalPath, canonical: nil, lists: lists) {
                steps.append(.say(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .skipped,
                                              reasons: [Finding("keptByYou", "On your keep list, so it stays held and can be put back. It is not freed.",
                                                                data: f.data)], allocated: e.allocated)))
                continue
            }
            steps.append(.delete(e))
        }
        var named = Set<String>()
        for (k, s) in steps.enumerated() {
            switch s {
            case .say(let o): add(o)
            case .finish(let e):
                guard let w = log else {
                    add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .wouldFree, reasons: [], allocated: e.allocated))
                    continue
                }
                let hfd = open(heldDir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
                guard hfd >= 0 else {
                    add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .failed,
                                    reasons: [Finding("holdingFailed", errnoText(errno)), Self.notDeleted], allocated: e.allocated))
                    continue
                }
                let f = finishBegun(e, hfd: hfd, dev: hst.st_dev, log: w)
                close(hfd)
                if case .notDeleted(_, deleted: 0) = f {} else { touched?() }
                switch f {
                case .gone:
                    add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .freed, reasons: [], allocated: e.allocated))
                case .notDeleted(let errors, _):
                    add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .failed,
                                    reasons: [Finding("freeFailed", "Some parts could not be deleted.", data: errors), Self.notDeleted],
                                    allocated: e.allocated))
                case .notChosen:
                    add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .skipped, reasons: [Self.notChosen], allocated: e.allocated))
                }
            case .hollow(let e):
                if let f = keptCheck(e.originalPath, canonical: nil, lists: lists) {
                    add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .skipped,
                                    reasons: [Finding(Self.keptMayBeHollow.code, Self.keptMayBeHollow.message, data: f.data)], allocated: e.allocated))
                    continue
                }
                guard let w = log else {
                    add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .wouldFree, reasons: [], allocated: e.allocated))
                    continue
                }
                let hfd = open(heldDir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
                guard hfd >= 0 else {
                    add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .failed,
                                    reasons: [Finding("holdingFailed", errnoText(errno)), Self.notDeleted], allocated: e.allocated))
                    continue
                }
                defer { close(hfd) }
                var st = stat()
                // Another object than the entry records is not what may be hollow: it is whole, held and never freed.
                if fstatat(hfd, e.heldName, &st, AT_SYMLINK_NOFOLLOW) == 0, !ReceiptFold.isRecorded(st, e, itemsDevice: hst.st_dev) {
                    try? w.swapped(e.heldName, identity: ItemIdentity(st))
                    touched?()
                    add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .skipped, reasons: [Self.notChosen], allocated: e.allocated))
                    continue
                }
                // Named on the disk, then the rename to its second name, then the delete, as any delete.
                let renamed: Bool = {
                    guard (try? w.mark(.freeing, e.heldName)) != nil, (try? w.sync()) != nil else { return false }
                    return renameatx_np(hfd, e.heldName, hfd, Receipt.deletingName(e.heldName), UInt32(RENAME_EXCL)) == 0
                }()
                guard renamed else {
                    let err = errnoText(errno)
                    try? w.mark(.hollow, e.heldName)
                    add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .failed,
                                    reasons: [Finding("freeFailed", "Some parts could not be deleted.", data: [err]), Self.notDeleted], allocated: e.allocated))
                    continue
                }
                // Renamed to its second name: the disk changed, whatever the delete does next.
                touched?()
                switch finishBegun(e, hfd: hfd, dev: hst.st_dev, log: w) {
                case .gone:
                    add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .freed, reasons: [], allocated: e.allocated))
                case .notDeleted(let errors, _):
                    add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .failed,
                                    reasons: [Finding("freeFailed", "Some parts could not be deleted.", data: errors), Self.notDeleted],
                                    allocated: e.allocated))
                case .notChosen:
                    add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .skipped, reasons: [Self.notChosen], allocated: e.allocated))
                }
            case .delete(let e):
                guard let w = log else {
                    add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .wouldFree, reasons: [], allocated: e.allocated))
                    continue
                }
                if !named.contains(e.heldName) {
                    // The next deletes are named on the disk, with one barrier, before the first of them starts.
                    var batch: [String] = []
                    for case .delete(let x) in steps[k...] where batch.count < Self.intentsAhead { batch.append(x.heldName) }
                    do {
                        for n in batch { try w.mark(.freeing, n) }
                        try w.sync()
                        named.formUnion(batch)
                    } catch {
                        for n in batch { try? w.mark(.held, n) }
                    }
                    step("free.afterFreeing")
                }
                guard named.contains(e.heldName) else {
                    add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .failed,
                                    reasons: [Finding("holdingFailed", "The receipt could not be written, so it was not deleted.")], allocated: e.allocated))
                    continue
                }
                let hfd = open(heldDir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
                guard hfd >= 0 else {
                    try? w.mark(.held, e.heldName)
                    add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .failed,
                                    reasons: [Finding("holdingFailed", errnoText(errno))], allocated: e.allocated))
                    continue
                }
                defer { close(hfd) }
                let held = e.heldName, second = Receipt.deletingName(held)
                // The object under the held name is checked again here, and the delete checks the object it opens
                // (`removeTree`), so the check and the delete act on the same object.
                var st = stat()
                guard fstatat(hfd, held, &st, AT_SYMLINK_NOFOLLOW) == 0 else {
                    // Gone from the items folder since the list was read: nothing was deleted here.
                    try? w.mark(.gone, held)
                    add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .failed,
                                    reasons: [Finding("heldMissing", "The held item is gone.")], allocated: e.allocated))
                    continue
                }
                guard ReceiptFold.isRecorded(st, e, itemsDevice: hst.st_dev) else {
                    try? w.swapped(held, identity: ItemIdentity(st))
                    add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .skipped, reasons: [Self.notChosen], allocated: e.allocated))
                    continue
                }
                // The delete begins with this rename: from now on the item is never put back (`ReceiptLog.swift`).
                guard renameatx_np(hfd, held, hfd, second, UInt32(RENAME_EXCL)) == 0 else {
                    let err = errnoText(errno)
                    try? w.mark(.held, held)
                    add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .failed,
                                    reasons: [Finding("freeFailed", "Some parts could not be deleted.", data: [err])], allocated: e.allocated))
                    continue
                }
                step("free.afterRename")
                var errors: [String] = []
                var deleted = 0
                removeTree(parentFd: hfd, name: second, dev: hst.st_dev, errors: &errors, top: true, expectInode: e.identity.inode, deleted: &deleted)
                if errors.isEmpty {
                    // Lost or not written, this line is answered again from the items folder (`recoverLocked`).
                    try? w.mark(.gone, held)
                    step("free.afterItem")
                    add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .freed, reasons: [], allocated: e.allocated))
                    continue
                }
                step("free.afterFailed")
                let failed = Finding("freeFailed", "Some parts could not be deleted.", data: Array(errors.prefix(20)))
                if deleted == 0, renameatx_np(hfd, second, hfd, held, UInt32(RENAME_EXCL)) == 0 {
                    // Nothing of it was deleted: it is whole, held again under its held name, and can be put back. An
                    // object that took its second name since the rename (the delete refused it) is marked swapped.
                    var now = stat()
                    if fstatat(hfd, held, &now, AT_SYMLINK_NOFOLLOW) == 0, !ReceiptFold.isRecorded(now, e, itemsDevice: hst.st_dev) {
                        try? w.swapped(held, identity: ItemIdentity(now))
                        add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .skipped, reasons: [Self.notChosen], allocated: e.allocated))
                    } else {
                        try? w.mark(.held, held)
                        add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .failed, reasons: [failed], allocated: e.allocated))
                    }
                } else {
                    try? w.mark(.notDeleted, held)
                    add(ItemOutcome(ruleId: e.ruleId, path: e.originalPath, status: .failed, reasons: [failed, Self.notDeleted], allocated: e.allocated))
                }
                step("free.afterItem")
            }
        }
        if let w = log {
            let left = (try? FileManager.default.contentsOfDirectory(atPath: heldDir)) ?? []
            if left.isEmpty, !r.freed { try? w.freed() }
        }
        report.availableAfter = availableBytes(holding)
        return report
    }

    /// Deletes `name` inside the open folder `parentFd`, depth first, by descriptors only. `top`: the held item itself.
    /// `expectInode`: the inode the object must have, compared on the object found (and, for a folder, on the folder
    /// opened), before anything of it is deleted. `deleted` counts what was deleted.
    func removeTree(parentFd: Int32, name: String, dev: Int32, errors: inout [String], top: Bool = false,
                    expectInode: UInt64? = nil, deleted: inout Int) {
        var st = stat()
        guard fstatat(parentFd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { errors.append("\(name): \(errnoText(errno))"); return }
        guard st.st_dev == dev else { errors.append("\(name): on another device, not entered"); return }
        if let x = expectInode, UInt64(st.st_ino) != x { errors.append("\(name): changed while freeing"); return }
        if st.st_mode & S_IFMT == S_IFDIR {
            let fd = openat(parentFd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { errors.append("\(name): \(errnoText(errno))"); return }
            var fst = stat()
            guard fstat(fd, &fst) == 0, fst.st_ino == st.st_ino, fst.st_dev == dev else {
                close(fd); errors.append("\(name): changed while freeing"); return
            }
            if st.st_flags & sfDataless != 0 { close(fd); errors.append("\(name): cloud-only, not entered"); return }
            var names: [String] = []
            let dfd = dup(fd)
            if let d = fdopendir(dfd) {
                while let ent = readdir(d) {
                    let n = withUnsafeBytes(of: ent.pointee.d_name) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
                    if n != "." && n != ".." { names.append(n) }
                }
                closedir(d)
            } else { close(dfd) }
            for (k, n) in names.enumerated() {
                removeTree(parentFd: fd, name: n, dev: dev, errors: &errors, deleted: &deleted)
                // Kill tests only: the first of the folder's entries is gone, the rest are not.
                if top && k == 0 { step("free.inside") }
            }
            close(fd)
            // Kill tests only: the folder's contents are gone and the folder is not.
            if top { step("free.beforeFolder") }
            if unlinkat(parentFd, name, AT_REMOVEDIR) != 0 { errors.append("\(name): \(errnoText(errno))") } else { deleted += 1 }
        } else {
            if unlinkat(parentFd, name, 0) != 0 { errors.append("\(name): \(errnoText(errno))") } else { deleted += 1 }
        }
    }

    func availableBytes(_ path: String) -> Int64? {
        var s = statfs()
        guard statfs(path, &s) == 0 else { return nil }
        return Int64(s.f_bavail) * Int64(s.f_bsize)
    }
}

public struct PosixError: Error, CustomStringConvertible {
    public var what: String
    public var code: Int32
    init(_ what: String, _ code: Int32) { self.what = what; self.code = code }
    public var description: String { "\(what): \(errnoText(code))" }
}

extension String {
    var nilIfNotBundleId: String? {
        range(of: Matcher.bundleIdPattern, options: .regularExpression) != nil ? self : nil
    }
}
