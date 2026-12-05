// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// Settings is a place in the sidebar, not a window (docs/DESIGN.md section 10): it opens from its row, Command-comma
// and the app menu, and Escape, Back or a press on a tab leaves it. On dummy Macs, with preferences in memory.

import AppKit
import OortCleanCore
@testable import OortCleanDev
@testable import OortCleanUI
import SwiftUI
import Testing

@MainActor @Suite struct SettingsIsAPlace {
    func model(_ name: String = "junk pile") async throws -> AppModel {
        let s = try #require(StageStates.all.first { $0.name == name })
        return await s.model()
    }

    @Test func itOpensOverTheTabAndATabPressLeavesIt() async throws {
        let m = try await model()
        m.junk.openRule = m.junk.report?.groups.first { !$0.items.isEmpty }?.ruleId
        let rule = m.junk.openRule
        m.openSettings()
        #expect(m.place == .settings)
        // Opening it changes nothing in the tab under it.
        #expect(m.tab == .junk && m.junk.openRule == rule)
        m.select(.files)
        #expect(m.place == .tab(.files) && !m.settingsOpen)
    }

    @Test func escapeLeavesItForTheTabItCameFrom() async throws {
        let m = try await model()
        m.openSettings()
        #expect(m.backTarget == "Settings")
        let w = Hosted.window(m, Size.window)
        await Hosted.settle(w)
        #expect(Keys.escape(w), "Escape was not taken")
        await Hosted.settle(w)
        #expect(m.place == .tab(.junk))
        // Back from the tab's top layer does nothing more.
        #expect(m.backTarget == nil)
    }

    @Test func theMenuOpensItAndTurnsTheTabCommandsOff() async throws {
        let menu = AppMenu.build(target: MenuBar.Target())
        let m = try await model()
        let settings = try #require(MenuBar().item(menu, "Settings…"))
        #expect(settings.keyEquivalent == "," && settings.keyEquivalentModifierMask == .command)
        #expect(AppMenu.validate(settings, model: m))
        m.openSettings()
        let junk = try #require(MenuBar().item(menu, "Junk")), scan = try #require(MenuBar().item(menu, "Scan Again"))
        let back = try #require(MenuBar().item(menu, "Back"))
        #expect(AppMenu.validate(junk, model: m) && junk.state == .off, "no tab is checked while Settings shows")
        #expect(!AppMenu.validate(scan, model: m), "Scan Again acts on a tab, not on Settings")
        #expect(AppMenu.validate(back, model: m))
    }

    @Test func dummySettingsNeverReachTheRealPreferences() async throws {
        let m = try await model()
        let before = UserDefaults.standard.object(forKey: Prefs.keepRemoved.key)
        let offerBefore = UserDefaults.standard.object(forKey: Prefs.showOortOffer.key)
        m.keepsRemoved = !m.keepsRemoved
        m.files.services.prefs.set(Prefs.showOortOffer, false)
        #expect(m.keepsRemoved == m.junk.services.prefs.get(Prefs.keepRemoved))
        #expect(UserDefaults.standard.object(forKey: Prefs.keepRemoved.key) as? NSObject == before as? NSObject)
        #expect(UserDefaults.standard.object(forKey: Prefs.showOortOffer.key) as? NSObject == offerBefore as? NSObject)
    }

    @Test(arguments: [Size.windowMin, Size.window, CGSize(width: 1600, height: 1000), CGSize(width: 1400, height: 560)])
    func theListScrollsInsideTheStageAtEverySize(_ size: CGSize) async throws {
        let m = try await model("settings")
        let probe = StageProbe()
        let w = Hosted.window(m, size, probe: probe)
        await Hosted.settle(w)
        #expect(w.contentView?.bounds.size == size, "the window became \(w.contentView?.bounds.size ?? .zero)")
        let header = try #require(probe.frames[.header])
        let list = try #require(probe.frames[.picture])
        #expect(header.maxY <= list.minY + 0.5)
        #expect(list.maxY <= size.height - Space.l + 1.5, "the list runs past the stage's foot")
        #expect(probe.frames[.buttons] == nil, "Settings has no button row")
        // Every switch is a whole row and big enough to aim at.
        #expect(!probe.rows.isEmpty)
        for (id, r) in probe.rows where id.hasPrefix("settings-") {
            #expect(r.frame.height >= 24, "\(id) is \(r.frame.height) pt high")
            let t = try #require(probe.targets[id])
            #expect(abs(t.width - r.frame.width) < 0.5 && abs(t.height - r.frame.height) < 0.5, "\(id): the target is not the whole row")
        }
    }
}
