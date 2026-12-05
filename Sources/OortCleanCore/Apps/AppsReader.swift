// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation

/// One part of an app, or one leftover of a removed app, with the evidence that ties it there.
public struct AppPart: Codable, Sendable, Equatable, Identifiable {
    public var placeId: String
    public var title: String
    public var path: String
    public var evidence: AppEvidence
    /// The identifier or path the evidence names. The removal engine checks it again before moving the part.
    public var evidenceId: String
    /// The plain words a person reads: why this belongs here.
    public var because: String
    public var identity: ItemIdentity
    /// Allocated bytes, hard links and clones inside it counted once.
    public var allocated: Int64
    /// What removing it gives back, when read.
    public var privateBytes: Int64?
    /// May be ticked by the person.
    public var removable: Bool
    /// Ticked when the list opens.
    public var tickedByDefault: Bool
    /// Why it is not ticked, or who else uses it.
    public var note: String?
    /// Other installed apps that use it.
    public var sharedWith: [String]
    public var id: String { placeId + "\u{0}" + path }

    public init(placeId: String, title: String, path: String, evidence: AppEvidence, evidenceId: String, because: String, identity: ItemIdentity, allocated: Int64, privateBytes: Int64?, removable: Bool, tickedByDefault: Bool, note: String?, sharedWith: [String]) {
        self.placeId = placeId; self.title = title; self.path = path; self.evidence = evidence; self.evidenceId = evidenceId; self.because = because; self.identity = identity; self.allocated = allocated; self.privateBytes = privateBytes; self.removable = removable; self.tickedByDefault = tickedByDefault; self.note = note; self.sharedWith = sharedWith
    }
}

/// An installed app with everything that belongs to it.
public struct AppEntry: Codable, Sendable, Equatable, Identifiable {
    public var bundle: AppBundle
    /// The app bundle first, then its parts.
    public var parts: [AppPart]
    public var running: Bool
    /// Why the app cannot be removed here, in plain words. Nil when it can.
    public var notRemovable: String?
    public var id: String { bundle.path }
    /// The true size: the app and what belongs to it, hint folders left out.
    public var trueSize: Int64 { parts.filter { $0.evidence != .nameHint }.reduce(0) { $0 + $1.allocated } }
    public var isApple: Bool { bundle.bundleId.lowercased().hasPrefix("com.apple.") }

    public init(bundle: AppBundle, parts: [AppPart], running: Bool, notRemovable: String?) {
        self.bundle = bundle; self.parts = parts; self.running = running; self.notRemovable = notRemovable
    }
}

/// Support files of an app that is no longer on this Mac.
public struct Leftover: Codable, Sendable, Equatable, Identifiable {
    public var bundleId: String
    public var parts: [AppPart]
    /// Why oort clean thinks the app was removed, in plain words.
    public var why: String
    public var id: String { bundleId }
    public var allocated: Int64 { parts.reduce(0) { $0 + $1.allocated } }

    public init(bundleId: String, parts: [AppPart], why: String) {
        self.bundleId = bundleId; self.parts = parts; self.why = why
    }
}

public struct AppsReport: Codable, Sendable, Equatable {
    public var rulesVersion: String
    public var home: String
    public var apps: [AppEntry]
    public var leftovers: [Leftover]
    /// Places not looked at, by title, because they need Full Disk Access.
    public var unseen: [String]
    public var fullDiskAccess: Bool
    public var seconds: Double

    public init(rulesVersion: String, home: String, apps: [AppEntry], leftovers: [Leftover], unseen: [String], fullDiskAccess: Bool, seconds: Double) {
        self.rulesVersion = rulesVersion; self.home = home; self.apps = apps; self.leftovers = leftovers; self.unseen = unseen; self.fullDiskAccess = fullDiskAccess; self.seconds = seconds
    }
}

/// Finds apps, what belongs to each by evidence, and what removed apps left. Read-only. Nothing here removes.
public struct AppsReader: Sendable {
    public var rules: AppRuleSet
    public var home: String
    public var fullDiskAccess: Bool
    /// Bundle identifiers of running processes, and their executable paths. Nil when it cannot be told: then no app
    /// is offered for removal and no leftover is listed.
    public var running: (ids: Set<String>, executables: [String])?
    /// Where Launch Services knows an app with this identifier, outside the app folders. Injected; the app uses
    /// Launch Services, tests a fixed answer.
    public var installedElsewhere: @Sendable (String) -> [String] = { _ in [] }
    /// Reads a bundle's team and application groups from its code signature. Tests give fixed answers.
    public var signer: AppBundleReader.Signer = { AppBundleReader.signing($0) }
    /// Folders to list instead of the rules' app folders. Tests only.
    public var appFoldersOverride: [String]? = nil
    /// The person's keep and skip lists (SPEC section 3, rule 11): a part they keep is shown and never removable;
    /// a place they skip is not read.
    public var personal = PersonalLists()

    /// What macOS asks when an app moves another app, in plain words.
    public static let appManagementNote = "macOS protects apps from other apps. To remove it here, allow oort clean under App Management in Privacy & Security settings, or remove it in Finder."

    public init(rules: AppRuleSet, home: String, fullDiskAccess: Bool, running: (ids: Set<String>, executables: [String])?) {
        self.rules = rules; self.home = home; self.fullDiskAccess = fullDiskAccess; self.running = running
    }

    func base(_ p: AppPlace) -> String { home + "/" + (p.base ?? "") }

    func looks(_ p: AppPlace) -> Bool {
        if p.needsFullDiskAccess && !fullDiskAccess { return false }
        guard let b = p.base else { return true }
        if personal.isSkipped(home + "/" + b) { return false }
        // Without Full Disk Access, no place macOS guards is opened (SPEC section 8).
        return fullDiskAccess || !ProtectedPlaces.isProtected(home + "/" + b, home: home)
    }

    public func read() -> AppsReport {
        let t0 = Date()
        let folders = appFoldersOverride ?? rules.appFolderPaths(home: home)
        let bundles = AppBundleReader.list(folders: folders).compactMap { AppBundleReader.read($0, signer: signer) }
        // Indexes of the places, each read once.
        var containers: [String: [String]] = [:]
        var groupContainers: Set<String> = []
        var agents: [(path: String, facts: LaunchAgentFacts)] = []
        var byHost: [String] = []
        var unseen: [String] = []
        for p in rules.places where p.base != nil {
            guard looks(p) else { if !unseen.contains(p.title) { unseen.append(p.title) }; continue }
            let b = base(p)
            switch p.evidence {
            case .containerMetadata:
                for n in children(b) {
                    if let id = ContainerMetadata.identifier(b + "/" + n) { containers[id, default: []].append(b + "/" + n) }
                }
            case .groupEntitlement:
                groupContainers = Set(children(b))
            case .launchAgentNamesApp:
                for n in children(b) where n.hasSuffix(".plist") {
                    if let f = LaunchAgentFacts.read(b + "/" + n) { agents.append((b + "/" + n, f)) }
                }
            case .identifierByHost:
                byHost = children(b)
            default: break
            }
        }
        // Who declares each application group, so a group used by more than one app is never ticked.
        var groupUsers: [String: [String]] = [:]
        for a in bundles { for g in a.groupIds { groupUsers[g, default: []].append(a.name) } }
        var apps: [AppEntry] = []
        var sizer = Sizer(avoid: ProtectedPlaces.toAvoid(home: home, fullDiskAccess: fullDiskAccess) + personal.skip)
        for a in bundles {
            apps.append(entry(a, containers: containers, groupContainers: groupContainers, groupUsers: groupUsers,
                              agents: agents, byHost: byHost, sizer: &sizer))
        }
        apps.sort { $0.trueSize > $1.trueSize }
        var left = leftovers(installed: bundles, containers: containers, byHost: byHost, sizer: &sizer)
        left = withLeftoverAgents(left, agents: agents.map(\.path), installed: bundles)
        for i in apps.indices { apps[i].parts = apps[i].parts.map(applyPersonal) }
        for i in left.indices { left[i].parts = left[i].parts.map(applyPersonal) }
        return AppsReport(rulesVersion: rules.rulesVersion, home: home, apps: apps, leftovers: left, unseen: unseen,
                          fullDiskAccess: fullDiskAccess, seconds: Date().timeIntervalSince(t0))
    }

    /// A part on the keep or skip list, inside one or holding one is never removable and never ticked. A part
    /// under an entry the person took off a list is not ticked by itself.
    func applyPersonal(_ part: AppPart) -> AppPart {
        var p = part
        if personal.protecting(p.path) != nil {
            p.removable = false; p.tickedByDefault = false; p.note = "On your keep list."
        } else if personal.isReleased(p.path) {
            p.tickedByDefault = false
        }
        return p
    }

    func children(_ dir: String) -> [String] {
        FolderOpens.willOpen(dir)
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0 != ".DS_Store" && $0 != ".localized" }
    }

    /// The parts of one app, found by evidence.
    func entry(_ a: AppBundle, containers: [String: [String]], groupContainers: Set<String>, groupUsers: [String: [String]],
               agents: [(path: String, facts: LaunchAgentFacts)], byHost: [String], sizer: inout Sizer) -> AppEntry {
        let isRunning: Bool? = running.map { r in
            a.allIds.contains(where: r.ids.contains) || r.executables.contains { isSameOrUnder($0, a.path) }
        }
        var notRemovable: String? = nil
        if a.bundleId.lowercased().hasPrefix("com.oortdrive.clean") {
            notRemovable = "This is oort clean itself. To remove it, move it to the Trash in Finder."
        } else if rules.neverOffered(a.bundleId) {
            notRemovable = "Made by Apple. oort clean leaves Apple's apps alone."
        } else if a.hasSystemExtension {
            notRemovable = "It has a system extension. Remove it in Finder: macOS turns the extension off and asks for your password."
        } else if a.moveBlock == "appManagement" {
            notRemovable = AppsReader.appManagementNote
        } else if !a.movable {
            notRemovable = a.fromAppStore
                ? "Installed by the App Store for every user. Remove it in Finder or Launchpad: macOS asks for an administrator's password."
                : "Owned by another account. Remove it in Finder: macOS asks for an administrator's password."
        } else if isRunning == nil {
            notRemovable = "oort clean cannot tell whether it is running, so it offers nothing."
        } else if isRunning == true {
            notRemovable = "It is running. Quit it, then press Look again."
        }
        let offered = notRemovable == nil
        let bp = rules.bundlePlace
        var parts: [AppPart] = []
        let bs = sizer.size(a.path)
        parts.append(AppPart(placeId: bp.id, title: bp.title, path: a.path, evidence: .appBundle, evidenceId: a.bundleId,
                             because: bp.because, identity: a.identity, allocated: bs, privateBytes: nil,
                             removable: offered, tickedByDefault: offered, note: nil, sharedWith: []))
        // Apple's apps: their data is never looked at as the app's own.
        if rules.neverOffered(a.bundleId) {
            return AppEntry(bundle: a, parts: parts, running: isRunning ?? false, notRemovable: notRemovable)
        }
        let ids = a.allIds.filter { !rules.neverOffered($0) }
        var seen = Set<String>([a.path])
        func add(_ p: AppPlace, _ path: String, _ evidenceId: String, shared: [String] = [], hint: Bool = false) {
            guard !seen.contains(path), let st = lstatItem(path), !Self.outsideOfferedPlaces(path, home: home) else { return }
            seen.insert(path)
            let removable = offered && p.tickable && shared.isEmpty && !hint
            var note: String? = nil
            if !shared.isEmpty { note = "Also used by \(shared.joined(separator: ", ")). Not ticked." }
            else if hint { note = p.because }
            parts.append(AppPart(placeId: p.id, title: p.title, path: path, evidence: p.evidence, evidenceId: evidenceId,
                                 because: p.because, identity: ItemIdentity(st), allocated: sizer.size(path), privateBytes: nil,
                                 removable: removable, tickedByDefault: removable, note: note, sharedWith: shared))
        }
        for p in rules.places where p.base != nil && looks(p) {
            let b = base(p)
            switch p.evidence {
            case .appBundle: break
            case .identifierName:
                for id in ids { for sx in p.suffixes ?? [] { add(p, b + "/" + id + sx, id) } }
            case .identifierByHost:
                for id in ids { for n in byHost where Self.isByHost(n, id: id) { add(p, b + "/" + n, id) } }
            case .containerMetadata:
                for id in ids { for c in containers[id] ?? [] { add(p, c, id) } }
            case .groupEntitlement:
                for g in a.groupIds where groupContainers.contains(g) && !rules.neverOffered(g) {
                    let others = (groupUsers[g] ?? []).filter { $0 != a.name }
                    add(p, b + "/" + g, g, shared: Array(Set(others)).sorted())
                }
            case .launchAgentNamesApp:
                for (path, f) in agents where f.names(ids: ids, appPath: a.path) {
                    add(p, path, f.label ?? a.bundleId)
                }
            case .launchAgentProgramGone: break
            case .nameHint:
                var names = [a.name, ((a.path as NSString).lastPathComponent as NSString).deletingPathExtension]
                names = names.filter { !$0.isEmpty && !$0.hasPrefix(".") && !$0.contains("/") }
                for n in Set(names) {
                    let path = b + "/" + n
                    if let st = lstatItem(path), st.st_mode & S_IFMT == S_IFDIR { add(p, path, n, hint: true) }
                }
            }
        }
        return AppEntry(bundle: a, parts: parts, running: isRunning ?? false, notRemovable: notRemovable)
    }

    /// The person's own places, cloud folders and dot-folders of the home folder. The Apps tab never offers
    /// anything there, whatever a rule says.
    public static func outsideOfferedPlaces(_ path: String, home: String) -> Bool {
        if CloudPlaces.containsCloudComponent(path) { return true }
        guard isSameOrUnder(path, home), path != home else { return false }
        let first = path.dropFirst(home.count + 1).split(separator: "/").first.map(String.init) ?? ""
        if first.hasPrefix(".") { return true }
        return ["Documents", "Desktop", "Downloads", "Movies", "Music", "Pictures", "Public"].contains(first)
    }

    /// `<id>.<this Mac's id>.plist`, where the Mac's id is letters, digits and hyphens.
    static func isByHost(_ name: String, id: String) -> Bool {
        guard name.hasPrefix(id + "."), name.hasSuffix(".plist") else { return false }
        let mid = name.dropFirst(id.count + 1).dropLast(6)
        return !mid.isEmpty && mid.allSatisfy { $0.isHexDigit || $0 == "-" }
    }

    // MARK: leftovers of removed apps

    /// Support files whose app is gone. Listed only when everything below holds, so a helper, a command-line tool or
    /// an app installed somewhere else is not listed:
    /// - the name is a bundle identifier of three parts or more, not Apple's, not another store's;
    /// - no installed app, no bundle inside one, and no running process has it;
    /// - no installed or running app shares its first two parts (`com.vendor`);
    /// - Launch Services knows no copy of it outside the Trash;
    /// - it was an app with windows: saved window state, a container, or window frames in its settings.
    func leftovers(installed: [AppBundle], containers: [String: [String]], byHost: [String], sizer: inout Sizer) -> [Leftover] {
        guard let running else { return [] }
        var installedIds = Set<String>()
        for a in installed { for i in a.allIds { installedIds.insert(i.lowercased()) } }
        let runningIds = Set(running.ids.map { $0.lowercased() })
        let taken = installedIds.union(runningIds)
        let vendors = Set(taken.map(Self.vendor))
        var found: [String: [(AppPlace, String)]] = [:]
        for p in rules.places where p.forLeftovers && p.base != nil && looks(p) {
            let b = base(p)
            switch p.evidence {
            case .identifierName:
                for n in children(b) {
                    for sx in p.suffixes ?? [] where n.hasSuffix(sx) {
                        let id = String(n.dropLast(sx.count))
                        if Self.looksLikeId(id) { found[id, default: []].append((p, b + "/" + n)); break }
                    }
                }
            case .identifierByHost:
                for n in byHost where n.hasSuffix(".plist") {
                    // The identifier is everything before the last dotted part that is the Mac's id.
                    let stem = String(n.dropLast(6))
                    guard let dot = stem.lastIndex(of: ".") else { continue }
                    let id = String(stem[..<dot])
                    if Self.looksLikeId(id), Self.isByHost(n, id: id) { found[id, default: []].append((p, b + "/" + n)) }
                }
            case .containerMetadata:
                for (id, paths) in containers where Self.looksLikeId(id) { for c in paths { found[id, default: []].append((p, c)) } }
            default: break
            }
        }
        var out: [Leftover] = []
        for (id, items) in found {
            let l = id.lowercased()
            guard !rules.neverOffered(id), !rules.neverLeftoverSuffixes.contains(where: { l.hasSuffix($0.lowercased()) }) else { continue }
            guard !taken.contains(l), !vendors.contains(Self.vendor(l)) else { continue }
            // A prefix of an installed identifier, or one that extends it, is part of that app.
            guard !taken.contains(where: { $0.hasPrefix(l + ".") || l.hasPrefix($0 + ".") }) else { continue }
            let elsewhere = installedElsewhere(id).filter { !$0.contains("/.Trash/") && !$0.contains("/.Trashes/") && lstatItem($0) != nil }
            guard elsewhere.isEmpty else { continue }
            guard let why = Self.wasAnApp(id: id, items: items.map(\.1), home: home) else { continue }
            var parts: [AppPart] = []
            for (p, path) in items {
                guard let st = lstatItem(path), !Self.outsideOfferedPlaces(path, home: home) else { continue }
                parts.append(AppPart(placeId: p.id, title: p.title, path: path, evidence: p.evidence, evidenceId: id, because: p.because,
                                     identity: ItemIdentity(st), allocated: sizer.size(path), privateBytes: nil,
                                     removable: true, tickedByDefault: false, note: nil, sharedWith: []))
            }
            if !parts.isEmpty { out.append(Leftover(bundleId: id, parts: parts.sorted { $0.allocated > $1.allocated }, why: why)) }
        }
        return out.sorted { $0.allocated > $1.allocated }
    }

    /// The person's own launch agents left by removed apps (`BackgroundReader.leftover`), added to the leftovers: to
    /// the removed app's leftover when one has the same identifier, else as a leftover of their own. Never ticked by
    /// default. Removing one stops it first (`BackgroundControl.stop`), then the engine checks again that its label
    /// is the one shown and its program is still gone.
    func withLeftoverAgents(_ list: [Leftover], agents: [String], installed: [AppBundle]) -> [Leftover] {
        guard running != nil else { return list }
        var out = list
        var bg = BackgroundReader(home: home, rules: rules, apps: installed)
        bg.signer = { _ in nil }
        bg.installedElsewhere = installedElsewhere
        guard let place = rules.places.first(where: { $0.evidence == .launchAgentProgramGone }) else { return list }
        for path in agents {
            guard let item = bg.plistItem(path, kind: .yourAgent, app: nil), let why = item.leftover,
                  let st = lstatItem(path), !Self.outsideOfferedPlaces(path, home: home) else { continue }
            let id = item.associated.first ?? item.label ?? item.name
            // Only a label launchd can be told about is offered: the stop before the removal names it.
            guard let label = item.label, BackgroundControl.isValidLabel(label) else { continue }
            let part = AppPart(placeId: place.id, title: place.title, path: path,
                               evidence: .launchAgentProgramGone, evidenceId: label, because: why, identity: ItemIdentity(st),
                               allocated: Int64(st.st_blocks) * 512, privateBytes: nil, removable: place.tickable, tickedByDefault: false,
                               note: nil, sharedWith: [])
            if let i = out.firstIndex(where: { $0.bundleId.lowercased() == id.lowercased() }) {
                out[i].parts.append(part)
            } else {
                out.append(Leftover(bundleId: id, parts: [part], why: why))
            }
        }
        return out
    }

    static func vendor(_ id: String) -> String { id.split(separator: ".").prefix(2).joined(separator: ".") }

    static func looksLikeId(_ s: String) -> Bool {
        s.range(of: Matcher.bundleIdPattern, options: .regularExpression) != nil && s.split(separator: ".").count >= 3
    }

    /// Evidence that an identifier was an app with windows, or nil.
    /// Another app's preferences can hold a lot; more than this is not read.
    static let preferencesMax = 16 << 20

    static func wasAnApp(id: String, items: [String], home: String) -> String? {
        if items.contains(where: { $0.hasSuffix("/Saved Application State/" + id + ".savedState") }) {
            return "No app with this identifier is on this Mac, and it once saved its windows."
        }
        if items.contains(where: { $0.contains("/Library/Containers/") }) {
            return "No app with this identifier is on this Mac, and macOS made a container for it."
        }
        if let pref = items.first(where: { $0.hasSuffix("/Library/Preferences/" + id + ".plist") }),
           let p = SmallFile.plist(pref, max: AppsReader.preferencesMax),
           p.keys.contains(where: { $0.hasPrefix("NSWindow Frame") || $0.hasPrefix("NSSplitView Subview Frames") }) {
            return "No app with this identifier is on this Mac, and its settings hold window positions."
        }
        return nil
    }
}

/// Sizes paths with the scanner: allocated bytes, hard links and clones inside each path counted once.
struct Sizer {
    var scanner: Scanner

    /// `avoid`: places not to enter, as for every scan without Full Disk Access (SPEC section 8).
    init(avoid: [String] = []) {
        var o = ScanOptions()
        o.keepIndex = false
        o.threads = 2
        o.avoid = avoid
        scanner = Scanner(options: o)
    }

    mutating func size(_ path: String) -> Int64 {
        guard let st = lstatItem(path) else { return 0 }
        if st.st_mode & S_IFMT == S_IFDIR { return scanner.scan(path).totals.allocated }
        return Int64(st.st_blocks) * 512
    }
}

/// The plan and the engine of the Apps tab.
public enum AppsRemoval {
    /// The folders the Apps engine may remove inside, that exist now: the app folders and the rules' places.
    /// With `homeOnly`, `/Applications` is left out: tests and the offscreen renders remove only inside a temporary home.
    public static func allowedRoots(rules: AppRuleSet, home: String, homeOnly: Bool = false) -> [String] {
        var out: [String] = []
        let folders = rules.appFolderPaths(home: home).filter { !homeOnly || isSameOrUnder($0, home) }
        for p in folders + rules.places.compactMap({ $0.base.map { home + "/" + $0 } }) where !out.contains(p) {
            if let st = lstatItem(p), st.st_mode & S_IFMT == S_IFDIR { out.append(p) }
        }
        return out
    }

    public static func environment(home: String, rules: RuleSet, appRules: AppRuleSet, denyList: DenyList,
                                   liveState: LiveStateChecking?, holding: String, homeOnly: Bool = false) -> RemovalEnvironment {
        var env = RemovalEnvironment(allowedRoots: allowedRoots(rules: appRules, home: home, homeOnly: homeOnly), holdingRoot: holding, home: home,
                                     rules: rules, denyList: denyList, liveState: liveState, runner: NoCommands())
        env.scope = .apps
        env.appRules = appRules
        return env
    }

    /// Plan items for the ticked parts of an app. The app must be closed while any of them moves.
    public static func items(app: AppEntry, ticked: Set<String>) -> [PlanItem] {
        let close = CloseRequirement(name: app.bundle.name, bundleIds: app.bundle.allIds, processNames: [])
        return app.parts.filter { $0.removable && ticked.contains($0.id) }.map {
            PlanItem(ruleId: $0.placeId, path: $0.path, identity: $0.identity, allocated: $0.allocated, privateBytes: $0.privateBytes,
                     mustBeClosed: [close], ownerBundleId: app.bundle.bundleId, evidenceId: $0.evidenceId)
        }
    }

    /// Plan items for the ticked parts of removed apps' leftovers.
    public static func items(leftovers: [Leftover], ticked: Set<String>) -> [PlanItem] {
        leftovers.flatMap { l in
            l.parts.filter { $0.removable && ticked.contains($0.id) }.map {
                PlanItem(ruleId: $0.placeId, path: $0.path, identity: $0.identity, allocated: $0.allocated, privateBytes: $0.privateBytes,
                         mustBeClosed: [CloseRequirement(name: l.bundleId, bundleIds: [l.bundleId], processNames: [])],
                         ownerBundleId: l.bundleId, evidenceId: $0.evidenceId)
            }
        }
    }
}

/// The Apps engine runs no command.
struct NoCommands: CommandRunner {
    struct Refused: Error {}
    func run(executable: String, arguments: [String], environment: [String: String]) throws -> CommandResult { throw Refused() }
}
