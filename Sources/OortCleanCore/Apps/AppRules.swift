// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation

/// How a place proves that an item belongs to an app. Strongest first. A name alone is never proof.
public enum AppEvidence: String, Codable, Sendable, CaseIterable {
    /// The app bundle itself, in an app folder. Its Info.plist names the bundle identifier.
    case appBundle
    /// A container whose own metadata plist names the app's identifier, or the identifier of a bundle inside the app.
    case containerMetadata
    /// A group container named by one of the app's own application groups, from its code signature.
    case groupEntitlement
    /// An item whose name is exactly the app's identifier, followed by one of the place's suffixes.
    case identifierName
    /// A preference file per computer: the identifier, a dot, the computer's id, then `.plist`.
    case identifierByHost
    /// A launch agent whose plist names the app's identifier or a program inside the app.
    case launchAgentNamesApp
    /// A launch agent of the person's own whose program is gone and which no installed app names: left by a
    /// removed app. The engine reads the plist again and checks its label and that its program is still gone.
    case launchAgentProgramGone
    /// A folder whose name is the app's name. Only a hint: shown as "may belong", never ticked, never removed.
    case nameHint
}

/// One place where what belongs to an app may be, and how belonging is proved there.
public struct AppPlace: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    /// Relative to the home folder. Always inside `Library`. Nil only for the app bundle, which lives in `appFolders`.
    public var base: String?
    public var evidence: AppEvidence
    /// For `identifierName`: the item's name is the identifier followed by exactly one of these ("" for none).
    public var suffixes: [String]?
    /// The few plain words a person reads next to an item found here.
    public var because: String
    /// macOS lets an app look here only with Full Disk Access (other apps' containers, on macOS 27).
    public var needsFullDiskAccess: Bool
    /// An item found here may be ticked when it belongs to one app only. False for hints.
    public var tickable: Bool
    /// Looked at when finding what removed apps left behind.
    public var forLeftovers: Bool
}

/// A group of identifiers whose background items are never offered, with the reason a person reads.
public struct LeaveAloneGroup: Codable, Sendable, Equatable {
    /// `apple`, `security`, `network` or `management`.
    public var kind: String
    public var why: String
    /// Identifier prefixes, lowercase, without a trailing dot. `com.vendor` matches `com.vendor` and `com.vendor.x`.
    public var prefixes: [String]
    /// Program file names, exact. A plist that starts one of them is left alone whatever its label: a VPN installed
    /// with a package manager has the package manager's label.
    public var programNames: [String]?

    public func matches(program: String?) -> Bool {
        guard let program, let names = programNames else { return false }
        return names.contains((program as NSString).lastPathComponent)
    }

    public func matches(_ id: String) -> Bool {
        let l = id.lowercased()
        return prefixes.contains { l == $0 || l.hasPrefix($0 + ".") }
    }
}

public struct AppFolder: Codable, Sendable, Equatable {
    public enum Scope: String, Codable, Sendable { case absolute, home }
    public var path: String
    public var scope: Scope
}

/// The rules of the Apps tab: where an app's parts may be and what proves they are its own. Data in
/// `Resources/app-rules.json`, versioned and tested, described in `docs/RULES.md`.
public struct AppRuleSet: Codable, Sendable, Equatable {
    public var schemaVersion: Int
    public var rulesVersion: String
    /// Where removable apps are: `/Applications` and `~/Applications`, nothing else.
    public var appFolders: [AppFolder]
    /// Identifiers starting with one of these are never offered, as an app or as a leftover.
    public var neverOfferedPrefixes: [String]
    /// Identifiers ending with one of these are never leftovers: apps managed by another store.
    public var neverLeftoverSuffixes: [String]
    public var places: [AppPlace]
    /// Background items oort clean leaves alone, whatever else is true: Apple's, security tools, VPNs and network
    /// filters, device management. Nil when the file has no list: then every background item is left alone (fail
    /// closed, `BackgroundReader`).
    public var backgroundLeaveAlone: [LeaveAloneGroup]?

    public func place(_ id: String) -> AppPlace? { places.first { $0.id == id } }

    /// The absolute app folders for a home folder.
    public func appFolderPaths(home: String) -> [String] {
        appFolders.map { $0.scope == .absolute ? $0.path : home + "/" + $0.path }
    }

    public var bundlePlace: AppPlace { places.first { $0.evidence == .appBundle }! }

    /// True when an identifier is never offered: Apple's own, or one the rules exclude.
    public func neverOffered(_ id: String) -> Bool {
        let l = id.lowercased()
        return neverOfferedPrefixes.contains { l.hasPrefix($0.lowercased()) } || l.contains("com.apple.")
    }
}

/// Loads and checks the app rules. Any problem throws, and the Apps tab has nothing to remove with.
public enum AppRuleLoader {
    public static let supportedSchemaVersion = 1

    public static func bundledURL() -> URL? { Bundle.module.url(forResource: "app-rules", withExtension: "json") }

    public static func loadBundled() throws -> AppRuleSet {
        guard let url = bundledURL() else {
            throw RuleLoadError.unreadable("bundled app-rules.json is missing")
        }
        let data: Data
        do { data = try Data(contentsOf: url) } catch { throw RuleLoadError.unreadable("\(error)") }
        return try load(data: data)
    }

    static let keys: [String: Set<String>] = [
        "AppRuleSet": ["schemaVersion", "rulesVersion", "appFolders", "neverOfferedPrefixes", "neverLeftoverSuffixes", "places", "backgroundLeaveAlone"],
        "LeaveAloneGroup": ["kind", "why", "prefixes", "programNames"],
        "AppFolder": ["path", "scope"],
        "AppPlace": ["id", "title", "base", "evidence", "suffixes", "because", "needsFullDiskAccess", "tickable", "forLeftovers"],
    ]

    /// Places that are never a base, whatever the file says: a person's own files, cloud folders, keys and mail.
    static let forbiddenBases = ["Library/Mobile Documents", "Library/CloudStorage", "Library/Keychains", "Library/Mail",
                                 "Library/Messages", "Library/Application Support/MobileSync"]

    public static func load(data: Data) throws -> AppRuleSet {
        func bad(_ m: String) -> RuleLoadError { .invalid(m) }
        do {
            guard let top = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw RuleLoadError.malformed("not an object") }
            try strict(top, "AppRuleSet")
            for f in (top["appFolders"] as? [Any]) ?? [] { try strict(f, "AppFolder") }
            for p in (top["places"] as? [Any]) ?? [] { try strict(p, "AppPlace") }
            for g in (top["backgroundLeaveAlone"] as? [Any]) ?? [] { try strict(g, "LeaveAloneGroup") }
        } catch let e as RuleLoadError { throw e } catch { throw RuleLoadError.malformed("\(error)") }
        let s: AppRuleSet
        do { s = try JSONDecoder().decode(AppRuleSet.self, from: data) } catch { throw RuleLoadError.malformed("\(error)") }
        guard s.schemaVersion == supportedSchemaVersion else { throw bad("schema version \(s.schemaVersion) is not \(supportedSchemaVersion)") }
        guard !s.rulesVersion.isEmpty else { throw bad("rulesVersion is empty") }
        // Only the two app folders macOS gives a person. Never /System, never /Library, never a folder of their files.
        let folders = Set(s.appFolders.map { "\($0.scope.rawValue):\($0.path)" })
        guard !folders.isEmpty, folders.isSubset(of: ["absolute:/Applications", "home:Applications"]) else {
            throw bad("appFolders may be only /Applications and ~/Applications")
        }
        guard s.neverOfferedPrefixes.contains(where: { $0.lowercased() == "com.apple." }) else { throw bad("com.apple. must never be offered") }
        if let groups = s.backgroundLeaveAlone {
            guard groups.contains(where: { $0.kind == "apple" && $0.prefixes.contains("com.apple") }) else {
                throw bad("backgroundLeaveAlone must leave com.apple alone")
            }
            for g in groups {
                guard ["apple", "security", "network", "management"].contains(g.kind) else { throw bad("backgroundLeaveAlone kind \(g.kind) is unknown") }
                guard (g.programNames ?? []).allSatisfy({ !$0.isEmpty && !$0.contains("/") }) else { throw bad("backgroundLeaveAlone \(g.kind): a program name is a file name") }
                guard !g.why.trimmingCharacters(in: .whitespaces).isEmpty, !g.prefixes.isEmpty else { throw bad("backgroundLeaveAlone \(g.kind): why and prefixes are needed") }
                for p in g.prefixes {
                    // Two parts at least, so one entry never covers a whole top-level domain.
                    guard p == p.lowercased(), !p.hasSuffix("."), p.split(separator: ".", omittingEmptySubsequences: false).count >= 2,
                          p.range(of: "^[a-z0-9-]+(\\.[a-z0-9-]+)+$", options: .regularExpression) != nil else {
                        throw bad("backgroundLeaveAlone prefix \(p) must be a lowercase identifier of two parts or more")
                    }
                }
            }
        }
        guard s.places.filter({ $0.evidence == .appBundle }).count == 1 else { throw bad("exactly one place is the app bundle") }
        var ids = Set<String>()
        for p in s.places {
            guard p.id.range(of: "^app-[a-z0-9]+(-[a-z0-9]+)*$", options: .regularExpression) != nil else { throw bad("place id \(p.id) must start with app-") }
            guard ids.insert(p.id).inserted else { throw bad("duplicate place id \(p.id)") }
            guard !p.title.trimmingCharacters(in: .whitespaces).isEmpty, !p.because.trimmingCharacters(in: .whitespaces).isEmpty else {
                throw bad("\(p.id): title and because are needed")
            }
            if p.evidence == .appBundle {
                guard p.base == nil, p.suffixes == nil, !p.forLeftovers else { throw bad("\(p.id): the app bundle names no base") }
                continue
            }
            guard let b = p.base else { throw bad("\(p.id): base is needed") }
            guard RuleLoader.isSafeRelative(b), b.hasPrefix("Library/") else { throw bad("\(p.id): base \(b) must be a plain path inside Library") }
            guard !b.split(separator: "/").contains(where: { $0.hasPrefix(".") }) else { throw bad("\(p.id): base \(b) is a dot-folder") }
            guard !CloudPlaces.isCloud(relativeToHome: b),
                  !forbiddenBases.contains(where: { b == $0 || b.hasPrefix($0 + "/") }) else {
                throw bad("\(p.id): base \(b) is a place the Apps tab never touches")
            }
            switch p.evidence {
            case .identifierName:
                guard let sx = p.suffixes, !sx.isEmpty, sx.allSatisfy({ !$0.contains("/") }) else { throw bad("\(p.id): identifierName needs suffixes") }
            case .nameHint:
                // A name is never proof (SPEC section 3 rule 1).
                guard !p.tickable, !p.forLeftovers else { throw bad("\(p.id): a name hint is never ticked and never a leftover") }
            case .launchAgentProgramGone:
                guard b == "Library/LaunchAgents", !p.forLeftovers else { throw bad("\(p.id): a removed app's agent is only in Library/LaunchAgents") }
            case .containerMetadata, .groupEntitlement:
                guard p.needsFullDiskAccess else { throw bad("\(p.id): other apps' containers need Full Disk Access on macOS 27") }
            default: break
            }
            if p.evidence != .identifierName && p.suffixes != nil { throw bad("\(p.id): suffixes belong to identifierName only") }
        }
        return s
    }

    private static func strict(_ obj: Any, _ name: String) throws {
        guard let d = obj as? [String: Any] else { throw RuleLoadError.malformed("\(name) is not an object") }
        let extra = Set(d.keys).subtracting(keys[name] ?? [])
        if !extra.isEmpty { throw RuleLoadError.malformed("\(name) has unknown keys: \(extra.sorted().joined(separator: ", "))") }
    }
}
