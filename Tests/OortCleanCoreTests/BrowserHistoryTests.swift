// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// Browser history (docs/RULES.md, "Browser history"): for the Chromium family, each profile's `History` database
// and its `-journal`, never ticked by default, only with the browser closed. Everything else in the profile stays:
// cookies, site storage, sessions, bookmarks, passwords, autofill, extensions and settings. The deny list lets
// these exact files through for their own rule and no other.

import Darwin
import Foundation
import SQLite3
import Testing
@testable import OortCleanCore

struct HistoryLayout: Sendable, CustomStringConvertible {
    var rule: String
    var app: String
    var bundleId: String
    /// The browser's data folder, relative to the home folder, holding its profiles.
    var data: String
    var description: String { rule }

    static let profiles = ["Default", "Profile 1"]
    var historyFiles: [String] { Self.profiles.flatMap { ["\(data)/\($0)/History", "\(data)/\($0)/History-journal"] } }
    /// Everything else a profile holds: sign-ins, site data, bookmarks, passwords, autofill, extensions, settings,
    /// and the databases beside History that Chrome rebuilds from it or that bookmarks use.
    var kept: [String] {
        var k = ["\(data)/Local State", "\(data)/First Run", "\(data)/System Profile/History", "\(data)/Guest Profile/History"]
        for p in Self.profiles {
            k += ["Cookies", "Cookies-journal", "Local Storage/leveldb/000003.log", "Session Storage/000003.log",
                  "IndexedDB/https_example.com_0.indexeddb.leveldb/LOG", "Sessions/Session_13300000000000000",
                  "Sessions/Tabs_13300000000000000", "Web Data", "Web Data-journal", "Login Data", "Login Data-journal",
                  "Login Data For Account", "Extensions/abcdefghijklmnop/1.0_0/manifest.json",
                  "Local Extension Settings/abcdefghijklmnop/000003.log", "Bookmarks", "Bookmarks.bak", "Preferences",
                  "Secure Preferences", "Service Worker/Database/000003.log", "Top Sites", "Top Sites-journal", "Favicons",
                  "Favicons-journal", "Shortcuts", "Shortcuts-journal", "Network Action Predictor", "Visited Links",
                  "History Provider Cache", "History.bak", "Archived History", "DIPS", "Account Web Data",
                  "Network/Cookies"].map { "\(data)/\(p)/\($0)" }
        }
        return k
    }
}

@Suite struct BrowserHistoryTests {
    static let browsers: [HistoryLayout] = [
        HistoryLayout(rule: "chrome-history", app: "Chrome", bundleId: "com.google.Chrome",
                      data: "Library/Application Support/Google/Chrome"),
        HistoryLayout(rule: "edge-history", app: "Edge", bundleId: "com.microsoft.edgemac",
                      data: "Library/Application Support/Microsoft Edge"),
        HistoryLayout(rule: "brave-history", app: "Brave", bundleId: "com.brave.Browser",
                      data: "Library/Application Support/BraveSoftware/Brave-Browser"),
        HistoryLayout(rule: "vivaldi-history", app: "Vivaldi", bundleId: "com.vivaldi.Vivaldi",
                      data: "Library/Application Support/Vivaldi"),
        HistoryLayout(rule: "arc-history", app: "Arc", bundleId: "company.thebrowser.Browser",
                      data: "Library/Application Support/Arc/User Data"),
    ]

    func makeHome(_ t: TempDir, _ b: HistoryLayout) -> String {
        let home = t.mkdirs("home")
        for rel in b.kept + b.historyFiles { t.write("home/" + rel, bytes: 8192) }
        return home
    }

    func files(under home: String) -> Set<String> {
        var out = Set<String>()
        let e = FileManager.default.enumerator(atPath: home)!
        while let rel = e.nextObject() as? String {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: home + "/" + rel, isDirectory: &isDir), !isDir.boolValue { out.insert(rel) }
        }
        return out
    }

    func roots(_ rules: RuleSet, home: String) -> [String] {
        rules.rules.filter { $0.action.kind == .moveToHolding }
            .flatMap { [$0.target.base].compactMap { $0 } + ($0.target.searchRoots ?? []) }
            .map { home + "/" + $0 }.filter { lstatItem($0) != nil }
    }

    func engine(_ t: TempDir, home: String, rules: RuleSet, deny: DenyList, live: FakeLiveState = FakeLiveState()) throws -> RemovalEngine {
        var env = RemovalEnvironment(allowedRoots: roots(rules, home: home), holdingRoot: t.mkdirs("holding"), home: home,
                                     rules: rules, denyList: deny, liveState: live, runner: FakeRunner())
        env.personal = .memory()
        return try RemovalEngine(env)
    }

    /// One group, "Browser history", never ticked by default: Junk's one press never takes it.
    @Test(arguments: browsers) func historyIsListedUnticked(_ b: HistoryLayout) throws {
        let t = TempDir()
        let home = makeHome(t, b)
        let rules = try RuleLoader.loadBundled(), deny = try DenyList.loadBundled()
        let report = Matcher(rules: rules, denyList: deny, home: home, liveState: FakeLiveState(), runner: FakeRunner()).report()
        let g = try #require(report.groups.first { $0.ruleId == b.rule })
        #expect(g.group == "Browser history")
        #expect(g.title == "\(b.app) history")
        #expect(!g.tickedByDefault && g.ownData == true)
        #expect(Set(g.items.map(\.path)) == Set(b.historyFiles.map { home + "/" + $0 }))
        #expect(g.items.allSatisfy { !$0.ticked && $0.blockers.isEmpty }, "\(g.items.map { ($0.path, $0.blockers) })")
        // The person's default in Settings cannot tick it either.
        let ticked = report.withDefaultTicks([b.rule: true]).groups.first { $0.ruleId == b.rule }
        #expect(ticked?.items.allSatisfy { !$0.ticked } == true)
        #expect(!JunkTickDefaults.ticks(ruleId: b.rule, ruleDefault: false, overrides: [b.rule: true], ownData: true))
        #expect(JunkTickDefaults.fixedReason(ruleId: b.rule, ownData: true) != nil)
    }

    /// The person ticks the whole group: only History and its journal go. Bookmarks, cookies, passwords, sessions,
    /// site storage, extensions, settings and every other database of the profile stay.
    @Test(arguments: browsers) func aCleanOfTheGroupTakesOnlyHistory(_ b: HistoryLayout) throws {
        let t = TempDir()
        let home = makeHome(t, b)
        let rules = try RuleLoader.loadBundled(), deny = try DenyList.loadBundled()
        let report = Matcher(rules: rules, denyList: deny, home: home, liveState: FakeLiveState(), runner: FakeRunner()).report()
        let items = report.groups.filter { $0.ruleId == b.rule || $0.items.contains(where: \.ticked) }
            .flatMap { g in g.items.filter { g.ruleId == b.rule || $0.ticked } }
        let plan = CleanPlan(rulesVersion: rules.rulesVersion, denyListVersion: deny.listVersion, home: home,
                             items: items.map { PlanItem(ruleId: $0.ruleId, path: $0.path, identity: $0.identity, allocated: $0.allocated) },
                             commands: [])
        let before = files(under: home)
        let r = try engine(t, home: home, rules: rules, deny: deny).run(plan, mode: .remove)
        #expect(r.items.allSatisfy { $0.status == .moved }, "\(r.items.map { ($0.path, $0.reasons.map(\.code)) })")
        let gone = before.subtracting(files(under: home))
        #expect(gone == Set(b.historyFiles), "gone: \(gone.sorted())")
        for k in b.kept { #expect(exists(home + "/" + k), "lost \(k)") }
    }

    /// Even a plan that names them directly under the history rule cannot take anything but History and its journal:
    /// every other file of the profile, and each folder above it, is refused.
    @Test(arguments: browsers) func theHistoryRuleTakesNothingElse(_ b: HistoryLayout) throws {
        let t = TempDir()
        let home = makeHome(t, b)
        let rules = try RuleLoader.loadBundled(), deny = try DenyList.loadBundled()
        let e = try engine(t, home: home, rules: rules, deny: deny)
        var paths = Set<String>()
        for k in b.kept + b.historyFiles {
            var p = (k as NSString).deletingLastPathComponent
            while p.contains("/") { paths.insert(p); p = (p as NSString).deletingLastPathComponent }
        }
        paths.formUnion(b.kept)
        for rel in paths.sorted() {
            let st = lstatItem(home + "/" + rel)!
            let item = PlanItem(ruleId: b.rule, path: home + "/" + rel, identity: ItemIdentity(st), allocated: 0)
            let r = e.run(CleanPlan(rulesVersion: rules.rulesVersion, denyListVersion: deny.listVersion, home: home,
                                    items: [item], commands: []), mode: .remove)
            #expect(r.items.first?.status == .skipped, "\(b.rule) took \(rel)")
        }
        for k in b.kept { #expect(exists(home + "/" + k), "lost \(k)") }
    }

    /// History is still the deny list's for every other rule and every other engine: the cache rule, App caches and
    /// a plan with no rule cannot take it.
    @Test(arguments: browsers) func historyStaysDeniedForEveryOtherRule(_ b: HistoryLayout) throws {
        let t = TempDir()
        let home = makeHome(t, b)
        let deny = try DenyList.loadBundled()
        for f in b.historyFiles {
            let p = home + "/" + f
            #expect(deny.denial(for: p, home: home) != nil)
            #expect(deny.denial(for: p, home: home, allowing: .apps) != nil)
            #expect(deny.denial(for: p, home: home, allowingOwnFiles: true) != nil)
            for other in ["user-caches", b.rule.replacingOccurrences(of: "-history", with: "-cache"), "trash", "own-files"] {
                #expect(deny.denial(for: p, home: home, forRule: other) != nil, "\(other) may take \(f)")
            }
            #expect(deny.denial(for: p, home: home, forRule: b.rule) == nil)
        }
        let rules = try RuleLoader.loadBundled()
        let e = try engine(t, home: home, rules: rules, deny: deny)
        for f in b.historyFiles {
            let st = lstatItem(home + "/" + f)!
            for rule in ["user-caches", b.rule.replacingOccurrences(of: "-history", with: "-cache")] {
                let item = PlanItem(ruleId: rule, path: home + "/" + f, identity: ItemIdentity(st), allocated: 0)
                let r = e.run(CleanPlan(rulesVersion: rules.rulesVersion, denyListVersion: deny.listVersion, home: home,
                                        items: [item], commands: []), mode: .remove)
                #expect(r.items.first?.status == .skipped, "\(rule) took \(f)")
            }
        }
    }

    /// While the browser runs, history cannot be ticked, and the row says to quit it.
    @Test(arguments: browsers) func aRunningBrowserBlocksItsHistory(_ b: HistoryLayout) throws {
        let t = TempDir()
        let home = makeHome(t, b)
        let m = Matcher(rules: try RuleLoader.loadBundled(), denyList: try DenyList.loadBundled(), home: home,
                        liveState: FakeLiveState(running: [b.bundleId]), runner: FakeRunner(), only: [b.rule])
        let g = try #require(m.report().groups.first)
        #expect(!g.items.isEmpty)
        for i in g.items { #expect(i.blockers.contains { $0.code == "ownerRunning" && $0.message == "Quit \(b.app) to clean this." }) }
    }

    /// A journal and its database go together: a journal alone while History stays, or History alone while its
    /// journal holds data, is refused, because SQLite needs a journal it has not finished with to repair the database.
    @Test func aJournalNeverGoesWithoutItsDatabase() throws {
        let t = TempDir()
        let b = Self.browsers[0]
        let home = makeHome(t, b)
        let rules = try RuleLoader.loadBundled(), deny = try DenyList.loadBundled()
        let e = try engine(t, home: home, rules: rules, deny: deny)
        func item(_ rel: String) -> PlanItem {
            let st = lstatItem(home + "/" + rel)!
            return PlanItem(ruleId: b.rule, path: home + "/" + rel, identity: ItemIdentity(st), allocated: 0)
        }
        func plan(_ items: [PlanItem]) -> CleanPlan {
            CleanPlan(rulesVersion: rules.rulesVersion, denyListVersion: deny.listVersion, home: home, items: items, commands: [])
        }
        let journal = "\(b.data)/Default/History-journal", db = "\(b.data)/Default/History"
        // The database alone, while its journal holds data, stays too.
        var r = e.run(plan([item(db)]), mode: .remove)
        #expect(r.items.first?.status == .skipped && r.items.first?.reasons.contains { $0.code == "journalLeftBehind" } == true)
        #expect(exists(home + "/" + db))
        r = e.run(plan([item(journal)]), mode: .remove)
        #expect(r.items.first?.status == .skipped && r.items.first?.reasons.contains { $0.code == "journalWithoutDatabase" } == true)
        #expect(exists(home + "/" + journal))
        // With its database in the same plan, both go, whatever their order in the plan.
        r = e.run(plan([item(journal), item(db)]), mode: .remove)
        #expect(r.items.allSatisfy { $0.status == .moved }, "\(r.items.map { ($0.path, $0.reasons.map(\.code)) })")
        // A journal whose database is already gone may go alone.
        let j1 = "\(b.data)/Profile 1/History-journal"
        #expect(unlink(home + "/\(b.data)/Profile 1/History") == 0)
        r = e.run(plan([item(j1)]), mode: .remove)
        #expect(r.items.first?.status == .moved)
    }

    /// Only a regular file named History is taken: a folder or a link by that name is not listed, and the engine
    /// refuses it, so the exception can never reach anything the name points at.
    @Test func onlyARegularHistoryFile() throws {
        let t = TempDir()
        let home = t.mkdirs("home")
        let data = "Library/Application Support/Google/Chrome"
        t.write("home/\(data)/Default/Cookies", bytes: 8192)
        t.write("home/\(data)/Default/History/inside", bytes: 8192)          // a folder named History
        t.mkdirs("home/\(data)/Profile 1")
        #expect(symlink(home + "/\(data)/Default/Cookies", home + "/\(data)/Profile 1/History") == 0)  // a link named History
        let rules = try RuleLoader.loadBundled(), deny = try DenyList.loadBundled()
        let g = Matcher(rules: rules, denyList: deny, home: home, liveState: FakeLiveState(), runner: FakeRunner(),
                        only: ["chrome-history"]).report().groups.first
        #expect(g?.items.isEmpty == true)
        for rel in ["Default/History", "Profile 1/History", "Default/History/inside"] {
            #expect(deny.denial(for: home + "/\(data)/\(rel)", home: home, forRule: "chrome-history") != nil, "\(rel)")
        }
        let e = try engine(t, home: home, rules: rules, deny: deny)
        for rel in ["Default/History", "Profile 1/History"] {
            let st = lstatItem(home + "/\(data)/\(rel)")!
            let item = PlanItem(ruleId: "chrome-history", path: home + "/\(data)/\(rel)", identity: ItemIdentity(st), allocated: 0)
            let r = e.run(CleanPlan(rulesVersion: rules.rulesVersion, denyListVersion: deny.listVersion, home: home,
                                    items: [item], commands: []), mode: .remove)
            #expect(r.items.first?.status == .skipped, "took \(rel)")
        }
        #expect(exists(home + "/\(data)/Default/Cookies") && exists(home + "/\(data)/Default/History/inside"))
    }

    /// Opera is left out (its profile was not seen in a guest), and so are Safari, Firefox and Zen: their history
    /// stays denied for every rule.
    @Test func browsersWithoutAHistoryRuleStayDenied() throws {
        let rules = try RuleLoader.loadBundled(), deny = try DenyList.loadBundled()
        let home = "/Users/someone"
        #expect(rules.rule("opera-history") == nil && rules.rule("firefox-history") == nil && rules.rule("safari-history") == nil)
        for p in ["Library/Application Support/com.operasoftware.Opera/History", "Library/Application Support/com.operasoftware.Opera/Default/History",
                  "Library/Safari/History.db", "Library/Application Support/Firefox/Profiles/x/places.sqlite",
                  "Library/Application Support/zen/Profiles/x/places.sqlite"] {
            for r in [nil] + rules.rules.map(\.id) {
                #expect(deny.denial(for: home + "/" + p, home: home, forRule: r) != nil, "\(r ?? "no rule") may take \(p)")
            }
        }
    }

    /// Every rule of the group matches its deny exception exactly: the same files, the same rule, never ticked, the
    /// browser closed, the person's own data. A deny exception names a rule that exists.
    @Test func everyHistoryRuleAndItsExceptionAgree() throws {
        let rules = try RuleLoader.loadBundled(), deny = try DenyList.loadBundled()
        var excepted: [String: Set<String>] = [:]
        for e in deny.entries { for x in e.exceptFiles ?? [] { excepted[x.rule, default: []].formUnion(x.paths) } }
        let history = rules.rules.filter { $0.group == "Browser history" }
        #expect(Set(history.map(\.id)) == Set(Self.browsers.map(\.rule)))
        #expect(Set(excepted.keys) == Set(history.map(\.id)))
        for r in history {
            #expect(r.target.kind == .filesMatching && r.action.kind == .moveToHolding)
            #expect(!r.tickedByDefault && r.ownData == true && !r.mustBeClosed.isEmpty)
            #expect(!(r.evidence ?? []).isEmpty && r.afterwards != nil)
            let named = Set((r.target.patterns ?? []).map { r.target.base! + "/" + $0 })
            #expect(named == excepted[r.id], "\(r.id): \(named) vs \(excepted[r.id] ?? [])")
            let b = try #require(Self.browsers.first { $0.rule == r.id })
            #expect(r.mustBeClosed.flatMap(\.bundleIds) == [b.bundleId])
        }
        // No other rule carries the person's own data in Junk.
        #expect(rules.rules.filter { $0.ownData == true }.map(\.id).sorted() == history.map(\.id).sorted())
    }

    @Test func filesPatternsMatchByPartAndOnlyProfiles() throws {
        let t = RuleTarget(kind: .filesMatching, base: "Library/Application Support/Google/Chrome",
                           patterns: ["Default/History", "Profile */History"])
        #expect(t.matches(relative: "Default/History"))
        #expect(t.matches(relative: "Profile 1/History"))
        #expect(!t.matches(relative: "Guest Profile/History"))
        #expect(!t.matches(relative: "Default/History-journal"))
        #expect(!t.matches(relative: "Default/Cookies"))
        #expect(!t.matches(relative: "Default"))
        #expect(!t.matches(relative: "Profile 1/x/History"))
        #expect(!t.matches(relative: "Profile 1/../Default/History"))
    }

    /// The new target kind and the new rule field fail closed.
    @Test func malformedHistoryRulesFailTheLoad() throws {
        func load(_ target: String, ticked: Bool = false, ownData: String = #""ownData": true,"#) throws {
            let json = """
            { "schemaVersion": 1, "rulesVersion": "t", "rules": [ { "id": "x-history", "group": "X", "title": "X",
              "what": "w", "whyItRebuilds": "y", "mustBeClosed": [], "ownerFromFolderName": false, "tickedByDefault": \(ticked),
              \(ownData) "minAgeDays": 0, "keepNewest": 0, "requireGitIgnored": false, "target": \(target),
              "action": { "kind": "moveToHolding" } } ] }
            """
            _ = try RuleLoader.load(data: Data(json.utf8))
        }
        let good = #"{ "kind": "filesMatching", "base": "Library/Application Support/X", "patterns": ["Default/History"] }"#
        try load(good)
        var cases: [(String, Bool, String)] = [
            (good, true, #""ownData": true,"#),   // the person's own data is never ticked by default
            (#"{ "kind": "filesMatching", "base": "Library/Application Support/X", "patterns": ["Default/*"] }"#, false, #""ownData": true,"#),
            (#"{ "kind": "filesMatching", "base": "Library/Application Support/X", "patterns": ["../History"] }"#, false, #""ownData": true,"#),
            (#"{ "kind": "filesMatching", "base": "Library/Application Support/X", "patterns": [] }"#, false, #""ownData": true,"#),
            (#"{ "kind": "filesMatching", "patterns": ["Default/History"] }"#, false, #""ownData": true,"#),
            (#"{ "kind": "childrenOf", "base": "Library/Application Support/X", "patterns": ["Default/History"] }"#, false, #""ownData": true,"#),
        ]
        cases.append((good, false, #""ownData": "yes","#))
        for (target, ticked, od) in cases {
            var refused = false
            do { try load(target, ticked: ticked, ownData: od) } catch is RuleLoadError { refused = true }
            #expect(refused, "loaded: \(target) ticked \(ticked) \(od)")
        }
    }

    /// A file exception lets through only the exact files it names, for the one rule it names, and loads only in its
    /// narrow form.
    @Test func denyFileExceptionsAreNarrow() throws {
        func load(_ entry: String) throws -> DenyList {
            let json = """
            { "schemaVersion": 1, "listVersion": "t", "entries": [
              { "pattern": "Library/Mobile Documents", "scope": "home", "reason": "r" },
              { "pattern": "Library/CloudStorage", "scope": "home", "reason": "r" }, \(entry) ] }
            """
            return try DenyList.load(data: Data(json.utf8))
        }
        let t = TempDir()
        let home = t.mkdirs("home")
        t.write("home/Library/Application Support/B/Default/History")
        t.write("home/Library/Application Support/B/Default/Cookies")
        t.write("home/Library/Application Support/B/Profile 2/History")
        let d = try load(#"{ "pattern": "Library/Application Support/B", "scope": "home", "reason": "r", "exceptFiles": [ { "rule": "b-history", "paths": ["Library/Application Support/B/Default/History", "Library/Application Support/B/Profile */History"] } ] }"#)
        let p = home + "/Library/Application Support/B/"
        #expect(d.denial(for: p + "Default/History", home: home, forRule: "b-history") == nil)
        #expect(d.denial(for: p + "Profile 2/History", home: home, forRule: "b-history") == nil)
        #expect(d.denial(for: p + "Default/History", home: home) != nil)
        #expect(d.denial(for: p + "Default/History", home: home, forRule: "b-cache") != nil)
        #expect(d.denial(for: p + "Default/Cookies", home: home, forRule: "b-history") != nil)
        #expect(d.denial(for: p + "Default", home: home, forRule: "b-history") != nil)
        #expect(d.denial(for: p + "Default/Gone", home: home, forRule: "b-history") != nil)
        #expect(d.denial(for: home + "/Library/Application Support/B", home: home, forRule: "b-history") != nil)
        for bad in [
            #"{ "pattern": "Library/Application Support/*", "scope": "home", "reason": "r", "exceptFiles": [ { "rule": "b-history", "paths": ["Library/Application Support/B/Default/History"] } ] }"#,
            #"{ "pattern": "Library/Application Support/B", "scope": "home", "reason": "r", "exceptFiles": [ { "rule": "b-history", "paths": ["Library/Application Support/B/Default/*"] } ] }"#,
            #"{ "pattern": "Library/Application Support/B", "scope": "home", "reason": "r", "exceptFiles": [ { "rule": "b-history", "paths": ["Library/Application Support/B"] } ] }"#,
            #"{ "pattern": "Library/Application Support/B", "scope": "home", "reason": "r", "exceptFiles": [ { "rule": "b-history", "paths": ["Library/Application Support/C/Default/History"] } ] }"#,
            #"{ "pattern": "Library/Application Support/B", "scope": "home", "reason": "r", "exceptFiles": [ { "rule": "b-history", "paths": ["Library/Application Support/B/../C/History"] } ] }"#,
            #"{ "pattern": "Library/Application Support/B", "scope": "home", "reason": "r", "exceptFiles": [ { "rule": "", "paths": ["Library/Application Support/B/Default/History"] } ] }"#,
            #"{ "pattern": "Library/Application Support/B", "scope": "home", "reason": "r", "exceptFiles": [ { "rule": "b-history", "paths": [] } ] }"#,
            #"{ "pattern": "Library/Application Support/B", "scope": "home", "reason": "r", "exceptFiles": [ { "rule": "b-history", "paths": ["Library/Application Support/B/Default/History"], "more": true } ] }"#,
            #"{ "pattern": "/Library/B", "scope": "absolute", "reason": "r", "exceptFiles": [ { "rule": "b-history", "paths": ["/Library/B/History"] } ] }"#,
        ] {
            var refused = false
            do { _ = try load(bad) } catch is DenyLoadError { refused = true }
            #expect(refused, "loaded: \(bad)")
        }
    }

    // MARK: a database and its journal, with real SQLite (re-check problems 4 and 5)

    /// Runs SQL on a database; fails the test on an error.
    @discardableResult
    static func sql(_ db: OpaquePointer?, _ q: String) -> Bool {
        var err: UnsafeMutablePointer<CChar>? = nil
        let rc = sqlite3_exec(db, q, nil, nil, &err)
        if rc != SQLITE_OK { Issue.record("sqlite: \(err.map { String(cString: $0) } ?? "\(rc)") for \(q.prefix(60))"); sqlite3_free(err) }
        return rc == SQLITE_OK
    }

    static func count(_ path: String, _ table: String) -> Int? {
        var db: OpaquePointer? = nil
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { sqlite3_close(db); return nil }
        defer { sqlite3_close(db) }
        var st: OpaquePointer? = nil
        guard sqlite3_prepare_v2(db, "select count(*) from \(table)", -1, &st, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(st) }
        return sqlite3_step(st) == SQLITE_ROW ? Int(sqlite3_column_int64(st, 0)) : nil
    }

    static func integrityOK(_ path: String) -> Bool {
        var db: OpaquePointer? = nil
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { sqlite3_close(db); return false }
        defer { sqlite3_close(db) }
        var st: OpaquePointer? = nil
        guard sqlite3_prepare_v2(db, "pragma integrity_check", -1, &st, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(st) }
        return sqlite3_step(st) == SQLITE_ROW && String(cString: sqlite3_column_text(st, 0)) == "ok"
    }

    static func size(_ path: String) -> Int64 { lstatItem(path).map { Int64($0.st_size) } ?? -1 }

    /// A browser that stopped in the middle of a write: History with 2,000 rows, and a hot journal of an update that
    /// never finished (the files as a crash leaves them: copied while the transaction is open, its pages spilled).
    static func crashedHistory(at path: String, scratch: String) {
        var db: OpaquePointer? = nil
        #expect(sqlite3_open(scratch, &db) == SQLITE_OK)
        sql(db, "pragma journal_mode=delete; pragma cache_size=1; create table t(x);")
        sql(db, "begin; with recursive n(i) as (select 1 union all select i + 1 from n where i < 2000) insert into t select randomblob(500) from n; commit;")
        sql(db, "begin; update t set x = randomblob(500);")
        #expect(size(scratch + "-journal") > 0)
        try? FileManager.default.copyItem(atPath: scratch, toPath: path)
        try? FileManager.default.copyItem(atPath: scratch + "-journal", toPath: path + "-journal")
        sql(db, "rollback;")
        sqlite3_close(db)
    }

    /// The browser makes a new History: one small table.
    static func newHistory(at path: String) {
        var db: OpaquePointer? = nil
        #expect(sqlite3_open(path, &db) == SQLITE_OK)
        sql(db, "pragma journal_mode=delete; create table fresh(x); insert into fresh values ('new');")
        sqlite3_close(db)
    }

    func historyPair(_ t: TempDir) throws -> (home: String, db: String, journal: String, engine: RemovalEngine, plan: () -> CleanPlan) {
        let b = Self.browsers[0]
        let home = t.mkdirs("home")
        let profile = t.mkdirs("home/\(b.data)/Default")
        let db = profile + "/History", journal = db + "-journal"
        Self.crashedHistory(at: db, scratch: t.mkdirs("scratch") + "/History")
        let rules = try RuleLoader.loadBundled(), deny = try DenyList.loadBundled()
        let e = try engine(t, home: home, rules: rules, deny: deny)
        let plan = {
            let items = [db, journal].map { p in PlanItem(ruleId: b.rule, path: p, identity: ItemIdentity(lstatItem(p)!), allocated: 0) }
            return CleanPlan(rulesVersion: rules.rulesVersion, denyListVersion: deny.listVersion, home: home, items: items, commands: [])
        }
        return (home, db, journal, e, plan)
    }

    /// Re-check problem 4, the report's SQLite case: History and its hot journal are held, the browser makes a new
    /// History, then a put-back of the journal (or of the whole clean) runs. Put back treats the pair as one: neither
    /// goes back, so SQLite never applies the old journal to the new database, which keeps its size and its data.
    @Test func putBackNeverPutsAnOldJournalBesideANewHistory() throws {
        let t = TempDir()
        let (_, db, journal, e, plan) = try historyPair(t)
        let r = e.run(plan(), mode: .remove)
        #expect(r.items.allSatisfy { $0.status == .moved }, "\(r.items.map { ($0.path, $0.reasons.map(\.code)) })")
        let dir = try #require(r.holdingFolder)
        Self.newHistory(at: db)
        let fresh = Self.size(db)
        let receipt = try e.receipt(cleanFolder: dir)
        let journalHeld = try #require(receipt.entries.first { $0.originalPath.hasSuffix("-journal") }?.heldName)
        // The journal alone, then the database alone, then the whole clean: each time the pair is refused, with the one reason.
        for only in [Set([journalHeld]), Set(receipt.entries.map(\.heldName).filter { $0 != journalHeld }), nil] {
            let back = e.putBack(cleanFolder: dir, only: only, mode: .remove)
            #expect(back.items.count == 2 && back.items.allSatisfy { $0.status == .skipped }, "\(back.items.map { ($0.path, $0.status) })")
            #expect(back.items.allSatisfy { $0.reasons.contains { $0.code == "newDatabaseThere" } })
            #expect(lstatItem(journal) == nil)
        }
        // SQLite opens the new database as the browser made it: the old journal was never beside it.
        #expect(Self.count(db, "fresh") == 1 && Self.integrityOK(db))
        #expect(Self.size(db) == fresh, "the new History grew from \(fresh) to \(Self.size(db)) bytes")
        #expect(try e.receipt(cleanFolder: dir).entries.allSatisfy { !$0.putBack })
    }

    /// The pair goes back together when its place is free, and SQLite then finishes with its own journal: the
    /// database opens whole, as it was before the write that never finished.
    @Test func putBackReturnsHistoryWithItsOwnJournal() throws {
        let t = TempDir()
        let (_, db, journal, e, plan) = try historyPair(t)
        let r = e.run(plan(), mode: .remove)
        let dir = try #require(r.holdingFolder)
        let receipt = try e.receipt(cleanFolder: dir)
        let dbHeld = try #require(receipt.entries.first { !$0.originalPath.hasSuffix("-journal") }?.heldName)
        // Asked for the database only, both come back.
        let back = e.putBack(cleanFolder: dir, only: [dbHeld], mode: .remove)
        #expect(back.items.count == 2 && back.items.allSatisfy { $0.status == .putBack })
        #expect(lstatItem(db) != nil && lstatItem(journal) != nil)
        #expect(Self.count(db, "t") == 2000 && Self.integrityOK(db))
    }

    /// Re-check problem 5: History moved, then its journal could not be taken (it changed since the list). The pair
    /// rule covers removal too: History goes back beside its journal, so neither is removed.
    @Test func historyGoesBackWhenItsJournalCannotBeTaken() throws {
        let t = TempDir()
        let (_, db, journal, e, plan) = try historyPair(t)
        let p = plan()
        // The journal changes after the list was made.
        let fh = try FileHandle(forWritingTo: URL(fileURLWithPath: journal))
        try fh.seekToEnd(); try fh.write(contentsOf: Data(repeating: 1, count: 4096)); try fh.close()
        for free in [false, true] {
            let r = free ? e.runAndFree(p) : e.run(p, mode: .remove)
            #expect(r.items.allSatisfy { $0.status == .skipped }, "\(r.items.map { ($0.path, $0.status, $0.reasons.map(\.code)) })")
            #expect(r.items.first { $0.path == db }?.reasons.map(\.code) == ["journalStayed"])
            #expect(lstatItem(db) != nil && lstatItem(journal) != nil)
        }
        // Nothing of it stays held.
        let held = try #require(e.cleanFolders().compactMap { try? e.receipt(cleanFolder: $0) })
        #expect(held.allSatisfy { $0.entries.allSatisfy(\.putBack) })
    }
}
