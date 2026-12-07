// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The Apps tab's model with the real app rules, deny list and removal engine, pointed at a home folder inside a
// temporary folder each test makes. Apps are fake bundles in `~/Applications` there; `/Applications` is never a root.

import Foundation
import OortCleanCore
@testable import OortCleanUI
import Testing

/// Live answers for the Apps tab that a test can change: which bundle identifiers run.
final class Running: @unchecked Sendable {
    var ids: Set<String> = []
}

func appServices(_ t: TempHome, running: Running = Running()) throws -> Services {
    var s = try services(t)
    let appRules = try AppRuleLoader.loadBundled()
    let rules = s.rules, deny = try DenyList.loadBundled(), home = t.home
    s.denyList = deny
    s.appsReport = {
        var r = AppsReader(rules: appRules, home: home, fullDiskAccess: true, running: (ids: running.ids, executables: []))
        r.appFoldersOverride = [home + "/Applications"]
        r.signer = { _ in (team: nil, groups: []) }
        return r.read()
    }
    s.appsEngine = { create in
        if create { try EngineConfiguration.makeHoldingFolder(home: home) }
        else if !FileManager.default.fileExists(atPath: EngineConfiguration.holdingFolder(home: home)) { return nil }
        let live = FakeLive(running: Array(running.ids))
        return try RemovalEngine(AppsRemoval.environment(home: home, rules: rules, appRules: appRules, denyList: deny, liveState: live,
                                                        holding: EngineConfiguration.holdingFolder(home: home), homeOnly: true))
    }
    return s
}

extension TempHome {
    func fakeApp(_ name: String, id: String) {
        let p = home + "/Applications/" + name + ".app/Contents"
        try! FileManager.default.createDirectory(atPath: p + "/MacOS", withIntermediateDirectories: true)
        try! PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundleName": name, "CFBundleExecutable": name],
                                            format: .xml, options: 0).write(to: URL(fileURLWithPath: p + "/Info.plist"))
        FileManager.default.createFile(atPath: p + "/MacOS/" + name, contents: Data(repeating: 0x41, count: 300_000))
    }
}

@MainActor @Suite struct AppsModelTests {

    func seeded() -> TempHome {
        let t = TempHome()
        t.fakeApp("Editor", id: "com.example.editor")
        t.write("Library/Caches/com.example.editor/c.bin", bytes: 200_000)
        t.write("Library/Application Support/Editor/presets.json")
        t.write("Documents/Editor/song.txt")
        t.write(".editor/config")
        t.write("Library/Saved Application State/com.gone.viewer.savedState/w.plist")
        t.write("Library/Caches/com.gone.viewer/c.bin", bytes: 100_000)
        return t
    }

    /// The headline is the sum of the tiles; leftovers are found and nothing of them is ticked.
    @Test func headlineAndLeftovers() async throws {
        let t = seeded()
        let m = AppsModel(services: try appServices(t))
        await m.scan()
        #expect(m.total == m.apps.reduce(0) { $0 + $1.trueSize })
        #expect(m.leftovers.map(\.bundleId) == ["com.gone.viewer"])
        #expect(m.leftoverTicked.isEmpty)
    }

    /// The exact list holds only what is ticked, never the name-only folder, Documents or a dot-folder; after the
    /// removal the tile is gone, and those stay. Put back brings the app back.
    /// With "Keep removed things for 7 days" on.
    @Test func removeTheAppThenPutItBack() async throws {
        let t = seeded()
        let m = AppsModel(services: try appServices(t))
        m.services.keepsRemoved = true
        await m.scan()
        let a = try #require(m.apps.first)
        await m.openPage(a)
        m.askToRemoveApp()
        guard case .confirming(let plan) = m.step else { Issue.record("no exact list"); return }
        #expect(Set(plan.items.map { Format.name($0.path) }) == ["Editor.app", "com.example.editor"])
        await m.confirmClean()
        guard case .cleaned(let o) = m.step else { Issue.record("not moved"); return }
        #expect(o.moved.count == 2)
        #expect(m.apps.isEmpty)
        #expect(t.exists("Documents/Editor/song.txt") && t.exists(".editor/config") && t.exists("Library/Application Support/Editor/presets.json"))
        #expect(m.held.count == 1)
        let held = try #require(m.held.first)
        await m.putBackFromResult(held)
        #expect(t.exists("Applications/Editor.app/Contents/Info.plist"))
        #expect(m.apps.count == 1)
    }

    /// A part whose only file has another name elsewhere frees nothing and says why; the app bundle's figure
    /// still counts what it owns.
    @Test func aPartWithAnotherNameElsewhereFreesNothing() async throws {
        let t = seeded()
        let cache = t.home + "/Library/Caches/com.example.editor/c.bin"
        try FileManager.default.createDirectory(atPath: t.home + "/Elsewhere", withIntermediateDirectories: true)
        #expect(link(cache, t.home + "/Elsewhere/c.bin") == 0)
        let m = AppsModel(services: try appServices(t))
        await m.scan()
        let a = try #require(m.apps.first)
        await m.openPage(a)
        let part = try #require(a.parts.first { Format.name($0.path) == "com.example.editor" })
        #expect(m.frees(part) == 0)
        #expect(m.otherNameNote(part) == JunkModel.otherNameStays)
        let bundle = try #require(a.parts.first { Format.name($0.path) == "Editor.app" })
        #expect(m.frees(bundle) > 0)
        #expect(m.otherNameNote(bundle) == nil)
    }

    /// An app that was running when its page opened gets its default ticks once it has quit and the list is read again.
    @Test func ticksFollowAnAppThatQuit() async throws {
        let t = seeded()
        let running = Running()
        running.ids = ["com.example.editor"]
        let m = AppsModel(services: try appServices(t, running: running))
        await m.scan()
        await m.openPage(try #require(m.apps.first))
        #expect(m.ticked.isEmpty && m.openApp?.notRemovable != nil)
        running.ids = []
        await m.scan()
        #expect(m.openApp?.notRemovable == nil)
        #expect(m.ticked.count == 2)
    }

    /// A clean of the Apps tab is listed in Apps' Recently removed only, never in Junk's.
    @Test func appCleansStayInTheAppsTab() async throws {
        let t = seeded()
        let s = try appServices(t)
        s.keepsRemoved = true
        let m = AppsModel(services: s)
        await m.scan()
        await m.openPage(try #require(m.apps.first))
        m.askToRemoveApp()
        await m.confirmClean()
        await m.done()
        let junk = JunkModel(services: s)
        await junk.loadHeld()
        #expect(m.held.count == 1)
        #expect(junk.held.isEmpty)
    }

    /// Leftovers removed by the person go through the same exact list and engine.
    @Test func removeTickedLeftovers() async throws {
        let t = seeded()
        let m = AppsModel(services: try appServices(t))
        await m.scan()
        let l = try #require(m.leftovers.first)
        for p in l.parts { m.toggleLeftover(p) }
        await m.askToRemoveLeftovers()
        guard case .confirming(let plan) = m.step else { Issue.record("no exact list"); return }
        #expect(plan.items.count == 2)
        await m.confirmClean()
        #expect(!t.exists("Library/Caches/com.gone.viewer"))
        #expect(m.leftovers.isEmpty)
    }

    /// An app with its parts always passes its review before the irreversible press (SPEC rule 8).
    @Test func anAppAlwaysPassesTheReview() async throws {
        let t = seeded()
        let m = AppsModel(services: try appServices(t))
        await m.scan()
        let a = try #require(m.apps.first)
        await m.openPage(a)
        await m.confirmClean()
        #expect(m.step == .none && FileManager.default.fileExists(atPath: a.bundle.path))
        m.askToRemoveApp()
        guard case .confirming(let plan) = m.step else { Issue.record("no review: \(m.step)"); return }
        #expect(m.reviewSentence(plan).hasSuffix("This cannot be undone."))
        await m.confirmClean()
        guard case .freed(let o) = m.step else { Issue.record("not freed: \(m.step)"); return }
        #expect(o.freedItems == plan.items.count && !FileManager.default.fileExists(atPath: a.bundle.path))
        #expect(m.held.isEmpty)
    }
}

/// The Apps page shows something at once: the first read lists the apps by name before their sizes, and a launch shows
/// the last read with its age. What a filling or saved read shows is never final where it is not, and never the
/// basis of a removal. Nothing here is removed: no test confirms a removal.
@MainActor @Suite struct AppsPageFillTests {
    func seeded() -> TempHome {
        let t = TempHome()
        t.fakeApp("Editor", id: "com.example.editor")
        t.fakeApp("Atlas", id: "com.example.atlas")
        t.fakeApp("Zephyr Notes", id: "com.example.zephyr")
        t.write("Library/Caches/com.example.editor/c.bin", bytes: 200_000)
        t.write("Library/Caches/com.example.atlas/c.bin", bytes: 700_000)
        return t
    }

    func wait(_ m: AppsModel, until ok: @MainActor () -> Bool) async throws {
        for _ in 0..<1_000 where !ok() { try await Task.sleep(for: .milliseconds(5)) }
    }

    /// While it fills: the apps by name, a size only where that app's is final, no total, nothing to press. Then one
    /// settle into the read every other path gives, in size order.
    @Test func aFirstReadShowsTheAppsByNameThenEachFinalSize() async throws {
        let t = seeded()
        var s = try appServices(t)
        let full = s.appsReport
        let final = try full()
        let editor = try #require(final.apps.first { $0.bundle.name == "Editor" })
        let gate = DispatchSemaphore(value: 0)
        s.appsReading = { progress in
            progress(.listed(Array(final.apps.map(\.bundle).reversed())))
            progress(.sized(path: editor.bundle.path, trueSize: editor.trueSize))
            gate.wait()
            return try full()
        }
        let m = AppsModel(services: s)
        let reading = Task { await m.scan() }
        try await wait(m) { m.filling && m.sizesIn[editor.bundle.path] != nil }
        #expect(m.filling && m.phase == .scanning)
        #expect(m.apps.map(\.bundle.name) == ["Atlas", "Editor", "Zephyr Notes"])
        let shownEditor = try #require(m.apps.first { $0.bundle.name == "Editor" })
        let shownAtlas = try #require(m.apps.first { $0.bundle.name == "Atlas" })
        #expect(m.knownSize(shownEditor) == editor.trueSize)
        #expect(m.knownSize(shownAtlas) == nil)
        #expect(!m.showsRead)
        await m.openPage(shownAtlas)
        #expect(m.open == nil)
        gate.signal()
        await reading.value
        #expect(!m.filling && m.phase == .ready && m.showsRead)
        #expect(m.apps.map(\.bundle.path) == final.apps.map(\.bundle.path))
        #expect(m.apps.map(\.trueSize) == final.apps.map(\.trueSize))
        for a in m.apps { #expect(m.knownSize(a) == a.trueSize) }
        #expect(m.total == final.apps.reduce(0) { $0 + $1.trueSize })
    }

    /// A read again with a read shown does not fill: the grid keeps what it shows until the new read is whole.
    @Test func aReadAgainKeepsTheGridUntilItIsWhole() async throws {
        let t = seeded()
        var s = try appServices(t)
        let full = s.appsReport
        s.appsReading = { progress in progress(.listed([])); return try full() }
        let m = AppsModel(services: s)
        await m.scan()
        let before = m.apps
        let again = Task { await m.scan() }
        #expect(m.apps == before)
        #expect(!m.filling)
        await again.value
        #expect(!m.filling && m.phase == .ready)
    }

    /// At launch the last read shows at once with its age, what the keep list now holds shown kept. A removal pressed
    /// on it reads the apps again first, and the exact list has the sizes of that fresh read.
    @Test func aSavedReadShowsAtOnceAndIsReadAgainBeforeARemoval() async throws {
        final class Box: @unchecked Sendable { var saved: SavedAppsRead? }
        let t = seeded()
        var s = try appServices(t)
        let earlier = try s.appsReport()
        let box = Box()
        box.saved = SavedAppsRead(scannedAt: 1_780_000_000, report: earlier)
        s.savedApps = { box.saved }
        s.saveApps = { box.saved = $0 }
        let atlasCache = t.home + "/Library/Caches/com.example.atlas"
        s.personalLists = .memory(try PersonalLists(keep: [atlasCache]))
        // Since that read, Editor's cache grew.
        t.write("Library/Caches/com.example.editor/more.bin", bytes: 400_000)
        let m = AppsModel(services: s)
        m.showSaved()
        #expect(m.savedAt == Date(timeIntervalSince1970: 1_780_000_000))
        #expect(m.phase == .ready && m.showsRead)
        #expect(m.apps.map(\.bundle.path) == earlier.apps.map(\.bundle.path))
        let kept = m.apps.flatMap(\.parts).first { $0.path == atlasCache }
        #expect(kept?.removable == false && kept?.note == "On your keep list.")
        let editor = try #require(m.apps.first { $0.bundle.name == "Editor" })
        await m.openPage(editor)
        m.askToRemoveApp()
        #expect(m.step == .none)
        try await wait(m) { if case .confirming = m.step { return true }; return false }
        guard case .confirming(let plan) = m.step else { Issue.record("no exact list after the read again"); return }
        #expect(m.savedAt == nil)
        let cache = try #require(plan.items.first { $0.path.hasSuffix("/com.example.editor") })
        let oldCache = try #require(earlier.apps.flatMap(\.parts).first { $0.path == cache.path })
        #expect(cache.allocated >= oldCache.allocated + 400_000)
        m.cancel()
        // The fresh read is saved for the next launch, with its own time.
        try await wait(m) { box.saved?.scannedAt != 1_780_000_000 }
        #expect(box.saved?.scannedAt != 1_780_000_000)
    }

    /// Two reads asked at once read once.
    @Test func aSecondReadWaitsForTheOneRunning() async throws {
        final class Count: @unchecked Sendable { let lock = NSLock(); var n = 0 }
        let t = seeded()
        var s = try appServices(t)
        let full = s.appsReport
        let count = Count()
        s.appsReport = { count.lock.lock(); count.n += 1; count.lock.unlock(); return try full() }
        let m = AppsModel(services: s)
        async let a: Void = m.scan()
        async let b: Void = m.scan()
        _ = await (a, b)
        #expect(count.n == 1)
    }
}
