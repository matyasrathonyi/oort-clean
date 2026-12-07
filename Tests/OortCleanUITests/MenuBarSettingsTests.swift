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
        /// The running menu bar part's executable was replaced since it started: told, it quits.
        var stale = false
        /// The running part is another copy's, or started before its executable was last changed.
        var otherBuild = false
    }

    func make(_ t: TempHome, _ f: Fake) throws -> (AppModel, String) {
        var s = try services(t)
        s.menuAgent = MenuAgentControl(
            state: { f.state },
            set: { v in
                if f.refuse { throw CocoaError(.featureUnsupported) }
                f.calls.append(v); f.state = v ? .on : .off
            },
            openLoginItems: {}, tell: { f.told += 1; if f.stale && f.state == .on { f.state = .stopped } },
            runsOtherBuild: { f.otherBuild })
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

    // MARK: at launch (docs/MENU-BAR.md, "After an update")

    /// A model whose switch was turned on in an earlier launch: the preference is on, nothing called yet.
    func launched(_ t: TempHome, _ f: Fake, state: MenuAgentControl.State) throws -> AppModel {
        let (m, _) = try make(t, f)
        m.settings.setMenuBar(true)
        f.calls = []; f.told = 0; f.state = state
        return m
    }

    /// The running part is this build: it is told (it checks itself and stays), nothing is registered.
    @Test func atLaunchTheSameBuildIsLeftAlone() async throws {
        let f = Fake()
        let m = try launched(TempHome(), f, state: .on)
        await m.settings.menuAgentAtLaunch(wait: { _ in })
        #expect(f.told == 1 && f.calls.isEmpty)
        #expect(m.settings.menuAgentState == .on && m.settings.menuBarProblem == nil)
    }

    /// The running part is an older build: told, it quits, and it is registered afresh once, which starts this
    /// build. A second call in the same launch does nothing.
    @Test func atLaunchAnOlderBuildIsRestartedOnce() async throws {
        let f = Fake()
        f.stale = true
        let m = try launched(TempHome(), f, state: .on)
        await m.settings.menuAgentAtLaunch(wait: { _ in })
        #expect(f.told == 1 && f.calls == [false, true])
        #expect(m.settings.menuAgentState == .on && m.settings.menuBarProblem == nil)
        await m.settings.menuAgentAtLaunch(wait: { _ in })
        #expect(f.told == 1 && f.calls == [false, true], "one attempt per launch")
    }

    /// Registered but not running (macOS refused it after a new signature, or it quit), not registered, or another
    /// build (a part from before its own check existed, or another copy's): registered afresh once.
    @Test func atLaunchANotRunningPartIsRegisteredAfreshOnce() async throws {
        for state in [MenuAgentControl.State.stopped, .off] {
            let f = Fake()
            let m = try launched(TempHome(), f, state: state)
            await m.settings.menuAgentAtLaunch(wait: { _ in })
            #expect(f.calls == [false, true] && f.told == 0, "\(state)")
            #expect(m.settings.menuAgentState == .on)
        }
        let f = Fake()
        f.otherBuild = true
        let m = try launched(TempHome(), f, state: .on)
        await m.settings.menuAgentAtLaunch(wait: { _ in })
        #expect(f.calls == [false, true] && f.told == 0)
    }

    /// macOS refuses the registration: one try, then the refusal line; the next call in the launch tries nothing.
    @Test func atLaunchARefusalIsShownNotHidden() async throws {
        let f = Fake()
        let m = try launched(TempHome(), f, state: .stopped)
        f.refuse = true
        await m.settings.menuAgentAtLaunch(wait: { _ in })
        #expect(m.settings.menuBarProblem?.text.hasPrefix("macOS did not add it") == true)
        #expect(m.settings.menuBar, "the switch stays the person's")
        f.refuse = false
        await m.settings.menuAgentAtLaunch(wait: { _ in })
        #expect(f.calls.isEmpty, "no second try in the same launch")
    }

    /// Turned off in Login Items: nothing is tried, the line offers Login Items. Both switches off: nothing at all.
    @Test func atLaunchNothingIsTriedWithoutTheSwitchOrAgainstLoginItems() async throws {
        let f = Fake()
        let m = try launched(TempHome(), f, state: .needsApproval)
        await m.settings.menuAgentAtLaunch(wait: { _ in })
        #expect(f.calls.isEmpty && f.told == 0 && m.settings.menuBarProblem?.fix == "Open Login Items")

        let g = Fake()
        g.state = .stopped
        let (off, _) = try make(TempHome(), g)
        await off.settings.menuAgentAtLaunch(wait: { _ in })
        #expect(g.calls.isEmpty && g.told == 0 && off.settings.menuAgentState == nil)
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
