// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation
import Testing
@testable import OortCleanCore

@Suite struct RulesTests {
    @Test func bundledRulesAndDenyListLoad() throws {
        let rules = try RuleLoader.loadBundled()
        let deny = try DenyList.loadBundled()
        #expect(rules.schemaVersion == 1 && !rules.rules.isEmpty)
        #expect(!deny.entries.isEmpty)
        for r in rules.rules {
            #expect(!r.what.isEmpty && !r.whyItRebuilds.isEmpty)
            // Only rules that rebuild by themselves are ticked: none of these are.
            if ["trash", "old-installers", "project-artifacts"].contains(r.id) { #expect(!r.tickedByDefault) }
        }
        // The SPEC section 2 groups are all there.
        for id in ["xcode-derived-data", "simulators-unavailable", "xcode-device-support-ios", "project-artifacts",
                   "user-caches", "trash", "old-installers"] {
            #expect(rules.rule(id) != nil, "missing rule \(id)")
        }
        #expect(rules.rule("simulators-unavailable")?.action.arguments == ["simctl", "delete", "unavailable"])
    }

    @Test func denyListMatchesPlacesInsideAndAbove() throws {
        let deny = try DenyList.loadBundled()
        let home = "/Users/someone"
        #expect(deny.denial(for: home + "/Library/Caches/com.apple.Safari", home: home) != nil)
        #expect(deny.denial(for: home + "/Library/Caches/com.example.app", home: home) == nil)
        #expect(deny.denial(for: home + "/Documents/a/b", home: home) != nil)
        #expect(deny.denial(for: home, home: home) != nil)  // the home folder holds denied places
        #expect(deny.denial(for: "/System/Library", home: home) != nil)
        #expect(deny.denial(for: "/", home: home) != nil)
    }

    func matcher(_ s: Sandbox, live: LiveStateChecking = FakeLiveState(), runner: CommandRunner = FakeRunner(),
                 only: Set<String>) -> Matcher {
        var m = Matcher(rules: s.rules, denyList: s.deny, home: s.home, liveState: live, runner: runner, only: only)
        m.gitIsExecutable = { _ in true }
        return m
    }

    @Test func userCachesTickOnlyWhatIsSafe() {
        let s = Sandbox()
        s.tmp.write("home/Library/Caches/com.example.closed/a.bin", bytes: 10_000)
        s.tmp.write("home/Library/Caches/com.example.running/a.bin", bytes: 10_000)
        s.tmp.write("home/Library/Caches/com.apple.Safari/a.bin", bytes: 10_000)
        s.tmp.write("home/Library/Caches/SomeTool/a.bin", bytes: 10_000)
        let g = matcher(s, live: FakeLiveState(running: ["com.example.running"]), only: ["user-caches"]).report().groups[0]
        let byName = Dictionary(uniqueKeysWithValues: g.items.map { (($0.path as NSString).lastPathComponent, $0) })
        #expect(byName["com.example.closed"]!.ticked)
        #expect(byName["com.example.running"]!.blockers.map(\.code) == ["ownerRunning"])
        #expect(byName["com.apple.Safari"]!.blockers.map(\.code) == ["denied"])
        #expect(!byName["SomeTool"]!.ticked && byName["SomeTool"]!.cautions.map(\.code) == ["ownerUnknown"])
        #expect(g.tickedAllocated == byName["com.example.closed"]!.allocated)

        // A plan holds only ticked items, and with them the identity the removal re-checks.
        let report = matcher(s, only: ["user-caches"]).report()
        let plan = CleanPlan.fromReport(report, rules: s.rules, readPrivateSizes: true)
        #expect(plan.items.count == 2)  // closed and running (nothing is running in this second report)
        #expect(plan.items.allSatisfy { $0.privateBytes != nil })
        let e = s.engine()
        #expect(e.run(plan).items.allSatisfy { $0.status == .wouldMove })
    }

    @Test func keepNewestAndAgeLimits() {
        let s = Sandbox()
        for v in ["15.0", "16.0", "17.0"] { s.tmp.write("home/Library/Developer/Xcode/iOS DeviceSupport/\(v)/x.bin") }
        s.tmp.setOld("home/Library/Developer/Xcode/iOS DeviceSupport/15.0", days: 300)
        s.tmp.setOld("home/Library/Developer/Xcode/iOS DeviceSupport/16.0", days: 100)
        let g = matcher(s, only: ["xcode-device-support-ios"]).report().groups[0]
        let ticked = g.items.filter(\.ticked).map { ($0.path as NSString).lastPathComponent }
        #expect(ticked == ["15.0"])

        s.tmp.write("home/Downloads/new.dmg")
        s.tmp.write("home/Downloads/old.dmg")
        s.tmp.write("home/Downloads/notes.txt")
        s.tmp.setOld("home/Downloads/old.dmg", days: 30)
        let d = matcher(s, only: ["old-installers"]).report().groups[0]
        #expect(d.items.count == 2)
        #expect(d.items.allSatisfy { !$0.ticked })
        let new = d.items.first { $0.path.hasSuffix("new.dmg") }!
        #expect(new.blockers.map(\.code) == ["tooNew"])
    }

    @Test func projectArtifactsNeedAMarkerGitAndAge() {
        let s = Sandbox()
        // With marker, old, ignored by git.
        s.tmp.write("home/Developer/a/package.json")
        s.tmp.write("home/Developer/a/node_modules/x/index.js", bytes: 5000)
        // No marker: not listed.
        s.tmp.write("home/Developer/b/node_modules/y.js")
        // Marker, but git does not ignore it.
        s.tmp.write("home/Developer/c/Cargo.toml")
        s.tmp.write("home/Developer/c/target/z.o")
        for p in ["home/Developer/a/node_modules", "home/Developer/a/package.json", "home/Developer/a",
                  "home/Developer/c/target", "home/Developer/c/Cargo.toml", "home/Developer/c"] { s.tmp.setOld(p, days: 90) }
        let c = s.tmp.path + "/home/Developer/c"
        let runner = FakeRunner { exe, args in
            if exe.hasSuffix("/usr/bin/git") && args.contains(c) { return CommandResult(status: 1, stdout: "", stderr: "") }
            return CommandResult(status: 0, stdout: "/Applications/Xcode.app/Contents/Developer\n", stderr: "")
        }
        let g = matcher(s, runner: runner, only: ["project-artifacts"]).report().groups[0]
        let paths = g.items.map(\.path).sorted()
        #expect(paths == [s.tmp.path + "/home/Developer/a/node_modules", s.tmp.path + "/home/Developer/c/target"])
        let a = g.items.first { $0.path.hasSuffix("a/node_modules") }!
        let ct = g.items.first { $0.path.hasSuffix("c/target") }!
        #expect(a.blockers.isEmpty && !a.ticked)  // never ticked by default
        #expect(ct.blockers.map(\.code) == ["notGitIgnored"])
        // git was asked only read-only questions.
        #expect(runner.calls.allSatisfy { $0.executable == "/usr/bin/xcode-select" || $0.arguments.contains("check-ignore") })
        // Never the /usr/bin shim, always with the repository's programs switched off and a clean environment.
        let gits = runner.calls.filter { $0.arguments.contains("check-ignore") }
        #expect(!gits.isEmpty && gits.allSatisfy { $0.executable == "/Applications/Xcode.app/Contents/Developer/usr/bin/git" })
        #expect(gits.allSatisfy { $0.arguments.starts(with: ["--no-pager"] + GitIgnoreCheck.overrides) && $0.environment == GitIgnoreCheck.environment })
    }

    @Test func commandRulesAreListedOnlyWhenTheToolHasAFolder() {
        let s = Sandbox()
        let g = matcher(s, only: ["uv-cache-prune"]).report().groups[0]
        #expect(g.command == nil)
    }
}

@Suite struct OverviewTests {
    func facts(used: Int64) -> VolumeFacts {
        VolumeFacts(mountPoint: "/", fileSystem: "apfs", device: 1, totalCapacity: 1000 * 1_000_000_000,
                    available: 700 * 1_000_000_000, availableForImportantUsage: 712 * 1_000_000_000,
                    availableForOpportunisticUsage: nil, volumeUsed: used)
    }

    @Test func remainderIsUsedMinusNamedAndLabelled() {
        let t = TempDir()
        let home = t.mkdirs("Users/me")
        t.write("Users/me/Library/Caches/x.bin", bytes: 1 << 20)
        t.write("Users/me/Documents/d.bin", bytes: 1 << 20)
        t.write("Applications/A.app/bin", bytes: 1 << 20)
        let scan = Scanner().scan(t.path)
        let snaps = SnapshotList.parse("Snapshots for volume group containing disk /:\ncom.apple.TimeMachine.2026-12-04-101010.local\n")
        let ov = OverviewBuilder.build(volume: facts(used: 10_000_000), snapshots: snaps, scan: scan, home: home)
        #expect(ov.bands.map(\.kind) == BandKind.allCases)
        #expect(ov.named == scan.totals.allocated)
        #expect(ov.remainder == 10_000_000 - scan.totals.allocated)
        #expect(!ov.remainderLabel.isEmpty && !ov.storageSettingsNote.isEmpty)
        #expect(ov.volume.purgeable == Int64(12) * 1_000_000_000)
        #expect(snaps.names == ["com.apple.TimeMachine.2026-12-04-101010.local"])
        #expect(ov.bands[1].bytes == nil && ov.bands[2].bytes == nil && ov.bands[3].bytes == nil)
        let parts = ov.bands[0].parts.map(\.path)
        #expect(parts.contains(home + "/Library/Caches"))
        #expect(parts.contains(home + "/Documents"))
        #expect(parts.contains(t.path + "/Applications"))
        #expect(ov.bands[0].parts.first { $0.path == home + "/Library/Caches" }!.dealtWith == "Junk tab")

        // A scan that names more than the volume reports never shows a negative remainder.
        let over = OverviewBuilder.build(volume: facts(used: 1), snapshots: snaps, scan: scan, home: home)
        #expect(over.remainder == 0 && over.namedExceedsUsed)
        #expect(over.remainderLabel.contains("more than the volume reports used"))
    }

    @Test func snapshotsAreReadOnlyThroughTheRunner() {
        let runner = FakeRunner { _, _ in CommandResult(status: 0, stdout: "com.apple.TimeMachine.x.local\n", stderr: "") }
        let s = SnapshotList.read(mountPoint: "/", runner: runner, home: "/tmp/none")
        #expect(s.readable && s.names.count == 1)
        #expect(runner.calls.map(\.arguments) == [["listlocalsnapshots", "/"]])
        let failing = FakeRunner { _, _ in CommandResult(status: 1, stdout: "", stderr: "") }
        #expect(!SnapshotList.read(mountPoint: "/", runner: failing, home: "/tmp/none").readable)
    }

    @Test func realVolumeFactsAreSane() throws {
        let v = try VolumeFacts.read(path: NSHomeDirectory())
        #expect(v.totalCapacity > 0 && v.available > 0 && v.available <= v.totalCapacity)
        #expect((v.volumeUsed ?? 0) > 0)
    }
}
