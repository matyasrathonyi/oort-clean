// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The developer, package-manager and downloaded-tool rules added 2026-12-05 (docs/RULES.md). Each rule matches its
// sample in a temporary home and nothing that only looks alike. Every test works inside a temporary folder it made.

import Darwin
import Foundation
import Testing
@testable import OortCleanCore

@Suite struct DevRulesTests {
    /// The rules added on 2026-12-05, with the default tick each must have.
    static let added: [String: Bool] = [
        "pip-cache": false, "pnpm-store-prune": true, "go-module-cache": false, "cocoapods-cache": false,
        "cargo-registry-src": true, "cargo-git-checkouts": true, "cargo-registry-cache": false,
        "jetbrains-caches": false, "jetbrains-logs": true, "vscode-code-cache": true, "vscode-logs": true,
        "simulator-dyld-cache": false, "playwright-browsers": false, "puppeteer-browsers": false, "huggingface-hub": false,
    ]

    /// Path samples of each moving rule, relative to the home folder. Each is a direct child of the rule's base.
    static let samples: [String: String] = [
        "cargo-registry-src": ".cargo/registry/src/index.crates.io-0000",
        "cargo-git-checkouts": ".cargo/git/checkouts/somecrate-0000",
        "cargo-registry-cache": ".cargo/registry/cache/index.crates.io-0000",
        "jetbrains-caches": "Library/Caches/JetBrains/IntelliJIdea2025.3",
        "jetbrains-logs": "Library/Logs/JetBrains/IntelliJIdea2025.3",
        "vscode-code-cache": "Library/Application Support/Code/Code Cache/js",
        "vscode-logs": "Library/Application Support/Code/logs/20261201T101010",
        "simulator-dyld-cache": "Library/Developer/CoreSimulator/Caches/dyld/24A335",
        "playwright-browsers": "Library/Caches/ms-playwright/chromium-1140",
        "puppeteer-browsers": ".cache/puppeteer/chrome",
        "huggingface-hub": ".cache/huggingface/hub/models--org--name",
    ]

    /// Folders the owner commands size: each must exist for its rule to be listed.
    static let commandFolders: [String: [String]] = [
        "pip-cache": ["Library/Caches/pip/http-v2"],
        "pnpm-store-prune": ["Library/pnpm/store/v10", "Library/Caches/pnpm/metadata"],
        "go-module-cache": ["go/pkg/mod/cache"],
        "cocoapods-cache": ["Library/Caches/CocoaPods/Pods"],
    ]

    /// Things that look like the samples and must not be matched by any rule added here.
    static let lookalikes = [
        "Developer/app/cache/data.bin",                       // a project folder named cache
        "Developer/app/node_modules/left-pad/index.js",       // dependencies inside a project
        "Developer/app/.cache/huggingface/hub/x",             // a project's own cache
        ".cargo/bin/ripgrep",                                 // installed tool
        ".cargo/registry/index/index.crates.io-0000/config.json",
        ".cargo/git/db/somecrate-0000/HEAD",
        "go/bin/gopls",
        "Library/Application Support/Code/User/settings.json",
        "Library/Application Support/Code/User/workspaceStorage/abc/state.vscdb",
        "Library/Application Support/Code/Backups/1/untitled",
        "Library/Application Support/JetBrains/IntelliJIdea2025.3/options/ide.general.xml",
        ".cache/huggingface/token",
        ".cache/huggingface/xet/env/staging/x",
        "Library/Developer/CoreSimulator/Devices/ABC/device.plist",
        ".claude/projects/p/session.jsonl",
        ".codex/sessions/s.jsonl",
        ".cursor/rules/x.mdc",
        ".gemini/tmp/h/chats/c.json",
        ".grok/history",
    ]

    func makeHome(_ t: TempDir) -> String {
        let home = t.mkdirs("home")
        for (_, rel) in Self.samples { t.write("home/" + rel + "/f.bin", bytes: 8192) }
        for (_, rels) in Self.commandFolders { for r in rels { t.write("home/" + r + "/f.bin", bytes: 8192) } }
        for rel in Self.lookalikes { t.write("home/" + rel, bytes: 8192) }
        return home
    }

    /// The bundled rules with each owner command pointed at a fake tool in the temporary folder.
    func rulesWithFakeTools(_ t: TempDir) throws -> RuleSet {
        var rules = try RuleLoader.loadBundled()
        let tool = t.write("bin/tool")
        chmod(tool, 0o755)
        for i in rules.rules.indices where Self.commandFolders[rules.rules[i].id] != nil {
            rules.rules[i].action.executableCandidates = [tool]
        }
        return rules
    }

    @Test func everyAddedRuleIsLoadedWithEvidenceAndItsDefault() throws {
        let rules = try RuleLoader.loadBundled()
        for (id, ticked) in Self.added {
            let r = try #require(rules.rule(id), "missing rule \(id)")
            #expect(r.tickedByDefault == ticked, "\(id) default")
            #expect(!(r.evidence ?? []).isEmpty, "\(id) has no evidence")
            #expect(r.afterwards != nil, "\(id) does not say what the person waits for")
        }
        // Downloads a person chose, and browsers tests need, are never ticked.
        for id in ["huggingface-hub", "playwright-browsers", "puppeteer-browsers"] { #expect(rules.rule(id)?.tickedByDefault == false) }
    }

    @Test func eachRuleMatchesItsSampleAndNoLookalike() throws {
        let t = TempDir()
        let home = makeHome(t)
        let rules = try rulesWithFakeTools(t)
        let m = Matcher(rules: rules, denyList: try DenyList.loadBundled(), home: home, liveState: FakeLiveState(),
                        runner: FakeRunner())
        let report = m.report()
        var byRule: [String: [String]] = [:]
        for g in report.groups { byRule[g.ruleId] = g.items.map { String($0.path.dropFirst(home.count + 1)) } }
        for (id, rel) in Self.samples {
            #expect(byRule[id] == [rel], "\(id) listed \(byRule[id] ?? [])")
            let g = try #require(report.groups.first { $0.ruleId == id })
            #expect(g.items.allSatisfy { $0.ticked == Self.added[id] }, "\(id) tick")
            #expect(g.afterwards != nil)
        }
        for (id, _) in Self.commandFolders {
            let g = try #require(report.groups.first { $0.ruleId == id })
            let c = try #require(g.command, "\(id) offers no command")
            #expect(c.ticked == Self.added[id], "\(id) tick")
            #expect((c.folderBytes ?? 0) > 0)
        }
        // No look-alike is an item of any rule, and the app-caches rule does not list a folder another rule owns.
        let all = report.groups.flatMap { $0.items.map(\.path) }
        for rel in Self.lookalikes {
            let p = home + "/" + rel
            #expect(!all.contains { isSameOrUnder(p, $0) }, "\(rel) was matched")
        }
        let caches = byRule["user-caches"] ?? []
        for owned in ["Library/Caches/JetBrains", "Library/Caches/ms-playwright", "Library/Caches/pip", "Library/Caches/CocoaPods", "Library/Caches/pnpm"] {
            #expect(!caches.contains(owned), "user-caches listed \(owned)")
        }
    }

    @Test func aRuleListsNothingWhenItsFolderIsMissing() throws {
        let t = TempDir()
        let home = t.mkdirs("home")
        let rules = try rulesWithFakeTools(t)
        let m = Matcher(rules: rules, denyList: try DenyList.loadBundled(), home: home, liveState: FakeLiveState(), runner: FakeRunner(),
                        only: Set(Self.added.keys))
        for g in m.report().groups { #expect(g.items.isEmpty && g.command == nil, "\(g.ruleId)") }
    }

    @Test func aRunningOwnerBlocksItsItems() throws {
        let t = TempDir()
        let home = makeHome(t)
        let rules = try RuleLoader.loadBundled()
        let m = Matcher(rules: rules, denyList: try DenyList.loadBundled(), home: home,
                        liveState: FakeLiveState(running: ["com.microsoft.VSCode", "cargo"]), runner: FakeRunner(),
                        only: ["vscode-code-cache", "cargo-registry-src"])
        for g in m.report().groups {
            #expect(!g.items.isEmpty && g.items.allSatisfy { !$0.ticked && $0.blockers.map(\.code).contains("ownerRunning") })
        }
    }

    /// One folder is one rule's: the engine refuses it under any other rule, and moves a child under its own.
    @Test func theEngineMovesOnlyUnderTheOwningRule() throws {
        let t = TempDir()
        let home = makeHome(t)
        let holding = t.mkdirs("holding")
        let rules = try RuleLoader.loadBundled()
        let roots = [home + "/Library/Caches", home + "/Library/Caches/JetBrains", home + "/Library/Application Support/Code/Code Cache"]
        var env = RemovalEnvironment(allowedRoots: roots, holdingRoot: holding, home: home, rules: rules,
                                     denyList: try DenyList.loadBundled(), liveState: FakeLiveState(), runner: FakeRunner())
        env.personal = .memory()
        let e = try RemovalEngine(env)
        func item(_ rel: String, _ rule: String) -> PlanItem {
            let st = lstatItem(home + "/" + rel)!
            return PlanItem(ruleId: rule, path: home + "/" + rel, identity: ItemIdentity(st), allocated: Int64(st.st_blocks) * 512)
        }
        let plan = CleanPlan(rulesVersion: rules.rulesVersion, denyListVersion: "", home: home, items: [
            item("Library/Caches/JetBrains", "user-caches"),
            item(Self.samples["jetbrains-caches"]!, "jetbrains-caches"),
            item(Self.samples["vscode-code-cache"]!, "vscode-code-cache"),
        ], commands: [])
        let r = e.run(plan, mode: .remove)
        #expect(r.items.map(\.status) == [.skipped, .moved, .moved])
        #expect(r.items[0].reasons.map(\.code).contains("otherRule"))
        #expect(exists(home + "/Library/Caches/JetBrains"))
        #expect(exists(home + "/Library/Application Support/Code/User/settings.json"))
    }

    /// Every folder the rules may move inside can be an allowed root at once, next to the real holding folder.
    @Test func allRuleFoldersAreValidRootsBesideTheHoldingFolder() throws {
        let t = TempDir()
        let home = makeHome(t)
        let holding = t.mkdirs("home/Library/Application Support/oort clean/Held")
        let rules = try RuleLoader.loadBundled()
        var roots: [String] = []
        for r in rules.rules where r.action.kind == .moveToHolding {
            if let b = r.target.base { t.mkdirs("home/" + b); roots.append(home + "/" + b) }
            for s in r.target.searchRoots ?? [] { t.mkdirs("home/" + s); roots.append(home + "/" + s) }
        }
        _ = try RemovalEngine(RemovalEnvironment(allowedRoots: roots, holdingRoot: holding, home: home, rules: rules,
                                                 denyList: try DenyList.loadBundled(), liveState: FakeLiveState(), runner: FakeRunner()))
    }

    // MARK: agent tools: sessions, transcripts, memories, settings and credentials are never removed

    @Test func agentToolFoldersAreDeniedEvenIfARuleNamedThem() throws {
        let deny = try DenyList.loadBundled()
        let home = "/Users/someone"
        for rel in [".claude", ".claude/projects/p/s.jsonl", ".claude.json", ".claude_pool/projects", ".claude-work",
                    ".codex/sessions", ".cursor", ".gemini/tmp", ".grok", ".copilot/session-state", ".continue",
                    ".codeium/windsurf", "Library/Application Support/Claude", "Library/Application Support/Cursor/User",
                    "Library/Application Support/Code/User/workspaceStorage", "Library/Application Support/Code/Backups",
                    "Library/Application Support/JetBrains", ".cargo/bin", ".cargo/credentials.toml", "go/bin", ".m2/repository",
                    ".ollama/models", ".ssh"] {
            #expect(deny.denial(for: home + "/" + rel, home: home) != nil, "\(rel) is not denied")
        }
        #expect(deny.denial(for: home + "/.cargo/registry/src/x", home: home) == nil)
        #expect(deny.denial(for: home + "/Library/Caches/ms-playwright/chromium-1", home: home) == nil)

        // A rule that named an agent folder would list its contents as denied, and the engine would refuse them.
        let t = TempDir()
        let h = t.mkdirs("home")
        t.write("home/.claude/debug/log.txt")
        var rules = try RuleLoader.loadBundled()
        var r = try #require(rules.rule("jetbrains-logs"))
        r.id = "agent-test"; r.target.base = ".claude"; r.tickedByDefault = true
        rules.rules.append(r)
        let g = Matcher(rules: rules, denyList: deny, home: h, liveState: FakeLiveState(), runner: FakeRunner(), only: ["agent-test"]).report().groups[0]
        #expect(!g.items.isEmpty && g.items.allSatisfy { !$0.ticked && $0.blockers.map(\.code).contains("denied") })
        let st = lstatItem(h + "/.claude/debug")!
        var env = RemovalEnvironment(allowedRoots: [h + "/.claude"], holdingRoot: t.mkdirs("holding"), home: h, rules: rules,
                                     denyList: deny, liveState: FakeLiveState(), runner: FakeRunner())
        env.personal = .memory()
        let out = try RemovalEngine(env).run(CleanPlan(rulesVersion: "", denyListVersion: "", home: h, items: [
            PlanItem(ruleId: "agent-test", path: h + "/.claude/debug", identity: ItemIdentity(st), allocated: 1)], commands: []), mode: .remove)
        #expect(out.items.map(\.status) == [.skipped] && out.items[0].reasons.map(\.code).contains("denied"))
        #expect(exists(h + "/.claude/debug/log.txt"))
    }

    // MARK: the rules file still fails closed

    @Test func malformedEvidenceOrAfterwardsFailsTheLoad() throws {
        let url = try #require(RuleLoader.bundledURL())
        let text = try String(contentsOf: url, encoding: .utf8)
        let cases = [
            text.replacingOccurrences(of: "https://pip.pypa.io/en/stable/topics/caching/ (read 2026-12-05)", with: "pip docs"),
            text.replacingOccurrences(of: "\"afterwards\": \"Nothing.\"", with: "\"afterwards\": \" \""),
            text.replacingOccurrences(of: "\"afterwards\": \"The next pip install", with: "\"afterward\": \"The next pip install"),
        ]
        for c in cases {
            #expect(c != text)
            #expect(throws: RuleLoadError.self) { try RuleLoader.load(data: Data(c.utf8)) }
        }
    }
}
