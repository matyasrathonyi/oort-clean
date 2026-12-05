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

@MainActor @Suite struct BackgroundModelTests {

    func setUp() throws -> (TempHome, Services, Reads) {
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
            return r.read()
        }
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
}
