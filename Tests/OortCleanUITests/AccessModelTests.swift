// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The first-launch choice (SPEC section 8): the real state at each launch, the order and count of macOS's questions,
// and a refusal that is never asked again. Everything runs against fakes; nothing opens a real guarded folder.

import AppKit
import Foundation
import OortCleanCore
@testable import OortCleanUI
import SwiftUI
import Testing

/// Answers like macOS would, and records every folder the app opened.
final class FakeMacOS: @unchecked Sendable {
    private let lock = NSLock()
    var full = false
    var refuse: Set<String> = []
    private(set) var asked: [String] = []
    var settingsOpened: [URL] = []
    func open(_ p: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        asked.append((p as NSString).lastPathComponent)
        return !refuse.contains((p as NSString).lastPathComponent)
    }
    func reset() { lock.lock(); asked = []; lock.unlock() }
}

@MainActor @Suite struct AccessModelTests {
    func services(_ mac: FakeMacOS, store: AccessStore) -> Services {
        var s = Services(home: "/Users/sample", rules: try! RuleLoader.loadBundled(),
                         overview: { throw CocoaError(.featureUnsupported) },
                         junkReport: { throw CocoaError(.featureUnsupported) },
                         privateSizes: { _ in [:] }, engine: { _ in nil },
                         openSettings: { url in mac.settingsOpened.append(url) })
        s.fullDiskAccess = { mac.full }
        s.canOpenFolder = { mac.open($0) }
        s.access = store
        return s
    }

    /// Sentences made from a list of folders agree in number and have one "and".
    @Test func listsOfFoldersReadAsOneSentence() {
        #expect(AccessModel.refusedLine(["Documents"]) == "Documents was refused. macOS asks once, so allow it in System Settings.")
        #expect(AccessModel.refusedLine(["Desktop", "Documents", "Downloads"])
            == "Desktop, Documents and Downloads were refused. macOS asks once, so allow them in System Settings.")
        let mac = FakeMacOS()
        let all = AccessModel(services: services(mac, store: .memory(AccessRecord(choice: .folders, answers: [
            "Desktop": .refused, "Documents": .refused, "Downloads": .refused]))))
        #expect(all.mapLine == "Desktop, Documents, Downloads and the hatched part need Full Disk Access.")
        let two = AccessModel(services: services(mac, store: .memory(AccessRecord(choice: .folders, answers: [
            "Desktop": .refused, "Documents": .refused, "Downloads": .allowed]))))
        #expect(two.mapLine == "Desktop, Documents and the hatched part need Full Disk Access.")
    }

    @Test func theFirstLaunchShowsTheChoice() {
        let m = AccessModel(services: services(FakeMacOS(), store: .memory()))
        #expect(m.screen == .choice)
        #expect(m.foldersLine == "macOS will ask three times: Desktop, Documents and Downloads.")
    }

    @Test func fullAccessIsReadFromMacOSNotFromTheSavedChoice() async {
        // Saved as full, but taken back in System Settings: no choice screen, and the Map says what is not seen.
        let mac = FakeMacOS()
        let m = AccessModel(services: services(mac, store: .memory(AccessRecord(choice: .full))))
        #expect(m.screen == .none && !m.fullAccess)
        #expect(m.mapLine == "The hatched part needs Full Disk Access.")
        // Never chosen, but macOS gives it: no screen, and the choice is recorded as full.
        mac.full = true
        let store = AccessStore.memory()
        let n = AccessModel(services: services(mac, store: store))
        #expect(n.screen == .none && n.fullAccess && n.mapLine == nil)
        #expect(store.load().choice == .full)
    }

    @Test func aFolderAllowedBeforeIsLookedAtAgainAndARevokedOneIsSeen() async {
        let mac = FakeMacOS()
        mac.refuse = ["Documents"]
        let store = AccessStore.memory(AccessRecord(choice: .folders, answers: ["Desktop": .allowed, "Documents": .allowed, "Downloads": .refused]))
        let m = AccessModel(services: services(mac, store: store))
        await m.refresh()
        // Only the folders allowed before are opened; the refused one is not.
        #expect(mac.asked == ["Desktop", "Documents"])
        #expect(m.record.answers["Documents"] == .refused)
        #expect(store.load().refused == ["Documents", "Downloads"])
    }

    @Test func folderByFolderAsksThreeTimesInOrder() async {
        let mac = FakeMacOS()
        let m = AccessModel(services: services(mac, store: .memory()))
        m.chooseFolders()
        #expect(m.screen == .none)
        #expect(await m.askRemaining())
        #expect(mac.asked == ["Desktop", "Documents", "Downloads"])
        #expect(m.record.allowed == AccessModel.folders)
        #expect(m.mapLine == "The hatched part needs Full Disk Access.")
    }

    @Test func aRefusalIsNeverAskedAgain() async {
        let mac = FakeMacOS()
        mac.refuse = ["Documents"]
        let store = AccessStore.memory()
        let m = AccessModel(services: services(mac, store: store))
        m.chooseFolders()
        _ = await m.askRemaining()
        #expect(mac.asked == ["Desktop", "Documents", "Downloads"])
        #expect(m.refused == ["Documents"])
        mac.reset()
        #expect(!(await m.askRemaining()))
        #expect(mac.asked.isEmpty)
        // The next launch: the allowed ones are looked at again without a question, the refused one never.
        let next = AccessModel(services: services(mac, store: store))
        await next.refresh()
        _ = await next.askRemaining()
        #expect(!mac.asked.contains("Documents"))
        #expect(next.screen == .none)
        // Choosing folder by folder again opens System Settings for the refused folder; it does not ask.
        next.reopen()
        next.allowLater("Documents")
        #expect(mac.settingsOpened == [Services.filesAndFoldersURL])
        #expect(!mac.asked.contains("Documents"))
    }

    @Test func aQuitBeforeTheLastQuestionAsksOnlyTheRestNextTime() async {
        let mac = FakeMacOS()
        let store = AccessStore.memory(AccessRecord(choice: .folders, answers: ["Desktop": .allowed]))
        let m = AccessModel(services: services(mac, store: store))
        #expect(m.foldersLine == "macOS will ask twice: Documents and Downloads.")
        _ = await m.askRemaining()
        #expect(mac.asked == ["Documents", "Downloads"])
    }

    @Test func noQuestionWithFullAccessOrWithoutTheFolderChoice() async {
        let mac = FakeMacOS()
        let m = AccessModel(services: services(mac, store: .memory()))
        #expect(!(await m.askRemaining()))
        mac.full = true
        let f = AccessModel(services: services(mac, store: .memory(AccessRecord(choice: .folders))))
        #expect(!(await f.askRemaining()))
        #expect(mac.asked.isEmpty)
    }

    @Test func theWaitingScreenMovesOnWhenAccessAppears() async {
        let mac = FakeMacOS()
        let m = AccessModel(services: services(mac, store: .memory()))
        m.pollSeconds = 0.01
        m.chooseFull()
        #expect(m.screen == .waiting)
        #expect(mac.settingsOpened == [Services.fullDiskAccessURL])
        mac.full = true
        await m.waitUntilChosen()
        #expect(m.screen == .none && m.fullAccess)
        #expect(m.record.choice == .full)
    }

    @Test func theRelaunchIsOfferedWhenAccessDoesNotAppear() async throws {
        let m = AccessModel(services: services(FakeMacOS(), store: .memory()))
        m.pollSeconds = 0.01
        m.hintSeconds = 0.03
        m.chooseFull()
        // Other tests share the main actor, so this waits up to 5 s for the hint rather than a fixed time.
        for _ in 0..<500 where !m.relaunchHint { try await Task.sleep(for: .milliseconds(10)) }
        #expect(m.relaunchHint && m.screen == .waiting)
        m.back()
        #expect(m.screen == .choice && !m.relaunchHint)
    }

    @Test func theScanStartsOnlyAfterTheChoice() async throws {
        let mac = FakeMacOS()
        let m = AccessModel(services: services(mac, store: .memory()))
        let started = Flag()
        let t = Task { await m.waitUntilChosen(); started.set() }
        try await Task.sleep(for: .milliseconds(50))
        #expect(!started.value)
        m.chooseFolders()
        await t.value
        #expect(started.value)
    }
}

/// The choice in a window as the app builds it: the window keeps its size. A box that stretched once made the hosting
/// view ask for a window more than 2,000 points tall, and the choice was drawn off screen (seen in a test guest).
@MainActor @Suite struct AccessViewInAWindow {
    @Test func theWindowKeepsItsSize() {
        let s = AccessModelTests().services(FakeMacOS(), store: .memory())
        for screen in [false, true] {
            let m = AppModel(services: s)
            if screen { m.access.chooseFull() }
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: Size.window),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: true)
            w.contentView = NSHostingView(rootView: AppRoot(model: m))
            w.contentView?.layoutSubtreeIfNeeded()
            #expect(w.contentView?.bounds.height == Size.window.height, "waiting: \(screen)")
            m.access.back()
        }
    }
}

final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var v = false
    func set() { lock.lock(); v = true; lock.unlock() }
    var value: Bool { lock.lock(); defer { lock.unlock() }; return v }
}
