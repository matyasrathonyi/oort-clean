// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// One or more tests for each safety rule of SPEC section 3. Every test works inside a temporary folder it made.

import Darwin
import Foundation
import Testing
@testable import OortCleanCore

@Suite struct RemovalTests {

    // MARK: rule 10, dry run is the default

    @Test func dryRunIsTheDefault() {
        let s = Sandbox()
        let a = s.tmp.write("home/Library/Caches/com.example.app/a.bin")
        let e = s.engine()
        let r = e.run(s.plan([s.item(s.caches + "/com.example.app")]))
        #expect(r.mode == .dryRun)
        #expect(r.items.map(\.status) == [.wouldMove])
        #expect(exists(a))
        #expect(e.cleanFolders().isEmpty)
    }

    @Test func moveThenPutBackRestoresTheExactItem() {
        let s = Sandbox()
        s.tmp.write("home/Library/Caches/com.example.app/a.bin", bytes: 5000, byte: 9)
        let dir = s.caches + "/com.example.app"
        let before = lstatItem(dir)!
        let e = s.engine()
        let r = e.run(s.plan([s.item(dir)]), mode: .remove)
        #expect(r.items.map(\.status) == [.moved])
        #expect(!exists(dir))
        let folder = r.holdingFolder!
        #expect(isSameOrUnder(folder, s.holding))
        let receipt = try! e.receipt(cleanFolder: folder)
        #expect(receipt.entries.count == 1 && receipt.entries[0].originalPath == dir)
        #expect(receipt.keepUntil.timeIntervalSince(receipt.createdAt) == 7 * 86_400)

        #expect(e.putBack(cleanFolder: folder).items.map(\.status) == [.wouldPutBack])
        #expect(!exists(dir))
        let p = e.putBack(cleanFolder: folder, mode: .remove)
        #expect(p.items.map(\.status) == [.putBack])
        #expect(lstatItem(dir)!.st_ino == before.st_ino)
        #expect(contents(dir + "/a.bin") == Data(repeating: 9, count: 5000))
    }

    // MARK: rule 1, rules not guesses

    @Test func pathNotNamedByARuleIsRefused() {
        let s = Sandbox()
        let deep = s.tmp.write("home/Library/Caches/com.example.app/sub/a.bin")
        let e = s.engine()
        let r = e.run(s.plan([s.item(deep)]), mode: .remove)
        #expect(reasons(r).contains("notNamedByRule"))
        #expect(exists(deep))
    }

    @Test func unknownRuleIsRefused() {
        let s = Sandbox()
        s.tmp.write("home/Library/Caches/com.example.app/a.bin")
        let r = s.engine().run(s.plan([s.item(s.caches + "/com.example.app", rule: "no-such-rule")]), mode: .remove)
        #expect(reasons(r) == ["noRule"])
        #expect(exists(s.caches + "/com.example.app"))
    }

    // MARK: rule 2, deny list as data, failing closed

    @Test func denyListThatFailsToParseStopsEverything() throws {
        let t = TempDir()
        let bad = t.write("deny.json", bytes: 0)
        try "{ \"schemaVersion\": 1, \"listVersion\": \"x\", \"entries\": [ { \"pattern\": ".write(toFile: bad, atomically: true, encoding: .utf8)
        #expect(throws: DenyLoadError.self) { try DenyList.load(url: URL(fileURLWithPath: bad)) }
        #expect(throws: DenyLoadError.self) { try DenyList.load(url: URL(fileURLWithPath: t.path + "/missing.json")) }
        // An unknown key, a missing required cloud entry, or an absolute pattern marked as home are refused too.
        let unknownKey = #"{"schemaVersion":1,"listVersion":"x","entries":[],"extra":1}"#
        let noCloud = #"{"schemaVersion":1,"listVersion":"x","entries":[{"pattern":"Documents","scope":"home","reason":"r"}]}"#
        let badPattern = #"{"schemaVersion":1,"listVersion":"x","entries":[{"pattern":"/x","scope":"home","reason":"r"},{"pattern":"Library/Mobile Documents","scope":"home","reason":"r"},{"pattern":"Library/CloudStorage","scope":"home","reason":"r"}]}"#
        for s in [unknownKey, noCloud, badPattern] {
            #expect(throws: DenyLoadError.self) { try DenyList.load(data: Data(s.utf8)) }
        }
        // With no deny list there is no environment, so no engine and nothing is removed: the engine's
        // environment takes a DenyList value, and the only way to get one is a load that passed.
        let s = Sandbox()
        let a = s.tmp.write("home/Library/Caches/com.example.app/a.bin")
        let session: RemovalEngine? = (try? DenyList.load(url: URL(fileURLWithPath: bad))).flatMap { deny in
            try? RemovalEngine(RemovalEnvironment(allowedRoots: [s.caches], holdingRoot: s.holding, home: s.home, rules: s.rules,
                                                  denyList: deny, liveState: FakeLiveState(), runner: FakeRunner()))
        }
        #expect(session == nil)
        #expect(exists(a))
    }

    @Test func deniedItemIsRefused() {
        let s = Sandbox()
        s.tmp.write("home/Library/Caches/com.apple.Safari/a.bin")
        let r = s.engine().run(s.plan([s.item(s.caches + "/com.apple.Safari")]), mode: .remove)
        #expect(reasons(r).contains("denied"))
        #expect(exists(s.caches + "/com.apple.Safari/a.bin"))
    }

    @Test func rulesFileThatFailsToParseThrows() {
        #expect(throws: RuleLoadError.self) { try RuleLoader.load(data: Data("{".utf8)) }
        let good = try! Data(contentsOf: RuleLoader.bundledURL()!)
        var obj = try! JSONSerialization.jsonObject(with: good) as! [String: Any]
        var rules = obj["rules"] as! [[String: Any]]
        rules[0]["target"] = ["kind": "childrenOf", "base": "/etc"]
        obj["rules"] = rules
        #expect(throws: RuleLoadError.self) { try RuleLoader.load(data: try JSONSerialization.data(withJSONObject: obj)) }
        rules[0]["target"] = ["kind": "childrenOf", "base": "Library/CloudStorage/x"]
        obj["rules"] = rules
        #expect(throws: RuleLoadError.self) { try RuleLoader.load(data: try JSONSerialization.data(withJSONObject: obj)) }
        rules[0]["target"] = ["kind": "childrenOf", "base": "Library/../x"]
        obj["rules"] = rules
        #expect(throws: RuleLoadError.self) { try RuleLoader.load(data: try JSONSerialization.data(withJSONObject: obj)) }
    }

    // MARK: rule 3, owner's command with fixed arguments, through the injected runner only

    func commandRules(_ t: TempDir) -> (RuleSet, String) {
        let tool = t.write("bin/faketool", bytes: 10)
        let json = """
        {"schemaVersion":1,"rulesVersion":"t","rules":[{"id":"tool-cache","group":"g","title":"t","what":"w","whyItRebuilds":"y",
        "mustBeClosed":[{"name":"Tool","bundleIds":[],"processNames":["faketool"]}],"ownerFromFolderName":false,"tickedByDefault":true,
        "minAgeDays":0,"keepNewest":0,"requireGitIgnored":false,"target":{"kind":"none"},
        "action":{"kind":"ownerCommand","executableCandidates":["\(tool)"],"arguments":["cache","prune"]}}]}
        """
        return (try! RuleLoader.load(data: Data(json.utf8)), tool)
    }

    @Test func ownerCommandRunsOnlyThroughTheRunnerWithFixedArguments() {
        let s = Sandbox()
        let (rules, tool) = commandRules(s.tmp)
        let runner = FakeRunner()
        let e = try! RemovalEngine(s.env(runner: runner, rules: rules))
        let good = PlanCommand(ruleId: "tool-cache", executable: tool, arguments: ["cache", "prune"])
        let dry = e.run(s.plan([], commands: [good]))
        #expect(dry.commands.map(\.status) == [.wouldRun])
        #expect(runner.calls.isEmpty)
        let real = e.run(s.plan([], commands: [good]), mode: .remove)
        #expect(real.commands.map(\.status) == [.ran])
        #expect(runner.calls.count == 1)
        #expect(runner.calls[0].executable == tool && runner.calls[0].arguments == ["cache", "prune"])
        #expect(runner.calls[0].environment["PATH"]?.hasPrefix(s.tmp.path + "/bin:") == true)

        let edited = PlanCommand(ruleId: "tool-cache", executable: tool, arguments: ["cache", "clean", "--all"])
        let other = PlanCommand(ruleId: "tool-cache", executable: "/bin/rm", arguments: ["cache", "prune"])
        let r = e.run(s.plan([], commands: [edited, other]), mode: .remove)
        #expect(r.commands.map(\.status) == [.skipped, .skipped])
        #expect(runner.calls.count == 1)
    }

    @Test func ownerCommandWaitsForTheToolToClose() {
        let s = Sandbox()
        let (rules, tool) = commandRules(s.tmp)
        let runner = FakeRunner()
        let e = try! RemovalEngine(s.env(live: FakeLiveState(running: ["faketool"]), runner: runner, rules: rules))
        let r = e.run(s.plan([], commands: [PlanCommand(ruleId: "tool-cache", executable: tool, arguments: ["cache", "prune"])]), mode: .remove)
        #expect(r.commands[0].reasons.map(\.code) == ["ownerRunning"])
        #expect(runner.calls.isEmpty)
    }

    // MARK: rule 4, cloud folders

    @Test func cloudFoldersAreNeverAllowedRootsOrRemoved() {
        let s = Sandbox()
        let icloud = s.tmp.mkdirs("home/Library/Mobile Documents")
        let fp = s.tmp.mkdirs("home/Library/CloudStorage/Provider")
        for root in [icloud, fp] {
            #expect(throws: RemovalSetupError.self) { try RemovalEngine(s.env(roots: [root])) }
        }
        #expect(s.deny.denial(for: fp + "/file", home: s.home) != nil)
        #expect(s.deny.denial(for: icloud + "/x", home: s.home) != nil)
    }

    @Test func symlinkIntoACloudFolderIsRefused() {
        let s = Sandbox()
        let fp = s.tmp.mkdirs("home/Library/CloudStorage/Provider")
        s.tmp.write("home/Library/CloudStorage/Provider/doc.txt")
        symlink(fp, s.caches + "/com.example.link")
        let r = s.engine().run(s.plan([s.item(s.caches + "/com.example.link/doc.txt")]), mode: .remove)
        #expect(r.items[0].status == .skipped)
        #expect(exists(fp + "/doc.txt"))
    }

    // MARK: rule 5, paths, symlinks and mount points

    @Test func symlinkOutOfTheAllowedRootIsRefused() {
        let s = Sandbox()
        let outside = s.tmp.mkdirs("outside")
        let victim = s.tmp.write("outside/victim.txt")
        symlink(outside, s.caches + "/com.example.escape")
        let r = s.engine().run(s.plan([s.item(s.caches + "/com.example.escape/victim.txt")]), mode: .remove)
        #expect(reasons(r) == ["symlinkEscape"])
        #expect(exists(victim))
    }

    @Test func symlinkItemIsMovedAsALinkAndItsTargetIsUntouched() {
        let s = Sandbox()
        let victim = s.tmp.write("outside/victim.txt", bytes: 3000)
        let link = s.caches + "/com.example.link"
        symlink(victim, link)
        let r = s.engine().run(s.plan([s.item(link)]), mode: .remove)
        #expect(r.items.map(\.status) == [.moved])
        #expect(!exists(link))
        #expect(contents(victim)?.count == 3000)
    }

    @Test func badPathsAreRefused() {
        let s = Sandbox()
        s.tmp.write("home/Library/Caches/com.example.app/a.bin")
        let real = s.item(s.caches + "/com.example.app")
        let e = s.engine()
        let cases: [(String, String)] = [
            ("", "badPath"),
            ("/", "rootPath"),
            (s.caches + "//com.example.app", "badPath"),
            (s.caches + "/./com.example.app", "badPath"),
            (s.caches + "/../Caches/com.example.app", "badPath"),
            ("Library/Caches/com.example.app", "badPath"),
            (s.home, "homeOrRoot"),
            (s.tmp.path, "homeOrRoot"),
            (s.caches, "outsideAllowedRoots"),
            (s.tmp.path + "/holding", "outsideAllowedRoots"),
        ]
        for (path, code) in cases {
            var i = real
            i.path = path
            let r = e.run(s.plan([i]), mode: .remove)
            #expect(r.items[0].status == .skipped, "path \(path)")
            #expect(reasons(r).contains(code), "path \(path): \(reasons(r))")
        }
        #expect(exists(s.caches + "/com.example.app/a.bin"))
    }

    @Test func dangerousAllowedRootsAreRefused() {
        let s = Sandbox()
        for root in ["/", "", "relative", s.home, s.tmp.path, s.tmp.path + "/missing"] {
            #expect(throws: RemovalSetupError.self, "root \(root)") { try RemovalEngine(s.env(roots: [root])) }
        }
        #expect(throws: RemovalSetupError.self) { try RemovalEngine(s.env(roots: [])) }
        // The holding folder may not overlap an allowed root.
        var env = s.env()
        env.holdingRoot = s.caches + "/holding"
        s.tmp.mkdirs("home/Library/Caches/holding")
        #expect(throws: RemovalSetupError.self) { try RemovalEngine(env) }
    }

    @Test func mountPointInsideTheItemIsRefused() {
        let s = Sandbox()
        s.tmp.write("home/Library/Caches/com.example.app/a.bin")
        let mnt = s.tmp.mkdirs("home/Library/Caches/com.example.app/mounted")
        s.tmp.write("home/Library/Caches/com.example.app/mounted/other-disk.bin")
        let e = s.engine(deviceOf: { p in p == mnt ? 999_999 : RemovalEnvironment.realDevice(p) })
        let r = e.run(s.plan([s.item(s.caches + "/com.example.app")]), mode: .remove)
        #expect(reasons(r) == ["mountPoint"])
        #expect(exists(mnt + "/other-disk.bin"))
    }

    @Test func mountPointAboveTheItemIsRefused() {
        let s = Sandbox()
        let item = s.tmp.write("home/Library/Caches/com.example.app")
        let e = s.engine(deviceOf: { p in p == item ? 999_999 : RemovalEnvironment.realDevice(p) })
        let r = e.run(s.plan([s.item(item)]), mode: .remove)
        #expect(reasons(r).contains("mountPoint"))
        #expect(exists(item))
    }

    @Test func holdingOnAnotherVolumeIsRefused() {
        let s = Sandbox()
        let item = s.tmp.write("home/Library/Caches/com.example.app")
        let holding = s.holding
        let e = s.engine(deviceOf: { p in p == holding ? 999_999 : RemovalEnvironment.realDevice(p) })
        let r = e.run(s.plan([s.item(item)]), mode: .remove)
        #expect(reasons(r) == ["holdingOnOtherVolume"])
        #expect(exists(item))
    }

    // MARK: rule 6, live state

    @Test func runningOwnerBlocksRemoval() {
        let s = Sandbox()
        s.tmp.write("home/Library/Caches/com.example.app/a.bin")
        let r = s.engine(live: FakeLiveState(running: ["com.example.app"])).run(s.plan([s.item(s.caches + "/com.example.app")]), mode: .remove)
        #expect(reasons(r) == ["ownerRunning"])
        // A rule's own list counts even when the plan's copy was emptied.
        let d = s.tmp.write("home/Library/Developer/Xcode/DerivedData/Proj-abc/x.o")
        let dd = (d as NSString).deletingLastPathComponent
        let e = try! RemovalEngine(s.env(live: FakeLiveState(running: ["Xcode"]), roots: [s.tmp.path + "/home/Library/Developer/Xcode/DerivedData"]))
        let r2 = e.run(s.plan([s.item(dd, rule: "xcode-derived-data")]), mode: .remove)
        #expect(reasons(r2) == ["ownerRunning"])
        #expect(exists(d))
    }

    @Test func openFileBlocksRemoval() {
        let s = Sandbox()
        let f = s.tmp.write("home/Library/Caches/com.example.app/db.sqlite")
        let fd = open(f, O_RDONLY)
        defer { close(fd) }
        // The real process snapshot sees this test's own open file.
        let live = ProcessSnapshot.take()!
        let r = s.engine(live: live).run(s.plan([s.item(s.caches + "/com.example.app")]), mode: .remove)
        #expect(reasons(r).contains("open"))
        #expect(exists(f))
    }

    @Test func unknownLiveStateBlocksRemoval() {
        let s = Sandbox()
        s.tmp.write("home/Library/Caches/com.example.app/a.bin")
        for live: LiveStateChecking? in [nil, FakeLiveState(running: nil), FakeLiveState(openPaths: nil)] {
            let r = s.engine(live: live).run(s.plan([s.item(s.caches + "/com.example.app")]), mode: .remove)
            #expect(reasons(r).contains("liveStateUnknown"))
        }
        #expect(exists(s.caches + "/com.example.app/a.bin"))
    }

    // MARK: rule 7, only the plan the person saw

    @Test func itemThatChangedBetweenPlanAndRemovalIsSkipped() {
        let s = Sandbox()
        let f = s.tmp.write("home/Library/Caches/com.example.file.bin", bytes: 100)
        let planned = s.item(f)
        s.tmp.write("home/Library/Caches/com.example.file.bin", bytes: 200)
        let r = s.engine().run(s.plan([planned]), mode: .remove)
        #expect(r.items[0].status == .skipped)
        #expect(reasons(r) == ["changed"])
        #expect(contents(f)?.count == 200)

        // Replaced by a new object with the same name: the inode differs.
        let g = s.tmp.write("home/Library/Caches/com.example.other.bin", bytes: 100)
        let planned2 = s.item(g)
        unlink(g)
        s.tmp.write("home/Library/Caches/com.example.other.bin", bytes: 100)
        let r2 = s.engine().run(s.plan([planned2]), mode: .remove)
        #expect(reasons(r2) == ["changed"])
        #expect(r2.items[0].reasons[0].data.contains("inode"))
        #expect(exists(g))
    }

    @Test func folderSwappedForASymlinkIsSkipped() {
        let s = Sandbox()
        let dir = s.tmp.mkdirs("home/Library/Caches/com.example.app")
        let planned = s.item(dir)
        let victim = s.tmp.write("outside/victim.txt")
        rmdir(dir)
        symlink((victim as NSString).deletingLastPathComponent, dir)
        let r = s.engine().run(s.plan([planned]), mode: .remove)
        #expect(reasons(r).contains("changed"))
        #expect(exists(victim))
    }

    // MARK: rule 8, undo

    @Test func putBackNeverOverwrites() {
        let s = Sandbox()
        let f = s.tmp.write("home/Library/Caches/com.example.file.bin", bytes: 100, byte: 1)
        let e = s.engine()
        let r = e.run(s.plan([s.item(f)]), mode: .remove)
        #expect(r.items.map(\.status) == [.moved])
        // Something new took the name.
        s.tmp.write("home/Library/Caches/com.example.file.bin", bytes: 300, byte: 2)
        let p = e.putBack(cleanFolder: r.holdingFolder!, mode: .remove)
        #expect(p.items.map(\.status) == [.skipped])
        #expect(p.items[0].reasons.map(\.code) == ["destinationExists"])
        #expect(contents(f) == Data(repeating: 2, count: 300))
        // The held item is still held and can still be freed or put back later.
        #expect(contents(r.holdingFolder! + "/items/0") == Data(repeating: 1, count: 100))
    }

    @Test func putBackRefusesASwappedParent() {
        let s = Sandbox()
        let f = s.tmp.write("home/Library/Caches/com.example.app/x.bin")
        let dir = (f as NSString).deletingLastPathComponent
        let roots = [s.caches]
        let e = try! RemovalEngine(s.env(roots: roots))
        // Move a file inside a cache folder: allowed by the rule only for direct children, so use the folder.
        let r = e.run(s.plan([s.item(dir)]), mode: .remove)
        #expect(r.items.map(\.status) == [.moved])
        // The parent is replaced by a symlink to somewhere else.
        let elsewhere = s.tmp.mkdirs("elsewhere")
        let cachesMoved = s.tmp.path + "/caches-old"
        rename(s.caches, cachesMoved)
        symlink(elsewhere, s.caches)
        let p = e.putBack(cleanFolder: r.holdingFolder!, mode: .remove)
        #expect(p.items[0].status == .skipped)
        #expect(!exists(elsewhere + "/com.example.app"))
    }

    @Test func freeNowDeletesOnlyHeldItemsAndNeverFollowsLinks() {
        let s = Sandbox()
        let victim = s.tmp.write("outside/victim.txt", bytes: 777)
        s.tmp.write("home/Library/Caches/com.example.app/a.bin", bytes: 1 << 16)
        symlink(victim, s.caches + "/com.example.app/link-to-victim")
        symlink(s.tmp.path + "/outside", s.caches + "/com.example.app/link-to-outside")
        let e = s.engine()
        let r = e.run(s.plan([s.item(s.caches + "/com.example.app")]), mode: .remove)
        let folder = r.holdingFolder!
        #expect(e.freeNow(cleanFolder: folder).items.map(\.status) == [.wouldFree])
        #expect(exists(folder + "/items/0/a.bin"))
        let f = e.freeNow(cleanFolder: folder, mode: .remove)
        #expect(f.items.map(\.status) == [.freed])
        #expect(!exists(folder + "/items/0"))
        #expect(contents(victim)?.count == 777)
        #expect(try! e.receipt(cleanFolder: folder).freed)
        #expect(e.putBack(cleanFolder: folder, mode: .remove).items[0].reasons.map(\.code) == ["alreadyFreed"])
    }

    @Test func freeNowRefusesAnythingTheReceiptDoesNotList() {
        let s = Sandbox()
        s.tmp.write("home/Library/Caches/com.example.app/a.bin")
        let e = s.engine()
        let r = e.run(s.plan([s.item(s.caches + "/com.example.app")]), mode: .remove)
        let stranger = s.tmp.write("holding/" + (r.holdingFolder! as NSString).lastPathComponent + "/items/stranger.txt")
        let f = e.freeNow(cleanFolder: r.holdingFolder!, mode: .remove)
        #expect(f.items[0].reasons.map(\.code) == ["unknownHeldItem"])
        #expect(exists(stranger))
        #expect(exists(r.holdingFolder! + "/items/0/a.bin"))
        // And a folder outside the holding folder is never treated as a clean folder.
        let fake = s.tmp.mkdirs("outside/fake-clean")
        s.tmp.write("outside/fake-clean/receipt.json")
        #expect(e.freeNow(cleanFolder: fake, mode: .remove).items[0].reasons.map(\.code) == ["noReceipt"])
    }

    // MARK: rule 9, never root

    @Test func engineRefusesToRunAsRoot() {
        let s = Sandbox()
        var env = s.env()
        env.effectiveUserId = { 0 }
        #expect(throws: RemovalSetupError.runningAsRoot) { try RemovalEngine(env) }
    }

    // MARK: section 5, the command-line tool cannot remove

    @Test func commandLineToolHasNoRemovingPath() throws {
        let src = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/oortclean")
        let files = try FileManager.default.contentsOfDirectory(atPath: src.path).filter { $0.hasSuffix(".swift") }
        #expect(!files.isEmpty)
        for f in files {
            let text = try String(contentsOf: src.appendingPathComponent(f), encoding: .utf8)
            for banned in ["RemovalEngine", "RemovalEnvironment", "freeNow", "putBack", "RemovalMode", "mode: .remove", "unlink", "rename", "removeItem", "trashItem"] {
                #expect(!text.contains(banned), "\(f) mentions \(banned)")
            }
        }
    }
}
