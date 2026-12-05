// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// Settings' "Show in the menu bar" (docs/MENU-BAR.md, SPEC section 3 rule 9): off by default, nothing registered or
// saved until the person turns it on, unregistered and its summary gone when turned off. With a fake login item and
// a temporary folder: nothing is registered on this Mac.

import Foundation
import OortCleanCore
import OortCleanMenu
@testable import OortCleanUI
import Testing

@MainActor @Suite struct MenuBarSettingsTests {
    final class Fake: @unchecked Sendable {
        var calls: [Bool] = []
        var told = 0
        var state: MenuAgentControl.State = .off
        var refuse = false
    }

    func make(_ t: TempHome, _ f: Fake) throws -> (AppModel, String) {
        var s = try services(t)
        s.menuAgent = MenuAgentControl(
            state: { f.state },
            set: { v in
                if f.refuse { throw CocoaError(.featureUnsupported) }
                f.calls.append(v); f.state = v ? .on : .off
            },
            openLoginItems: {}, tell: { f.told += 1 })
        let path = t.root + "/support/" + MenuSummary.fileName
        s.menuSummaryPath = path
        return (AppModel(services: s), path)
    }

    @Test func offByDefaultAndNothingHappensUntilTheSwitch() async throws {
        let t = TempHome()
        t.write("Library/Caches/com.example.browser/cache.db", bytes: 300_000)
        let f = Fake()
        let (m, path) = try make(t, f)
        #expect(!m.settings.menuBar && !m.settings.menuBarFreeSpace)
        await m.junk.scan()
        #expect(m.menuFigures == nil, "no figures are kept for a menu that is off")
        m.settings.saveMenuSummary(force: true)
        m.settings.readMenuAgent()
        #expect(f.calls.isEmpty && f.told == 0 && m.settings.menuAgentState == nil)
        #expect(!FileManager.default.fileExists(atPath: path))

        m.settings.setMenuBar(true)
        #expect(f.calls == [true])
        #expect(m.junk.services.prefs.get(Prefs.menuBar))
        let saved = try #require(MenuSummary.read(path))
        #expect(saved.canGo == m.junk.total && m.junk.total > 0)
        #expect(m.settings.menuBarProblem == nil)

        m.settings.setMenuBarFreeSpace(true)
        #expect(f.told == 1, "the running menu bar part is told")

        m.settings.resetMenuBar()
        #expect(f.calls == [true, false])
        #expect(!m.settings.menuBar && !m.settings.menuBarFreeSpace)
        #expect(m.junk.services.prefs.raw(Prefs.menuBar.key) == nil)
        #expect(!FileManager.default.fileExists(atPath: path), "the summary goes with the switch")
    }

    @Test func aRefusalLeavesTheSwitchOffAndSaysSo() throws {
        let t = TempHome()
        let f = Fake()
        f.refuse = true
        let (m, _) = try make(t, f)
        m.settings.setMenuBar(true)
        #expect(!m.settings.menuBar && !m.junk.services.prefs.get(Prefs.menuBar))
        #expect(m.settings.menuBarProblem?.text.hasPrefix("macOS did not add it") == true)
    }

    @Test func turnedOffInLoginItemsShowsTheWayBack() throws {
        let t = TempHome()
        let f = Fake()
        let (m, _) = try make(t, f)
        m.settings.setMenuBar(true)
        f.state = .needsApproval
        m.settings.readMenuAgent()
        #expect(m.settings.menuBarProblem?.fix == "Open Login Items")
        f.state = .off
        m.settings.readMenuAgent()
        #expect(m.settings.menuBarProblem?.fix == "Turn on again")
        // Registered but not running (quit from its menu, or refused by macOS after the app was replaced): it is
        // registered afresh, off then on.
        f.state = .stopped
        m.settings.readMenuAgent()
        #expect(m.settings.menuBarProblem?.fix == "Start again")
        f.calls = []
        m.settings.fixMenuAgent()
        #expect(f.calls == [false, true] && m.settings.menuBarProblem == nil)
    }

    /// The login item API is named in one file, and only Settings' switch calls it.
    @Test func onlyTheSwitchRegisters() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let root = repo.appendingPathComponent("Sources")
        let e = try #require(FileManager.default.enumerator(atPath: root.path))
        var setters: [String] = []
        while let f = e.nextObject() as? String {
            guard f.hasSuffix(".swift") else { continue }
            let code = try String(contentsOf: root.appendingPathComponent(f), encoding: .utf8)
            if code.contains("menuAgent.set(") || code.contains("agent.set(") { setters.append(f) }
        }
        #expect(setters == ["OortCleanUI/Model/SettingsModel.swift"])
    }

    /// macOS refuses to remove the login item: the switch does not show off, and the line offers Login Items.
    @Test func aRefusedRemovalKeepsTheSwitchOnAndOffersLoginItems() throws {
        let t = TempHome()
        let f = Fake()
        let (m, _) = try make(t, f)
        m.settings.setMenuBar(true)
        #expect(f.state == .on)
        f.refuse = true
        m.settings.setMenuBar(false)
        #expect(m.settings.menuBar, "the switch shows the true state")
        #expect(m.junk.services.prefs.get(Prefs.menuBar) == true)
        #expect(m.settings.menuBarProblem?.fix == "Open Login Items")
        // Refused while the state reads gone counts as off.
        f.state = .off
        m.settings.setMenuBar(false)
        #expect(!m.settings.menuBar && m.settings.menuBarProblem == nil)
    }

    /// The reminder alone needs the menu bar part too; it is unregistered only when both switches are off.
    @Test func theReminderKeepsThePartRegisteredUntilBothAreOff() throws {
        let t = TempHome()
        let f = Fake()
        let (m, _) = try make(t, f)
        m.settings.setLowDiskReminder(true)
        #expect(f.calls == [true] && m.settings.needsAgent)
        m.settings.setMenuBar(true)
        #expect(f.calls == [true], "already registered: told, not registered twice")
        m.settings.setMenuBar(false)
        #expect(f.calls == [true], "the reminder still needs it")
        m.settings.setLowDiskGB(20)
        #expect(m.junk.services.prefs.get(Prefs.lowDiskGB) == 20)
        m.settings.setLowDiskGB(7)
        #expect(m.settings.lowDiskGB == 10, "not a choice: the default")
        m.settings.setLowDiskReminder(false)
        #expect(f.calls == [true, false] && !m.settings.needsAgent)
    }
}
