// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// Settings' preferences change what the core does, as docs/SPEC.md section 9 says, in temporary folders only:
// Junk's ticks by default, the session that shows only the saved Map, the saved Map switched off. And no preference
// reaches a safety rule.

import Foundation
@testable import OortCleanCore
import Testing

@Suite struct SettingsEffectTests {
    // MARK: Junk's ticks by default

    func item(_ rule: String, _ path: String, _ bytes: Int64, ticked: Bool, caution: Bool = false, blocked: Bool = false) -> JunkItem {
        JunkItem(ruleId: rule, path: path, identity: ItemIdentity(device: 1, inode: UInt64(bytes), type: .directory, size: bytes, mtimeNanos: 0),
                 allocated: bytes, privateBytes: nil, ownerBundleId: nil,
                 blockers: blocked ? [Finding("open", "In use")] : [], cautions: caution ? [Finding("released", "Released")] : [],
                 ticked: ticked)
    }

    func group(_ rule: String, ticked: Bool, items: [JunkItem], command: JunkCommand? = nil) -> JunkGroup {
        JunkGroup(ruleId: rule, group: "G", title: rule, what: "", whyItRebuilds: "", mustBeClosed: [], tickedByDefault: ticked,
                  items: items, command: command, allocated: items.reduce(0) { $0 + $1.allocated },
                  tickedAllocated: items.filter(\.ticked).reduce(0) { $0 + $1.allocated }, refused: [])
    }

    func report() -> JunkReport {
        let gs = [
            group("xcode-derived-data", ticked: true, items: [item("xcode-derived-data", "/a", 100, ticked: true),
                                                             item("xcode-derived-data", "/b", 50, ticked: false, caution: true)]),
            group("playwright-browsers", ticked: false, items: [item("playwright-browsers", "/c", 70, ticked: false),
                                                               item("playwright-browsers", "/d", 30, ticked: false, blocked: true)]),
            group("npm-cache", ticked: false, items: [],
                  command: JunkCommand(ruleId: "npm-cache", executable: "/x/npm", arguments: ["cache", "clean"], folderBytes: 10, blockers: [], ticked: false)),
            group("old-installers", ticked: false, items: [item("old-installers", "/e", 40, ticked: false)]),
        ]
        return JunkReport(rulesVersion: "t", denyListVersion: "t", home: "/h", groups: gs, allocated: 300,
                          tickedAllocated: gs.reduce(0) { $0 + $1.tickedAllocated }, processesNotInspected: nil)
    }

    @Test func noChoiceLeavesTheReportAsTheRulesTickedIt() {
        let r = report()
        let same = r.withDefaultTicks([:])
        #expect(same.groups == r.groups && same.tickedAllocated == r.tickedAllocated)
    }

    @Test func neverTickUntickesARuleAndAlwaysTickTicksOneButNotWhatIsBlockedOrCautioned() {
        let r = report().withDefaultTicks(["xcode-derived-data": false, "playwright-browsers": true, "npm-cache": true])
        let x = r.groups[0], p = r.groups[1], n = r.groups[2]
        #expect(!x.tickedByDefault && x.items.allSatisfy { !$0.ticked } && x.tickedAllocated == 0)
        #expect(p.tickedByDefault && p.items[0].ticked && !p.items[1].ticked, "a blocked item is never ticked")
        #expect(p.tickedAllocated == 70)
        #expect(n.command?.ticked == true)
        #expect(r.tickedAllocated == 70)
        // A cautioned item stays unticked when its rule is ticked again.
        let back = report().withDefaultTicks(["xcode-derived-data": true, "playwright-browsers": true])
        #expect(back.groups[0].items[0].ticked && !back.groups[0].items[1].ticked)
    }

    @Test func aRuleOfThePersonsOwnFilesIsNeverTickedWhateverIsStored() {
        #expect(JunkTickDefaults.fixedReason(ruleId: "old-installers") != nil)
        #expect(JunkTickDefaults.fixedReason(ruleId: "own-files") != nil)
        #expect(JunkTickDefaults.fixedReason(ruleId: "xcode-derived-data") == nil)
        let r = report().withDefaultTicks(["old-installers": true])
        #expect(!r.groups[3].tickedByDefault && !r.groups[3].items[0].ticked)
        #expect(!JunkTickDefaults.ticks(ruleId: "own-files", ruleDefault: true, overrides: ["own-files": true]))
    }

    @Test func everyFixedRuleIsARealRuleThatTheRulesLeaveUnticked() throws {
        let rules = try RuleLoader.loadBundled()
        for id in ["own-files", "old-installers"] {
            let r = try #require(rules.rules.first { $0.id == id }, "no rule \(id)")
            #expect(!r.tickedByDefault)
        }
    }

    // MARK: Scanning

    func volume(_ t: TempDir) -> VolumeFacts {
        VolumeFacts(mountPoint: t.path + "/vol", fileSystem: "apfs", device: 1, totalCapacity: 1 << 30, available: 1 << 29,
                    availableForImportantUsage: nil, availableForOpportunisticUsage: nil, volumeUsed: 1 << 20)
    }

    func run(_ s: OverviewSession) async -> [String] {
        var kinds: [String] = []
        for await u in s.updates() {
            switch u {
            case .saved: kinds.append("saved")
            case .progress: if kinds.last != "progress" { kinds.append("progress") }
            case .ready: kinds.append("ready")
            case .failed(let e): kinds.append("failed \(e)")
            }
        }
        return kinds
    }

    @Test func scanAtOpenOffShowsTheSavedMapAndReadsNothingMore() async throws {
        let t = TempDir()
        let home = t.path + "/vol/Users/me"
        t.write("vol/Users/me/Notes/a.bin", bytes: 40_000)
        let store = IndexStore(directory: t.path + "/store")
        func session(savedOnly: Bool) -> OverviewSession {
            let s = OverviewSession(home: home, store: store)
            s.watchChanges = false
            s.volumeOverride = volume(t)
            s.savedOnly = savedOnly
            return s
        }
        // Nothing saved yet: it reads nothing, and ends (since 2026-12-07 only the person's Scan reads).
        #expect(await run(session(savedOnly: true)) == [])
        // The person's Scan reads, and saves what it read.
        #expect(await run(session(savedOnly: false)) == ["progress", "ready"])
        // Saved: the saved Overview only.
        #expect(await run(session(savedOnly: true)) == ["saved"])
        // Scan again (a full scan) always reads.
        let s = session(savedOnly: true)
        var kinds: [String] = []
        for await u in s.updates(forceFullScan: true) { if case .ready = u { kinds.append("ready") } }
        #expect(kinds.contains("ready"))
    }

    @Test func keepSavedMapOffSavesNothingAndReadsNothingBack() async throws {
        let t = TempDir()
        let home = t.path + "/vol/Users/me"
        t.write("vol/Users/me/Notes/a.bin", bytes: 40_000)
        let store = IndexStore(directory: t.path + "/store")
        func session(keeps: Bool) -> OverviewSession {
            let s = OverviewSession(home: home, store: store)
            s.watchChanges = false
            s.volumeOverride = volume(t)
            s.keepsSaved = { keeps }
            return s
        }
        #expect(await run(session(keeps: false)) == ["progress", "ready"])
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: store.directory)) ?? []).isEmpty, "something was saved")
        // Saved while on; off, the saved Map is not shown.
        _ = await run(session(keeps: true))
        #expect(!(try FileManager.default.contentsOfDirectory(atPath: store.directory)).isEmpty)
        #expect(await run(session(keeps: false)) == ["progress", "ready"])
        store.removeAll()
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.directory).filter { !$0.hasPrefix(".") }.isEmpty)
    }

    // MARK: No preference reaches a safety rule

    /// The removal engine, the deny list, the plan's identity check and the duplicates' last-copy guard read no
    /// preference: no switch can turn them off (SPEC section 9).
    @Test func theRemovalCodeReadsNoPreference() throws {
        let core = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/OortCleanCore")
        let files = ["Removal/RemovalEngine.swift", "Rules/DenyList.swift", "Files/Duplicates.swift"]
        var checked = 0
        for f in files {
            let url = core.appendingPathComponent(f)
            guard let code = try? String(contentsOf: url, encoding: .utf8) else { continue }
            checked += 1
            for w in ["Prefs.", "PreferenceStore", "UserDefaults", "CFPreferences"] { #expect(!code.contains(w), "\(f) reads \(w)") }
        }
        #expect(checked >= 2)
        let removal = try FileManager.default.contentsOfDirectory(atPath: core.appendingPathComponent("Removal").path)
        for f in removal where f.hasSuffix(".swift") {
            let code = try String(contentsOf: core.appendingPathComponent("Removal/" + f), encoding: .utf8)
            #expect(!code.contains("Prefs.") && !code.contains("PreferenceStore"), "Removal/\(f) reads a preference")
        }
    }

    @Test func theSetOfPreferencesIsTheOneSpecNames() {
        // A new preference is a decision: it is added here, to SPEC section 9 and to Settings together.
        #expect(Prefs.allKeys == ["OortCleanKeepRemoved", "OortCleanJunkTicks", "OortCleanAskBeforeClean", "OortCleanLargeMinMB",
                                  "OortCleanOldAfterDays", "OortCleanDuplicatesMinMB", "OortCleanListHidden", "OortCleanScanAtOpen",
                                  "OortCleanKeepSavedMap", "OortCleanAppearance", "OortCleanAgentsAnswer", "OortCleanShowOortOffer",
                                  "OortCleanMenuBar", "OortCleanMenuBarFreeSpace", "OortCleanLowDiskReminder", "OortCleanLowDiskGB"])
        #expect(Set(Prefs.allKeys).count == Prefs.allKeys.count)
        let defaults = PreferenceStore.memory()
        #expect(defaults.get(Prefs.largeMinMB) == 1 && defaults.get(Prefs.oldAfterDays) == 365 && defaults.get(Prefs.duplicatesMinMB) == 1)
        // Nothing scans until the person asks (the owner, 2026-12-07).
        #expect(defaults.get(Prefs.listHidden) && !defaults.get(Prefs.scanAtOpen) && defaults.get(Prefs.keepSavedMap))
        #expect(defaults.get(Prefs.appearance) == 0 && defaults.get(Prefs.agentsAnswer) && !defaults.get(Prefs.askBeforeClean))
        #expect(defaults.get(Prefs.junkTicks).isEmpty)
        // Nothing runs in the background and nothing shows in the menu bar until the person turns it on (rule 9).
        #expect(!defaults.get(Prefs.menuBar) && !defaults.get(Prefs.menuBarFreeSpace) && !defaults.get(Prefs.lowDiskReminder))
        #expect(defaults.get(Prefs.lowDiskGB) == 10)
    }
}
