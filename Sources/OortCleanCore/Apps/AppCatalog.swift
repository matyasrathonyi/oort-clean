// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation
import CoreServices
import Security

/// One app bundle as read from its Info.plist and its code signature. Read-only.
public struct AppBundle: Codable, Sendable, Equatable {
    public var path: String
    public var bundleId: String
    public var name: String
    public var version: String?
    /// The team identifier from the code signature. Nil when unsigned or signed ad hoc.
    public var teamId: String?
    /// Application groups the signature declares, for the app and every bundle inside it.
    public var groupIds: [String]
    /// Identifiers of bundles inside the app: helpers, extensions, login items. Their data is the app's too.
    public var nestedIds: [String]
    /// Executable names of the app and the bundles inside it.
    public var executables: [String]
    public var fromAppStore: Bool
    /// The app carries a system extension. macOS turns it off when the app goes through Finder.
    public var hasSystemExtension: Bool
    /// This user may move it: the folder it is in and the bundle are writable.
    public var movable: Bool
    /// Why it is not movable: `appManagement` when macOS's App Management protection refuses (EPERM), `owner` when
    /// the file permissions do (another account owns it). Nil when movable.
    public var moveBlock: String?
    public var identity: ItemIdentity

    public var allIds: [String] { [bundleId] + nestedIds }

    public init(path: String, bundleId: String, name: String, version: String?, teamId: String?, groupIds: [String], nestedIds: [String], executables: [String], fromAppStore: Bool, hasSystemExtension: Bool, movable: Bool, moveBlock: String?, identity: ItemIdentity) {
        self.path = path; self.bundleId = bundleId; self.name = name; self.version = version; self.teamId = teamId; self.groupIds = groupIds; self.nestedIds = nestedIds; self.executables = executables; self.fromAppStore = fromAppStore; self.hasSystemExtension = hasSystemExtension; self.movable = movable; self.moveBlock = moveBlock; self.identity = identity
    }
}

/// Reads app bundles. No AppKit, no prompt: it reads Info.plist files and code signatures and lists two folders.
public enum AppBundleReader {
    /// The apps directly in each app folder, and one level down inside plain folders (`/Applications/Utilities`).
    public static func list(folders: [String]) -> [String] {
        var out: [String] = []
        for f in folders {
            FolderOpens.willOpen(f)
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: f) else { continue }
            for n in names.sorted() where !n.hasPrefix(".") {
                let p = f + "/" + n
                guard let st = lstatItem(p), st.st_mode & S_IFMT == S_IFDIR else { continue }
                if n.hasSuffix(".app") { out.append(p); continue }
                // A plain folder of apps. Packages and libraries are not entered.
                if ProtectedPlaces.isLibrary(name: n) { continue }
                FolderOpens.willOpen(p)
                for m in ((try? FileManager.default.contentsOfDirectory(atPath: p)) ?? []).sorted() where m.hasSuffix(".app") {
                    let q = p + "/" + m
                    if let s = lstatItem(q), s.st_mode & S_IFMT == S_IFDIR { out.append(q) }
                }
            }
        }
        return out
    }

    /// `read` for each path, side by side, in the paths' order. Unreadable bundles are left out.
    public static func readAll(_ paths: [String], signer: Signer = { signing($0) }) -> [AppBundle] {
        ParallelMap.map(paths, width: 8) { read($0, signer: signer) }.compactMap { $0 }
    }

    /// The bundles `readAll` gave without signatures (a signer that reads nothing), with their signatures read now,
    /// side by side: the same bundles `readAll` with `signer` gives.
    public static func signedAll(_ bundles: [AppBundle], signer: Signer = { signing($0) }) -> [AppBundle] {
        ParallelMap.map(bundles, width: 8) { signed($0, signer: signer) }
    }

    /// One bundle's team and application groups, as `read` reads them: the app's signature, then each bundle inside
    /// it that has an Info.plist.
    static func signed(_ b: AppBundle, signer: Signer) -> AppBundle {
        let sig = signer(b.path)
        var groups = sig.groups
        for n in nestedBundles(b.path) where plist(n + "/Contents/Info.plist") ?? plist(n + "/Info.plist") != nil {
            groups += signer(n).groups
        }
        var out = b
        out.teamId = sig.team
        out.groupIds = Array(Set(groups)).sorted()
        return out
    }

    /// An Info.plist, read with a size bound (`SmallFile`).
    static func plist(_ path: String) -> [String: Any]? { SmallFile.plist(path, max: SmallFile.infoPlistMax) }

    /// The identifier an Info.plist names, or nil.
    public static func bundleId(of bundle: String) -> String? {
        plist(bundle + "/Contents/Info.plist")?["CFBundleIdentifier"] as? String
    }

    public typealias Signer = @Sendable (String) -> (team: String?, groups: [String])

    public static func read(_ path: String, signer: Signer = { signing($0) }) -> AppBundle? {
        guard let info = plist(path + "/Contents/Info.plist"), let id = info["CFBundleIdentifier"] as? String, !id.isEmpty,
              let st = lstatItem(path) else { return nil }
        let file = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let name = (info["CFBundleDisplayName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (info["CFBundleName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? file
        var groups: [String] = []
        var team: String? = nil
        var nested: [String] = []
        var exes: [String] = []
        if let e = info["CFBundleExecutable"] as? String { exes.append(e) }
        let sig = signer(path)
        team = sig.team; groups += sig.groups
        for b in nestedBundles(path) {
            guard let i = plist(b + "/Contents/Info.plist") ?? plist(b + "/Info.plist") else { continue }
            if let n = i["CFBundleIdentifier"] as? String, !n.isEmpty, n != id { nested.append(n) }
            if let e = i["CFBundleExecutable"] as? String { exes.append(e) }
            groups += signer(b).groups
        }
        let parent = (path as NSString).deletingLastPathComponent
        var block: String? = nil
        if access(parent, W_OK) != 0 { block = errno == EPERM ? "appManagement" : "owner" }
        else if access(path, W_OK) != 0 { block = errno == EPERM ? "appManagement" : "owner" }
        return AppBundle(path: path, bundleId: id, name: name, version: info["CFBundleShortVersionString"] as? String,
                         teamId: team, groupIds: Array(Set(groups)).sorted(), nestedIds: Array(Set(nested)).sorted(),
                         executables: Array(Set(exes)).sorted(),
                         fromAppStore: lstatItem(path + "/Contents/_MASReceipt/receipt") != nil,
                         hasSystemExtension: !((try? FileManager.default.contentsOfDirectory(atPath: path + "/Contents/Library/SystemExtensions")) ?? []).isEmpty,
                         movable: block == nil, moveBlock: block,
                         identity: ItemIdentity(st))
    }

    /// Bundles inside an app where helpers, extensions and login items live. Two levels deep at most.
    static func nestedBundles(_ app: String) -> [String] {
        let places = ["Contents/PlugIns", "Contents/Library/LoginItems", "Contents/XPCServices", "Contents/Helpers",
                      "Contents/Library/LaunchServices", "Contents/Library/SystemExtensions", "Contents/Frameworks"]
        var out: [String] = []
        for p in places {
            let dir = app + "/" + p
            for n in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] {
                let ext = (n as NSString).pathExtension
                guard ["app", "appex", "xpc", "systemextension"].contains(ext) else { continue }
                out.append(dir + "/" + n)
                if ext == "app" {
                    for q in ["Contents/PlugIns", "Contents/XPCServices"] {
                        for m in (try? FileManager.default.contentsOfDirectory(atPath: dir + "/" + n + "/" + q)) ?? []
                        where ["appex", "xpc"].contains((m as NSString).pathExtension) {
                            out.append(dir + "/" + n + "/" + q + "/" + m)
                        }
                    }
                }
            }
        }
        return out
    }

    /// The team identifier and the application groups of a signed bundle. Reads the signature only; checks nothing.
    public static func signing(_ path: String) -> (team: String?, groups: [String]) {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else { return (nil, []) }
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation | kSecCSRequirementInformation)
        guard SecCodeCopySigningInformation(code, flags, &info) == errSecSuccess, let d = info as? [String: Any] else { return (nil, []) }
        let team = d[kSecCodeInfoTeamIdentifier as String] as? String
        let ent = d[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        let groups = (ent?["com.apple.security.application-groups"] as? [String]) ?? []
        return (team, groups)
    }
}

/// The record macOS keeps inside each container, naming who it belongs to.
public enum ContainerMetadata {
    public static let fileName = ".com.apple.containermanagerd.metadata.plist"

    /// The identifier a container's own metadata names, or nil when it cannot be read.
    public static func identifier(_ container: String) -> String? {
        SmallFile.plist(container + "/" + fileName, max: SmallFile.infoPlistMax)?["MCMMetadataIdentifier"] as? String
    }
}

/// What a launch agent's plist says about the program it starts.
public struct LaunchAgentFacts: Sendable, Equatable {
    public var label: String?
    public var programs: [String]
    public var associated: [String]
    /// `RunAtLoad` is true: launchd starts it when it loads the plist, at login for an agent.
    public var runAtLoad = false
    /// `KeepAlive` is true or holds conditions: launchd starts it again when it stops.
    public var keepAlive = false
    /// `Disabled` is true in the plist itself.
    public var disabled = false
    /// The program the plist starts: `Program`, else the first of `ProgramArguments` (launchd(8) reads them so).
    public var program: String?
    /// `BundleProgram`: a path inside the app that registered the plist (only for plists an app registers with the system).
    public var bundleProgram: String?
    /// `ProgramArguments`, the program first.
    public var arguments: [String] = []

    public init(label: String?, programs: [String], associated: [String]) {
        self.label = label; self.programs = programs; self.associated = associated
    }

    /// Reads at most `SmallFile.plistMax` bytes from a regular file, never through a link at its last part.
    public static func read(_ path: String) -> LaunchAgentFacts? {
        guard let p = SmallFile.plist(path) else { return nil }
        var programs: [String] = []
        if let s = p["Program"] as? String { programs.append(s) }
        if let a = p["ProgramArguments"] as? [String], let f = a.first { programs.append(f) }
        if let s = p["BundleProgram"] as? String { programs.append(s) }
        var f = LaunchAgentFacts(label: p["Label"] as? String, programs: programs,
                                 associated: (p["AssociatedBundleIdentifiers"] as? [String]) ?? (p["AssociatedBundleIdentifiers"] as? String).map { [$0] } ?? [])
        f.runAtLoad = (p["RunAtLoad"] as? Bool) == true
        if let k = p["KeepAlive"] as? Bool { f.keepAlive = k } else if p["KeepAlive"] is [String: Any] { f.keepAlive = true }
        f.disabled = (p["Disabled"] as? Bool) == true
        f.program = (p["Program"] as? String) ?? (p["ProgramArguments"] as? [String])?.first
        f.bundleProgram = p["BundleProgram"] as? String
        f.arguments = (p["ProgramArguments"] as? [String]) ?? []
        return f
    }

    /// True when the plist names one of the identifiers or a program inside the app.
    public func names(ids: [String], appPath: String) -> Bool {
        if let l = label, ids.contains(l) { return true }
        if associated.contains(where: ids.contains) { return true }
        return programs.contains { isSameOrUnder($0, appPath) }
    }
}

/// What Launch Services knows. Asks for nothing.
public enum LaunchServicesLookup {
    /// Every copy of an app with this identifier that Launch Services has registered, wherever it is.
    public static func paths(bundleId: String) -> [String] {
        guard let arr = LSCopyApplicationURLsForBundleIdentifier(bundleId as CFString, nil)?.takeRetainedValue() as? [URL] else { return [] }
        return arr.map(\.path)
    }

    /// The live answers for the Apps tab: running apps from the process list, other copies from Launch Services.
    public static func reader(rules: AppRuleSet, home: String, fullDiskAccess: Bool) -> AppsReader {
        let snap = ProcessSnapshot.take(openFiles: false)
        let running = snap.map { s in (ids: Set(s.processes.compactMap(\.bundleId)), executables: s.processes.map(\.executable)) }
        var r = AppsReader(rules: rules, home: home, fullDiskAccess: fullDiskAccess, running: running)
        r.installedElsewhere = { paths(bundleId: $0) }
        return r
    }
}
