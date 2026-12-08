// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// What starts at login or runs in the background, read only from files any app may read without a prompt: the
// launch agent and daemon folders and the background parts inside app bundles. Never macOS's Background Task
// Management store or the tool that dumps it (both ask for an administrator), never anything that asks for a
// permission. Nothing here changes anything.

import Darwin
import Foundation
import Security

/// Who signed a program, from a code signature that macOS's Security framework checked.
public struct CodeSigner: Codable, Sendable, Equatable {
    /// The team identifier. Nil for Apple's own code.
    public var teamId: String?
    /// The developer's name from the signing certificate ("Example Inc"), or "Apple", or "the App Store".
    public var name: String?
    /// The signature is Apple's own: it meets the requirement `anchor apple`.
    public var apple: Bool

    public init(teamId: String?, name: String?, apple: Bool) { self.teamId = teamId; self.name = name; self.apple = apple }

    /// Reads and checks the signature of a bundle or a program, at the path given: the caller resolves links first
    /// (`SafePath`). Nil when it has none, or when it does not chain to Apple's root (`anchor apple generic`: Apple's
    /// own, Developer ID, the App Store), so a self-made certificate never names anyone. `apple` only for code that
    /// meets `anchor apple`. The executable is checked; a bundle's other files are not read.
    public static func read(_ path: String) -> CodeSigner? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        // Checked on this Mac only: no network look for revocation (`kSecCSNoNetworkAccess`, 1 << 29 in CSCommon.h,
        // which Swift does not import by name).
        let flags = SecCSFlags(rawValue: kSecCSDoNotValidateResources | (1 << 29))
        guard meets(code, "anchor apple generic", flags) else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let d = info as? [String: Any] else { return nil }
        let team = d[kSecCodeInfoTeamIdentifier as String] as? String
        let certs = (d[kSecCodeInfoCertificates as String] as? [SecCertificate]) ?? []
        let summary = certs.first.flatMap { SecCertificateCopySubjectSummary($0) as String? } ?? ""
        let apple = meets(code, "anchor apple", flags)
        return CodeSigner(teamId: team, name: apple ? "Apple" : developerName(summary), apple: apple)
    }

    static func meets(_ code: SecStaticCode, _ requirement: String, _ flags: SecCSFlags) -> Bool {
        var req: SecRequirement?
        guard SecRequirementCreateWithString(requirement as CFString, [], &req) == errSecSuccess, let req else { return false }
        return SecStaticCodeCheckValidity(code, flags, req) == errSecSuccess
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
        /// Not looked at: on another volume, a bare name, outside its app, or the check was refused.
        case notChecked
        /// In a place oort clean does not read: a folder macOS guards with a prompt, a cloud folder, or a file not
        /// downloaded, as written or through a link. Nothing there was opened, stat'd or read.
        case notRead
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
    /// The program, with links followed, is one of macOS's own tools (a shell, an interpreter) that runs what the
    /// plist gives it, or a copy of a macOS program kept outside macOS's own folders.
    public var runsMacOSTool: Bool
    /// What such a tool is given to run: the tool's name and its arguments, cut to `BackgroundItem.maxText`.
    public var runs: String?
    /// Another plist or login item oort clean read uses the same label. launchd keeps one job per label, so oort
    /// clean never stops or turns off this one: a removed app's plist is only removed as a file.
    public var sameLabel = false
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

    /// Text from a plist shown on a page is cut to this many characters.
    public static let maxText = 300
    public static let sameLabelNote = "Another background item uses the same name."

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
            return startsByItself ? "Starts at login" : "Starts when asked"
        case .daemon:
            if disabledInPlist { return "Turned off in its plist" }
            return startsByItself ? "Starts with the Mac" : "Starts when asked"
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
        let homes = SafePath.homes(home)
        var items: [BackgroundItem] = []
        let folders: [(String, BackgroundItem.Kind)] = [
            (home + "/Library/LaunchAgents", .yourAgent),
            (systemRoot + "/Library/LaunchAgents", .everyUserAgent),
            (systemRoot + "/Library/LaunchDaemons", .daemon),
        ]
        for (dir, kind) in folders where Self.folder(dir, inside: nil, homes: homes) != nil {
            for n in Self.plists(in: dir) {
                if let i = plistItem(dir + "/" + n, kind: kind, app: nil, homes: homes) { items.append(i) }
            }
        }
        for a in apps {
            // A linked `Contents/Library` (or a folder in it) that leads out of the app is not read.
            guard case .real(let appReal) = SafePath.resolve(a.path, homes: homes) else { continue }
            let c = a.path + "/Contents/Library"
            if Self.folder(c + "/LoginItems", inside: appReal, homes: homes) != nil {
                for n in Self.children(c + "/LoginItems") where n.hasSuffix(".app") {
                    if let i = loginItem(c + "/LoginItems/" + n, app: a, appReal: appReal, homes: homes) { items.append(i) }
                }
            }
            for (sub, kind) in [("LaunchAgents", BackgroundItem.Kind.appAgent), ("LaunchDaemons", .appDaemon)]
            where Self.folder(c + "/" + sub, inside: appReal, homes: homes) != nil {
                for n in Self.plists(in: c + "/" + sub) {
                    if let i = plistItem(c + "/" + sub + "/" + n, kind: kind, app: a, appReal: appReal, homes: homes) { items.append(i) }
                }
            }
        }
        markSameLabels(&items)
        items.sort(by: Self.order)
        return BackgroundReport(rulesVersion: rules?.rulesVersion, items: items, seconds: Date().timeIntervalSince(t0))
    }

    /// launchd keeps one job per label in a domain, and launchctl names the label, not the plist. A label used by
    /// more than one of the items read, or by one of macOS's own agents, marks each of the person's own agents with
    /// it (`sameLabel`). The app checks again with launchd itself at the moment of an action (`BackgroundControl`).
    func markSameLabels(_ items: inout [BackgroundItem]) {
        var count: [String: Int] = [:]
        for i in items { if let l = i.label { count[l, default: 0] += 1 } }
        for k in items.indices where items[k].kind == .yourAgent {
            guard let l = items[k].label else { continue }
            // Looked up by name only for a label launchd uses: never a slash or `..` that could lead elsewhere.
            let system = BackgroundControl.isValidLabel(l) && Self.systemAgentFolders.contains { lstatItem(systemRoot + $0 + "/" + l + ".plist") != nil }
            if count[l, default: 0] > 1 || system {
                items[k].sameLabel = true
            }
        }
    }

    /// Where macOS keeps its own launch agents, named by their labels. Only looked at by name, never read.
    static let systemAgentFolders = ["/System/Library/LaunchAgents", "/System/Cryptexes/App/System/Library/LaunchAgents"]

    /// Leftovers first, then by app name, then items tied to no app, each group by name.
    static func order(_ a: BackgroundItem, _ b: BackgroundItem) -> Bool {
        func rank(_ i: BackgroundItem) -> Int { i.leftover != nil ? 0 : i.appName != nil ? 1 : 2 }
        if rank(a) != rank(b) { return rank(a) < rank(b) }
        let an = a.appName ?? "", bn = b.appName ?? ""
        if an != bn { return an.localizedStandardCompare(bn) == .orderedAscending }
        if a.name != b.name { return a.name.localizedStandardCompare(b.name) == .orderedAscending }
        return a.path < b.path
    }

    /// A folder that is read: its real path, when it leads nowhere guarded and, for a folder inside an app, stays
    /// inside the app (`inside`, the app's real path). Nil otherwise.
    static func folder(_ dir: String, inside: String?, homes: [String]) -> String? {
        guard case .real(let r) = SafePath.resolve(dir, homes: homes) else { return nil }
        if let inside, !isSameOrUnder(r, inside) { return nil }
        return r
    }

    /// More entries than this in one folder are not read.
    static let maxEntries = 1000

    /// The names in a folder, without hidden ones, at most `maxEntries`.
    static func children(_ dir: String) -> [String] {
        FolderOpens.willOpen(dir)
        guard let d = opendir(dir) else { return [] }
        defer { closedir(d) }
        var out: [String] = []
        while out.count < maxEntries, let e = readdir(d) {
            let n = withUnsafeBytes(of: e.pointee.d_name) { raw in
                String(decoding: raw.prefix(Int(e.pointee.d_namlen)), as: UTF8.self)
            }
            if n.hasPrefix(".") { continue }
            out.append(n)
        }
        return out.sorted()
    }

    /// Regular `.plist` files in a folder. A link is not followed.
    static func plists(in dir: String) -> [String] {
        children(dir).filter { n in
            guard n.hasSuffix(".plist"), let st = lstatItem(dir + "/" + n) else { return false }
            return st.st_mode & S_IFMT == S_IFREG
        }
    }

    // MARK: one item

    /// What is known of a program without reading anything in a guarded place.
    struct ProgramLook {
        var state: BackgroundItem.Program
        var tool = false
        var signer: CodeSigner? = nil
        /// The real path, links followed, when it was found.
        var real: String? = nil
    }

    /// Resolves the program, then reads its signature at its real path. A program in macOS's tool folders runs what
    /// its plist gives it, so its signature says nothing about who made the item; an Apple signature on a program
    /// outside macOS's own folders is a copy of a macOS program, and the same. `inside`: a program an app's plist
    /// names (`BundleProgram`) must stay inside the app's real path.
    func lookAt(_ p: String, inside: String?, homes: [String], sign: Bool = true) -> ProgramLook {
        guard p.hasPrefix("/") else { return ProgramLook(state: .notChecked) }
        switch SafePath.resolve(p, homes: homes) {
        case .missing: return ProgramLook(state: .missing)
        case .guarded: return ProgramLook(state: .notRead)
        case .otherVolume, .unreadable: return ProgramLook(state: .notChecked)
        case .real(let r):
            if let inside, !isSameOrUnder(r, inside) { return ProgramLook(state: .notChecked) }
            if Self.isMacOSTool(r) { return ProgramLook(state: .present, tool: true, real: r) }
            guard sign else { return ProgramLook(state: .present, real: r) }
            let s = signer(r)
            if s?.apple == true && !Self.isInMacOS(r) { return ProgramLook(state: .present, tool: true, real: r) }
            return ProgramLook(state: .present, signer: s, real: r)
        }
    }

    func plistItem(_ path: String, kind: BackgroundItem.Kind, app inside: AppBundle?, appReal: String? = nil, homes: [String]? = nil) -> BackgroundItem? {
        let homes = homes ?? SafePath.homes(home)
        guard let f = LaunchAgentFacts.read(path) else { return nil }
        var program = f.program
        var look = ProgramLook(state: .none)
        if program == nil, let bp = f.bundleProgram, let a = inside {
            // `BundleProgram` is inside the app: `..` or a link that leads out of it is not followed.
            program = a.path + "/" + bp
            var real = appReal
            if real == nil, case .real(let r) = SafePath.resolve(a.path, homes: homes) { real = r }
            look = real.map { lookAt(program!, inside: $0, homes: homes) } ?? ProgramLook(state: .notChecked)
        } else if let p = program {
            look = lookAt(p, inside: nil, homes: homes)
        }
        let file = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let owner = inside.map { (app: $0, because: "It is inside the app.") } ?? owner(label: f.label, associated: f.associated, program: program)
        // A person reads the program's name; the label when the program is a macOS tool or not named.
        let progName = program.flatMap { look.tool ? nil : ($0 as NSString).lastPathComponent }.flatMap { $0.isEmpty ? nil : $0 }
        var item = BackgroundItem(kind: kind, path: path, label: f.label, name: progName ?? f.label ?? file, program: program, programState: look.state,
                                  startsByItself: f.runAtLoad || f.keepAlive, disabledInPlist: f.disabled, signer: look.signer,
                                  runsMacOSTool: look.tool, appPath: owner?.app.path, appName: owner?.app.name, appBundleId: owner?.app.bundleId,
                                  belongsBecause: owner?.because, associated: f.associated, leftover: nil, leaveAlone: nil)
        // Described by what it runs: the tool, by its real name, and what it is given.
        if look.tool, let p = look.real ?? program {
            item.runs = Self.shown(([(p as NSString).lastPathComponent] + f.arguments.dropFirst()).joined(separator: " "))
        }
        item.leaveAlone = leaveAlone(item, app: owner?.app)
        if item.leaveAlone == nil, inside == nil { item.leftover = leftover(item, homes: homes) }
        // Only this user's own agents live in the session domain that list describes.
        if kind == .yourAgent, let d = disabledLabels, let l = f.label { item.turnedOff = d.contains(l) }
        return item
    }

    /// Text from a plist as a page shows it: control characters gone, at most `BackgroundItem.maxText` characters.
    public static func shown(_ s: String) -> String {
        let clean = String(String.UnicodeScalarView(s.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }))
        return clean.count > BackgroundItem.maxText ? String(clean.prefix(BackgroundItem.maxText - 1)) + "…" : clean
    }

    func loginItem(_ path: String, app: AppBundle, appReal: String, homes: [String]) -> BackgroundItem? {
        // A link, or a bundle whose Info.plist or executable leads out of it, is not read.
        guard let st = lstatItem(path), st.st_mode & S_IFMT == S_IFDIR, let real = Self.folder(path, inside: appReal, homes: homes),
              Self.folder((path as NSString).appendingPathComponent("Contents"), inside: real, homes: homes) != nil,
              let info = AppBundleReader.plist(path + "/Contents/Info.plist") else { return nil }
        let id = info["CFBundleIdentifier"] as? String
        let file = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let name = (info["CFBundleDisplayName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (info["CFBundleName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? file
        let exe = (info["CFBundleExecutable"] as? String).map { path + "/Contents/MacOS/" + $0 }
        let look = exe.map { lookAt($0, inside: real, homes: homes, sign: false) } ?? ProgramLook(state: .none)
        var item = BackgroundItem(kind: .appLoginItem, path: path, label: id, name: name, program: exe,
                                  programState: look.state, startsByItself: false, disabledInPlist: false,
                                  signer: look.state == .present ? signer(real) : nil, runsMacOSTool: false, appPath: app.path, appName: app.name, appBundleId: app.bundleId,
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

    /// Whether a program is on this Mac, found without looking inside a guarded place (`SafePath`).
    public static func programState(_ p: String, home: String) -> BackgroundItem.Program {
        guard p.hasPrefix("/") else { return .notChecked }
        switch SafePath.resolve(p, home: home) {
        case .real: return .present
        case .missing: return .missing
        case .guarded: return .notRead
        case .otherVolume, .unreadable: return .notChecked
        }
    }

    /// A removed app's agent may still be removed: its plist names `label` and a program that is still gone. The
    /// Apps engine checks the same again before the plist moves (`launchAgentProgramGone`).
    public static func programStillGone(plist: String, label: String, home: String) -> Bool {
        guard let f = LaunchAgentFacts.read(plist), f.label == label, f.bundleProgram == nil, let p = f.program else { return false }
        return programState(p, home: home) == .missing
    }

    static func isMacOSTool(_ p: String) -> Bool { macOSToolFolders.contains { isSameOrUnder(p, $0) } }

    /// macOS's own folders, where an Apple signature is Apple's own program and not a copy.
    static func isInMacOS(_ p: String) -> Bool {
        ["/System", "/usr", "/bin", "/sbin", "/Library/Apple"].contains { isSameOrUnder(p, $0) } && !isSameOrUnder(p, "/usr/local")
    }

    public static let appleNameNote = "Its label starts with com.apple, and it is not in your own folder."

    /// Why oort clean never offers anything for this item, or nil. Fails closed: without the list, everything.
    /// "Made by Apple" only on evidence: a plist in macOS's own folder, or a program Apple signed (checked) that is
    /// not one of macOS's tools and not a copy. A `com.apple` label proves nothing: in the person's own folder it
    /// changes nothing, elsewhere the item is left alone with that reason.
    func leaveAlone(_ i: BackgroundItem, app: AppBundle?) -> String? {
        guard let rules, let groups = rules.backgroundLeaveAlone else { return Self.rulesMissing }
        let ids = [i.label, app?.bundleId].compactMap { $0 } + i.associated + (app?.nestedIds ?? [])
        if ids.contains(where: { $0.lowercased().hasPrefix("com.oortdrive.clean") }) { return Self.ownNote }
        let apple = groups.first(where: { $0.kind == "apple" })
        if isSameOrUnder(i.path, "/System") || (i.signer?.apple == true && !i.runsMacOSTool) { return apple?.why ?? Self.rulesMissing }
        for g in groups where g.kind != "apple" && (ids.contains(where: g.matches) || g.matches(program: i.program)) { return g.why }
        let appleName = ids.contains(where: rules.neverOffered) || (apple.map { a in ids.contains(where: a.matches) || a.matches(program: i.program) } ?? false)
        if appleName && i.kind != .yourAgent { return Self.appleNameNote }
        if app?.hasSystemExtension == true { return Self.systemExtensionNote }
        return nil
    }

    /// Left by a removed app: one of the person's own agents whose program is gone, which no installed app names,
    /// and which Launch Services knows nowhere else. Never one oort clean leaves alone, and never one with a
    /// `com.apple` name: removing is the one step that cannot be turned back, so that name still keeps it.
    func leftover(_ i: BackgroundItem, homes: [String]) -> String? {
        guard i.kind == .yourAgent || i.kind == .everyUserAgent || i.kind == .daemon else { return nil }
        guard i.programState == .missing, i.appPath == nil else { return nil }
        if let rules, ([i.label].compactMap { $0 } + i.associated).contains(where: rules.neverOffered) { return nil }
        for id in ([i.label].compactMap { $0 } + i.associated) {
            // A copy in a guarded place counts as there: it is not looked at, and the agent is not called left.
            let elsewhere = installedElsewhere(id).filter { p in
                !p.contains("/.Trash/") && !p.contains("/.Trashes/") && (SafePath.isGuarded(p, homes: homes) || lstatItem(p) != nil)
            }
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
