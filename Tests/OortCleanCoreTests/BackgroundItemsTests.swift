// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// What runs in the background, read from a fixture tree: a temporary home and a temporary stand-in for the Mac's
// /Library. The real ~/Library and /Library are never read here.

import Darwin
import Foundation
@testable import OortCleanCore
import Testing

/// A temporary home and a temporary system root, with apps in `~/Applications`.
final class BackgroundSandbox {
    let apps = AppSandbox()
    var home: String { apps.home }
    let system: String

    init() { system = apps.tmp.mkdirs("system") }

    func agent(_ rel: String, under root: String? = nil, _ obj: [String: Any]) {
        let p = (root ?? home) + "/" + rel
        try! FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try! PropertyListSerialization.data(fromPropertyList: obj, format: .xml, options: 0).write(to: URL(fileURLWithPath: p))
    }

    /// A program that exists, in the temporary folder.
    func program(_ name: String) -> String { apps.tmp.write("bin/" + name, bytes: 64) }

    var gone: String { apps.tmp.path + "/gone/bin/old-helper" }

    func bundles() -> [AppBundle] {
        AppBundleReader.list(folders: [home + "/Applications"]).compactMap { AppBundleReader.read($0, signer: { _ in (nil, []) }) }
    }

    func reader(rules: AppRuleSet?? = .none, signer: [String: CodeSigner] = [:], elsewhere: [String: [String]] = [:]) -> BackgroundReader {
        let r: AppRuleSet? = rules ?? apps.appRules
        var b = BackgroundReader(home: home, rules: r, apps: bundles())
        b.systemRoot = system
        b.signer = { p in signer[p] }
        b.installedElsewhere = { elsewhere[$0] ?? [] }
        return b
    }

    func snapshot() -> [String: String] {
        var out: [String: String] = [:]
        let e = FileManager.default.enumerator(atPath: apps.tmp.path)
        while let rel = e?.nextObject() as? String {
            var st = stat()
            lstat(apps.tmp.path + "/" + rel, &st)
            out[rel] = "\(st.st_ino) \(st.st_size) \(st.st_mtimespec.tv_sec).\(st.st_mtimespec.tv_nsec) \(st.st_mode)"
        }
        return out
    }
}

@Suite struct BackgroundItemsTests {

    @Test func listsTheThreeFoldersAndWhatIsInsideApps() {
        let s = BackgroundSandbox()
        let tool = s.program("tool")
        s.agent("Library/LaunchAgents/com.example.mine.plist", ["Label": "com.example.mine", "ProgramArguments": [tool, "--run"], "RunAtLoad": true])
        s.agent("Library/LaunchAgents/com.example.when.plist", ["Label": "com.example.when", "Program": tool])
        s.agent("Library/LaunchAgents/com.example.all.plist", under: s.system, ["Label": "com.example.all", "Program": tool, "KeepAlive": ["SuccessfulExit": false]])
        s.agent("Library/LaunchDaemons/com.example.daemon.plist", under: s.system, ["Label": "com.example.daemon", "Program": tool, "RunAtLoad": true])
        // Not a plist, a hidden file and a link are not listed.
        s.apps.put("Library/LaunchAgents/notes.txt")
        s.apps.put("Library/LaunchAgents/.hidden.plist")
        symlink(s.home + "/Library/LaunchAgents/com.example.mine.plist", s.home + "/Library/LaunchAgents/link.plist")
        let app = s.apps.app("Helper App", id: "com.example.helperapp", nested: ["com.example.helperapp.login"])
        s.agent("Contents/Library/LaunchAgents/com.example.helperapp.agent.plist", under: app,
                ["Label": "com.example.helperapp.agent", "BundleProgram": "Contents/MacOS/Helper App", "RunAtLoad": true])
        s.agent("Contents/Library/LaunchDaemons/com.example.helperapp.daemon.plist", under: app,
                ["Label": "com.example.helperapp.daemon", "BundleProgram": "Contents/MacOS/Helper App"])
        let rep = s.reader().read()
        let byLabel = Dictionary(uniqueKeysWithValues: rep.items.map { ($0.label ?? $0.name, $0) })
        #expect(rep.items.count == 7)
        #expect(byLabel["com.example.mine"]?.kind == .yourAgent && byLabel["com.example.mine"]?.how == "Starts at login")
        #expect(byLabel["com.example.when"]?.how == "Runs when asked")
        #expect(byLabel["com.example.all"]?.kind == .everyUserAgent && byLabel["com.example.all"]?.startsByItself == true)
        #expect(byLabel["com.example.daemon"]?.kind == .daemon && byLabel["com.example.daemon"]?.how == "Starts with the Mac")
        #expect(byLabel["com.example.helperapp.login"]?.kind == .appLoginItem && byLabel["com.example.helperapp.login"]?.how == "Login item")
        #expect(byLabel["com.example.helperapp.agent"]?.kind == .appAgent)
        #expect(byLabel["com.example.helperapp.agent"]?.program == app + "/Contents/MacOS/Helper App")
        #expect(byLabel["com.example.helperapp.agent"]?.programState == .present)
        #expect(byLabel["com.example.helperapp.daemon"]?.kind == .appDaemon)
        #expect(rep.items.filter(\.insideApp).allSatisfy { $0.appName == "Helper App" && $0.belongsBecause == "It is inside the app." })
        #expect(!rep.items.contains { $0.path.hasSuffix("link.plist") || $0.path.hasSuffix(".hidden.plist") })
    }

    /// The one finding no other tool makes: an agent whose program is gone, left by a removed app. Listed first.
    @Test func anAgentWhoseProgramIsGoneIsALeftoverAndComesFirst() {
        let s = BackgroundSandbox()
        let tool = s.program("tool")
        s.apps.app("Alpha", id: "com.example.alpha")
        s.agent("Library/LaunchAgents/com.example.alpha.agent.plist", ["Label": "com.example.alpha.agent", "AssociatedBundleIdentifiers": ["com.example.alpha"], "Program": tool])
        s.agent("Library/LaunchAgents/net.removed.updater.plist", ["Label": "net.removed.updater", "ProgramArguments": [s.gone, "-check"], "RunAtLoad": true])
        let rep = s.reader().read()
        #expect(rep.items.first?.label == "net.removed.updater")
        #expect(rep.items.first?.programState == .missing)
        #expect(rep.items.first?.leftover != nil)
        #expect(rep.leftovers.count == 1)
        #expect(rep.items.first { $0.label == "com.example.alpha.agent" }?.appName == "Alpha")
    }

    @Test func aMissingProgramIsNotALeftoverWithoutProof() {
        let s = BackgroundSandbox()
        let app = s.apps.app("Beta", id: "com.example.beta")
        // Named by an installed app: the app is there, so it is not a removed app's.
        s.agent("Library/LaunchAgents/a.plist", ["Label": "com.example.beta", "Program": s.gone])
        s.agent("Library/LaunchAgents/b.plist", ["Label": "com.x.b", "AssociatedBundleIdentifiers": ["com.example.beta"], "Program": s.gone])
        s.agent("Library/LaunchAgents/c.plist", ["Label": "com.x.c", "Program": app + "/Contents/MacOS/gone"])
        // Launch Services knows the app somewhere else.
        s.agent("Library/LaunchAgents/d.plist", ["Label": "com.x.d", "Program": s.gone])
        // Another volume, a bare name, a guarded folder and a cloud folder are not looked at.
        s.agent("Library/LaunchAgents/e.plist", ["Label": "com.x.e", "Program": "/Volumes/Backup/bin/tool"])
        s.agent("Library/LaunchAgents/f.plist", ["Label": "com.x.f", "ProgramArguments": ["tool"]])
        s.agent("Library/LaunchAgents/g.plist", ["Label": "com.x.g", "Program": s.home + "/Documents/tool"])
        s.agent("Library/LaunchAgents/h.plist", ["Label": "com.x.h", "Program": s.home + "/Library/Mobile Documents/tool"])
        // Apple's label, even with its program gone.
        s.agent("Library/LaunchAgents/i.plist", ["Label": "com.apple.old", "Program": s.gone])
        let elsewhere = s.apps.tmp.mkdirs("elsewhere/D.app")
        let rep = s.reader(elsewhere: ["com.x.d": [elsewhere]]).read()
        #expect(rep.leftovers.isEmpty, "\(rep.leftovers.map(\.path))")
        let state = Dictionary(uniqueKeysWithValues: rep.items.map { ($0.label ?? "", $0.programState) })
        #expect(state["com.x.e"] == .notChecked && state["com.x.f"] == .notChecked && state["com.x.g"] == .notChecked && state["com.x.h"] == .notChecked)
        #expect(state["com.x.c"] == .missing)
    }

    @Test func appleSecurityNetworkAndManagementItemsAreLeftAlone() {
        let s = BackgroundSandbox()
        let tool = s.program("tool")
        let tailscaled = s.program("tailscaled")
        let shell = "/bin/sh"
        let signed = s.program("signed")
        s.agent("Library/LaunchAgents/1.plist", ["Label": "com.apple.thing", "Program": tool])
        s.agent("Library/LaunchAgents/2.plist", ["Label": "com.crowdstrike.falcon.ui", "Program": tool])
        s.agent("Library/LaunchAgents/3.plist", ["Label": "com.cisco.secureclient.gui", "Program": tool])
        s.agent("Library/LaunchAgents/4.plist", ["Label": "com.jamf.management.agent", "Program": tool])
        s.agent("Library/LaunchDaemons/5.plist", under: s.system, ["Label": "sh.brew.tailscale", "Program": tailscaled])
        s.agent("Library/LaunchAgents/6.plist", ["Label": "com.example.apple-binary", "Program": signed])
        s.agent("Library/LaunchAgents/7.plist", ["Label": "com.oortdrive.clean.menu", "Program": tool])
        // A shell is Apple's, but the plist that runs it is not: it is not left alone for that.
        s.agent("Library/LaunchAgents/8.plist", ["Label": "com.example.script", "ProgramArguments": [shell, "-c", "true"]])
        s.agent("Library/LaunchAgents/9.plist", ["Label": "com.example.plain", "Program": tool])
        // An app with a system extension, and its agent.
        let vpn = s.apps.app("Some VPN", id: "com.example.somevpn")
        s.apps.put("Applications/Some VPN.app/Contents/Library/SystemExtensions/x.systemextension/Contents/Info.plist")
        s.agent("Library/LaunchAgents/10.plist", ["Label": "com.example.somevpn.agent", "Program": vpn + "/Contents/MacOS/Some VPN"])
        let rep = s.reader(signer: [signed: CodeSigner(teamId: nil, name: "Apple", apple: true)]).read()
        let alone = Dictionary(uniqueKeysWithValues: rep.items.map { ($0.label ?? "", $0.leaveAlone) })
        for l in ["com.apple.thing", "com.crowdstrike.falcon.ui", "com.cisco.secureclient.gui", "com.jamf.management.agent", "sh.brew.tailscale",
                  "com.example.apple-binary", "com.oortdrive.clean.menu", "com.example.somevpn.agent"] {
            #expect(alone[l] != nil && alone[l]! != nil, "\(l) is not left alone")
        }
        #expect(alone["com.example.script"]! == nil)
        #expect(alone["com.example.plain"]! == nil)
        #expect(rep.items.first { $0.label == "com.example.script" }?.runsMacOSTool == true)
        #expect(rep.items.first { $0.label == "com.example.script" }?.signer == nil)
        #expect(alone["com.example.somevpn.agent"]! == BackgroundReader.systemExtensionNote)
    }

    /// Fail closed: without the list, every item is left alone and none is a leftover.
    @Test func withoutTheRulesEverythingIsLeftAlone() {
        let s = BackgroundSandbox()
        s.agent("Library/LaunchAgents/a.plist", ["Label": "com.example.a", "Program": s.program("a")])
        s.agent("Library/LaunchAgents/b.plist", ["Label": "net.removed.b", "Program": s.gone])
        var noList = s.apps.appRules
        noList.backgroundLeaveAlone = nil
        for rules in [AppRuleSet?.none, noList] {
            let rep = s.reader(rules: .some(rules)).read()
            #expect(rep.items.count == 2)
            #expect(rep.items.allSatisfy { $0.leaveAlone == BackgroundReader.rulesMissing })
            #expect(rep.leftovers.isEmpty)
        }
    }

    @Test func theAppPageLineSaysOnlyWhatIsTrue() {
        let s = BackgroundSandbox()
        let a = s.apps.app("Gamma", id: "com.example.gamma", nested: ["com.example.gamma.login"])
        let b = s.apps.app("Delta", id: "com.example.delta")
        let c = s.apps.app("Epsilon", id: "com.example.epsilon")
        s.apps.app("Zeta", id: "com.example.zeta")
        s.agent("Library/LaunchAgents/d.plist", ["Label": "com.example.delta", "Program": b + "/Contents/MacOS/Delta", "RunAtLoad": true])
        s.agent("Library/LaunchDaemons/e.plist", under: s.system, ["Label": "com.example.epsilon.d", "Program": c + "/Contents/MacOS/Epsilon", "RunAtLoad": true])
        let rep = s.reader().read()
        #expect(rep.line(ofApp: a) == "Can run in the background when you turn it on in the app")
        #expect(rep.line(ofApp: b) == "Starts at login")
        #expect(rep.line(ofApp: c) == "Runs in the background")
        #expect(rep.line(ofApp: s.home + "/Applications/Zeta.app") == nil)
    }

    /// Reading changes nothing in the tree.
    @Test func readingChangesNothing() {
        let s = BackgroundSandbox()
        s.agent("Library/LaunchAgents/a.plist", ["Label": "com.example.a", "Program": s.program("a")])
        s.agent("Library/LaunchAgents/b.plist", ["Label": "net.removed.b", "Program": s.gone])
        s.apps.app("Eta", id: "com.example.eta", nested: ["com.example.eta.login"])
        let before = s.snapshot()
        _ = s.reader().read()
        #expect(s.snapshot() == before)
    }

    @Test func developerNamesComeFromTheCertificate() {
        #expect(CodeSigner.developerName("Developer ID Application: Example Inc (ABCDE12345)") == "Example Inc")
        #expect(CodeSigner.developerName("Apple Development: A Person (ABCDE12345)") == "A Person")
        #expect(CodeSigner.developerName("Software Signing") == "Apple")
        #expect(CodeSigner.developerName("macOS Software Signing") == "Apple")
        #expect(CodeSigner.developerName("Apple Mac OS Application Signing") == "the App Store")
    }

    /// The live signature reader on one of macOS's own programs: Apple's, no team.
    @Test func theSignatureOfAMacOSProgramIsApples() {
        let s = CodeSigner.read("/usr/bin/true")
        #expect(s?.apple == true && s?.teamId == nil)
    }

    // MARK: the Apps tab's leftovers

    @Test func aLeftoverAgentCountsInTheAppsLeftoversButIsNotRemovableYet() throws {
        let s = BackgroundSandbox()
        s.apps.app("Theta", id: "com.example.theta")
        s.agent("Library/LaunchAgents/net.removed.updater.plist", ["Label": "net.removed.updater", "Program": s.gone, "RunAtLoad": true])
        // A removed app with support files and its own agent: one leftover.
        s.apps.put("Library/Saved Application State/org.gonesoft.writer.savedState/w")
        s.apps.put("Library/Application Support/org.gonesoft.writer/db")
        s.agent("Library/LaunchAgents/org.gonesoft.writer.helper.plist", ["Label": "org.gonesoft.writer.helper", "AssociatedBundleIdentifiers": ["org.gonesoft.writer"], "Program": s.gone])
        let rep = s.apps.reader().read()
        let updater = try #require(rep.leftovers.first { $0.bundleId == "net.removed.updater" })
        #expect(updater.parts.count == 1)
        #expect(updater.parts[0].removable == false && updater.parts[0].tickedByDefault == false)
        #expect(updater.parts[0].note == AppsReader.leftoverAgentNote)
        let writer = try #require(rep.leftovers.first { $0.bundleId == "org.gonesoft.writer" })
        #expect(writer.parts.contains { $0.path.hasSuffix("org.gonesoft.writer.helper.plist") && !$0.removable })
        #expect(writer.parts.contains { $0.path.hasSuffix("/Application Support/org.gonesoft.writer") && $0.removable })
        // Nothing of these is in a plan.
        let ids = Set(rep.leftovers.flatMap(\.parts).map(\.id))
        #expect(AppsRemoval.items(leftovers: rep.leftovers, ticked: ids).allSatisfy { !$0.path.contains("/LaunchAgents/") })
    }

    // MARK: the list is data and loads fail closed

    @Test func theBundledListLeavesAppleAloneAndBadListsDoNotLoad() throws {
        let rules = try AppRuleLoader.loadBundled()
        let groups = try #require(rules.backgroundLeaveAlone)
        #expect(groups.contains { $0.kind == "apple" && $0.matches("com.apple.anything") })
        #expect(Set(groups.map(\.kind)) == ["apple", "security", "network", "management"])
        let url = try #require(AppRuleLoader.bundledURL())
        let good = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        func load(_ change: (inout [[String: Any]]) -> Void) -> Bool {
            var top = good
            var g = top["backgroundLeaveAlone"] as! [[String: Any]]
            change(&g)
            top["backgroundLeaveAlone"] = g
            return (try? AppRuleLoader.load(data: JSONSerialization.data(withJSONObject: top))) != nil
        }
        #expect(load { _ in })
        #expect(!load { $0.removeAll { ($0["kind"] as? String) == "apple" } })
        #expect(!load { $0[1]["prefixes"] = ["com"] })
        #expect(!load { $0[1]["prefixes"] = ["Com.Example"] })
        #expect(!load { $0[1]["prefixes"] = ["com.example."] })
        #expect(!load { $0[1]["kind"] = "other" })
        #expect(!load { $0[1]["extra"] = true })
        #expect(!load { $0[2]["programNames"] = ["bin/x"] })
    }

    /// SPEC section 3, rule 9 and the plan's rule for this read: no tool that asks for an administrator, never the
    /// Background Task Management store, nothing that starts a program.
    @Test func theReaderNamesNoPromptingSource() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/OortCleanCore/Apps/BackgroundItems.swift")
        let code = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
            .map { l in l.range(of: "//").map { String(l[..<$0.lowerBound]) } ?? String(l) }.joined(separator: "\n")
        for w in ["sfltool", "backgroundtaskmanagement", "/private/var/db", "dumpbtm", "Authorization", "osascript", "Process(",
                  "CommandRunner", "launchctl", "pluginkit", "systemextensionsctl", "sudo", "SMAppService", "LSSharedFileList"] {
            #expect(!code.contains(w), "BackgroundItems.swift names \(w)")
        }
    }
}
