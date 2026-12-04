// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// Settings' keep and skip lists (SPEC section 3, rule 11), and the plan filter every tab's plan passes through.

import Foundation
import OortCleanCore
@testable import OortCleanUI
import Testing

@MainActor @Suite struct PersonalListsModelTests {
    @Test func addAndRemoveSaveAndRemovingTicksNothing() throws {
        let t = TempHome()
        t.write("Library/Caches/com.example.a/x")
        let store = PersonalListsStore.memory()
        let m = PersonalListsModel(store: store, home: t.home)
        m.addKeep(t.home + "/Library/Caches/com.example.a")
        m.addSkip(t.home + "/Library/Caches")
        #expect(try store.load().keep == [t.home + "/Library/Caches/com.example.a"])
        #expect(try store.load().skip == [t.home + "/Library/Caches"])
        #expect(m.display(t.home + "/Library/Caches") == "~/Library/Caches")
        m.removeKeep(t.home + "/Library/Caches/com.example.a")
        m.removeSkip(t.home + "/Library/Caches")
        let l = try store.load()
        #expect(l.keep.isEmpty && l.skip.isEmpty)
        #expect(l.isReleased(t.home + "/Library/Caches/com.example.a"))
        // What was kept comes back offered but not ticked.
        var match = Matcher(rules: try RuleLoader.loadBundled(), denyList: try DenyList.loadBundled(), home: t.home,
                            liveState: FakeLive(), runner: RefusingCommandRunner(), only: ["user-caches"])
        match.personal = l
        let item = try #require(match.report().groups[0].items.first)
        #expect(!item.ticked)
    }

    @Test func unreadableListsAreNotOverwrittenAndPlansAreEmpty() throws {
        let t = TempHome()
        let m = PersonalListsModel(store: .broken, home: t.home)
        #expect(m.problem != nil)
        m.addKeep(t.home)
        #expect(m.lists.keep.isEmpty)

        var s = try services(t)
        s.personalLists = .broken
        let item = PlanItem(ruleId: "user-caches", path: t.write("Library/Caches/com.example.a/x"),
                            identity: ItemIdentity(device: 1, inode: 1, type: .file, size: 1, mtimeNanos: 0), allocated: 1)
        let plan = CleanPlan(rulesVersion: "", denyListVersion: "", home: t.home, items: [item], commands: [])
        #expect(s.keeping(plan).items.isEmpty)
        s.personalLists = .memory(try PersonalLists(keep: [t.home + "/Library/Caches/com.example.a"]))
        #expect(s.keeping(plan).items.isEmpty)
        s.personalLists = .memory()
        #expect(s.keeping(plan).items.count == 1)
    }

    @Test func junkPlanLeavesOutWhatIsKept() async throws {
        let t = TempHome()
        t.write("Library/Caches/com.example.kept/x")
        t.write("Library/Caches/com.example.fine/x")
        var s = try services(t)
        s.personalLists = .memory(try PersonalLists(keep: [t.home + "/Library/Caches/com.example.kept"]))
        let junk = JunkModel(services: s)
        await junk.scan()
        let p = try #require(junk.plan())
        #expect(p.items.contains { $0.path.hasSuffix("com.example.fine") })
        #expect(!p.items.contains { $0.path.hasSuffix("com.example.kept") })
    }
}
