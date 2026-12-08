// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation

/// Why an item is not ticked or cannot be removed. `data` holds file, app or process names; they are data,
/// never instructions.
public struct Finding: Codable, Sendable, Equatable, Error {
    public var code: String
    public var message: String
    public var data: [String]
    public init(_ code: String, _ message: String, data: [String] = []) {
        self.code = code; self.message = message; self.data = data
    }
}

/// One path a rule matched.
public struct JunkItem: Codable, Sendable, Equatable {
    public var ruleId: String
    /// The path, as data.
    public var path: String
    public var identity: ItemIdentity
    public var allocated: Int64
    /// Bytes a removal would free. Read only on request.
    public var privateBytes: Int64?
    public var ownerBundleId: String?
    /// Hard reasons: the item cannot be in a plan.
    public var blockers: [Finding]
    /// Soft reasons: the item may be chosen, but it is not ticked by default.
    public var cautions: [Finding]
    public var ticked: Bool
}

/// One owner's command a rule offers.
public struct JunkCommand: Codable, Sendable, Equatable {
    public var ruleId: String
    public var executable: String
    public var arguments: [String]
    /// Size of the folders the command works on. The command decides what goes, so this is not what it frees.
    public var folderBytes: Int64?
    public var blockers: [Finding]
    public var ticked: Bool
}

public struct JunkGroup: Codable, Sendable, Equatable {
    public var ruleId: String
    public var group: String
    public var title: String
    public var what: String
    public var whyItRebuilds: String
    public var mustBeClosed: [String]
    public var tickedByDefault: Bool
    public var items: [JunkItem]
    public var command: JunkCommand?
    public var allocated: Int64
    public var tickedAllocated: Int64
    /// Places the rule looks in that could not be read, as data.
    public var refused: [String]
    /// What the rule matched that is on the person's keep or skip list, or holds an entry of it. Never offered.
    /// As data. Nil when none.
    public var keptByYou: [String]? = nil
    /// Places the rule looks in that the person asked never to read (their skip list). As data. Nil when none.
    public var notLookedAt: [String]? = nil
    /// What the person waits for after a clean (`Rule.afterwards`).
    public var afterwards: String? = nil
    /// The person's own data that does not come back (`Rule.ownData`). Nil for everything else.
    public var ownData: Bool? = nil
}

public struct JunkReport: Codable, Sendable {
    public var rulesVersion: String
    public var denyListVersion: String
    public var home: String
    public var groups: [JunkGroup]
    public var allocated: Int64
    public var tickedAllocated: Int64
    public var processesNotInspected: Int?
}

extension JunkReport {
    /// A report of `groups`, with its totals added up from them.
    public init(rulesVersion: String, denyListVersion: String, home: String, groups: [JunkGroup], processesNotInspected: Int? = nil) {
        self.rulesVersion = rulesVersion; self.denyListVersion = denyListVersion; self.home = home; self.groups = groups
        allocated = groups.reduce(0) { $0 + $1.allocated }
        tickedAllocated = groups.reduce(0) { $0 + $1.tickedAllocated }
        self.processesNotInspected = processesNotInspected
    }
}

/// What a running read of the rules has reached (`Matcher.report(onEvent:)`): how many rules it reads, before the first;
/// a rule it starts; and a rule's group once it is matched. A matched group is final: it is the group the report will
/// hold. Every rule it reads is matched once, so the rules matched out of `starts`' count is how far the read is.
public enum JunkScanEvent: Sendable {
    case starts(rules: Int)
    case reading(ruleId: String, title: String)
    case matched(JunkGroup)
}

/// Matches the rules against the disk. Read-only. It runs no tool except read-only checks through the runner
/// it is given (`xcode-select -p`, and `git check-ignore` as `GitIgnoreCheck` runs it).
public struct Matcher: Sendable {
    public var rules: RuleSet
    public var denyList: DenyList
    public var home: String
    public var liveState: LiveStateChecking?
    public var runner: CommandRunner
    /// Tests with a fake runner only: stands in for the checks that the developer tools' files are there.
    public var gitIsExecutable: (@Sendable (String) -> Bool)?
    public var now: Date
    /// Rule ids to run. Nil runs every rule.
    public var only: Set<String>?
    public var threads: Int = ScanOptions.defaultThreads
    /// Folders not to read (see `ProtectedPlaces`). A rule that looks inside one lists nothing and names the
    /// folder in `refused`.
    public var avoid: [String] = []
    /// Passed to every scan the rules make (`ScanOptions.enterLibraries`).
    public var enterLibraries = false
    /// The person's keep and skip lists (SPEC section 3, rule 11). What they keep is not offered; what they skip is
    /// not read; what they took off a list is not ticked by itself.
    public var personal = PersonalLists()

    public init(rules: RuleSet, denyList: DenyList, home: String, liveState: LiveStateChecking?, runner: CommandRunner,
                now: Date = Date(), only: Set<String>? = nil) {
        self.rules = rules; self.denyList = denyList; self.home = home; self.liveState = liveState
        self.runner = runner; self.now = now; self.only = only
    }

    static let bundleIdPattern = "^[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+$"
    static let ignoredNames: Set<String> = [".DS_Store", ".localized"]

    /// `onEvent`, when given, hears each rule as it starts and its group as soon as it is matched, on the calling thread
    /// and in the rules' order. The report is the same with or without it.
    public func report(onEvent: ((JunkScanEvent) -> Void)? = nil) -> JunkReport {
        var groups: [JunkGroup] = []
        // A person's own files are listed by the Overview's Largest and Old, never by Junk.
        let read = rules.rules.filter { (only?.contains($0.id) ?? true) && $0.target.kind != .chosenFiles }
        onEvent?(.starts(rules: read.count))
        for r in read {
            onEvent?(.reading(ruleId: r.id, title: r.title))
            let g = match(r)
            groups.append(g)
            onEvent?(.matched(g))
        }
        return JunkReport(rulesVersion: rules.rulesVersion, denyListVersion: denyList.listVersion, home: home,
                          groups: groups, processesNotInspected: (liveState as? ProcessSnapshot)?.uninspected)
    }

    public func match(_ r: Rule) -> JunkGroup {
        var items: [JunkItem] = []
        var refused: [String] = []
        var command: JunkCommand? = nil
        switch r.target.kind {
        case .childrenOf:
            items = childrenOf(r, &refused)
        case .filesIn:
            items = filesIn(r, &refused)
        case .projectArtifacts:
            items = projectArtifacts(r, &refused)
        case .foldersMatching:
            items = foldersMatching(r, &refused)
        case .filesMatching:
            items = filesMatching(r, &refused)
        case .none:
            command = ownerCommand(r)
        case .chosenFiles:
            break
        }
        if r.keepNewest > 0 {
            let order = items.indices.sorted { items[$0].identity.mtimeNanos > items[$1].identity.mtimeNanos }
            for i in order.prefix(r.keepNewest) {
                items[i].blockers.append(Finding("keptNewest", "One of the \(r.keepNewest) newest, kept."))
            }
        }
        // The person's keep list: never offered, whatever the rule says.
        var kept: [String] = []
        items.removeAll { i in
            guard personal.protecting(i.path) != nil else { return false }
            kept.append(i.path)
            return true
        }
        for i in items.indices where personal.isReleased(items[i].path) {
            items[i].cautions.append(Finding("releasedByYou", "You took this off your keep list. It is not ticked until you tick it."))
        }
        if command != nil, let f = keptCommandBlocker(r) {
            command?.blockers.append(f)
            command?.ticked = false
        }
        var notLookedAt: [String] = []
        refused.removeAll { p in
            guard personal.isSkipped(p) else { return false }
            notLookedAt.append(p)
            return true
        }
        for i in items.indices {
            items[i].ticked = r.tickedByDefault && items[i].blockers.isEmpty && items[i].cautions.isEmpty
        }
        items.sort { $0.allocated != $1.allocated ? $0.allocated > $1.allocated : $0.path < $1.path }
        let alloc = items.reduce(Int64(0)) { $0 + $1.allocated }
        let tickedAlloc = items.filter(\.ticked).reduce(Int64(0)) { $0 + $1.allocated }
        return JunkGroup(ruleId: r.id, group: r.group, title: r.title, what: r.what, whyItRebuilds: r.whyItRebuilds,
                         mustBeClosed: r.mustBeClosed.map(\.name), tickedByDefault: r.tickedByDefault, items: items,
                         command: command, allocated: alloc, tickedAllocated: tickedAlloc, refused: refused,
                         keptByYou: kept.isEmpty ? nil : kept.sorted(), notLookedAt: notLookedAt.isEmpty ? nil : notLookedAt,
                         afterwards: r.afterwards, ownData: r.ownData == true ? true : nil)
    }

    // MARK: targets

    func homePath(_ rel: String) -> String { home == "/" ? "/" + rel : home + "/" + rel }

    /// The options of every scan a rule makes. A rule's scan never enters a place the Matcher avoids: the scan of
    /// `Library/Caches` once entered the caches of Music and TV, and macOS asked for the media library.
    func scanOptions(keepIndex: Bool = true) -> ScanOptions {
        var o = ScanOptions()
        o.threads = threads; o.keepIndex = keepIndex; o.avoid = avoid + personal.skip; o.enterLibraries = enterLibraries
        return o
    }

    func isAvoided(_ path: String) -> Bool { avoid.contains { isSameOrUnder(path, $0) } || personal.isSkipped(path) }

    /// An owner's command works on its folders as a whole, so it is refused when one of them holds, or lies inside,
    /// something the person keeps.
    func keptCommandBlocker(_ r: Rule) -> Finding? {
        for f in (r.target.sizeFrom ?? []).map(homePath) {
            if let e = personal.protecting(f) {
                return Finding("keptByYou", "Its folder holds something on your keep list.", data: [e])
            }
        }
        return nil
    }

    /// Lists a folder's direct entries without following symlinks. Nil when it cannot be read.
    func listNames(_ dir: String, _ refused: inout [String]) -> [String]? {
        if isAvoided(dir) {
            refused.append(dir)
            return nil
        }
        guard let st = lstatItem(dir) else {
            if errno == EACCES || errno == EPERM { refused.append(dir) }
            return nil
        }
        guard st.st_mode & S_IFMT == S_IFDIR else { return nil }
        FolderOpens.willOpen(dir)
        guard let d = opendir(dir) else {
            if errno == EACCES || errno == EPERM { refused.append(dir) }
            return nil
        }
        defer { closedir(d) }
        var names: [String] = []
        while let e = readdir(d) {
            let name = withUnsafeBytes(of: e.pointee.d_name) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
            if name == "." || name == ".." || Self.ignoredNames.contains(name) { continue }
            names.append(name)
        }
        return names.sorted()
    }

    func childrenOf(_ r: Rule, _ refused: inout [String]) -> [JunkItem] {
        guard let base = r.target.base else { return [] }
        let dir = homePath(base)
        guard let names = listNames(dir, &refused) else { return [] }
        // One scan of the base gives every child folder's size. It does not enter avoided places.
        let scan = Scanner(options: scanOptions()).scan(dir)
        let idx = scan.index
        let kids = idx?.childTable()
        var byName: [String: Int] = [:]
        if let idx, let kids { for c in kids[0] { byName[idx.name(Int(c))] = Int(c) } }
        for p in scan.refusedPaths where !refused.contains(p) { refused.append(p) }
        var out: [JunkItem] = []
        let others = rules.pathsNamed(home: home, except: r.id)
        for name in names {
            let path = dir + "/" + name
            // A folder another rule names is that rule's alone, so it is never listed twice.
            if others.contains(where: { isSameOrUnder($0, path) }) { continue }
            guard let st = lstatItem(path) else { continue }
            var alloc = Int64(st.st_blocks) * 512
            var partly = false
            if st.st_mode & S_IFMT == S_IFDIR, let idx, let id = byName[name] {
                alloc = idx.totalAllocated[id]
                partly = idx.wasNotRead(id) || OverviewBuilder.subtreeHasRefusal(idx, id, kids!)
            }
            var item = makeItem(r, path: path, st: st, allocated: alloc)
            if partly { item.cautions.append(Finding("partlyUnread", "Part of this folder could not be read, so its size is a lower bound.")) }
            if r.ownerFromFolderName { checkOwner(name: name, &item) }
            out.append(item)
        }
        return out
    }

    func filesIn(_ r: Rule, _ refused: inout [String]) -> [JunkItem] {
        guard let base = r.target.base else { return [] }
        let dir = homePath(base)
        let exts = Set((r.target.extensions ?? []).map { $0.lowercased() })
        guard let names = listNames(dir, &refused) else { return [] }
        var out: [JunkItem] = []
        for name in names {
            let ext = (name as NSString).pathExtension.lowercased()
            guard exts.contains(ext) else { continue }
            let path = dir + "/" + name
            guard let st = lstatItem(path), st.st_mode & S_IFMT == S_IFREG else { continue }
            out.append(makeItem(r, path: path, st: st, allocated: Int64(st.st_blocks) * 512))
        }
        return out
    }

    func projectArtifacts(_ r: Rule, _ refused: inout [String]) -> [JunkItem] {
        guard let roots = r.target.searchRoots, let arts = r.target.artifacts, let maxDepth = r.target.maxDepth else { return [] }
        let byName = Dictionary(arts.map { ($0.folderName, $0.markers) }, uniquingKeysWith: { a, _ in a })
        let git = gitAvailable()
        var out: [JunkItem] = []
        let scanner = Scanner(options: scanOptions(keepIndex: false))
        for rel in roots {
            let root = homePath(rel)
            if isAvoided(root) { refused.append(root); continue }
            guard let rst = lstatItem(root), rst.st_mode & S_IFMT == S_IFDIR else { continue }
            var stack: [(String, Int)] = [(root, 0)]
            while let (dir, depth) = stack.popLast() {
                guard let names = listNames(dir, &refused) else { continue }
                let nameSet = Set(names)
                for name in names {
                    let path = dir + "/" + name
                    guard let st = lstatItem(path), st.st_mode & S_IFMT == S_IFDIR else { continue }
                    if st.st_dev != rst.st_dev || st.st_flags & (sfDataless | sfFirmlink) != 0 { continue }
                    if let markers = byName[name] {
                        let present = markers.filter { nameSet.contains($0) }
                        guard !present.isEmpty else { continue }
                        let scan = scanner.scan(path)
                        var item = makeItem(r, path: path, st: st, allocated: scan.totals.allocated)
                        // Age: the newest of the folder, its parent and its marker files.
                        var newest = item.identity.mtimeNanos
                        for m in present + [""] {
                            let p = m.isEmpty ? dir : dir + "/" + m
                            if let s = lstatItem(p) { newest = max(newest, ItemIdentity(s).mtimeNanos) }
                        }
                        checkAge(r, newest, &item)
                        if scan.totals.refused > 0 { item.cautions.append(Finding("partlyUnread", "Part of this folder could not be read, so its size is a lower bound.")) }
                        if r.requireGitIgnored {
                            if let git, isGitIgnored(git: git, dir: dir, name: name) {
                                // git ignores it: it is no one's source.
                            } else if git == nil {
                                item.blockers.append(Finding("gitUnavailable", "git is not installed, so it cannot be checked that git ignores this folder."))
                            } else if let git, gitCheck.isIgnoredOnlyGlobally(git: git, dir: dir, name: name, home: home) {
                                // Still not offered: only the project's own ignore files count.
                                item.blockers.append(Finding("gitIgnoredOnlyGlobally", "Only your own global git ignore file ignores this folder, not the project's ignore files, so it may hold source."))
                            } else {
                                item.blockers.append(Finding("notGitIgnored", "git does not ignore this folder, so it may hold source."))
                            }
                        }
                        out.append(item)
                        continue
                    }
                    if name.hasPrefix(".") || depth + 1 >= maxDepth { continue }
                    stack.append((path, depth + 1))
                }
            }
        }
        return out
    }

    /// The folders a `foldersMatching` rule names: each pattern is walked one part at a time, entering only real
    /// folders on the same volume, never a symlink. Each match is one item, sized whole.
    func foldersMatching(_ r: Rule, _ refused: inout [String]) -> [JunkItem] {
        let found = walkPatterns(r, wantFiles: false, &refused)
        let others = rules.pathsNamed(home: home, except: r.id)
        let scanner = Scanner(options: scanOptions(keepIndex: false))
        var out: [JunkItem] = []
        for path in found {
            if others.contains(where: { isSameOrUnder($0, path) }) { continue }
            guard let st = lstatItem(path) else { continue }
            let scan = scanner.scan(path)
            var item = makeItem(r, path: path, st: st, allocated: scan.totals.allocated)
            if scan.totals.refused > 0 { item.cautions.append(Finding("partlyUnread", "Part of this folder could not be read, so its size is a lower bound.")) }
            out.append(item)
        }
        return out
    }

    /// The files a `filesMatching` rule names (browser history): the folders on the way are walked as for
    /// `foldersMatching`, and the last part takes only a regular file on the same volume, never a folder or a link.
    func filesMatching(_ r: Rule, _ refused: inout [String]) -> [JunkItem] {
        walkPatterns(r, wantFiles: true, &refused).compactMap { path in
            guard let st = lstatItem(path), st.st_mode & S_IFMT == S_IFREG else { return nil }
            return makeItem(r, path: path, st: st, allocated: Int64(st.st_blocks) * 512)
        }
    }

    /// The places a rule's patterns name, sorted: each part is matched alone with `fnmatch(3)` (a wildcard never
    /// matches a leading dot), every folder on the way is a real folder on the base's volume, and the last part is a
    /// folder, or with `wantFiles` a regular file.
    func walkPatterns(_ r: Rule, wantFiles: Bool, _ refused: inout [String]) -> [String] {
        guard let base = r.target.base, let pats = r.target.patterns else { return [] }
        let dir = homePath(base)
        guard let bst = lstatItem(dir), bst.st_mode & S_IFMT == S_IFDIR else {
            if isAvoided(dir) { refused.append(dir) }
            return []
        }
        var found: [String] = []
        // A folder macOS guards (Safari's cache, without Full Disk Access) is not a gap to report: the group stays
        // empty and is not shown, so nothing points the person at Full Disk Access for a cache. Only a folder on the
        // person's skip list is reported, as every rule reports it.
        var unread: [String] = []
        defer { refused += unread.filter { personal.isSkipped($0) } }
        for p in pats {
            var frontier = [dir]
            let parts = p.split(separator: "/").map(String.init)
            for (i, part) in parts.enumerated() {
                let last = i == parts.count - 1
                var next: [String] = []
                for d in frontier {
                    guard let names = listNames(d, &unread) else { continue }
                    for n in names where fnmatch(part, n, FNM_PERIOD) == 0 {
                        let path = d + "/" + n
                        guard let st = lstatItem(path), st.st_dev == bst.st_dev,
                              st.st_flags & (sfDataless | sfFirmlink) == 0 else { continue }
                        let type = st.st_mode & S_IFMT
                        guard type == (last && wantFiles ? S_IFREG : S_IFDIR) else { continue }
                        next.append(path)
                    }
                }
                frontier = next
            }
            for f in frontier where !found.contains(f) { found.append(f) }
        }
        return found.sorted()
    }

    func ownerCommand(_ r: Rule) -> JunkCommand? {
        let folders = (r.target.sizeFrom ?? []).map(homePath)
        let existing = folders.filter { !isAvoided($0) && lstatItem($0) != nil }
        if !folders.isEmpty && existing.isEmpty { return nil }  // the tool has nothing here
        guard let exe = (r.action.executableCandidates ?? []).first(where: { p in
            guard let st = lstatItem(p) else { return false }
            let t = st.st_mode & S_IFMT
            return t == S_IFREG || t == S_IFLNK
        }) else { return nil }
        // A developer tools shim (`/usr/bin/xcrun`) without the tools would raise macOS's install dialog: not offered.
        let present = gitIsExecutable ?? { p in lstatItem(p).map { $0.st_mode & S_IFMT == S_IFDIR } ?? false }
        guard DeveloperTools.mayStart(exe, runner: runner, isDirectory: present) else { return nil }
        var bytes: Int64? = nil
        if !existing.isEmpty {
            let opts = scanOptions(keepIndex: false)
            bytes = existing.reduce(Int64(0)) { $0 + Scanner(options: opts).scan($1).totals.allocated }
        }
        var blockers: [Finding] = []
        checkClosed(r, &blockers)
        return JunkCommand(ruleId: r.id, executable: exe, arguments: r.action.arguments ?? [], folderBytes: bytes,
                           blockers: blockers, ticked: r.tickedByDefault && blockers.isEmpty)
    }

    // MARK: checks

    func makeItem(_ r: Rule, path: String, st: stat, allocated: Int64) -> JunkItem {
        var item = JunkItem(ruleId: r.id, path: path, identity: ItemIdentity(st), allocated: allocated, privateBytes: nil,
                            ownerBundleId: nil, blockers: [], cautions: [], ticked: false)
        // Only Junk's own rule may be let through a deny entry's file exception (browser history), never another.
        if let d = denyList.denial(for: path, home: home, forRule: r.id) {
            item.blockers.append(Finding("denied", "On the deny list: \(d.reason)", data: [d.pattern]))
        }
        if isAvoided(path) || (!enterLibraries && path.split(separator: "/").contains { ProtectedPlaces.isLibrary(name: $0) }) {
            item.blockers.append(Finding("protected", "macOS asks before an app reads this, so the rules do not read it."))
        }
        if CloudPlaces.containsCloudComponent(path) || st.st_flags & sfDataless != 0 {
            item.blockers.append(Finding("cloud", "In a cloud folder or not on this Mac. Never removed."))
        }
        if r.target.kind != .projectArtifacts { checkAge(r, item.identity.mtimeNanos, &item) }
        var b: [Finding] = []
        checkClosed(r, &b)
        item.blockers += b
        if let live = liveState {
            if let holders = live.openHolders(of: path) {
                if !holders.isEmpty { item.blockers.append(Finding("open", "Open in another process.", data: holders)) }
            } else {
                item.blockers.append(Finding("liveStateUnknown", "Could not tell whether a process has it open."))
            }
        } else {
            item.blockers.append(Finding("liveStateUnknown", "Running apps and open files were not checked."))
        }
        return item
    }

    func checkAge(_ r: Rule, _ mtimeNanos: Int64, _ item: inout JunkItem) {
        guard r.minAgeDays > 0 else { return }
        let ageDays = (now.timeIntervalSince1970 - Double(mtimeNanos) / 1e9) / 86_400
        if ageDays < Double(r.minAgeDays) {
            item.blockers.append(Finding("tooNew", "Changed in the last \(r.minAgeDays) days."))
        }
    }

    func checkClosed(_ r: Rule, _ blockers: inout [Finding]) {
        guard !r.mustBeClosed.isEmpty else { return }
        guard let live = liveState,
              let hits = live.runningMatches(bundleIds: r.mustBeClosed.flatMap(\.bundleIds),
                                             processNames: r.mustBeClosed.flatMap(\.processNames)) else {
            blockers.append(Finding("liveStateUnknown", "Could not tell whether \(r.mustBeClosed.map(\.name).joined(separator: ", ")) is running."))
            return
        }
        // The rule's own names, so the row says "Quit Chrome to clean this", not a bundle id.
        let names = r.mustBeClosed.map(\.name).joined(separator: " and ")
        if !hits.isEmpty { blockers.append(Finding("ownerRunning", "Quit \(names) to clean this.", data: hits)) }
    }

    func checkOwner(name: String, _ item: inout JunkItem) {
        if name.range(of: Self.bundleIdPattern, options: .regularExpression) != nil {
            item.ownerBundleId = name
            if let live = liveState, let hits = live.runningMatches(bundleIds: [name], processNames: []) {
                if !hits.isEmpty { item.blockers.append(Finding("ownerRunning", "Its app is running.", data: hits)) }
            } else {
                item.blockers.append(Finding("liveStateUnknown", "Could not tell whether its app is running."))
            }
        } else {
            if let live = liveState, let hits = live.runningMatches(bundleIds: [], processNames: [name]), !hits.isEmpty {
                item.blockers.append(Finding("ownerRunning", "A process with this name is running.", data: hits))
            }
            item.cautions.append(Finding("ownerUnknown", "The folder name does not say which app owns it, so it is not ticked."))
        }
    }

    /// The real git of the developer tools, or nil (`GitIgnoreCheck`).
    func gitAvailable() -> String? { gitCheck.git() }

    var gitCheck: GitIgnoreCheck {
        var g = GitIgnoreCheck(runner: runner)
        if let f = gitIsExecutable { g.isExecutable = f }
        return g
    }

    /// Only git's own "ignored" counts, asked with no program of the repository able to run (`GitIgnoreCheck`).
    func isGitIgnored(git: String, dir: String, name: String) -> Bool {
        gitCheck.isIgnored(git: git, dir: dir, name: name)
    }
}
