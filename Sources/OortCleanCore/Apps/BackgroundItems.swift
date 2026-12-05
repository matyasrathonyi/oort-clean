// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// What starts at login or runs in the background, read only from files any app may read without a prompt: the
// launch agent and daemon folders and the background parts inside app bundles. Never macOS's Background Task
// Management store or the tool that dumps it (both ask for an administrator), never anything that asks for a
// permission. Nothing here changes anything.

import Darwin
import Foundation
import Security

/// Who signed a program, read from its code signature without checking it.
public struct CodeSigner: Codable, Sendable, Equatable {
    /// The team identifier. Nil for Apple's own code and for unsigned or ad hoc code.
    public var teamId: String?
    /// The developer's name from the signing certificate ("Example Inc"), or "Apple", or "the App Store".
    public var name: String?
    /// The leaf certificate is Apple's own software signing certificate, or the code is a platform binary.
    public var apple: Bool

    public init(teamId: String?, name: String?, apple: Bool) { self.teamId = teamId; self.name = name; self.apple = apple }

    /// Reads the signature of a bundle or a program. Nil when it has none. Checks nothing, so it reads only the
    /// signature, never the whole bundle.
    public static func read(_ path: String) -> CodeSigner? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let d = info as? [String: Any] else { return nil }
        let team = d[kSecCodeInfoTeamIdentifier as String] as? String
        let certs = (d[kSecCodeInfoCertificates as String] as? [SecCertificate]) ?? []
        guard let leaf = certs.first else { return team.map { CodeSigner(teamId: $0, name: nil, apple: false) } }
        let summary = (SecCertificateCopySubjectSummary(leaf) as String?) ?? ""
        // A platform binary carries a platform identifier; only Apple signs those.
        let platform = d[kSecCodeInfoPlatformIdentifier as String] != nil
        return CodeSigner(teamId: team, name: developerName(summary), apple: appleLeaves.contains(summary) || platform)
    }

    /// The names of Apple's own leaf certificates: "macOS Software Signing" on macOS 27 (read with codesign on 27.2),
    /// "Software Signing" before.
    static let appleLeaves: Set<String> = ["Software Signing", "macOS Software Signing"]

    /// "Developer ID Application: Example Inc (TEAM123456)" reads "Example Inc".
    static func developerName(_ summary: String) -> String? {
        if appleLeaves.contains(summary) { return "Apple" }
        if summary == "Apple Mac OS Application Signing" { return "the App Store" }
        var s = summary
        for p in ["Developer ID Application: ", "Apple Development: ", "Apple Distribution: ", "Mac Developer: ", "3rd Party Mac Developer Application: "]
        where s.hasPrefix(p) { s = String(s.dropFirst(p.count)) }
        if let open = s.range(of: " (", options: .backwards), s.hasSuffix(")") { s = String(s[..<open.lowerBound]) }
        return s.isEmpty ? nil : s
    }
}

/// One thing that starts at login or runs in the background.
public struct BackgroundItem: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// A plist in the person's `~/Library/LaunchAgents`.
        case yourAgent
        /// A plist in `/Library/LaunchAgents`: runs for every user who logs in.
        case everyUserAgent
        /// A plist in `/Library/LaunchDaemons`: runs as the system, without anyone logged in.
        case daemon
        /// An app inside an app's `Contents/Library/LoginItems`: the app turns it on with ServiceManagement.
        case appLoginItem
        /// A plist inside an app's `Contents/Library/LaunchAgents`.
        case appAgent
        /// A plist inside an app's `Contents/Library/LaunchDaemons`.
        case appDaemon
    }

    /// Whether the program a plist names is on this Mac.
    public enum Program: String, Codable, Sendable {
        case present
        /// The path is absolute and nothing is there.
        case missing
        /// Not looked at: on another volume, in a place macOS guards, a bare name, or the check was refused.
        case notChecked
        /// The plist names no program.
        case none
    }

    public var kind: Kind
    /// The plist, or the login item's bundle.
    public var path: String
    /// The plist's `Label`, or the login item's bundle identifier.
    public var label: String?
    /// What a person reads: the login item's name, else the program's name, else the label, else the file's name.
    public var name: String
    /// The program it starts, as the plist names it (inside the app for `BundleProgram`).
    public var program: String?
    public var programState: Program
    /// Starts at login (an agent) or at startup (a daemon): `RunAtLoad` or `KeepAlive`.
    public var startsByItself: Bool
    /// `Disabled` is true in its plist.
    public var disabledInPlist: Bool
    /// Who signed its program. Nil when unsigned, missing, or the program is a macOS tool that runs something else.
    public var signer: CodeSigner?
    /// The program is one of macOS's own tools (a shell, an interpreter) that runs what the plist gives it.
    public var runsMacOSTool: Bool
    /// The installed app it belongs to, and the evidence.
    public var appPath: String?
    public var appName: String?
    public var appBundleId: String?
    public var belongsBecause: String?
    /// `AssociatedBundleIdentifiers`: the apps System Settings shows it under.
    public var associated: [String]
    /// Left by an app that is no longer on this Mac, and why oort clean thinks so. Nil otherwise.
    public var leftover: String?
    /// Why oort clean leaves it alone and never offers to turn it off or remove it. Nil when nothing forbids it.
    public var leaveAlone: String?
    /// launchd keeps it turned off in this user's session (`print-disabled`). Nil when not read: the command-line
    /// tool and the MCP server start no program, so they do not know.
    public var turnedOff: Bool?

    public var id: String { path }

    public init(kind: Kind, path: String, label: String?, name: String, program: String?, programState: Program, startsByItself: Bool,
                disabledInPlist: Bool, signer: CodeSigner?, runsMacOSTool: Bool, appPath: String?, appName: String?, appBundleId: String?,
                belongsBecause: String?, associated: [String], leftover: String?, leaveAlone: String?) {
        self.kind = kind; self.path = path; self.label = label; self.name = name; self.program = program; self.programState = programState
        self.startsByItself = startsByItself; self.disabledInPlist = disabledInPlist; self.signer = signer; self.runsMacOSTool = runsMacOSTool
        self.appPath = appPath; self.appName = appName; self.appBundleId = appBundleId; self.belongsBecause = belongsBecause
        self.associated = associated; self.leftover = leftover; self.leaveAlone = leaveAlone
    }

    /// Inside an app bundle: it runs only once the app turns it on.
    public var insideApp: Bool { [.appLoginItem, .appAgent, .appDaemon].contains(kind) }

    /// How it runs, in a few words.
    public var how: String {
        switch kind {
        case .appLoginItem: return "Login item"
        case .appAgent: return "Background part"
        case .appDaemon: return "System part"
        case .yourAgent, .everyUserAgent:
            if turnedOff == true { return "Turned off" }
            if disabledInPlist { return "Turned off in its plist" }
            return startsByItself ? "Starts at login" : "Runs when asked"
        case .daemon:
            if disabledInPlist { return "Turned off in its plist" }
            return startsByItself ? "Starts with the Mac" : "Runs when asked"
        }
    }

    /// Where it lives, in a few words.
    public var whereFrom: String {
        switch kind {
        case .yourAgent: return "Yours, in your Library"
        case .everyUserAgent: return "For every user, in the Mac's Library"
        case .daemon: return "For the whole Mac, in the Mac's Library"
        case .appLoginItem, .appAgent, .appDaemon: return "Inside the app"
        }
    }
}

public struct BackgroundReport: Codable, Sendable, Equatable {
    public var rulesVersion: String?
    /// Leftovers of removed apps first, then by app name, then items tied to no app.
    public var items: [BackgroundItem]
    public var seconds: Double

    public init(rulesVersion: String?, items: [BackgroundItem], seconds: Double) {
        self.rulesVersion = rulesVersion; self.items = items; self.seconds = seconds
    }

    public var leftovers: [BackgroundItem] { items.filter { $0.leftover != nil } }

    /// The items of one installed app, by its path.
    public func items(ofApp path: String) -> [BackgroundItem] { items.filter { $0.appPath == path } }

    /// The line an app's page shows, or nil when nothing of the app runs in the background.
    public func line(ofApp path: String) -> String? { Self.line(items(ofApp: path)) }

    public static func line(_ items: [BackgroundItem]) -> String? {
        let installed = items.filter { !$0.insideApp && !$0.disabledInPlist && $0.turnedOff != true }
        if installed.contains(where: { $0.kind != .daemon && $0.startsByItself }) { return "Starts at login" }
        if !installed.isEmpty { return "Runs in the background" }
        if items.contains(where: \.insideApp) { return "Can run in the background when you turn it on in the app" }
        return nil
    }
}

/// Reads what starts at login or runs in the background. Read-only, and asks for nothing.
public struct BackgroundReader: Sendable {
    public var home: String
    /// Nil when the app rules did not load: then every item is left alone (fail closed).
    public var rules: AppRuleSet?
    /// The installed apps, as the Apps tab read them.
    public var apps: [AppBundle]
    /// Put before `/Library`. Empty for the real Mac; a temporary folder in tests.
    public var systemRoot = ""
    /// Reads a code signature. Tests give fixed answers.
    public var signer: @Sendable (String) -> CodeSigner? = { CodeSigner.read($0) }
    /// Where Launch Services knows an app with this identifier. Injected, as in `AppsReader`.
    public var installedElsewhere: @Sendable (String) -> [String] = { _ in [] }
    /// Labels launchd keeps turned off in this user's session, read by the app (`BackgroundControlling`). Nil: not known.
    public var disabledLabels: Set<String>? = nil

    public init(home: String, rules: AppRuleSet?, apps: [AppBundle]) { self.home = home; self.rules = rules; self.apps = apps }

    /// Folders of macOS's own tools. A plist that starts one of them runs something else with it, so the tool's
    /// signature says nothing about who made the item.
    static let macOSToolFolders = ["/bin", "/sbin", "/usr/bin", "/usr/sbin", "/usr/libexec", "/System"]

    public static let rulesMissing = "oort clean's list of what to leave alone did not load, so it leaves everything alone."
    public static let systemExtensionNote = "Its app has a system extension, such as a network filter, a VPN or security software."
    public static let ownNote = "This is oort clean's own."

    public func read() -> BackgroundReport {
        let t0 = Date()
        var items: [BackgroundItem] = []
        let folders: [(String, BackgroundItem.Kind)] = [
            (home + "/Library/LaunchAgents", .yourAgent),
            (systemRoot + "/Library/LaunchAgents", .everyUserAgent),
            (systemRoot + "/Library/LaunchDaemons", .daemon),
        ]
        for (dir, kind) in folders {
            for n in Self.plists(in: dir) {
                if let i = plistItem(dir + "/" + n, kind: kind, app: nil) { items.append(i) }
            }
        }
        for a in apps {
            let c = a.path + "/Contents/Library"
            for n in Self.children(c + "/LoginItems") where n.hasSuffix(".app") {
                if let i = loginItem(c + "/LoginItems/" + n, app: a) { items.append(i) }
            }
            for (sub, kind) in [("LaunchAgents", BackgroundItem.Kind.appAgent), ("LaunchDaemons", .appDaemon)] {
                for n in Self.plists(in: c + "/" + sub) {
                    if let i = plistItem(c + "/" + sub + "/" + n, kind: kind, app: a) { items.append(i) }
                }
            }
        }
        items.sort(by: Self.order)
        return BackgroundReport(rulesVersion: rules?.rulesVersion, items: items, seconds: Date().timeIntervalSince(t0))
    }

    /// Leftovers first, then by app name, then items tied to no app, each group by name.
    static func order(_ a: BackgroundItem, _ b: BackgroundItem) -> Bool {
        func rank(_ i: BackgroundItem) -> Int { i.leftover != nil ? 0 : i.appName != nil ? 1 : 2 }
        if rank(a) != rank(b) { return rank(a) < rank(b) }
        let an = a.appName ?? "", bn = b.appName ?? ""
        if an != bn { return an.localizedStandardCompare(bn) == .orderedAscending }
        if a.name != b.name { return a.name.localizedStandardCompare(b.name) == .orderedAscending }
        return a.path < b.path
    }

    static func children(_ dir: String) -> [String] {
        FolderOpens.willOpen(dir)
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
    }

    /// Regular `.plist` files in a folder. A link is not followed.
    static func plists(in dir: String) -> [String] {
        children(dir).filter { n in
            guard n.hasSuffix(".plist"), let st = lstatItem(dir + "/" + n) else { return false }
            return st.st_mode & S_IFMT == S_IFREG
        }
    }

    // MARK: one item

    func plistItem(_ path: String, kind: BackgroundItem.Kind, app inside: AppBundle?) -> BackgroundItem? {
        guard let f = LaunchAgentFacts.read(path) else { return nil }
        var program = f.program
        if program == nil, let bp = f.bundleProgram, let a = inside { program = a.path + "/" + bp }
        let state = program.map { programState($0) } ?? .none
        let tool = program.map(Self.isMacOSTool) ?? false
        let signed: CodeSigner? = (state == .present && !tool) ? program.flatMap(signer) : nil
        let file = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let owner = inside.map { (app: $0, because: "It is inside the app.") } ?? owner(label: f.label, associated: f.associated, program: program)
        // A person reads the program's name; the label when the program is a macOS tool or not named.
        let progName = program.flatMap { tool ? nil : ($0 as NSString).lastPathComponent }.flatMap { $0.isEmpty ? nil : $0 }
        var item = BackgroundItem(kind: kind, path: path, label: f.label, name: progName ?? f.label ?? file, program: program, programState: state,
                                  startsByItself: f.runAtLoad || f.keepAlive, disabledInPlist: f.disabled, signer: signed,
                                  runsMacOSTool: tool, appPath: owner?.app.path, appName: owner?.app.name, appBundleId: owner?.app.bundleId,
                                  belongsBecause: owner?.because, associated: f.associated, leftover: nil, leaveAlone: nil)
        item.leaveAlone = leaveAlone(item, app: owner?.app)
        if item.leaveAlone == nil, inside == nil { item.leftover = leftover(item) }
        // Only this user's own agents live in the session domain that list describes.
        if kind == .yourAgent, let d = disabledLabels, let l = f.label { item.turnedOff = d.contains(l) }
        return item
    }

    func loginItem(_ path: String, app: AppBundle) -> BackgroundItem? {
        guard let info = AppBundleReader.plist(path + "/Contents/Info.plist") else { return nil }
        let id = info["CFBundleIdentifier"] as? String
        let file = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let name = (info["CFBundleDisplayName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (info["CFBundleName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? file
        let exe = (info["CFBundleExecutable"] as? String).map { path + "/Contents/MacOS/" + $0 }
        var item = BackgroundItem(kind: .appLoginItem, path: path, label: id, name: name, program: exe,
                                  programState: exe.map { programState($0) } ?? .none, startsByItself: false, disabledInPlist: false,
                                  signer: signer(path), runsMacOSTool: false, appPath: app.path, appName: app.name, appBundleId: app.bundleId,
                                  belongsBecause: "It is inside the app.", associated: [], leftover: nil, leaveAlone: nil)
        item.leaveAlone = leaveAlone(item, app: app)
        return item
    }

    /// The installed app a plist belongs to, by evidence only: its program is inside the app, it names the app in
    /// `AssociatedBundleIdentifiers`, or its label is the app's identifier or that of a bundle inside it.
    func owner(label: String?, associated: [String], program: String?) -> (app: AppBundle, because: String)? {
        if let p = program, let a = apps.first(where: { isSameOrUnder(p, $0.path) }) { return (a, "Its program is inside the app.") }
        if let a = apps.first(where: { app in associated.contains(where: app.allIds.contains) }) { return (a, "Its plist names the app.") }
        if let l = label, let a = apps.first(where: { $0.allIds.contains(l) }) { return (a, "Its label is the app's identifier.") }
        return nil
    }

    func programState(_ p: String) -> BackgroundItem.Program { Self.programState(p, home: home) }

    public static func programState(_ p: String, home: String) -> BackgroundItem.Program {
        guard p.hasPrefix("/") else { return .notChecked }
        // Another volume may be unplugged; a guarded place may ask; a cloud folder may download.
        if p.hasPrefix("/Volumes/") || ProtectedPlaces.isProtected(p, home: home) || CloudPlaces.containsCloudComponent(p) { return .notChecked }
        var st = stat()
        if lstat(p, &st) == 0 { return .present }
        let e = errno
        return e == ENOENT || e == ENOTDIR ? .missing : .notChecked
    }

    static func isMacOSTool(_ p: String) -> Bool { macOSToolFolders.contains { isSameOrUnder(p, $0) } }

    /// Why oort clean never offers anything for this item, or nil. Fails closed: without the list, everything.
    func leaveAlone(_ i: BackgroundItem, app: AppBundle?) -> String? {
        guard let rules, let groups = rules.backgroundLeaveAlone else { return Self.rulesMissing }
        let ids = [i.label, app?.bundleId].compactMap { $0 } + i.associated + (app?.nestedIds ?? [])
        if ids.contains(where: { $0.lowercased().hasPrefix("com.oortdrive.clean") }) { return Self.ownNote }
        for g in groups where ids.contains(where: g.matches) || g.matches(program: i.program) { return g.why }
        if ids.contains(where: rules.neverOffered), let apple = groups.first(where: { $0.kind == "apple" }) { return apple.why }
        // An Apple signature on a program that is not one of macOS's tools: an app can register Apple's binaries, so
        // it is never taken as the app's own.
        if i.signer?.apple == true, let apple = groups.first(where: { $0.kind == "apple" }) { return apple.why }
        if app?.hasSystemExtension == true { return Self.systemExtensionNote }
        return nil
    }

    /// Left by a removed app: one of the person's own agents whose program is gone, which no installed app names,
    /// and which Launch Services knows nowhere else. Never one oort clean leaves alone.
    func leftover(_ i: BackgroundItem) -> String? {
        guard i.kind == .yourAgent || i.kind == .everyUserAgent || i.kind == .daemon else { return nil }
        guard i.programState == .missing, i.appPath == nil else { return nil }
        for id in ([i.label].compactMap { $0 } + i.associated) {
            let elsewhere = installedElsewhere(id).filter { !$0.contains("/.Trash/") && !$0.contains("/.Trashes/") && lstatItem($0) != nil }
            if !elsewhere.isEmpty { return nil }
        }
        return "The program it starts is no longer on this Mac, and no installed app names it."
    }

    // MARK: live

    /// The live reader: the apps in the app folders, read again, and Launch Services for other copies.
    public static func live(home: String, rules: AppRuleSet?, apps: [AppBundle]? = nil) -> BackgroundReader {
        let bundles = apps ?? AppBundleReader.list(folders: (rules ?? fallbackFolders).appFolderPaths(home: home)).compactMap { AppBundleReader.read($0) }
        var r = BackgroundReader(home: home, rules: rules, apps: bundles)
        r.installedElsewhere = { LaunchServicesLookup.paths(bundleId: $0) }
        return r
    }

    /// Only for finding apps when the rules did not load: then every item is left alone anyway.
    static let fallbackFolders = AppRuleSet(schemaVersion: 1, rulesVersion: "", appFolders: [.init(path: "/Applications", scope: .absolute), .init(path: "Applications", scope: .home)],
                                            neverOfferedPrefixes: ["com.apple."], neverLeftoverSuffixes: [], places: [], backgroundLeaveAlone: nil)
}
