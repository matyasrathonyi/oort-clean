// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation

public enum DenyScope: String, Codable, Sendable {
    /// The pattern is relative to the home folder.
    case home
    /// The pattern is an absolute path.
    case absolute
}

/// One protected place. Each component of `pattern` may use fnmatch(3) wildcards.
public struct DenyEntry: Codable, Sendable, Equatable {
    public var pattern: String
    public var scope: DenyScope
    public var reason: String
    /// True for the folders that hold a person's own files. The engine of the person's own files, and only it, may remove a file
    /// the person chose inside one (`RemovalScope.chosenFolders`). Every other engine is denied there.
    public var ownFiles: Bool?
    /// True for the folders apps live in and keep their containers in. The Apps tab's engine, and only it, may
    /// remove an item inside one, by the evidence its own rules ask for (`RemovalScope.apps`).
    public var apps: Bool?
    /// Folders under `pattern`, relative to the home folder like it and without wildcards, that this entry lets
    /// through: each is one cache folder a rule names on purpose (Safari's `WebKitCache` under `Library/Caches/
    /// com.apple.*`). The entry still denies every folder above them and everything else it covers. Home scope only.
    public var except: [String]?
    /// Files under `pattern` that one Junk rule, and only it, may take (browser history, added 2026-12-05). Each path
    /// is relative to the home folder; its last part is a plain name and the parts between the pattern and it may use
    /// wildcards (`Profile */History`). It lets through only a regular file at exactly that place, asked for that
    /// rule: never a folder, a link, anything inside the path, any other rule or any other engine. Home scope and a
    /// pattern without wildcards only.
    public var exceptFiles: [FileException]?
}

/// The exact files one rule may take from inside a denied place (`DenyEntry.exceptFiles`).
public struct FileException: Codable, Sendable, Equatable {
    /// The id of the one rule these files are let through for.
    public var rule: String
    /// Relative to the home folder.
    public var paths: [String]
}

/// Which marked entries let a path inside them through, for one engine.
public enum DenyAllowance: Sendable {
    case none, ownFiles, apps
}

public enum DenyLoadError: Error, CustomStringConvertible, Equatable {
    case unreadable(String)
    case malformed(String)
    case invalid(String)
    public var description: String {
        switch self {
        case .unreadable(let s): return "deny list cannot be read: \(s)"
        case .malformed(let s): return "deny list does not parse: \(s)"
        case .invalid(let s): return "deny list is not valid: \(s)"
        }
    }
}

/// Places that are never removed. A path is denied when it is a denied place, lies inside one, or holds one.
/// The only way to get a value of this type is a load that passed every check, so a caller that has one
/// knows it loaded. A load that fails throws, and nothing is removed.
public struct DenyList: Codable, Sendable, Equatable {
    public let schemaVersion: Int
    public let listVersion: String
    public let entries: [DenyEntry]

    /// Entries every deny list must hold. A list without them is refused.
    public static let required: [(String, DenyScope)] = [
        ("Library/Mobile Documents", .home), ("Library/CloudStorage", .home),
    ]

    public static func bundledURL() -> URL? { Bundle.module.url(forResource: "deny-list", withExtension: "json") }

    public static func loadBundled() throws -> DenyList {
        guard let url = bundledURL() else { throw DenyLoadError.unreadable("bundled deny-list.json is missing") }
        return try load(url: url)
    }

    public static func load(url: URL) throws -> DenyList {
        let data: Data
        do { data = try Data(contentsOf: url) } catch { throw DenyLoadError.unreadable("\(error)") }
        return try load(data: data)
    }

    public static func load(data: Data) throws -> DenyList {
        do {
            let obj = try JSONSerialization.jsonObject(with: data)
            try StrictKeys.check(obj, DenyList.self)
        } catch let e as RuleLoadError { throw DenyLoadError.malformed(e.description) } catch { throw DenyLoadError.malformed("\(error)") }
        let list: DenyList
        do { list = try JSONDecoder().decode(DenyList.self, from: data) } catch { throw DenyLoadError.malformed("\(error)") }
        guard list.schemaVersion == 1 else { throw DenyLoadError.invalid("schema version \(list.schemaVersion) is not 1") }
        guard !list.listVersion.isEmpty else { throw DenyLoadError.invalid("listVersion is empty") }
        for e in list.entries {
            let ok: Bool
            switch e.scope {
            case .home: ok = RuleLoader.isSafeRelative(e.pattern)
            case .absolute: ok = strictComponents(e.pattern).map { !$0.isEmpty } ?? false
            }
            guard ok else { throw DenyLoadError.invalid("pattern \(e.pattern) is not a plain path") }
            guard !e.reason.trimmingCharacters(in: .whitespaces).isEmpty else { throw DenyLoadError.invalid("\(e.pattern) has no reason") }
            if e.apps == true {
                // Only the app folder and the two container folders, named exactly.
                let ok = (e.scope == .absolute && e.pattern == "/Applications")
                    || (e.scope == .home && ["Library/Containers", "Library/Group Containers"].contains(e.pattern))
                guard ok, e.ownFiles != true else { throw DenyLoadError.invalid("\(e.pattern) cannot be marked for apps") }
            }
            if e.ownFiles == true {
                // Only a plain folder of the home folder can hold a person's own files; never a cloud folder.
                guard e.scope == .home, !e.pattern.contains("/"), !e.pattern.contains("*"), !e.pattern.contains("?"), !e.pattern.contains("["),
                      !CloudPlaces.isCloud(relativeToHome: e.pattern) else {
                    throw DenyLoadError.invalid("\(e.pattern) cannot be marked as own files")
                }
            }
        }
        for e in list.entries {
            for x in e.except ?? [] {
                // A plain path strictly inside the pattern, so an exception can never widen past its own folder.
                let xc = x.split(separator: "/").map(String.init), pc = e.pattern.split(separator: "/").map(String.init)
                guard e.scope == .home, e.apps != true, e.ownFiles != true, RuleLoader.isSafeRelative(x),
                      x.rangeOfCharacter(from: CharacterSet(charactersIn: "*?[]\\")) == nil,
                      xc.count > pc.count, overlaps(xc, pc) else {
                    throw DenyLoadError.invalid("\(e.pattern): exception \(x) is not a plain folder inside it")
                }
            }
        }
        for e in list.entries {
            for x in e.exceptFiles ?? [] {
                let pc = e.pattern.split(separator: "/").map(String.init)
                let wild = CharacterSet(charactersIn: "*?[]\\")
                guard e.scope == .home, e.apps != true, e.ownFiles != true, e.pattern.rangeOfCharacter(from: wild) == nil,
                      x.rule.range(of: "^[a-z0-9]+(-[a-z0-9]+)*$", options: .regularExpression) != nil, !x.paths.isEmpty else {
                    throw DenyLoadError.invalid("\(e.pattern): file exception for \(x.rule) is not narrow")
                }
                for path in x.paths {
                    // Strictly inside the pattern, plain relative parts, and a plain name last, so it names files and
                    // never a whole folder of them.
                    let xc = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
                    guard RuleLoader.isSafeRelative(path), xc.count > pc.count, Array(xc.prefix(pc.count)) == pc,
                          xc.allSatisfy(RuleLoader.isSafeName), xc.last!.rangeOfCharacter(from: wild) == nil else {
                        throw DenyLoadError.invalid("\(e.pattern): file exception \(path) is not a plain file inside it")
                    }
                }
            }
        }
        for (p, s) in required where !list.entries.contains(where: { $0.pattern == p && $0.scope == s }) {
            throw DenyLoadError.invalid("required entry \(p) is missing")
        }
        return list
    }

    /// The entry that denies `path`, if any. `path` is absolute; `home` is the home folder it is judged against.
    /// Both are compared as given and, where they exist, with symlinks resolved.
    /// With `allowingOwnFiles`, entries marked `ownFiles` do not deny a path inside them. They still deny their
    /// own folder and every folder above it.
    public func denial(for path: String, home: String, allowingOwnFiles: Bool = false) -> DenyEntry? {
        denial(for: path, home: home, allowing: allowingOwnFiles ? .ownFiles : .none)
    }

    /// With `.apps`, entries marked `apps` do not deny a path inside them. They still deny their own folder and every
    /// folder above it.
    public func denial(for path: String, home: String, allowing: DenyAllowance) -> DenyEntry? {
        denial(for: path, home: home, allowing: allowing, forRule: nil)
    }

    /// With `forRule`, an entry's file exceptions for that rule let its exact files through (`DenyEntry.exceptFiles`).
    /// Junk's matcher and engine pass the rule an item is planned under; nothing else does.
    public func denial(for path: String, home: String, allowing: DenyAllowance = .none, forRule: String?) -> DenyEntry? {
        var forms = [path]
        if let r = resolvedPath(path), r != path { forms.append(r) }
        var homes = [home]
        if let r = resolvedPath(home), r != home { homes.append(r) }
        for e in entries {
            let pat = e.pattern.split(separator: "/").map(String.init)
            for p in forms {
                switch e.scope {
                case .absolute:
                    let comps = Array(p.split(separator: "/").map(String.init))
                    if allowing == .apps && e.apps == true && comps.count > pat.count { continue }
                    if Self.overlaps(comps, pat) { return e }
                case .home:
                    for h in homes where isSameOrUnder(p, h) {
                        let rel = p == h ? [] : String(p.dropFirst(h == "/" ? 1 : h.count + 1)).split(separator: "/").map(String.init)
                        if allowing == .ownFiles && e.ownFiles == true && rel.count > pat.count { continue }
                        if allowing == .apps && e.apps == true && rel.count > pat.count { continue }
                        if let ex = e.except, ex.contains(where: { Self.startsWith(rel, folder: $0) }) { continue }
                        if let rule = forRule, allowing == .none, Self.isExceptedFile(e, rel: rel, path: p, rule: rule) { continue }
                        if Self.overlaps(rel, pat) { return e }
                    }
                }
            }
        }
        return nil
    }

    /// True when `rel` is exactly one of the files `e` lets through for `rule`, and `path` is a regular file there now
    /// (not a link, not a folder). Each part is matched alone; a wildcard never matches a name with a leading dot.
    static func isExceptedFile(_ e: DenyEntry, rel: [String], path: String, rule: String) -> Bool {
        guard let xs = e.exceptFiles?.filter({ $0.rule == rule }), !xs.isEmpty else { return false }
        let hit = xs.flatMap(\.paths).contains { x in
            let xc = x.split(separator: "/").map(String.init)
            return xc.count == rel.count && zip(xc, rel).allSatisfy { fnmatch($0, $1, FNM_PERIOD) == 0 }
        }
        guard hit, let st = lstatItem(path) else { return false }
        return st.st_mode & S_IFMT == S_IFREG
    }

    /// True when the components of `item` start with those of the plain relative path `folder`.
    static func startsWith(_ item: [String], folder: String) -> Bool {
        let f = folder.split(separator: "/").map(String.init)
        return item.count >= f.count && Array(item.prefix(f.count)) == f
    }

    /// True when `item` equals the pattern, lies under it, or is an ancestor of it.
    static func overlaps(_ item: [String], _ pattern: [String]) -> Bool {
        let n = min(item.count, pattern.count)
        for i in 0..<n where fnmatch(pattern[i], item[i], 0) != 0 { return false }
        return true
    }
}
