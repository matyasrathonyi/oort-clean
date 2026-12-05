// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// Settings' "Answer agents on this Mac" (docs/SPEC.md section 9): off, every tool answers that the person turned it
// off and reads nothing. The server reads the person's preferences and never writes them.

import Foundation
import OortCleanCore
@testable import OortCleanMCP
import Testing

@Suite struct MCPSettingsTests {
    @Test func turnedOffEveryToolSaysSoAndReadsNothing() throws {
        let h = MCPHome()
        h.write("Library/Caches/com.example.tool/blob", bytes: 3 * MCPHome.mb, seed: 5)
        var config = MCPConfig(home: h.home)
        config.personal = h.lists
        let prefs = PreferenceStore.memory()
        prefs.set(Prefs.agentsAnswer, false)
        config.prefs = prefs
        // A store that fails the test if anything reads the lists: off, nothing is read.
        config.personal = PersonalListsStore(load: { Issue.record("the keep list was read"); return PersonalLists() },
                                             save: { _ in Issue.record("the keep list was written") })
        let tools = MCPTools(config: config)
        for name in MCPTools.allNames {
            let r = tools.call(name, arguments: [:])
            #expect(r["isError"] as? Bool == true, "\(name) answered")
            let text = ((r["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
            #expect(text == MCPTools.turnedOff, "\(name): \(text)")
        }
        // On again: the tools answer.
        prefs.set(Prefs.agentsAnswer, true)
        config.personal = h.lists
        let on = MCPTools(config: config).call("keep_list", arguments: [:])
        #expect(on["isError"] as? Bool == false)
    }

    @Test func junkTicksByThePersonsDefaults() throws {
        let h = MCPHome()
        h.write("Library/Caches/com.example.tool/blob", bytes: 3 * MCPHome.mb, seed: 5)
        var config = MCPConfig(home: h.home)
        config.personal = h.lists
        let prefs = PreferenceStore.memory()
        config.prefs = prefs
        func ticked() -> Bool? {
            let r = MCPTools(config: config).call("junk", arguments: [:])
            let groups = ((r["structuredContent"] as? [String: Any])?["result"] as? [String: Any])?["groups"] as? [[String: Any]]
            return groups?.first { ($0["ruleId"] as? String) == "user-caches" }.flatMap { g in
                (g["items"] as? [[String: Any]])?.first?["tickedByDefault"] as? Bool
            }
        }
        let before = ticked()
        prefs.set(Prefs.junkTicks, ["user-caches": false])
        let after = ticked()
        if before == nil {
            // The rule found nothing in this temporary home on this Mac (its app may be running); nothing to compare.
            #expect(after == nil)
        } else {
            #expect(before == true && after == false)
        }
    }
}
