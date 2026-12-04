// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// SPEC section 3, rule 11: the person's keep list and skip list. One test or more per enforcement point. Every
// test works inside a temporary folder it made.

import Darwin
import Foundation
import Testing
@testable import OortCleanCore

@Suite struct PersonalListsTests {

    // MARK: the stored form fails closed

    @Test func storedFormLoadsOrThrows() throws {
        #expect(try PersonalLists.decode(nil) == PersonalLists())
        let good = try PersonalLists(keep: ["/Users/a/.ssh"], skip: ["/Users/a/Secret"])
        #expect(try PersonalLists.decode(good.encoded()) == good)
        let bad: [String] = [
            "not json",
            "[]",
            #"{"schemaVersion":2,"keep":[],"skip":[],"released":[]}"#,
            #"{"schemaVersion":1,"keep":[],"skip":[],"released":[],"extra":1}"#,
            #"{"schemaVersion":1,"keep":["relative/path"],"skip":[],"released":[]}"#,
            #"{"schemaVersion":1,"keep":["/"],"skip":[],"released":[]}"#,
            #"{"schemaVersion":1,"keep":["/a/../b"],"skip":[],"released":[]}"#,
            #"{"schemaVersion":1,"keep":"/a","skip":[],"released":[]}"#,
        ]
        for b in bad { #expect(throws: PersonalListsError.self) { try PersonalLists.decode(Data(b.utf8)) } }
    }

    @Test func protectsTheEntryWhatIsInsideAndWhatHoldsIt() throws {
        let t = TempDir()
        t.mkdirs("real/models")
        symlink(t.path + "/real", t.path + "/link")
        let l = try PersonalLists(keep: [t.path + "/a/b"], skip: [t.path + "/link"])
        #expect(l.protecting(t.path + "/a/b") != nil)
        #expect(l.protecting(t.path + "/a/b/c") != nil)
        #expect(l.protecting(t.path + "/a") != nil)        // removing the folder would remove the entry
        #expect(l.protecting(t.path + "/a/bb") == nil)
        #expect(l.protecting(t.path + "/real/models") != nil)  // through the resolved symlink
        #expect(l.isSkipped(t.path + "/real/models"))
    }

    @Test func removingAnEntryRemembersItAsReleased() throws {
        var l = try PersonalLists(keep: ["/x/keep"], skip: ["/x/skip"])
        l.removeKeep("/x/keep"); l.removeSkip("/x/skip")
        #expect(l.keep.isEmpty && l.skip.isEmpty)
        #expect(l.isReleased("/x/keep/a") && l.isReleased("/x/skip"))
        try l.addKeep("/x/keep")
        #expect(!l.isReleased("/x/keep/a"))
    }

    /// The command-line tool reads the app's preferences domain, not its own. Reads only: a test never writes to
    /// this Mac's preferences (an earlier version did, and macOS kept the files after the test removed them).
    @Test func preferencesOfAnotherDomainAreReadAndTheStoredValueFailsClosed() throws {
        let domain = "com.oortdrive.clean.tests-absent-" + UUID().uuidString.prefix(8).lowercased()
        #expect(try PersonalListsStore.preferences(domain: domain).load() == PersonalLists())
        #expect(!FileManager.default.fileExists(atPath: NSHomeDirectory() + "/Library/Preferences/\(domain).plist"))
        let l = try PersonalLists(keep: ["/Users/someone/.ssh"])
        #expect(try PersonalListsStore.decodeStored(nil) == PersonalLists())
        #expect(try PersonalListsStore.decodeStored(l.encoded()) == l)
        #expect(throws: PersonalListsError.self) { try PersonalListsStore.decodeStored("garbage") }
        #expect(throws: PersonalListsError.self) { try PersonalListsStore.decodeStored(Data("{}".utf8)) }
    }

    // MARK: Junk: never offered, never ticked, skip never read

    func matcher(_ s: Sandbox, _ lists: PersonalLists, only: Set<String> = ["user-caches"]) -> Matcher {
        var m = Matcher(rules: s.rules, denyList: s.deny, home: s.home, liveState: FakeLiveState(), runner: FakeRunner(), only: only)
        m.personal = lists
        return m
    }

    @Test func keptItemsAreNotOfferedAndReleasedOnesAreNotTicked() throws {
        let s = Sandbox()
        s.tmp.write("home/Library/Caches/com.example.kept/a.bin", bytes: 10_000)
        s.tmp.write("home/Library/Caches/com.example.holds/models/m.bin", bytes: 10_000)
        s.tmp.write("home/Library/Caches/com.example.released/a.bin", bytes: 10_000)
        s.tmp.write("home/Library/Caches/com.example.plain/a.bin", bytes: 10_000)
        var l = try PersonalLists(keep: [s.caches + "/com.example.kept", s.caches + "/com.example.holds/models",
                                         s.caches + "/com.example.released"])
        l.removeKeep(s.caches + "/com.example.released")
        let g = matcher(s, l).report().groups[0]
        let names = g.items.map { ($0.path as NSString).lastPathComponent }
        #expect(Set(names) == ["com.example.released", "com.example.plain"])
        #expect(g.keptByYou == [s.caches + "/com.example.holds", s.caches + "/com.example.kept"])
        let released = try #require(g.items.first { $0.path.hasSuffix("released") })
        #expect(!released.ticked && released.cautions.map(\.code) == ["releasedByYou"])
        #expect(g.items.first { $0.path.hasSuffix("plain") }!.ticked)
        // The plan made from that report holds only the plain one.
        let plan = CleanPlan.fromReport(matcher(s, l).report(), rules: s.rules)
        #expect(plan.items.map { ($0.path as NSString).lastPathComponent } == ["com.example.plain"])
    }

    @Test func skippedFoldersAreNeverOpenedByARule() throws {
        let s = Sandbox()
        s.tmp.write("home/Library/Caches/com.example.secret/inner/a.bin", bytes: 10_000)
        s.tmp.write("home/Library/Caches/com.example.plain/a.bin", bytes: 10_000)
        let secret = s.caches + "/com.example.secret"
        let opened = PathLog()
        let token = FolderOpens.listen { p in opened.add(p) }
        defer { FolderOpens.stopListening(token) }
        let g = matcher(s, try PersonalLists(keep: [], skip: [secret])).report().groups[0]
        #expect(!opened.paths.contains { isSameOrUnder($0, secret) })
        #expect(g.items.allSatisfy { !$0.path.hasSuffix("secret") })
        #expect(g.keptByYou == [secret])
        // A skip list that covers the whole place the rule looks in names it as not looked at.
        let g2 = matcher(s, try PersonalLists(keep: [], skip: [s.caches])).report().groups[0]
        #expect(g2.items.isEmpty && g2.notLookedAt == [s.caches] && g2.refused.isEmpty)
    }

    @Test func anOwnerCommandWhoseFolderHoldsAKeptPathIsNotTicked() throws {
        let s = Sandbox()
        s.tmp.write("home/Library/Caches/Homebrew/x.tar.gz", bytes: 10_000)
        let tool = s.tmp.write("bin/brew")
        chmod(tool, 0o755)
        var rules = s.rules
        let idx = try #require(rules.rules.firstIndex { $0.id == "homebrew-cleanup" })
        rules.rules[idx].tickedByDefault = true
        rules.rules[idx].action.executableCandidates = [tool]
        var m = Matcher(rules: rules, denyList: s.deny, home: s.home, liveState: FakeLiveState(), runner: FakeRunner(),
                        only: ["homebrew-cleanup"])
        #expect(m.report().groups[0].command?.ticked == true)
        m.personal = try PersonalLists(keep: [s.home + "/Library/Caches/Homebrew/x.tar.gz"])
        let c = try #require(m.report().groups[0].command)
        #expect(!c.ticked && c.blockers.map(\.code).contains("keptByYou"))
        // The plan leaves the command out even when a report says it is ticked.
        var r = m.report(); r.groups[0].command?.ticked = true
        #expect(CleanPlan.fromReport(r, rules: rules).keeping(m.personal, rules: rules).commands.isEmpty)
        // And the engine refuses it.
        var env = s.env(rules: rules)
        env.personal = .memory(m.personal)
        let e = try RemovalEngine(env)
        let cmd = PlanCommand(ruleId: "homebrew-cleanup", executable: tool, arguments: rules.rules[idx].action.arguments ?? [])
        let out = e.run(s.plan([], commands: [cmd]), mode: .remove)
        #expect(out.commands.map(\.status) == [.skipped] && out.commands[0].reasons.map(\.code) == ["keptByYou"])
    }

    // MARK: the engine, whatever the plan says

    @Test func theEngineRefusesKeptItemsInEveryScope() throws {
        // Junk.
        let s = Sandbox()
        let kept = s.tmp.write("home/Library/Caches/com.example.kept/a.bin")
        let holder = s.tmp.write("home/Library/Caches/com.example.holder/inner/keep.txt")
        let fine = s.tmp.write("home/Library/Caches/com.example.fine/a.bin")
        var env = s.env()
        env.personal = .memory(try PersonalLists(keep: [s.caches + "/com.example.kept", s.caches + "/com.example.holder/inner"]))
        let r = try RemovalEngine(env).run(s.plan([s.item(s.caches + "/com.example.kept"), s.item(s.caches + "/com.example.holder"),
                                                    s.item(s.caches + "/com.example.fine")]), mode: .remove)
        #expect(r.items.map(\.status) == [.skipped, .skipped, .moved])
        #expect(reasons(r, 0).contains("keptByYou") && reasons(r, 1).contains("keptByYou"))
        #expect(exists(kept) && exists(holder) && !exists(fine))

        // Files.
        let f = FilesSandbox()
        var fenv = f.env(chosen: ["Documents"])
        fenv.personal = .memory(try PersonalLists(keep: [f.home + "/Documents/Report.pdf"]))
        let fr = try RemovalEngine(fenv).run(f.plan([f.item("Documents/Report.pdf")]), mode: .remove)
        #expect(fr.items.map(\.status) == [.skipped] && fr.items[0].reasons.map(\.code).contains("keptByYou"))
        #expect(exists(f.home + "/Documents/Report.pdf"))

        // Apps: an app removal that would take a kept cache with it.
        let a = AppSandbox()
        a.app("Tool", id: "com.example.tool")
        a.put("Library/Caches/com.example.tool/c")
        let app = try #require(a.reader().read().apps.first)
        var aenv = AppsRemoval.environment(home: a.home, rules: a.rules, appRules: a.appRules, denyList: a.deny,
                                           liveState: FakeLiveState(), holding: a.holding, homeOnly: true)
        aenv.personal = .memory(try PersonalLists(keep: [a.home + "/Library/Caches/com.example.tool"]))
        let ar = try RemovalEngine(aenv).run(a.plan(AppsRemoval.items(app: app, ticked: a.ticked(app))), mode: .remove)
        let cache = try #require(ar.items.first { $0.path.hasSuffix("Caches/com.example.tool") })
        #expect(cache.status == .skipped && cache.reasons.map(\.code).contains("keptByYou"))
        #expect(exists(a.home + "/Library/Caches/com.example.tool/c"))
    }

    @Test func listsThatCannotBeReadRemoveNothing() throws {
        let s = Sandbox()
        let a = s.tmp.write("home/Library/Caches/com.example.app/a.bin")
        var env = s.env()
        env.personal = .broken
        let r = try RemovalEngine(env).run(s.plan([s.item(s.caches + "/com.example.app")]), mode: .remove)
        #expect(r.items.map(\.status) == [.skipped] && reasons(r).contains("personalListsUnreadable"))
        #expect(exists(a))
        let cmd = PlanCommand(ruleId: "homebrew-cleanup", executable: "/usr/bin/true", arguments: [])
        #expect(try RemovalEngine(env).run(s.plan([], commands: [cmd]), mode: .remove).commands[0].reasons.map(\.code) == ["personalListsUnreadable"])
    }

    // MARK: Apps: kept parts shown, never removable

    @Test func appPartsOnTheKeepListAreNeverTicked() throws {
        let a = AppSandbox()
        a.app("Tool", id: "com.example.tool")
        a.put("Library/Caches/com.example.tool/c")
        a.plist("Library/Preferences/com.example.tool.plist", ["k": "v"])
        var r = a.reader()
        var l = try PersonalLists(keep: [a.home + "/Library/Caches/com.example.tool", a.home + "/Library/Preferences/com.example.tool.plist"])
        l.removeKeep(a.home + "/Library/Preferences/com.example.tool.plist")
        r.personal = l
        let app = try #require(r.read().apps.first)
        let cache = try #require(app.parts.first { $0.path.hasSuffix("Caches/com.example.tool") })
        #expect(!cache.removable && !cache.tickedByDefault)
        let prefs = try #require(app.parts.first { $0.path.hasSuffix("com.example.tool.plist") })
        #expect(prefs.removable && !prefs.tickedByDefault)  // released: shown, not ticked by itself
        #expect(!AppsRemoval.items(app: app, ticked: Set(app.parts.map(\.id))).contains { $0.path == cache.path })
    }

    // MARK: scans never enter a skipped folder

    @Test func theScannerDoesNotEnterASkippedFolder() throws {
        let t = TempDir()
        t.write("h/.ssh/id_test", bytes: 4096)
        t.write("h/other/a.bin", bytes: 4096)
        let skip = t.path + "/h/.ssh"
        let opened = PathLog()
        let token = FolderOpens.listen { p in opened.add(p) }
        defer { FolderOpens.stopListening(token) }
        var o = ScanOptions()
        o.avoid = try PersonalLists(keep: [], skip: [skip]).avoidPaths(scanRoot: "/")
        let r = Scanner(options: o).scan(t.path + "/h")
        #expect(!opened.paths.contains { isSameOrUnder($0, skip) })
        let idx = try #require(r.index)
        let id = try #require(idx.id(of: skip, children: idx.childLists()))
        #expect(idx.wasAvoided(id) && idx.wasNotRead(id) && idx.totalAllocated[id] == 0)

        // The Files read too.
        var fo = FilesScanOptions()
        fo.avoid = [skip]
        fo.minListed = 1
        let fi = FilesScanner(options: fo).scan([t.path + "/h"])
        #expect(!opened.paths.contains { isSameOrUnder($0, skip) })
        #expect(!(0..<fi.files.count).contains { isSameOrUnder(fi.path(file: $0), skip) })
    }

    @Test func avoidPathsFollowTheScanRoot() throws {
        let l = try PersonalLists(keep: [], skip: ["/Users/a/.ssh"])
        #expect(l.avoidPaths(scanRoot: "/") == ["/Users/a/.ssh"])
        #expect(l.avoidPaths(scanRoot: "/System/Volumes/Data") == ["/System/Volumes/Data/Users/a/.ssh"])
    }
}

/// Paths a listener saw, from any thread.
final class PathLog: @unchecked Sendable {
    private let lock = NSLock()
    private var _paths: [String] = []
    func add(_ p: String) { lock.lock(); _paths.append(p); lock.unlock() }
    var paths: [String] { lock.lock(); defer { lock.unlock() }; return _paths }
}
