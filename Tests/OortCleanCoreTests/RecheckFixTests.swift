// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// Fixes from the re-check of 2026-12-05: a freed entry of a clean that stays held is no copy; each refusal of the
// one-removal lock says its true reason; a folder ignored only by the person's global git ignore file says so; an
// owner's command that hangs is stopped and the lock released. Everything runs inside temporary folders.

import Darwin
import Foundation
import Testing
@testable import OortCleanCore

@Suite struct RecheckFixTests {

    // MARK: 1. a freed entry is no held copy (SPEC section 5, the agents' last-copy rule)

    /// The re-check's repro: one item of a proposal's clean is freed, another stays held (here on the keep list), so
    /// the clean is not marked freed. A later agent's file of the freed item's size has no copy anywhere and moves.
    @Test func aFreedEntryOfAPartlyFreedCleanRefusesNoLaterFile() throws {
        let s = DupSandbox()
        let a = s.write("Movies/a.mov", bytes: 2 * DupSandbox.mb, seed: 1)
        let k = s.write("Movies/k.mov", bytes: 3 * DupSandbox.mb, seed: 3)
        let lists = PersonalListsStore.memory()
        var env = RemovalEnvironment(allowedRoots: [s.home + "/Movies"], holdingRoot: s.holding, home: s.home,
                                     rules: try RuleLoader.loadBundled(), denyList: s.deny, liveState: FakeLiveState(), runner: FakeRunner())
        env.scope = .chosenFolders
        env.personal = lists
        let e = try RemovalEngine(env)
        func item(_ p: String) -> PlanItem {
            let st = lstatItem(p)!
            return PlanItem(ruleId: "own-files", path: p, identity: ItemIdentity(st), allocated: Int64(st.st_blocks) * 512)
        }
        func plan(_ i: [PlanItem]) -> CleanPlan {
            CleanPlan(rulesVersion: "t", denyListVersion: s.deny.listVersion, home: s.home, items: i, commands: [], proposalId: UUID().uuidString)
        }
        let rep = e.run(plan([item(a), item(k)]), mode: .remove)
        #expect(rep.items.map(\.status) == [.moved, .moved])
        try lists.save(try PersonalLists(keep: [k]))
        let free = e.freeNow(cleanFolder: rep.holdingFolder!, mode: .remove)
        #expect(free.items.first { $0.path == a }?.status == .freed)
        #expect(e.heldFromProposals().count == 1)
        let z = s.write("Movies/z.mov", bytes: 2 * DupSandbox.mb, seed: 9)
        let rep2 = e.run(plan([item(z)]), mode: .remove)
        #expect(rep2.items.map(\.status) == [.moved])
        #expect(rep2.items.flatMap { $0.reasons.map(\.code) }.isEmpty)
    }

    // MARK: 2. true reasons

    /// A missing holding folder, or one replaced by a link, is not "another removal runs". Nothing changes either way.
    @Test func aBrokenHoldingFolderSaysSoNotBusy() throws {
        for link in [false, true] {
            let s = Sandbox()
            let c = s.tmp.write("home/Library/Caches/com.example.a/x.bin", bytes: 4096)
            let e = s.engine()
            let held = e.run(s.plan([s.item(s.caches + "/com.example.a")]), mode: .remove)
            let folder = try #require(held.holdingFolder)
            let moved = s.tmp.path + "/holding-moved"
            try FileManager.default.moveItem(atPath: s.holding, toPath: moved)
            if link { try FileManager.default.createSymbolicLink(atPath: s.holding, withDestinationPath: moved) }
            _ = c
            let d = s.tmp.write("home/Library/Caches/com.example.b/y.bin", bytes: 4096)
            let r = e.run(s.plan([s.item(s.caches + "/com.example.b")]), mode: .remove)
            #expect(r.items.map(\.status) == [.skipped])
            #expect(r.items.flatMap { $0.reasons.map(\.code) } == ["holdingFolderUnavailable"])
            #expect(lstatItem(d) != nil)
            for rep in [e.putBack(cleanFolder: folder, mode: .remove), e.freeNow(cleanFolder: folder, mode: .remove)] {
                #expect(rep.items.flatMap { $0.reasons.map(\.code) } == ["holdingFolderUnavailable"])
            }
            // A lock another removal holds still says "another removal runs".
            if link { try FileManager.default.removeItem(atPath: s.holding) }
            try FileManager.default.moveItem(atPath: moved, toPath: s.holding)
            let busy = e.exclusively { e.run(s.plan([s.item(s.caches + "/com.example.b")]), mode: .remove) }
            #expect(busy?.items.flatMap { $0.reasons.map(\.code) } == ["anotherRemovalRuns"])
        }
    }

    /// A project folder only the person's global git ignore file ignores is still not offered, and says why.
    @Test func aFolderIgnoredOnlyGloballySaysSo() throws {
        let s = Sandbox()
        s.tmp.write("home/Developer/c/Cargo.toml")
        s.tmp.write("home/Developer/c/target/z.o")
        for p in ["home/Developer/c/target", "home/Developer/c/Cargo.toml", "home/Developer/c"] { s.tmp.setOld(p, days: 90) }
        s.tmp.mkdirs("home/.config/git")
        try "target/\n".write(toFile: s.home + "/.config/git/ignore", atomically: true, encoding: .utf8)
        let runner = FakeRunner { exe, args in
            if exe.hasSuffix("/usr/bin/git") {
                // The project's files do not ignore it; the person's global file does.
                return CommandResult(status: args.contains { $0.hasPrefix("core.excludesFile=") } ? 0 : 1, stdout: "", stderr: "")
            }
            return CommandResult(status: 0, stdout: "/Applications/Xcode.app/Contents/Developer\n", stderr: "")
        }
        var m = Matcher(rules: s.rules, denyList: s.deny, home: s.home, liveState: FakeLiveState(), runner: runner, only: ["project-artifacts"])
        m.gitIsExecutable = { _ in true }
        let item = try #require(m.report().groups.first?.items.first { $0.path.hasSuffix("c/target") })
        #expect(item.blockers.map(\.code) == ["gitIgnoredOnlyGlobally"])
        #expect(!item.ticked)
        // Every git call is the closed one; the second names only the person's ignore file.
        let gits = runner.calls.filter { $0.arguments.contains("check-ignore") }
        #expect(gits.count == 2)
        #expect(gits.allSatisfy { $0.arguments.starts(with: ["--no-pager"] + GitIgnoreCheck.overrides) && $0.environment == GitIgnoreCheck.environment })
        #expect(gits[1].arguments.contains("core.excludesFile=" + s.home + "/.config/git/ignore"))
    }

    @Test func theGlobalIgnoreFilesAreGitsDefaultAndTheConfiguredOne() throws {
        let t = TempDir()
        let home = t.mkdirs("home")
        #expect(GitIgnoreCheck.globalIgnoreFiles(home: home).isEmpty)
        t.write("home/.my-ignore")
        try "[core]\n\texcludesfile = ~/.my-ignore\n".write(toFile: home + "/.gitconfig", atomically: true, encoding: .utf8)
        #expect(GitIgnoreCheck.globalIgnoreFiles(home: home) == [home + "/.my-ignore"])
        t.mkdirs("home/.config/git")
        t.write("home/.config/git/ignore")
        #expect(GitIgnoreCheck.globalIgnoreFiles(home: home) == [home + "/.config/git/ignore", home + "/.my-ignore"])
    }

    // MARK: 3. an owner's command that hangs

    /// A tool that never ends is stopped at the limit with everything it started, reported as failed, and the lock is
    /// free again for the next clean.
    @Test func aHangingOwnerCommandIsStoppedAndTheLockReleased() throws {
        let s = Sandbox()
        let tool = s.tmp.path + "/bin/hangingtool"
        let pidFile = s.tmp.path + "/child.pid"
        try FileManager.default.createDirectory(atPath: s.tmp.path + "/bin", withIntermediateDirectories: true)
        try "#!/bin/sh\n/bin/sleep 60 &\necho $! > '\(pidFile)'\n/bin/sleep 60\n".write(toFile: tool, atomically: true, encoding: .utf8)
        chmod(tool, 0o755)
        let json = """
        {"schemaVersion":1,"rulesVersion":"t","rules":[{"id":"tool-cache","group":"g","title":"t","what":"w","whyItRebuilds":"y",
        "mustBeClosed":[{"name":"Tool","bundleIds":[],"processNames":["hangingtool"]}],"ownerFromFolderName":false,"tickedByDefault":true,
        "minAgeDays":0,"keepNewest":0,"requireGitIgnored":false,"target":{"kind":"none"},
        "action":{"kind":"ownerCommand","executableCandidates":["\(tool)"],"arguments":["cache","prune"]}}]}
        """
        var env = s.env(runner: ProcessCommandRunner(), rules: try RuleLoader.load(data: Data(json.utf8)))
        env.ownerCommandTimeout = 1
        let e = try RemovalEngine(env)
        let start = Date()
        let r = e.run(s.plan([], commands: [PlanCommand(ruleId: "tool-cache", executable: tool, arguments: ["cache", "prune"])]), mode: .remove)
        #expect(Date().timeIntervalSince(start) < 20)
        #expect(r.commands.map(\.status) == [.failed])
        #expect(r.commands.flatMap { $0.reasons.map(\.code) } == ["toolTimedOut"])
        // The lock is free again.
        #expect(e.exclusively { true } == true)
        // The tool's own child was stopped with it.
        let child = try #require(Int32((try? String(contentsOfFile: pidFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""))
        var gone = false
        for _ in 0..<50 where !gone { gone = kill(child, 0) != 0; if !gone { usleep(100_000) } }
        #expect(gone)
    }
}
