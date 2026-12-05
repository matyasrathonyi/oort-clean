// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// Browser caches (docs/RULES.md, "Browser caches"): a clean takes only each browser's HTTP and code caches, never
// what keeps a person signed in or holds their data. Each browser gets a temporary home with its whole profile
// layout; the whole of Junk's ticked list is cleaned there, and only the cache folders may be gone.

import Darwin
import Foundation
import Testing
@testable import OortCleanCore

struct BrowserLayout: Sendable, CustomStringConvertible {
    var rule: String
    var app: String
    var bundleId: String
    /// Files that must survive, relative to the home folder: sign-ins, site data, history, settings, and the cache
    /// folder's other parts.
    var kept: [String]
    /// Files inside the cache folders, relative to the home folder.
    var cacheFiles: [String]
    /// The folders the rule must take, relative to the home folder.
    var cacheFolders: [String]
    var description: String { rule }
}

@Suite struct BrowserCachesTests {
    static func chromium(_ rule: String, _ app: String, _ bundleId: String, data: String, cache: String) -> BrowserLayout {
        let profiles = ["Default", "Profile 1"]
        var kept = ["\(data)/Local State", "\(data)/First Run"]
        for p in profiles {
            kept += ["Cookies", "Cookies-journal", "Local Storage/leveldb/000003.log", "Session Storage/000003.log",
                     "IndexedDB/https_example.com_0.indexeddb.leveldb/LOG", "Sessions/Session_13300000000000000",
                     "Sessions/Tabs_13300000000000000", "History", "History-journal", "Web Data", "Login Data",
                     "Login Data For Account", "Extensions/abcdefghijklmnop/1.0_0/manifest.json",
                     "Local Extension Settings/abcdefghijklmnop/000003.log", "Bookmarks", "Preferences",
                     "Secure Preferences", "Service Worker/CacheStorage/abc/index", "Service Worker/ScriptCache/index",
                     "Service Worker/Database/000003.log", "File System/000/p/00/00000000", "Shared Storage",
                     "WebStorage/1/IndexedDB/indexeddb.leveldb/LOG", "databases/Databases.db", "Extension State/000003.log",
                     "Sync Extension Settings/abcdefghijklmnop/000003.log", "Extension Cookies", "Trust Tokens",
                     "Network Persistent State", "Account Web Data", "Top Sites", "Favicons", "Shortcuts",
                     "GPUCache/data_0", "Network/Cookies"].map { "\(data)/\(p)/\($0)" }
            kept += ["Storage/ext/abcdefghijklmnop/def/Cache/Cache_Data/f_000001",
                     "Storage/ext/abcdefghijklmnop/def/Code Cache/js/index", "image_cache/x"].map { "\(cache)/\(p)/\($0)" }
        }
        let folders = profiles.flatMap { ["\(cache)/\($0)/Cache", "\(cache)/\($0)/Code Cache"] }
        let files = profiles.flatMap { ["\(cache)/\($0)/Cache/Cache_Data/f_000001", "\(cache)/\($0)/Cache/Cache_Data/index",
                                        "\(cache)/\($0)/Code Cache/js/index", "\(cache)/\($0)/Code Cache/wasm/index"] }
        return BrowserLayout(rule: rule, app: app, bundleId: bundleId, kept: kept, cacheFiles: files, cacheFolders: folders)
    }

    static func gecko(_ rule: String, _ app: String, _ bundleId: String, data: String, cache: String) -> BrowserLayout {
        var kept = ["\(data)/profiles.ini", "\(data)/installs.ini"]
        var folders: [String] = [], files: [String] = []
        for p in ["Profiles/abcd1234.default-release", "Profiles/efgh5678.Default (release)"] {
            kept += ["cookies.sqlite", "cookies.sqlite-wal", "webappsstore.sqlite", "storage/default/https+++example.com/ls/data.sqlite",
                     "storage/default/https+++example.com/idb/1.sqlite", "storage/default/https+++example.com/cache/caches.sqlite",
                     "sessionstore.jsonlz4", "sessionstore-backups/recovery.jsonlz4", "places.sqlite", "places.sqlite-wal",
                     "favicons.sqlite", "formhistory.sqlite", "logins.json", "key4.db", "cert9.db", "extensions/addon@example.xpi",
                     "extension-settings.json", "prefs.js", "containers.json", "serviceworker.txt",
                     "storage/permanent/chrome/idb/1.sqlite", "storage.sqlite", "permissions.sqlite", "sessionCheckpoints.json",
                     "extension-store/data.safe.bin", "browser-extension-data/addon@example/storage.js"].map { "\(data)/\(p)/\($0)" }
            kept += ["thumbnails/a.png", "safebrowsing/google4/goog-phish-proto.vlpset"].map { "\(cache)/\(p)/\($0)" }
            folders += ["\(cache)/\(p)/cache2", "\(cache)/\(p)/startupCache"]
            files += ["\(cache)/\(p)/cache2/entries/0123456789ABCDEF", "\(cache)/\(p)/cache2/index",
                      "\(cache)/\(p)/startupCache/startupCache.8.little"]
        }
        return BrowserLayout(rule: rule, app: app, bundleId: bundleId, kept: kept, cacheFiles: files, cacheFolders: folders)
    }

    static let orion = BrowserLayout(
        rule: "orion-cache", app: "Orion", bundleId: "com.kagi.kagimacOS",
        kept: ["Library/Application Support/Orion/Defaults/favourites.plist", "Library/Application Support/Orion/Defaults/history",
               "Library/Application Support/Orion/Defaults/named_windows.plist",
               "Library/Application Support/Orion/Defaults/Extensions/x/manifest.json",
               "Library/Application Support/Orion/profiles", "Library/HTTPStorages/com.kagi.kagimacOS.binarycookies",
               "Library/HTTPStorages/com.kagi.kagimacOS/httpstorages.sqlite",
               "Library/WebKit/com.kagi.kagimacOS/WebsiteData/LocalStorage/https_example.com_0.localstorage",
               "Library/WebKit/com.kagi.kagimacOS/WebsiteData/IndexedDB/v1/x/IndexedDB.sqlite3",
               "Library/Preferences/com.kagi.kagimacOS.plist",
               "Library/Caches/com.kagi.kagimacOS/WebKit/CacheStorage/salt"],
        cacheFiles: ["Library/Caches/com.kagi.kagimacOS/WebKit/NetworkCache/Version 17/Records/A/Resource/B",
                     "Library/Caches/com.kagi.kagimacOS/WebKit/NetworkCache/Version 17/Blobs/C"],
        cacheFolders: ["Library/Caches/com.kagi.kagimacOS/WebKit/NetworkCache"])

    /// Safari, as seen in a macOS 27.2 test guest: its network cache is `Library/Caches/com.apple.Safari/WebKitCache`;
    /// the rest of that folder stays denied, and so do its data folders.
    static let safari = BrowserLayout(
        rule: "safari-cache", app: "Safari", bundleId: "com.apple.Safari",
        kept: ["Library/Safari/History.db", "Library/Safari/History.db-wal", "Library/Safari/Bookmarks.plist",
               "Library/Safari/LocalStorage/https_example.com_0.localstorage", "Library/Safari/Extensions/Extensions.plist",
               "Library/Cookies/Cookies.binarycookies", "Library/Caches/com.apple.Safari/fsCachedData/A",
               "Library/Caches/com.apple.Safari/TabSnapshots/B", "Library/Caches/com.apple.Safari.SafeBrowsing/Store/C"],
        cacheFiles: ["Library/Caches/com.apple.Safari/WebKitCache/Version 17/Records/A/Resource/B",
                     "Library/Caches/com.apple.Safari/WebKitCache/Version 17/salt"],
        cacheFolders: ["Library/Caches/com.apple.Safari/WebKitCache"])

    static let browsers: [BrowserLayout] = [
        chromium("chrome-cache", "Chrome", "com.google.Chrome", data: "Library/Application Support/Google/Chrome",
                 cache: "Library/Caches/Google/Chrome"),
        chromium("edge-cache", "Edge", "com.microsoft.edgemac", data: "Library/Application Support/Microsoft Edge",
                 cache: "Library/Caches/Microsoft Edge"),
        chromium("brave-cache", "Brave", "com.brave.Browser", data: "Library/Application Support/BraveSoftware/Brave-Browser",
                 cache: "Library/Caches/BraveSoftware/Brave-Browser"),
        chromium("vivaldi-cache", "Vivaldi", "com.vivaldi.Vivaldi", data: "Library/Application Support/Vivaldi",
                 cache: "Library/Caches/Vivaldi"),
        chromium("arc-cache", "Arc", "company.thebrowser.Browser", data: "Library/Application Support/Arc/User Data",
                 cache: "Library/Caches/Arc/User Data"),
        chromium("opera-cache", "Opera", "com.operasoftware.Opera", data: "Library/Application Support/com.operasoftware.Opera",
                 cache: "Library/Caches/com.operasoftware.Opera"),
        gecko("firefox-cache", "Firefox", "org.mozilla.firefox", data: "Library/Application Support/Firefox", cache: "Library/Caches/Firefox"),
        gecko("zen-cache", "Zen", "app.zen-browser.zen", data: "Library/Application Support/zen", cache: "Library/Caches/zen"),
        orion, safari,
    ]

    func makeHome(_ t: TempDir, _ b: BrowserLayout) -> String {
        let home = t.mkdirs("home")
        for rel in b.kept + b.cacheFiles { t.write("home/" + rel, bytes: 8192) }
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

    /// The whole of Junk's ticked list, cleaned in a temporary home with the browser's full profile: only its cache
    /// folders are gone; cookies, storage, sessions, history, passwords, autofill, extensions, bookmarks and
    /// settings stay, and so do the cache folder's other parts.
    @Test(arguments: browsers) func aCleanTakesOnlyTheCacheFolders(_ b: BrowserLayout) throws {
        let t = TempDir()
        let home = makeHome(t, b)
        let holding = t.mkdirs("holding")
        let rules = try RuleLoader.loadBundled(), deny = try DenyList.loadBundled()
        let report = Matcher(rules: rules, denyList: deny, home: home, liveState: FakeLiveState(), runner: FakeRunner()).report()
        let g = try #require(report.groups.first { $0.ruleId == b.rule })
        #expect(g.group == "\(b.app) cache")
        #expect(Set(g.items.map(\.path)) == Set(b.cacheFolders.map { home + "/" + $0 }))
        #expect(g.items.allSatisfy { $0.ticked }, "\(g.items.filter { !$0.ticked }.map { ($0.path, $0.blockers, $0.cautions) })")
        #expect(g.afterwards?.contains("slower the first time") == true)

        let ticked = report.groups.flatMap { $0.items.filter(\.ticked) }
        let plan = CleanPlan(rulesVersion: rules.rulesVersion, denyListVersion: deny.listVersion, home: home,
                             items: ticked.map { PlanItem(ruleId: $0.ruleId, path: $0.path, identity: $0.identity, allocated: $0.allocated) },
                             commands: [])
        var env = RemovalEnvironment(allowedRoots: roots(rules, home: home), holdingRoot: holding, home: home, rules: rules,
                                     denyList: deny, liveState: FakeLiveState(), runner: FakeRunner())
        env.personal = .memory()
        let before = files(under: home)
        let r = try RemovalEngine(env).run(plan, mode: .remove)
        #expect(r.items.allSatisfy { $0.status == .moved }, "\(r.items.map { ($0.path, $0.reasons.map(\.code)) })")
        let gone = before.subtracting(files(under: home))
        #expect(gone == Set(b.cacheFiles), "gone beyond the caches: \(gone.subtracting(b.cacheFiles).sorted())")
        for k in b.kept { #expect(exists(home + "/" + k), "lost \(k)") }
    }

    /// While the browser runs, nothing of it can be ticked, and the row says to close it.
    @Test(arguments: browsers) func aRunningBrowserBlocksItsCache(_ b: BrowserLayout) throws {
        let t = TempDir()
        let home = makeHome(t, b)
        let m = Matcher(rules: try RuleLoader.loadBundled(), denyList: try DenyList.loadBundled(), home: home,
                        liveState: FakeLiveState(running: [b.bundleId]), runner: FakeRunner(), only: [b.rule])
        let g = try #require(m.report().groups.first)
        #expect(!g.items.isEmpty)
        for i in g.items {
            #expect(!i.ticked)
            let f = try #require(i.blockers.first { $0.code == "ownerRunning" })
            #expect(f.message == "Quit \(b.app) to clean this.")
        }
    }

    /// Every kept path is on the deny list, or outside every folder a rule may move in: even a plan that names one
    /// directly is refused.
    @Test(arguments: browsers) func theEngineRefusesEverythingButTheCacheFolders(_ b: BrowserLayout) throws {
        let t = TempDir()
        let home = makeHome(t, b)
        let holding = t.mkdirs("holding")
        let rules = try RuleLoader.loadBundled(), deny = try DenyList.loadBundled()
        var env = RemovalEnvironment(allowedRoots: roots(rules, home: home), holdingRoot: holding, home: home, rules: rules,
                                     denyList: deny, liveState: FakeLiveState(), runner: FakeRunner())
        env.personal = .memory()
        let e = try RemovalEngine(env)
        // Every kept file and each folder above it, up to the home folder, under this browser's rule and App caches.
        var paths = Set<String>()
        for k in b.kept {
            var p = k
            while p.contains("/") { paths.insert(p); p = (p as NSString).deletingLastPathComponent }
        }
        for rel in paths.sorted() {
            let st = lstatItem(home + "/" + rel)!
            for rule in [b.rule, "user-caches"] {
                let item = PlanItem(ruleId: rule, path: home + "/" + rel, identity: ItemIdentity(st), allocated: 0)
                let plan = CleanPlan(rulesVersion: rules.rulesVersion, denyListVersion: deny.listVersion, home: home,
                                     items: [item], commands: [])
                let r = e.run(plan, mode: .remove)
                #expect(r.items.first?.status == .skipped, "\(rule) took \(rel)")
            }
        }
        for k in b.kept { #expect(exists(home + "/" + k), "lost \(k)") }
    }

    /// The sign-in and data places of every listed browser, and of the ones left out, are on the deny list.
    @Test func browserDataIsDenied() throws {
        let deny = try DenyList.loadBundled()
        let home = "/Users/someone"
        var places: [String] = []
        for b in Self.browsers {
            places += b.kept.filter { $0.hasPrefix("Library/Application Support/") || $0.contains("/Storage/")
                || $0.hasPrefix("Library/HTTPStorages/") || $0.hasPrefix("Library/WebKit/") || $0.contains("CacheStorage") }
        }
        places += ["Library/Safari/History.db", "Library/Cookies/Cookies.binarycookies",
                   "Library/Application Support/Arc/User Data/Default/Cookies", "Library/Application Support/zen/Profiles/x/cookies.sqlite",
                   "Library/Caches/com.apple.Safari", "Library/Caches/com.apple.Safari/fsCachedData/x",
                   "Library/Caches/com.apple.SafariWebKitCache", "Library/Caches/com.apple.Safari.SafeBrowsing/WebKitCache"]
        for p in places { #expect(deny.denial(for: home + "/" + p, home: home) != nil, "not denied: \(p)") }
        // The cache folders themselves are not denied.
        for b in Self.browsers { for f in b.cacheFolders { #expect(deny.denial(for: home + "/" + f, home: home) == nil, "denied: \(f)") } }
    }

    @Test func everyBrowserRuleHasEvidenceAfterwardsAndItsGroup() throws {
        let rules = try RuleLoader.loadBundled()
        for b in Self.browsers {
            let r = try #require(rules.rule(b.rule))
            #expect(r.group == "\(b.app) cache" && r.title == r.group)
            #expect(r.tickedByDefault)
            #expect(!(r.evidence ?? []).isEmpty && r.afterwards != nil)
            #expect(r.mustBeClosed.flatMap(\.bundleIds) == [b.bundleId])
            #expect(r.target.kind == .foldersMatching && r.action.kind == .moveToHolding)
        }
    }

    @Test func patternsMatchByPartAndNeverAProfile() throws {
        let t = RuleTarget(kind: .foldersMatching, base: "Library/Caches/Google/Chrome", patterns: ["*/Cache", "*/Code Cache"])
        #expect(t.matches(relative: "Default/Cache"))
        #expect(t.matches(relative: "Profile 1/Code Cache"))
        #expect(!t.matches(relative: "Default"))
        #expect(!t.matches(relative: "Default/Storage/ext/a/def/Cache"))
        #expect(!t.matches(relative: "Default/Cache/Cache_Data"))
        #expect(!t.matches(relative: "Default/../Default/Cache"))
        #expect(!t.matches(relative: ".hidden/Cache"))
    }

    /// The new target kind fails closed: a wildcard last part, patterns on another kind, or a command, do not load.
    @Test func malformedPatternsFailTheLoad() throws {
        func load(_ target: String, action: String = #"{ "kind": "moveToHolding" }"#) throws {
            let json = """
            { "schemaVersion": 1, "rulesVersion": "t", "rules": [ { "id": "x-cache", "group": "X cache", "title": "X cache",
              "what": "w", "whyItRebuilds": "y", "mustBeClosed": [], "ownerFromFolderName": false, "tickedByDefault": true,
              "minAgeDays": 0, "keepNewest": 0, "requireGitIgnored": false, "target": \(target), "action": \(action) } ] }
            """
            _ = try RuleLoader.load(data: Data(json.utf8))
        }
        try load(#"{ "kind": "foldersMatching", "base": "Library/Caches/X", "patterns": ["*/Cache"] }"#)
        for bad in [#"{ "kind": "foldersMatching", "base": "Library/Caches/X", "patterns": ["Default/*"] }"#,
                    #"{ "kind": "foldersMatching", "base": "Library/Caches/X", "patterns": ["*"] }"#,
                    #"{ "kind": "foldersMatching", "base": "Library/Caches/X", "patterns": ["../Cache"] }"#,
                    #"{ "kind": "foldersMatching", "base": "Library/Caches/X", "patterns": ["/Cache"] }"#,
                    #"{ "kind": "foldersMatching", "base": "Library/Caches/X", "patterns": [] }"#,
                    #"{ "kind": "foldersMatching", "patterns": ["*/Cache"] }"#,
                    #"{ "kind": "childrenOf", "base": "Library/Caches/X", "patterns": ["*/Cache"] }"#,
                    #"{ "kind": "foldersMatching", "base": "Library/Caches/X", "patterns": ["*/Cache"], "glob": true }"#] {
            var refused = false
            do { try load(bad) } catch is RuleLoadError { refused = true }
            #expect(refused, "loaded: \(bad)")
        }
        var refused = false
        do {
            try load(#"{ "kind": "foldersMatching", "base": "Library/Caches/X", "patterns": ["*/Cache"] }"#,
                     action: #"{ "kind": "ownerCommand", "executableCandidates": ["/usr/bin/true"], "arguments": ["x"] }"#)
        } catch is RuleLoadError { refused = true }
        #expect(refused, "a command rule with patterns loaded")
    }

    /// Without Full Disk Access Safari's cache folder cannot be read: the group is empty and reports nothing, so Junk
    /// does not show it and nothing points at Full Disk Access for a cache.
    @Test func anUnreadableSafariCacheIsNotShown() throws {
        let t = TempDir()
        let home = makeHome(t, Self.safari)
        let guarded = home + "/Library/Caches/com.apple.Safari"
        #expect(chmod(guarded, 0) == 0)
        defer { chmod(guarded, 0o755) }
        let m = Matcher(rules: try RuleLoader.loadBundled(), denyList: try DenyList.loadBundled(), home: home,
                        liveState: FakeLiveState(), runner: FakeRunner(), only: ["safari-cache"])
        let g = try #require(m.report().groups.first)
        #expect(g.items.isEmpty && g.refused.isEmpty)
    }

    /// A deny entry's exception lets through one plain folder strictly inside it and nothing else.
    @Test func denyExceptionsAreNarrow() throws {
        func load(_ entry: String) throws -> DenyList {
            let json = """
            { "schemaVersion": 1, "listVersion": "t", "entries": [
              { "pattern": "Library/Mobile Documents", "scope": "home", "reason": "r" },
              { "pattern": "Library/CloudStorage", "scope": "home", "reason": "r" }, \(entry) ] }
            """
            return try DenyList.load(data: Data(json.utf8))
        }
        let d = try load(#"{ "pattern": "Library/Caches/com.apple.*", "scope": "home", "reason": "r", "except": ["Library/Caches/com.apple.Safari/WebKitCache"] }"#)
        let home = "/Users/someone"
        #expect(d.denial(for: home + "/Library/Caches/com.apple.Safari/WebKitCache", home: home) == nil)
        #expect(d.denial(for: home + "/Library/Caches/com.apple.Safari/WebKitCache/Version 17", home: home) == nil)
        #expect(d.denial(for: home + "/Library/Caches/com.apple.Safari", home: home) != nil)
        #expect(d.denial(for: home + "/Library/Caches/com.apple.Safari/WebKitCacheOther", home: home) != nil)
        #expect(d.denial(for: home + "/Library/Caches/com.apple.Music/WebKitCache", home: home) != nil)
        #expect(d.denial(for: home + "/Library/Caches", home: home) != nil)
        for bad in [#"["Library/Caches/com.apple.*/WebKitCache"]"#, #"["Library/Caches"]"#, #"["Library/Caches/com.apple.Safari/../x"]"#,
                    #"["Library/Caches/other/WebKitCache"]"#, #"["/Library/Caches/com.apple.Safari/WebKitCache"]"#] {
            var refused = false
            do { _ = try load(#"{ "pattern": "Library/Caches/com.apple.*", "scope": "home", "reason": "r", "except": \#(bad) }"#) }
            catch is DenyLoadError { refused = true }
            #expect(refused, "loaded: \(bad)")
        }
    }
}
