// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The app's real engine configuration on this Mac: what it allows and what it refuses. Nothing is removed: every
// run here is a dry run, the holding folder is a temporary one, and the paths are ones that do not exist.

import Darwin
import Foundation
import OortCleanCore
@testable import OortCleanUI
import Testing

@Suite struct EngineConfigurationTests {
    let rules = try! RuleLoader.loadBundled()
    let deny = try! DenyList.loadBundled()
    var home: String { Services.userHome }

    @Test func rootsComeFromTheRulesAndNeverTheHomeFolder() {
        let roots = EngineConfiguration.ruleRoots(rules: rules, home: home)
        #expect(!roots.isEmpty)
        #expect(!roots.contains(home))
        for r in roots {
            #expect(r.hasPrefix(home + "/"), "\(r)")
            #expect(!CloudPlaces.containsCloudComponent(r))
        }
        #expect(roots.contains(home + "/Library/Caches"))
        #expect(roots.contains(home + "/Library/Developer/Xcode/DerivedData"))
        // Places the rules name only through the owner's command are not roots.
        #expect(!roots.contains(home + "/.cache/uv"))
        #expect(!roots.contains(home + "/Library/Caches/Homebrew"))
    }

    @Test func theHoldingFolderIsOutsideEveryRootAndEveryCloudFolder() {
        let h = EngineConfiguration.holdingFolder(home: home)
        #expect(h == home + "/Library/Application Support/oort clean/Held")
        for r in EngineConfiguration.ruleRoots(rules: rules, home: home) {
            #expect(!(h == r || h.hasPrefix(r + "/") || r.hasPrefix(h + "/")), "\(r)")
        }
        #expect(!CloudPlaces.containsCloudComponent(h))
        #expect(deny.denial(for: h, home: home) == nil)
        // Application Support is on the home folder's volume, like every root.
        var a = stat(), b = stat()
        #expect(lstat(home + "/Library/Application Support", &a) == 0 && lstat(home + "/Library/Caches", &b) == 0)
        #expect(a.st_dev == b.st_dev)
    }

    @Test func theRealConfigurationRefusesWhatNoRuleNames() throws {
        let tmp = (NSTemporaryDirectory() as NSString).appendingPathComponent("oortclean-config-" + UUID().uuidString)
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        let env = EngineConfiguration.environment(home: home, rules: rules, denyList: deny, liveState: FakeLive(),
                                                  runner: RefusingCommandRunner(), holding: tmp)
        let engine = try RemovalEngine(env)
        let id = ItemIdentity(device: 0, inode: 0, type: .directory, size: 0, mtimeNanos: 0)
        let missing = "oortclean-test-does-not-exist-" + UUID().uuidString
        func codes(_ path: String, _ rule: String = "user-caches") -> [String] {
            let plan = CleanPlan(rulesVersion: rules.rulesVersion, denyListVersion: deny.listVersion, home: home,
                                 items: [PlanItem(ruleId: rule, path: path, identity: id, allocated: 0)], commands: [])
            let r = engine.run(plan)  // dry run
            #expect(r.mode == .dryRun)
            return r.items.flatMap { $0.reasons.map(\.code) }
        }
        #expect(codes(home).contains("homeOrRoot"))
        #expect(codes(home + "/Library").contains("homeOrRoot") || codes(home + "/Library").contains("outsideAllowedRoots"))
        #expect(codes(home + "/Documents/" + missing).contains("outsideAllowedRoots"))
        #expect(codes(home + "/Library/Mobile Documents/" + missing).contains("outsideAllowedRoots"))
        #expect(codes("/Applications/" + missing).contains("outsideAllowedRoots"))
        #expect(codes("").contains("badPath"))
        #expect(codes("/").contains("rootPath"))
        #expect(codes(home + "/Library/Caches/com.apple.Safari").contains("denied"))
        #expect(codes(home + "/Library/Caches/" + missing, "no-such-rule").contains("noRule"))
        #expect(codes(home + "/Library/Caches/" + missing).contains("missing"))
        #expect(engine.cleanFolders().isEmpty)
    }

    @Test func ownerCommandsAreRefusedForAnyHomeButTheRealOne() throws {
        // Checked by type, so no command is ever run by this test.
        let t = TempHome()
        #expect(Services.ownerCommandRunner(home: t.home) is RefusingCommandRunner)
        #expect(Services.ownerCommandRunner(home: "") is RefusingCommandRunner)
        #expect(Services.ownerCommandRunner(home: home) is ProcessCommandRunner)
        #expect(throws: RefusingCommandRunner.Refused.self) {
            try RefusingCommandRunner().run(executable: "/usr/bin/true", arguments: [], environment: [:])
        }
    }
}
