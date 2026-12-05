// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// What runs in the background, as a state of the Apps pane: read only when the person opens it or an app's page,
// grouped with what removed apps left first. A temporary home and a temporary system root; the real Library is never
// read here.

import Foundation
import OortCleanCore
@testable import OortCleanUI
import Testing

final class Reads: @unchecked Sendable { var n = 0 }

/// launchd as a test sees it: a set of turned-off labels and a log of what was asked. Nothing starts.
final class FakeControl: BackgroundControlling, @unchecked Sendable {
    var off: Set<String> = []
    var log: [String] = []
    var refuse = false
    func disabledLabels() -> Set<String>? { off }
    func turnOff(path: String, label: String) throws { log.append("off \(label)"); off.insert(label) }
    func turnOn(path: String, label: String) throws { log.append("on \(label)"); off.remove(label) }
    func stop(path: String, label: String) throws {
        log.append("stop \(label)")
        if refuse { throw BackgroundControlError.failed("exit 5") }
    }
}

@MainActor @Suite struct BackgroundModelTests {

    func setUp(control: FakeControl? = nil) throws -> (TempHome, Services, Reads) {
        let t = TempHome()
        t.fakeApp("Editor", id: "com.example.editor")
        let system = t.root + "/system"
        try FileManager.default.createDirectory(atPath: system + "/Library/LaunchDaemons", withIntermediateDirectories: true)
        func plist(_ p: String, _ o: [String: Any]) {
            try! FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try! PropertyListSerialization.data(fromPropertyList: o, format: .xml, options: 0).write(to: URL(fileURLWithPath: p))
        }
        plist(t.home + "/Library/LaunchAgents/com.example.editor.plist",
              ["Label": "com.example.editor", "Program": t.home + "/Applications/Editor.app/Contents/MacOS/Editor", "RunAtLoad": true])
        plist(t.home + "/Library/LaunchAgents/net.removed.updater.plist",
              ["Label": "net.removed.updater", "Program": t.home + "/gone/updater", "RunAtLoad": true])
        plist(system + "/Library/LaunchDaemons/com.example.loose.plist", ["Label": "com.example.loose", "Program": "/usr/bin/true"])
        var s = try appServices(t)
        let reads = Reads()
        let rules = try AppRuleLoader.loadBundled(), home = t.home
        s.backgroundReport = { apps in
            reads.n += 1
            var r = BackgroundReader(home: home, rules: rules, apps: apps)
            r.systemRoot = system
            r.signer = { _ in nil }
            r.disabledLabels = control?.disabledLabels()
            return r.read()
        }
        s.backgroundControl = control
        return (t, s, reads)
    }

    @Test func nothingIsReadUntilThePersonOpensIt() async throws {
        let (t, s, reads) = try setUp()
        _ = t
        let m = AppsModel(services: s)
        await m.appear()
        #expect(reads.n == 0)
        #expect(m.background == nil)
        await m.openBackground()
        #expect(reads.n == 1)
        #expect(m.backgroundOpen)
        // Opening it again reads nothing new; Look again does.
        m.closeBackground()
        await m.openBackground()
        #expect(reads.n == 1)
        await m.readBackground()
        #expect(reads.n == 2)
    }

    @Test func leftoversComeFirstThenAppsThenTheRest() async throws {
        let (t, s, _) = try setUp()
        _ = t
        let m = AppsModel(services: s)
        await m.appear()
        await m.openBackground()
        let groups = m.backgroundGroups
        #expect(groups.map(\.title) == ["Left by removed apps", "Belongs to an app", "Not tied to an installed app"])
        #expect(groups.first?.items.first?.label == "net.removed.updater")
        #expect(groups[1].items.first.flatMap(m.backgroundApp)?.name == "Editor")
        // The removed app's agent also counts in Review leftovers, and is not ticked.
        #expect(m.leftovers.contains { $0.bundleId == "net.removed.updater" })
        #expect(m.leftoverTicked.isEmpty)
    }

    @Test func anAppsPageSaysItStartsAtLogin() async throws {
        let (t, s, reads) = try setUp()
        _ = t
        let m = AppsModel(services: s)
        await m.appear()
        let editor = try #require(m.apps.first { $0.bundle.name == "Editor" })
        await m.openPage(editor)
        #expect(reads.n == 1)
        #expect(m.backgroundLine(editor) == "Starts at login")
    }

    @Test func turnOffThenOnAsksLaunchdAndReadsAgain() async throws {
        let c = FakeControl()
        // An agent of the person's own that no app names.
        let (t, s, _) = try setUp(control: c)
        let tool = t.write("bin/tool")
        try PropertyListSerialization.data(fromPropertyList: ["Label": "com.example.mine", "Program": tool, "RunAtLoad": true], format: .xml, options: 0)
            .write(to: URL(fileURLWithPath: t.home + "/Library/LaunchAgents/com.example.mine.plist"))
        let m = AppsModel(services: s)
        await m.appear()
        await m.openBackground()
        var mine = try #require(m.backgroundItems.first { $0.label == "com.example.mine" })
        #expect(m.offer(mine) == .turnOff)
        await m.act(mine)
        mine = try #require(m.backgroundItems.first { $0.label == "com.example.mine" })
        #expect(mine.turnedOff == true && mine.how == "Turned off")
        #expect(m.offer(mine) == .turnOn)
        await m.act(mine)
        #expect(c.log == ["off com.example.mine", "on com.example.mine"])
        // Without a control, or for anything not the person's own, only Login Items.
        let loose = try #require(m.backgroundItems.first { $0.label == "com.example.loose" })
        #expect(m.offer(loose) == .openLoginItems)
    }

    @Test func removingALeftoverAgentShowsTheListStopsItThenRemoves() async throws {
        let c = FakeControl()
        let (t, s, _) = try setUp(control: c)
        let m = AppsModel(services: s)
        await m.appear()
        await m.openBackground()
        let agent = try #require(m.backgroundItems.first { $0.label == "net.removed.updater" })
        #expect(m.offer(agent) == .remove)
        await m.act(agent)
        guard case .confirming(let plan) = m.step else { Issue.record("no review"); return }
        #expect(plan.items.map(\.path) == [agent.path])
        #expect(m.reviewSentence(plan).contains("This cannot be undone."))
        #expect(c.log.isEmpty)
        await m.confirmClean()
        #expect(c.log == ["stop net.removed.updater"])
        #expect(!FileManager.default.fileExists(atPath: agent.path))
        _ = t
    }

    /// The program came back between the list and the press: the agent is not stopped, and nothing is removed.
    @Test func anAgentWhoseProgramCameBackIsNotStopped() async throws {
        let c = FakeControl()
        let (t, s, _) = try setUp(control: c)
        let m = AppsModel(services: s)
        await m.appear()
        await m.openBackground()
        let agent = try #require(m.backgroundItems.first { $0.label == "net.removed.updater" })
        await m.act(agent)
        guard case .confirming = m.step else { Issue.record("no review"); return }
        _ = t.write("gone/updater")
        await m.confirmClean()
        #expect(c.log.isEmpty, "stopped: \(c.log)")
        guard case .failed = m.step else { Issue.record("not refused"); return }
        #expect(FileManager.default.fileExists(atPath: agent.path))
    }

    @Test func whenLaunchdRefusesTheStopNothingIsRemoved() async throws {
        let c = FakeControl()
        c.refuse = true
        let (t, s, _) = try setUp(control: c)
        let m = AppsModel(services: s)
        await m.appear()
        await m.openBackground()
        let agent = try #require(m.backgroundItems.first { $0.label == "net.removed.updater" })
        await m.act(agent)
        await m.confirmClean()
        guard case .failed = m.step else { Issue.record("not refused"); return }
        #expect(FileManager.default.fileExists(atPath: agent.path))
        _ = t
    }
}
