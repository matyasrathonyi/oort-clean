// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The Apps tab's matching and removal, with fake app bundles built in a temporary folder. No real app is read for
// removal, and nothing outside the temporary folder is touched. Each named incident is from the research behind
// the Apps tab: other cleaners removed these when an app was uninstalled.

import Darwin
import Foundation
@testable import OortCleanCore
import Testing

/// A temporary home with fake apps in `~/Applications` and their data in `~/Library`.
final class AppSandbox {
    let tmp = TempDir()
    let home: String
    let holding: String
    let rules: RuleSet
    let appRules: AppRuleSet
    let deny: DenyList
    /// Fixed answers for code signatures, by bundle path: (team, application groups).
    var signatures: [String: (String?, [String])] = [:]

    init() {
        home = tmp.mkdirs("home")
        tmp.mkdirs("home/Applications")
        holding = tmp.mkdirs("home/Library/Application Support/oort clean/Held")
        rules = try! RuleLoader.loadBundled()
        appRules = try! AppRuleLoader.loadBundled()
        deny = try! DenyList.loadBundled()
    }

    /// A minimal unsigned app bundle: an Info.plist and an executable of `bytes`.
    @discardableResult
    func app(_ name: String, id: String, in folder: String? = nil, bytes: Int = 200_000, nested: [String] = []) -> String {
        let p = (folder ?? home + "/Applications") + "/" + name + ".app"
        try! FileManager.default.createDirectory(atPath: p + "/Contents/MacOS", withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleName": name, "CFBundleExecutable": name, "CFBundlePackageType": "APPL"]
        try! PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: URL(fileURLWithPath: p + "/Contents/Info.plist"))
        FileManager.default.createFile(atPath: p + "/Contents/MacOS/" + name, contents: Data(repeating: 0x41, count: bytes))
        for n in nested {
            let h = p + "/Contents/Library/LoginItems/" + n + ".app"
            try! FileManager.default.createDirectory(atPath: h + "/Contents", withIntermediateDirectories: true)
            try! PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": n, "CFBundleExecutable": "helper"], format: .xml, options: 0)
                .write(to: URL(fileURLWithPath: h + "/Contents/Info.plist"))
        }
        return p
    }

    @discardableResult
    func put(_ rel: String, bytes: Int = 10_000) -> String { tmp.write("home/" + rel, bytes: bytes) }

    func plist(_ rel: String, _ obj: [String: Any]) {
        let p = home + "/" + rel
        try! FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try! PropertyListSerialization.data(fromPropertyList: obj, format: .xml, options: 0).write(to: URL(fileURLWithPath: p))
    }

    /// A container whose own record names `id`. The folder's name is `folder`, which need not be the identifier.
    func container(_ folder: String, names id: String, group: Bool = false) {
        let base = group ? "Library/Group Containers/" : "Library/Containers/"
        put(base + folder + "/Data/Library/Preferences/x.plist")
        plist(base + folder + "/" + ContainerMetadata.fileName, ["MCMMetadataIdentifier": id])
    }

    func reader(fda: Bool = true, running: Set<String> = [], executables: [String] = [], elsewhere: [String: [String]] = [:]) -> AppsReader {
        var r = AppsReader(rules: appRules, home: home, fullDiskAccess: fda, running: (ids: running, executables: executables))
        r.appFoldersOverride = [home + "/Applications"]
        let sig = signatures
        r.signer = { p in sig[p].map { (team: $0.0, groups: $0.1) } ?? (team: nil, groups: []) }
        r.installedElsewhere = { elsewhere[$0] ?? [] }
        return r
    }

    func engine(live: LiveStateChecking? = FakeLiveState()) throws -> RemovalEngine {
        try RemovalEngine(AppsRemoval.environment(home: home, rules: rules, appRules: appRules, denyList: deny, liveState: live, holding: holding, homeOnly: true))
    }

    func plan(_ items: [PlanItem]) -> CleanPlan {
        CleanPlan(rulesVersion: appRules.rulesVersion, denyListVersion: deny.listVersion, home: home, items: items, commands: [])
    }

    func ticked(_ e: AppEntry) -> Set<String> { Set(e.parts.filter(\.tickedByDefault).map(\.id)) }
}

@Suite struct AppsMatchingTests {

    // MARK: the incidents

    /// Mole #993: uninstalling Claude.app wiped `~/.claude`. Pearcleaner #587: uninstalling OpenSCAD deleted
    /// `~/Documents/OpenSCAD`. A same-named folder in Documents, a dot-folder or `.config/<name>` is never offered.
    @Test func sameNamedFoldersInDocumentsAndDotFoldersAreNeverOffered() throws {
        let s = AppSandbox()
        s.app("OpenSCAD", id: "org.openscad.OpenSCAD")
        s.app("Claude", id: "com.anthropic.claudefordesktop")
        s.put("Documents/OpenSCAD/model.scad")
        s.put(".openscad/x")
        s.put(".config/openscad/x")
        s.put(".claude/projects/a/memory.md")
        s.put("Documents/Claude/notes.md")
        s.put("Library/Application Support/OpenSCAD/libraries/x.scad")
        s.put("Library/Preferences/org.openscad.OpenSCAD.plist")
        let rep = s.reader().read()
        for a in rep.apps {
            for p in a.parts {
                #expect(!p.path.contains("/Documents/"), "offered \(p.path)")
                #expect(!p.path.contains("/.claude"), "offered \(p.path)")
                #expect(!p.path.contains("/.openscad") && !p.path.contains("/.config/"), "offered \(p.path)")
            }
        }
        let scad = try #require(rep.apps.first { $0.bundle.name == "OpenSCAD" })
        let hint = try #require(scad.parts.first { $0.path.hasSuffix("Application Support/OpenSCAD") })
        #expect(hint.evidence == .nameHint && !hint.removable && !hint.tickedByDefault)
        #expect(hint.note?.contains("may belong") == true)
        #expect(scad.parts.first { $0.path.hasSuffix("org.openscad.OpenSCAD.plist") }?.tickedByDefault == true)

        // Removing the app with what is ticked leaves all of them in place.
        let e = try s.engine()
        let r = e.run(s.plan(AppsRemoval.items(app: scad, ticked: s.ticked(scad))), mode: .remove)
        #expect(!r.items.isEmpty && r.items.allSatisfy { $0.status == .moved })
        for rel in ["Documents/OpenSCAD/model.scad", ".openscad/x", ".config/openscad/x", ".claude/projects/a/memory.md",
                    "Library/Application Support/OpenSCAD/libraries/x.scad"] {
            #expect(exists(s.home + "/" + rel), "\(rel) was touched")
        }
        #expect(!exists(s.home + "/Applications/OpenSCAD.app"))
        #expect(!exists(s.home + "/Library/Preferences/org.openscad.OpenSCAD.plist"))
    }

    /// Even a plan written by hand cannot reach those places: the engine refuses them for the Apps tab.
    @Test func theEngineRefusesDocumentsDotFoldersAndNameHints() throws {
        let s = AppSandbox()
        s.app("OpenSCAD", id: "org.openscad.OpenSCAD")
        let docs = s.put("Documents/OpenSCAD/model.scad")
        let dot = s.put(".openscad/x")
        let hint = s.put("Library/Application Support/OpenSCAD/x")
        let e = try s.engine()
        func item(_ p: String, _ place: String, _ ev: String) -> PlanItem {
            PlanItem(ruleId: place, path: p, identity: ItemIdentity(lstatItem(p)!), allocated: 1, ownerBundleId: "org.openscad.OpenSCAD", evidenceId: ev)
        }
        let r = e.run(s.plan([
            item((docs as NSString).deletingLastPathComponent, "app-support", "OpenSCAD"),
            item((dot as NSString).deletingLastPathComponent, "app-support", ".openscad"),
            item((hint as NSString).deletingLastPathComponent, "app-support-by-name", "OpenSCAD"),
        ]), mode: .remove)
        #expect(r.items.allSatisfy { $0.status == .skipped })
        #expect(exists(docs) && exists(dot) && exists(hint))
    }

    /// Pearcleaner #571: uninstalling Chrome deleted "chrome (film simulation)". Names are compared whole, and only
    /// to make a hint.
    @Test func fuzzyNamesAreNotMatched() throws {
        let s = AppSandbox()
        s.app("Chrome", id: "com.example.chrome")
        s.put("Library/Application Support/chrome (film simulation)/look.cube")
        s.put("Library/Caches/com.example.chrome.other/x")
        let a = try #require(s.reader().read().apps.first)
        #expect(a.parts.count == 1)
    }

    /// Group containers used by more than one installed app are never ticked, and say who else uses them.
    @Test func sharedGroupContainersAreNeverTicked() throws {
        let s = AppSandbox()
        let word = s.app("Word", id: "com.example.word")
        let excel = s.app("Excel", id: "com.example.excel")
        let solo = s.app("Solo", id: "com.solo.app")
        s.signatures[word] = ("TEAM1", ["TEAM1.office"])
        s.signatures[excel] = ("TEAM1", ["TEAM1.office"])
        s.signatures[solo] = ("TEAM2", ["TEAM2.solo"])
        s.container("TEAM1.office", names: "TEAM1.office", group: true)
        s.container("TEAM2.solo", names: "TEAM2.solo", group: true)
        let rep = s.reader().read()
        let w = try #require(rep.apps.first { $0.bundle.name == "Word" })
        let shared = try #require(w.parts.first { $0.evidence == .groupEntitlement })
        #expect(!shared.removable && !shared.tickedByDefault)
        #expect(shared.sharedWith == ["Excel"])
        #expect(shared.note?.contains("Excel") == true)
        let so = try #require(rep.apps.first { $0.bundle.name == "Solo" })
        #expect(so.parts.first { $0.evidence == .groupEntitlement }?.tickedByDefault == true)
    }

    /// A container belongs to the app its own record names, whatever the folder is called.
    @Test func containersAreMatchedByTheirOwnRecordNotTheirName() throws {
        let s = AppSandbox()
        s.app("Notes Plus", id: "com.example.notes")
        s.container("com.example.notes", names: "com.other.app")      // named like the app, records another
        s.container("5F3A-random", names: "com.example.notes")          // named otherwise, records the app
        let a = try #require(s.reader().read().apps.first)
        let c = a.parts.filter { $0.evidence == .containerMetadata }.map { ($0.path as NSString).lastPathComponent }
        #expect(c == ["5F3A-random"])
    }

    /// Without Full Disk Access the containers are not opened, and the report says what it could not see.
    @Test func withoutFullDiskAccessContainersAreNotOpenedAndSaidSo() throws {
        let s = AppSandbox()
        s.app("Notes Plus", id: "com.example.notes")
        s.container("com.example.notes", names: "com.example.notes")
        final class Box: @unchecked Sendable { var opened: [String] = []; let lock = NSLock() }
        let box = Box()
        let token = FolderOpens.listen { p in box.lock.lock(); box.opened.append(p); box.lock.unlock() }
        let rep = s.reader(fda: false).read()
        FolderOpens.stopListening(token)
        #expect(rep.unseen.contains("Container") && rep.unseen.contains("Shared container"))
        #expect(!box.opened.contains { $0.hasPrefix(s.home + "/Library/Containers") || $0.hasPrefix(s.home + "/Library/Group Containers") })
        #expect(rep.apps.first?.parts.contains { $0.evidence == .containerMetadata } == false)
    }

    /// A running app is not offered, nothing of it is ticked, and its data is never a leftover. A tool that runs from
    /// somewhere else is not a removed app either.
    @Test func aRunningAppIsNotOfferedAndItsDataIsNoLeftover() throws {
        let s = AppSandbox()
        let p = s.app("Clash", id: "com.example.clash")
        s.put("Library/Application Support/com.example.clash/profiles/sub.yaml")
        s.put("Library/Saved Application State/com.example.clash.savedState/x")
        s.put("Library/Saved Application State/com.runner.tool.savedState/x")
        let rep = s.reader(running: ["com.runner.tool"], executables: [p + "/Contents/MacOS/Clash"]).read()
        let a = try #require(rep.apps.first)
        #expect(a.running && a.notRemovable != nil)
        #expect(a.parts.allSatisfy { !$0.tickedByDefault && !$0.removable })
        #expect(rep.leftovers.isEmpty)
    }

    /// An app that lives outside the app folders (a build folder, Downloads) is known to Launch Services; its data is
    /// not a leftover. A copy only in the Trash does not count as installed.
    @Test func dataOfAnAppInstalledElsewhereIsNoLeftover() throws {
        let s = AppSandbox()
        s.put("Library/Saved Application State/com.dev.thing.savedState/x")
        s.put("Library/Application Support/com.dev.thing/db.sqlite", bytes: 50_000)
        s.put("Library/Saved Application State/com.gone.app.savedState/x")
        s.put("Library/Caches/com.gone.app/c", bytes: 30_000)
        s.plist("Library/Preferences/com.gone.app.plist", ["a": 1])
        let elsewhere = s.app("Thing", id: "com.dev.thing", in: s.tmp.mkdirs("home/Developer/build"))
        let trashed = s.app("Gone", id: "com.gone.app", in: s.tmp.mkdirs("home/.Trash"))
        let rep = s.reader(elsewhere: ["com.dev.thing": [elsewhere], "com.gone.app": [trashed]]).read()
        #expect(!rep.leftovers.contains { $0.bundleId == "com.dev.thing" })
        let gone = try #require(rep.leftovers.first { $0.bundleId == "com.gone.app" })
        #expect(gone.parts.count == 3)
        #expect(gone.parts.allSatisfy { !$0.tickedByDefault && $0.removable })
    }

    /// Helpers, command-line tools, Apple's, another store's and apps of the same vendor are not listed as removed apps.
    @Test func onlyAppsWithWindowsAndNoKinAreLeftovers() throws {
        let s = AppSandbox()
        s.app("Vendor", id: "com.vendor.app", nested: ["com.vendor.app.helper"])
        s.plist("Library/Preferences/com.cli.tool.plist", ["lastRun": 1])                          // a tool: no windows
        s.plist("Library/Preferences/com.old.viewer.plist", ["NSWindow Frame main": "0 0 10 10"])  // an app with windows
        s.put("Library/Saved Application State/com.vendor.other.savedState/x")                    // kin of an installed app
        s.put("Library/Saved Application State/com.vendor.app.helper.savedState/x")                // inside an installed app
        s.put("Library/Saved Application State/com.apple.Preview.savedState/x")                   // Apple's
        s.put("Library/Saved Application State/com.x.mail-setapp.savedState/x")                   // another store's
        let ids = s.reader().read().leftovers.map(\.bundleId)
        #expect(ids == ["com.old.viewer"])
    }

    /// With no answer about running processes, nothing is offered and no leftover is listed.
    @Test func unknownLiveStateOffersNothing() throws {
        let s = AppSandbox()
        s.app("A", id: "com.example.a")
        s.put("Library/Saved Application State/com.gone.app.savedState/x")
        var r = s.reader()
        r.running = nil
        let rep = r.read()
        #expect(rep.apps.first?.notRemovable != nil)
        #expect(rep.leftovers.isEmpty)
    }

    /// Apple's apps are listed with their size and never offered; their data is not looked at.
    @Test func applesAppsAreNeverOffered() throws {
        let s = AppSandbox()
        s.app("Pages", id: "com.apple.iWork.Pages")
        s.put("Library/Containers/com.apple.iWork.Pages/x")
        let a = try #require(s.reader().read().apps.first)
        #expect(a.notRemovable != nil && a.parts.count == 1 && !a.parts[0].removable)
    }

    /// Settings, per-Mac settings, caches, web data, logs, saved windows and launch agents, each by the exact
    /// identifier, and the data of bundles inside the app.
    @Test func everyPlaceIsMatchedByTheExactIdentifier() throws {
        let s = AppSandbox()
        let app = s.app("Tool", id: "com.example.tool", nested: ["com.example.tool.login"])
        s.plist("Library/Preferences/com.example.tool.plist", ["a": 1])
        s.plist("Library/Preferences/ByHost/com.example.tool.0A1B2C3D-0000-1111-2222-333344445555.plist", ["a": 1])
        s.put("Library/Caches/com.example.tool/c")
        s.put("Library/Caches/com.example.tool.login/c")
        s.put("Library/HTTPStorages/com.example.tool.binarycookies")
        s.put("Library/Logs/com.example.tool/l.log")
        s.put("Library/Saved Application State/com.example.tool.savedState/w")
        s.plist("Library/LaunchAgents/com.example.tool.agent.plist", ["Label": "com.example.tool.agent", "ProgramArguments": [app + "/Contents/MacOS/Tool"]])
        s.plist("Library/LaunchAgents/com.other.agent.plist", ["Label": "com.other.agent", "Program": "/usr/local/bin/other"])
        let a = try #require(s.reader().read().apps.first)
        let names = Set(a.parts.dropFirst().map { ($0.path as NSString).lastPathComponent })
        #expect(names == ["com.example.tool.plist", "com.example.tool.0A1B2C3D-0000-1111-2222-333344445555.plist", "com.example.tool",
                          "com.example.tool.login", "com.example.tool.binarycookies", "com.example.tool.savedState", "com.example.tool.agent.plist"])
        #expect(a.parts.allSatisfy { $0.tickedByDefault })
        #expect(a.trueSize == a.parts.reduce(0) { $0 + $1.allocated })
    }
}

@Suite struct AppsRemovalTests {

    /// The whole cycle in a temporary home: remove the app with its parts, put back, remove again, free.
    @Test func removePutBackRemoveAgainFree() throws {
        let s = AppSandbox()
        s.app("Tool", id: "com.example.tool", bytes: 400_000)
        s.plist("Library/Preferences/com.example.tool.plist", ["k": "v"])
        s.put("Library/Caches/com.example.tool/c", bytes: 300_000)
        s.container("com.example.tool", names: "com.example.tool")
        var a = try #require(s.reader().read().apps.first)
        let e = try s.engine()
        let r1 = e.run(s.plan(AppsRemoval.items(app: a, ticked: s.ticked(a))), mode: .remove)
        #expect(r1.items.count == 4 && r1.items.allSatisfy { $0.status == .moved })
        #expect(!exists(s.home + "/Applications/Tool.app"))
        let folder = try #require(r1.holdingFolder)
        let back = e.putBack(cleanFolder: folder, mode: .remove)
        #expect(back.items.allSatisfy { $0.status == .putBack })
        #expect(AppBundleReader.bundleId(of: s.home + "/Applications/Tool.app") == "com.example.tool")
        #expect(exists(s.home + "/Library/Containers/com.example.tool/" + ContainerMetadata.fileName))
        a = try #require(s.reader().read().apps.first)
        let r2 = e.run(s.plan(AppsRemoval.items(app: a, ticked: s.ticked(a))), mode: .remove)
        let f2 = try #require(r2.holdingFolder)
        let freed = e.freeNow(cleanFolder: f2, mode: .remove)
        #expect(!freed.items.isEmpty && freed.items.allSatisfy { $0.status == .freed })
        #expect(!exists(s.home + "/Applications/Tool.app") && !exists(s.home + "/Library/Caches/com.example.tool"))
    }

    /// The evidence is read again at removal. A container whose record changed, a bundle whose Info.plist now names
    /// another app, or a plan item whose evidence is not its name, is skipped.
    @Test func evidenceIsCheckedAgainAtRemoval() throws {
        let s = AppSandbox()
        let app = s.app("Tool", id: "com.example.tool")
        s.container("c1", names: "com.example.tool")
        let pref = s.put("Library/Preferences/com.example.tool.plist")
        let a = try #require(s.reader().read().apps.first)
        var items = AppsRemoval.items(app: a, ticked: s.ticked(a))
        #expect(items.count == 3)
        s.plist("Library/Containers/c1/" + ContainerMetadata.fileName, ["MCMMetadataIdentifier": "com.someone.else"])
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.swapped.app", "CFBundleExecutable": "Tool"], format: .xml, options: 0)
            .write(to: URL(fileURLWithPath: app + "/Contents/Info.plist"))
        if let i = items.firstIndex(where: { $0.path == pref }) { items[i].evidenceId = "com.example" }
        // The identity check would catch some of these too; renew it to test the evidence alone.
        for i in items.indices { items[i].identity = ItemIdentity(lstatItem(items[i].path)!) }
        let r = try s.engine().run(s.plan(items), mode: .remove)
        #expect(r.items.allSatisfy { $0.status == .skipped && $0.reasons.contains { $0.code == "notNamedByRule" } })
    }

    /// A running app's parts are refused at removal even if a plan names them.
    @Test func aRunningAppIsRefusedAtRemoval() throws {
        let s = AppSandbox()
        s.app("Tool", id: "com.example.tool")
        let a = try #require(s.reader().read().apps.first)
        let r = try s.engine(live: FakeLiveState(running: ["com.example.tool"])).run(s.plan(AppsRemoval.items(app: a, ticked: s.ticked(a))), mode: .remove)
        #expect(!r.items.isEmpty && r.items.allSatisfy { $0.status == .skipped && $0.reasons.contains { $0.code == "ownerRunning" } })
    }

    /// The new root kind: the Apps engine accepts `/Applications`, `~/Applications` and its rules' places, and
    /// nothing else. It never takes a Junk rule, and Junk's engine never takes an app rule or an item in an app folder.
    @Test func theAppsRootKind() throws {
        let s = AppSandbox()
        // The app's engine names /Applications; no test makes an engine with a real folder as a root.
        #expect(AppsRemoval.allowedRoots(rules: s.appRules, home: s.home).contains("/Applications"))
        #expect(!AppsRemoval.allowedRoots(rules: s.appRules, home: s.home, homeOnly: true).contains("/Applications"))
        var env = AppsRemoval.environment(home: s.home, rules: s.rules, appRules: s.appRules, denyList: s.deny, liveState: FakeLiveState(),
                                          holding: s.holding, homeOnly: true)
        env.allowedRoots = [s.home + "/Applications"]
        _ = try RemovalEngine(env)
        for bad in ["/Library", s.tmp.mkdirs("home/Documents"), s.tmp.mkdirs("home/.config"), s.tmp.mkdirs("home/Library")] {
            env.allowedRoots = [bad]
            #expect(throws: RemovalSetupError.self) { try RemovalEngine(env) }
        }
        env.allowedRoots = [s.home + "/Applications"]
        env.appRules = nil
        #expect(throws: RemovalSetupError.self) { try RemovalEngine(env) }

        let app = s.app("Tool", id: "com.example.tool")
        let cache = s.put("Library/Caches/com.example.tool/c")
        let a = try #require(s.reader().read().apps.first)
        var junkItem = AppsRemoval.items(app: a, ticked: s.ticked(a))[0]
        junkItem.ruleId = "user-caches"
        let jr = try s.engine().run(s.plan([junkItem]), mode: .dryRun)
        #expect(jr.items[0].reasons.map(\.code) == ["noRule"])
        let junkEnv = RemovalEnvironment(allowedRoots: [s.home + "/Library/Caches", s.home + "/Applications"], holdingRoot: s.tmp.mkdirs("held2"),
                                         home: s.home, rules: s.rules, denyList: s.deny, liveState: FakeLiveState(), runner: FakeRunner())
        let junk = try RemovalEngine(junkEnv)
        let r = junk.run(s.plan(AppsRemoval.items(app: a, ticked: s.ticked(a))), mode: .dryRun)
        #expect(r.items.allSatisfy { $0.status == .skipped })
        #expect(exists(app) && exists(cache))
        #expect(s.deny.denial(for: "/Applications/X.app", home: s.home) != nil)
        #expect(s.deny.denial(for: "/Applications/X.app", home: s.home, allowing: .apps) == nil)
        #expect(s.deny.denial(for: "/Applications", home: s.home, allowing: .apps) != nil)
        #expect(s.deny.denial(for: s.home + "/Library/Containers/x", home: s.home, allowing: .ownFiles) != nil)
        #expect(s.deny.denial(for: s.home + "/Library/Keychains/x", home: s.home, allowing: .apps) != nil)
    }

    /// The holding folder lies inside a place the Apps engine names; it, and the folder above it, are never items.
    @Test func theHoldingFolderIsNeverAnItem() throws {
        let s = AppSandbox()
        let oort = s.home + "/Library/Application Support/oort clean"
        let item = PlanItem(ruleId: "app-support", path: oort, identity: ItemIdentity(lstatItem(oort)!), allocated: 1,
                            ownerBundleId: "com.example.x", evidenceId: "oort clean")
        let r = try s.engine().run(s.plan([item]), mode: .remove)
        #expect(r.items[0].status == .skipped && exists(s.holding))
    }

    /// A shared group container cannot be put into a plan from the report: it is not removable.
    @Test func sharedGroupContainersNeverEnterAPlan() throws {
        let s = AppSandbox()
        let a1 = s.app("A", id: "com.example.a"), a2 = s.app("B", id: "com.example.b")
        s.signatures[a1] = ("T", ["T.shared"]); s.signatures[a2] = ("T", ["T.shared"])
        s.container("T.shared", names: "T.shared", group: true)
        let a = try #require(s.reader().read().apps.first { $0.bundle.name == "A" })
        #expect(a.parts.contains { $0.evidence == .groupEntitlement })
        #expect(!AppsRemoval.items(app: a, ticked: Set(a.parts.map(\.id))).contains { $0.ruleId == "app-group-container" })
    }
}

@Suite struct AppRulesLoadingTests {
    func load(_ edit: (inout [String: Any]) -> Void) -> Error? {
        let data = try! Data(contentsOf: AppRuleLoader.bundledURL()!)
        var obj = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        edit(&obj)
        do { _ = try AppRuleLoader.load(data: try JSONSerialization.data(withJSONObject: obj)); return nil } catch { return error }
    }

    func place(_ id: String, _ f: @escaping (inout [String: Any]) -> Void) -> (inout [String: Any]) -> Void {
        { obj in
            var places = obj["places"] as! [[String: Any]]
            let i = places.firstIndex { $0["id"] as? String == id }!
            f(&places[i]); obj["places"] = places
        }
    }

    @Test func theBundledRulesLoad() throws {
        let r = try AppRuleLoader.loadBundled()
        #expect(r.places.contains { $0.evidence == .appBundle })
        #expect(load { _ in } == nil)
    }

    @Test func loadingFailsClosed() {
        #expect(load { $0["schemaVersion"] = 2 } != nil)
        #expect(load { $0["extra"] = 1 } != nil)
        #expect(load { $0["rulesVersion"] = "" } != nil)
        #expect(load { $0["neverOfferedPrefixes"] = ["com.example."] } != nil)
        #expect(load { $0["appFolders"] = [["path": "/System/Applications", "scope": "absolute"]] } != nil)
        #expect(load { $0["appFolders"] = [["path": "Documents", "scope": "home"]] } != nil)
        #expect(load(place("app-caches") { $0["base"] = "Documents" }) != nil)
        #expect(load(place("app-caches") { $0["base"] = "Library/.hidden" }) != nil)
        #expect(load(place("app-caches") { $0["base"] = "Library/../Documents" }) != nil)
        #expect(load(place("app-caches") { $0["base"] = "Library/Mobile Documents/x" }) != nil)
        #expect(load(place("app-caches") { $0["base"] = "Library/Keychains" }) != nil)
        #expect(load(place("app-caches") { $0["typo"] = true }) != nil)
        #expect(load(place("app-support-by-name") { $0["tickable"] = true }) != nil)
        #expect(load(place("app-support-by-name") { $0["forLeftovers"] = true }) != nil)
        #expect(load(place("app-container") { $0["needsFullDiskAccess"] = false }) != nil)
        #expect(load(place("app-caches") { $0["id"] = "user-caches" }) != nil)
        #expect(load(place("app-caches") { $0["evidence"] = "nameContains" }) != nil)
    }

    @Test func theDenyListMarksOnlyTheAppPlaces() throws {
        let data = try Data(contentsOf: DenyList.bundledURL()!)
        var obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        var entries = obj["entries"] as! [[String: Any]]
        let i = entries.firstIndex { $0["pattern"] as? String == "Library/Keychains" }!
        entries[i]["apps"] = true
        obj["entries"] = entries
        #expect(throws: DenyLoadError.self) { try DenyList.load(data: try JSONSerialization.data(withJSONObject: obj)) }
    }
}
