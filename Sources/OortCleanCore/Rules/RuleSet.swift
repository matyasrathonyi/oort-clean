// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation

/// An app or tool that must not be running while its files are removed.
public struct CloseRequirement: Codable, Sendable, Equatable {
    public var name: String
    public var bundleIds: [String]
    public var processNames: [String]
}

/// A project folder name and the files, one of which must sit next to it.
public struct ArtifactKind: Codable, Sendable, Equatable {
    public var folderName: String
    public var markers: [String]
}

public enum TargetKind: String, Codable, Sendable {
    /// Each direct child of `base` is one item.
    case childrenOf
    /// Each regular file directly in `base` whose extension is in `extensions` is one item.
    case filesIn
    /// Folders named in `artifacts`, found under `searchRoots`, each with a marker file next to it.
    case projectArtifacts
    /// Regular files a person selected in the Overview's lists. It names no folder: their own engine
    /// takes the visible folders of the home folder as its allowed roots, and only that engine accepts this rule (SPEC section 3).
    case chosenFiles
    /// Folders under `base` that match one of `patterns`, each folder whole one item. A pattern is a relative path
    /// whose parts may use `fnmatch(3)` wildcards, except its last part, which is a plain name: `*/Cache` matches the
    /// `Cache` folder of every browser profile, never a profile itself. Added 2026-12-05 for browser caches.
    case foldersMatching
    /// Regular files under `base` that match one of `patterns`, each file one item, with the same pattern form as
    /// `foldersMatching`: `Default/History` and `Profile */History` take each profile's `History` database and never
    /// a folder, a link or anything else in the profile. Added 2026-12-05 for browser history.
    case filesMatching
    /// No paths. Used by rules whose action is an owner's command.
    case none
}

public struct RuleTarget: Codable, Sendable, Equatable {
    public var kind: TargetKind
    /// Relative to the home folder. No leading slash, no "." or "..".
    public var base: String?
    public var extensions: [String]?
    public var searchRoots: [String]?
    public var maxDepth: Int?
    public var artifacts: [ArtifactKind]?
    /// Folders, relative to home, whose size is shown for a command rule. They are never removed by path.
    public var sizeFrom: [String]?
    /// `foldersMatching` and `filesMatching` only: relative to `base`, see `TargetKind.foldersMatching`.
    public var patterns: [String]? = nil

    /// For `foldersMatching` and `filesMatching`: whether `relative` (a path below `base`, without a leading slash)
    /// is one of the places a pattern names. Each part is matched alone, so a wildcard never spans a slash.
    public func matches(relative: String) -> Bool {
        guard kind == .foldersMatching || kind == .filesMatching else { return false }
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.isEmpty, !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return false }
        return (patterns ?? []).contains { p in
            let pp = p.split(separator: "/").map(String.init)
            return pp.count == parts.count && zip(pp, parts).allSatisfy { fnmatch($0, $1, FNM_PERIOD) == 0 }
        }
    }
}

public enum ActionKind: String, Codable, Sendable {
    /// Move each item into the holding folder, so it can be put back.
    case moveToHolding
    /// Run the owning tool's own command with fixed arguments. This cannot be put back.
    case ownerCommand
}

public struct RuleAction: Codable, Sendable, Equatable {
    public var kind: ActionKind
    /// Absolute paths to try in order. The first that exists is used.
    public var executableCandidates: [String]?
    public var arguments: [String]?
}

public struct Rule: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var group: String
    public var title: String
    /// What the items are.
    public var what: String
    /// Why they come back by themselves.
    public var whyItRebuilds: String
    /// What must be closed first.
    public var mustBeClosed: [CloseRequirement]
    /// The folder name of each item is its owner's bundle id, and that app must be closed.
    /// An item whose name is not a bundle id is listed but never ticked.
    public var ownerFromFolderName: Bool
    public var tickedByDefault: Bool
    /// Items modified more recently than this are not listed. 0 means no limit.
    public var minAgeDays: Int
    /// Keep this many of the newest items. 0 keeps none.
    public var keepNewest: Int
    /// Project artifacts only: the folder must be ignored by git.
    public var requireGitIgnored: Bool
    public var target: RuleTarget
    public var action: RuleAction
    /// Where the rule's claims come from: each a URL of the tool's own documentation or source and the date it was
    /// read, as "URL (read YYYY-MM-DD)". Required for rules added from 2026-12-05 (`docs/RULES.md`).
    public var evidence: [String]? = nil
    /// What the person waits for after a clean, in words: a download, a rebuild, nothing.
    public var afterwards: String? = nil
    /// True for the person's own data that does not come back (browser history). Never ticked by default, whatever
    /// Settings say, and a clean that takes it shows its exact list first with "This cannot be undone." unless
    /// removed things are kept (SPEC section 3, rule 8). Added 2026-12-05.
    public var ownData: Bool? = nil
}

public struct RuleSet: Codable, Sendable, Equatable {
    public var schemaVersion: Int
    public var rulesVersion: String
    public var rules: [Rule]

    public func rule(_ id: String) -> Rule? { rules.first { $0.id == id } }

    /// The folders every rule but `except` names (`base`, `sizeFrom`), as absolute paths. A folder one rule names is
    /// never an item of another rule: listed once, counted once, removed only by its own rule.
    public func pathsNamed(home: String, except: String) -> [String] {
        rules.filter { $0.id != except }.flatMap { r in
            ([r.target.base].compactMap { $0 } + (r.target.sizeFrom ?? [])).map { home == "/" ? "/" + $0 : home + "/" + $0 }
        }
    }
}

public enum RuleLoadError: Error, CustomStringConvertible, Equatable {
    case unreadable(String)
    case malformed(String)
    case invalid(String)
    public var description: String {
        switch self {
        case .unreadable(let s): return "rules file cannot be read: \(s)"
        case .malformed(let s): return "rules file does not parse: \(s)"
        case .invalid(let s): return "rules file is not valid: \(s)"
        }
    }
}

/// Loads and checks the rule set. Any problem throws, and a caller with no rule set removes nothing.
public enum RuleLoader {
    public static let supportedSchemaVersion = 1

    public static func bundledURL() -> URL? { Bundle.module.url(forResource: "rules", withExtension: "json") }

    public static func loadBundled() throws -> RuleSet {
        guard let url = bundledURL() else { throw RuleLoadError.unreadable("bundled rules.json is missing") }
        return try load(url: url)
    }

    public static func load(url: URL) throws -> RuleSet {
        let data: Data
        do { data = try Data(contentsOf: url) } catch { throw RuleLoadError.unreadable("\(error)") }
        return try load(data: data)
    }

    public static func load(data: Data) throws -> RuleSet {
        do {
            let obj = try JSONSerialization.jsonObject(with: data)
            try StrictKeys.check(obj, RuleSet.self)
        } catch let e as RuleLoadError { throw e } catch { throw RuleLoadError.malformed("\(error)") }
        let set: RuleSet
        do { set = try JSONDecoder().decode(RuleSet.self, from: data) } catch { throw RuleLoadError.malformed("\(error)") }
        try validate(set)
        return set
    }

    static func validate(_ s: RuleSet) throws {
        func bad(_ m: String) -> RuleLoadError { .invalid(m) }
        guard s.schemaVersion == supportedSchemaVersion else { throw bad("schema version \(s.schemaVersion) is not \(supportedSchemaVersion)") }
        guard !s.rulesVersion.isEmpty else { throw bad("rulesVersion is empty") }
        guard !s.rules.isEmpty else { throw bad("no rules") }
        var ids = Set<String>()
        for r in s.rules {
            guard r.id.range(of: "^[a-z0-9]+(-[a-z0-9]+)*$", options: .regularExpression) != nil else { throw bad("rule id \(r.id)") }
            guard ids.insert(r.id).inserted else { throw bad("duplicate rule id \(r.id)") }
            // "app-" belongs to the Apps tab's rules (`app-rules.json`), so a held clean's tab is known by its ids.
            guard !r.id.hasPrefix("app-") else { throw bad("rule id \(r.id) starts with app-") }
            for (field, v) in [("title", r.title), ("what", r.what), ("whyItRebuilds", r.whyItRebuilds), ("group", r.group)] where v.trimmingCharacters(in: .whitespaces).isEmpty {
                throw bad("\(r.id): \(field) is empty")
            }
            guard r.minAgeDays >= 0, r.keepNewest >= 0 else { throw bad("\(r.id): negative number") }
            let rel = [r.target.base].compactMap { $0 } + (r.target.searchRoots ?? []) + (r.target.sizeFrom ?? [])
            for p in rel {
                guard isSafeRelative(p) else { throw bad("\(r.id): path \(p) is not a plain relative path") }
                guard !CloudPlaces.isCloud(relativeToHome: p) else { throw bad("\(r.id): path \(p) is in a cloud folder") }
            }
            switch r.target.kind {
            case .childrenOf:
                guard r.target.base != nil else { throw bad("\(r.id): childrenOf needs base") }
            case .filesIn:
                guard r.target.base != nil, !(r.target.extensions ?? []).isEmpty else { throw bad("\(r.id): filesIn needs base and extensions") }
            case .projectArtifacts:
                guard !(r.target.searchRoots ?? []).isEmpty, let arts = r.target.artifacts, !arts.isEmpty,
                      let d = r.target.maxDepth, d > 0, d <= 12 else { throw bad("\(r.id): projectArtifacts needs searchRoots, artifacts and maxDepth 1 to 12") }
                for a in arts {
                    guard isSafeName(a.folderName), !a.markers.isEmpty, a.markers.allSatisfy(isSafeName) else { throw bad("\(r.id): artifact \(a.folderName)") }
                }
            case .chosenFiles:
                guard r.target.base == nil, r.target.searchRoots == nil, r.target.extensions == nil, r.target.artifacts == nil,
                      r.target.sizeFrom == nil, r.target.maxDepth == nil else { throw bad("\(r.id): chosenFiles names no folder") }
                // A person's own files are never ticked by default (SPEC section 2).
                guard !r.tickedByDefault else { throw bad("\(r.id): chosenFiles is never ticked by default") }
                guard r.action.kind == .moveToHolding else { throw bad("\(r.id): chosenFiles moves to the holding folder") }
            case .foldersMatching, .filesMatching:
                let k = r.target.kind.rawValue
                guard r.target.base != nil, let pats = r.target.patterns, !pats.isEmpty else {
                    throw bad("\(r.id): \(k) needs base and patterns")
                }
                for p in pats {
                    let parts = p.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
                    guard !p.hasPrefix("/"), parts.allSatisfy(isSafeName), let last = parts.last, last.rangeOfCharacter(from: CharacterSet(charactersIn: "*?[]\\")) == nil else {
                        throw bad("\(r.id): pattern \(p) must be relative, with a plain name as its last part")
                    }
                }
                guard r.action.kind == .moveToHolding else { throw bad("\(r.id): \(k) moves to the holding folder") }
            case .none:
                break
            }
            if r.target.kind != .foldersMatching && r.target.kind != .filesMatching && r.target.patterns != nil {
                throw bad("\(r.id): patterns needs foldersMatching or filesMatching")
            }
            // The person's own data is never ticked by default (SPEC section 2).
            if r.ownData == true && r.tickedByDefault { throw bad("\(r.id): ownData is never ticked by default") }
            switch r.action.kind {
            case .moveToHolding:
                guard r.target.kind != .none else { throw bad("\(r.id): moveToHolding needs a path target") }
                guard r.action.executableCandidates == nil, r.action.arguments == nil else { throw bad("\(r.id): moveToHolding takes no command") }
            case .ownerCommand:
                guard r.target.kind == .none else { throw bad("\(r.id): an owner's command takes no path target") }
                guard let ex = r.action.executableCandidates, !ex.isEmpty, ex.allSatisfy({ strictComponents($0) != nil && $0 != "/" }) else {
                    throw bad("\(r.id): executableCandidates must be absolute paths")
                }
                guard let args = r.action.arguments, args.allSatisfy({ !$0.isEmpty && !$0.contains("\0") }) else {
                    throw bad("\(r.id): arguments must be fixed, non-empty strings")
                }
            }
            if r.ownerFromFolderName && r.target.kind != .childrenOf { throw bad("\(r.id): ownerFromFolderName needs childrenOf") }
            for e in r.evidence ?? [] {
                guard e.range(of: "^https://[^ ]+ \\(read 20[0-9]{2}-[0-9]{2}-[0-9]{2}\\)$", options: .regularExpression) != nil else {
                    throw bad("\(r.id): evidence \(e) is not \"https://... (read YYYY-MM-DD)\"")
                }
            }
            if let a = r.afterwards, a.trimmingCharacters(in: .whitespaces).isEmpty { throw bad("\(r.id): afterwards is empty") }
            if r.requireGitIgnored && r.target.kind != .projectArtifacts { throw bad("\(r.id): requireGitIgnored needs projectArtifacts") }
        }
    }

    static func isSafeRelative(_ p: String) -> Bool {
        guard !p.isEmpty, let comps = strictComponents("/" + p), !comps.isEmpty else { return false }
        return !p.hasPrefix("/")
    }

    static func isSafeName(_ n: String) -> Bool {
        !n.isEmpty && n != "." && n != ".." && !n.contains("/") && !n.unicodeScalars.contains { $0.value < 0x20 }
    }
}

/// Cloud folders. Nothing in them is ever removed, whatever the rules or the deny list say.
public enum CloudPlaces {
    public static let underHome = ["Library/Mobile Documents", "Library/CloudStorage"]

    public static func isCloud(relativeToHome p: String) -> Bool {
        underHome.contains { p == $0 || p.hasPrefix($0 + "/") || $0.hasPrefix(p + "/") }
    }

    /// True when any part of an absolute path is a "Library/Mobile Documents" or "Library/CloudStorage" pair.
    public static func containsCloudComponent(_ absolutePath: String) -> Bool {
        let c = absolutePath.split(separator: "/")
        guard c.count >= 2 else { return false }
        // Without regard to case: a Mac's disk by default takes `library/mobile documents` for the same folder.
        for i in 0..<(c.count - 1) where c[i].lowercased() == "library"
            && (c[i + 1].lowercased() == "mobile documents" || c[i + 1].lowercased() == "cloudstorage") {
            return true
        }
        return false
    }
}

/// Rejects keys a type does not know, so a typo in a rules or deny file fails instead of being ignored.
enum StrictKeys {
    static let allowed: [String: Set<String>] = [
        "RuleSet": ["schemaVersion", "rulesVersion", "rules"],
        "Rule": ["id", "group", "title", "what", "whyItRebuilds", "mustBeClosed", "ownerFromFolderName", "tickedByDefault",
                 "minAgeDays", "keepNewest", "requireGitIgnored", "target", "action", "evidence", "afterwards", "ownData"],
        "CloseRequirement": ["name", "bundleIds", "processNames"],
        "RuleTarget": ["kind", "base", "extensions", "searchRoots", "maxDepth", "artifacts", "sizeFrom", "patterns"],
        "ArtifactKind": ["folderName", "markers"],
        "RuleAction": ["kind", "executableCandidates", "arguments"],
        "DenyList": ["schemaVersion", "listVersion", "entries"],
        "DenyEntry": ["pattern", "scope", "reason", "ownFiles", "apps", "except", "exceptFiles"],
        "FileException": ["rule", "paths"],
    ]

    static func check(_ obj: Any, _ type: Any.Type) throws {
        if type == RuleSet.self {
            let d = try dict(obj, "RuleSet")
            for r in (d["rules"] as? [Any]) ?? [] {
                let rd = try dict(r, "Rule")
                for c in (rd["mustBeClosed"] as? [Any]) ?? [] { _ = try dict(c, "CloseRequirement") }
                if let t = rd["target"] {
                    let td = try dict(t, "RuleTarget")
                    for a in (td["artifacts"] as? [Any]) ?? [] { _ = try dict(a, "ArtifactKind") }
                }
                if let a = rd["action"] { _ = try dict(a, "RuleAction") }
            }
        } else if type == DenyList.self {
            let d = try dict(obj, "DenyList")
            for e in (d["entries"] as? [Any]) ?? [] {
                let ed = try dict(e, "DenyEntry")
                for x in (ed["exceptFiles"] as? [Any]) ?? [] { _ = try dict(x, "FileException") }
            }
        }
    }

    private static func dict(_ obj: Any, _ name: String) throws -> [String: Any] {
        guard let d = obj as? [String: Any] else { throw RuleLoadError.malformed("\(name) is not an object") }
        let extra = Set(d.keys).subtracting(allowed[name] ?? [])
        if !extra.isEmpty { throw RuleLoadError.malformed("\(name) has unknown keys: \(extra.sorted().joined(separator: ", "))") }
        return d
    }
}
