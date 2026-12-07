// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// Tune up as a state of the Overview: nothing runs until a press, one task at a time, Cancel puts the row back at
// rest, a failure is a state of the row, a task goes on when the page is left. And the paths that must have no way
// in: the command-line tool, the MCP server, the app's link, the menu bar part and the app's own menu.

import Foundation
import OortCleanCore
@testable import OortCleanUI
import Testing

/// Answers as told, counts calls, and can hold a run until released. Starts nothing.
final class FakeTuneUp: TuneUpRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var _runs: [TuneUpTask] = []
    var runs: [TuneUpTask] { lock.lock(); defer { lock.unlock() }; return _runs }
    var outcome: TuneUpOutcome = .done(nil)
    var gate: DispatchSemaphore?

    func run(_ t: TuneUpTask) -> TuneUpOutcome {
        lock.lock(); _runs.append(t); lock.unlock()
        gate?.wait()
        return outcome
    }
}

@MainActor @Suite struct TuneUpModelTests {
    func make(_ fake: FakeTuneUp? = FakeTuneUp(), opened: OpenedURLs = OpenedURLs()) throws -> (TempHome, AppModel) {
        let t = TempHome()
        var s = try services(t)
        s.tuneUp = fake
        s.openURL = { u in opened.add(u) }
        return (t, AppModel(services: s))
    }

    final class OpenedURLs: @unchecked Sendable {
        private let lock = NSLock()
        private var _urls: [URL] = []
        var urls: [URL] { lock.lock(); defer { lock.unlock() }; return _urls }
        func add(_ u: URL) { lock.lock(); _urls.append(u); lock.unlock() }
    }

    @Test func openingRunsNothingAndShowsEveryTaskAtRest() throws {
        let fake = FakeTuneUp()
        let (_, app) = try make(fake)
        #expect(app.tuneUp.list == nil, "nothing is loaded before Tune up opens")
        app.tuneUp.open()
        #expect(app.tuneUp.isOpen)
        #expect(app.tuneUp.list?.tasks.count == TuneUpTask.allCases.count)
        #expect(TuneUpTask.allCases.allSatisfy { app.tuneUp.state($0) == .rest })
        #expect(fake.runs.isEmpty)
    }

    @Test func aPressRunsTheTaskOnceAndTheRowSaysItIsDone() async throws {
        let fake = FakeTuneUp()
        let (_, app) = try make(fake)
        app.tuneUp.open()
        await app.tuneUp.press(.restartDock)
        #expect(fake.runs == [.restartDock])
        #expect(app.tuneUp.state(.restartDock) == .done("The Dock started again."))
        #expect(app.tuneUp.running == nil)
    }

    @Test func cancelInThePasswordDialogPutsTheRowBackAtRest() async throws {
        let fake = FakeTuneUp()
        fake.outcome = .cancelled
        let (_, app) = try make(fake)
        app.tuneUp.open()
        await app.tuneUp.press(.flushDNS)
        #expect(app.tuneUp.state(.flushDNS) == .rest)
    }

    @Test func aFailureIsAStateOfTheRow() async throws {
        let fake = FakeTuneUp()
        fake.outcome = .failed("Unable to purge disk buffers: Operation not permitted")
        let (_, app) = try make(fake)
        app.tuneUp.open()
        await app.tuneUp.press(.emptyDiskCache)
        #expect(app.tuneUp.state(.emptyDiskCache) == .failed("Unable to purge disk buffers: Operation not permitted"))
    }

    /// No task runs twice at once; while one runs, no other starts; leaving the page does not stop it.
    @Test func oneAtATimeAndItGoesOnWhenThePageIsLeft() async throws {
        let fake = FakeTuneUp()
        let gate = DispatchSemaphore(value: 0)
        fake.gate = gate
        let (_, app) = try make(fake)
        app.tuneUp.open()
        let first = Task { await app.tuneUp.press(.verifyDisk) }
        while app.tuneUp.running == nil { await Task.yield() }
        #expect(app.tuneUp.state(.verifyDisk) == .running)
        #expect(!app.tuneUp.canPress(.restartDock) && !app.tuneUp.canPress(.verifyDisk))
        #expect(app.tuneUp.canPress(.openLoginItems), "a guide opens a place; it runs nothing")
        await app.tuneUp.press(.verifyDisk)
        await app.tuneUp.press(.restartDock)
        // Escape leaves the page; the task goes on.
        #expect(app.backTarget == "Tune up")
        app.back()
        #expect(!app.tuneUp.isOpen)
        gate.signal()
        await first.value
        #expect(fake.runs == [.verifyDisk])
        #expect(app.tuneUp.state(.verifyDisk) == .done("No problems found."))
        app.tuneUp.open()
        #expect(app.tuneUp.state(.verifyDisk) == .done("No problems found."))
    }

    @Test func aGuideOpensMacOSsPlaceAndRunsNothing() async throws {
        let fake = FakeTuneUp()
        let opened = OpenedURLs()
        let (_, app) = try make(fake, opened: opened)
        app.tuneUp.open()
        await app.tuneUp.press(.openLoginItems)
        await app.tuneUp.press(.openDiskUtility)
        #expect(fake.runs.isEmpty)
        #expect(opened.urls == [TuneUpTask.openLoginItems.guide!, TuneUpTask.openDiskUtility.guide!])
    }

    @Test func withoutARunnerAPressSaysSoAndRunsNothing() async throws {
        let (_, app) = try make(nil)
        app.tuneUp.open()
        await app.tuneUp.press(.restartFinder)
        guard case .failed = app.tuneUp.state(.restartFinder) else { Issue.record("no failure shown"); return }
    }

    @Test func aBrokenListOffersNothing() async throws {
        let t = TempHome()
        var s = try services(t)
        let fake = FakeTuneUp()
        s.tuneUp = fake
        s.maintenance = { try MaintenanceLoader.load(data: Data(#"{"schemaVersion":1,"listVersion":"x","tasks":[{"id":"flush-dns","command":"/bin/sh"}]}"#.utf8)) }
        let app = AppModel(services: s)
        app.tuneUp.open()
        #expect(app.tuneUp.list == nil && app.tuneUp.loadError != nil)
        await app.tuneUp.press(.flushDNS)
        #expect(fake.runs.isEmpty)
    }

    /// The tests' own services never get the live runner, nor does any home that is not this user's.
    @Test func theLiveServicesRunNothingFromATestOrAnotherHome() throws {
        let t = TempHome()
        let support = t.root + "/support"
        try FileManager.default.createDirectory(atPath: support, withIntermediateDirectories: true)
        #expect(try Services.live(home: t.home, support: support, preferences: .memory, openSettings: { _ in }).tuneUp == nil)
        // Even this user's real home: a test process never gets the live runner.
        #expect(try Services.live(home: RealHomeGuard.realHome, support: support, preferences: .memory, openSettings: { _ in }).tuneUp == nil)
    }

    @Test func goingToTheOverviewsTopLayerClosesTuneUp() throws {
        let (_, app) = try make()
        app.overview.detail = true
        app.tuneUp.open()
        #expect(!app.canRescan)
        app.select(.overview)
        #expect(!app.tuneUp.isOpen)
    }
}

/// A task can start only from a person's press in the window (the lead's rule, 2026-12-05). Each other path is
/// checked to have no way in: its sources name nothing of Tune up, and its inputs reach no Tune up state.
@Suite struct TuneUpHasNoOtherWayIn {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static let words = ["TuneUp", "tuneUp", "Elevation", "ElevatedTask", "MaintenanceLoader", "maintenance", "TuneUpRunner",
                        "osascript", "administrator privileges", "dscacheutil", "mDNSResponder", "sbin/purge", "mdutil", "qlmanage",
                        "atsutil", "verifyVolume"]

    static func swiftFiles(_ rel: String) throws -> [(String, String)] {
        let dir = repo.appendingPathComponent(rel)
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".swift") }
        return try names.map { (rel + "/" + $0, try String(contentsOf: dir.appendingPathComponent($0), encoding: .utf8)) }
    }

    /// The command-line tool, the MCP server and the menu bar part (its readings and its app) name nothing of it.
    @Test func theCommandLineTheServerAndTheMenuBarPartNameNothingOfIt() throws {
        for rel in ["Sources/oortclean", "Sources/OortCleanMCP", "Sources/OortCleanMenu", "Sources/OortCleanMenuApp", "Sources/OortCleanMenuPanel"] {
            let files = try Self.swiftFiles(rel)
            #expect(!files.isEmpty, "\(rel) was not found")
            for (path, text) in files {
                for w in Self.words { #expect(!text.contains(w), "\(path) names \(w)") }
            }
        }
    }

    /// Only the window's row presses a task; only the live services make the live runner; only the runner reaches
    /// Elevation; nothing in the app's menu, link handling or commands starts one.
    @Test func onlyTheRowsButtonPressesATask() throws {
        var pressers: [String] = [], runners: [String] = [], elevators: [String] = []
        for rel in ["Sources/OortCleanUI/Views", "Sources/OortCleanUI/Model", "Sources/OortCleanUI/Design", "Sources/OortCleanUI/Map",
                    "Sources/OortCleanCore/TuneUp", "Sources/OortCleanDev", "App"] {
            for (path, text) in try Self.swiftFiles(rel) {
                if text.contains(".press(entry.id)") || text.contains("tuneUp.press(") { pressers.append(path) }
                if text.contains("TuneUpRunner(") { runners.append(path) }
                if text.contains("Elevation.run(") { elevators.append(path) }
            }
        }
        #expect(pressers == ["Sources/OortCleanUI/Views/TuneUpView.swift"])
        #expect(runners == ["Sources/OortCleanUI/Model/Services.swift"])
        #expect(elevators == ["Sources/OortCleanCore/TuneUp/TuneUp.swift"])
        for f in ["Sources/OortCleanUI/Model/AppCommands.swift", "Sources/OortCleanUI/Model/AppLink.swift", "App/main.swift"] {
            let text = try String(contentsOf: Self.repo.appendingPathComponent(f), encoding: .utf8)
            for w in ["tuneUp.press", "tuneUp.open", "TuneUpTask", "TuneUpRunner", "Elevation"] { #expect(!text.contains(w), "\(f) names \(w)") }
        }
    }

    /// No link reaches Tune up: a link only chooses a tab or Settings, and no tab is Tune up.
    @Test func noLinkReachesIt() {
        #expect(!Tab.allCases.contains { $0.rawValue.lowercased().contains("tune") })
        var links = ["oortclean://tune-up", "oortclean://tuneup", "oortclean://tune", "oortclean://maintenance",
                     "oortclean://overview/tune-up", "oortclean://overview?tuneup=1", "oortclean://overview#tune-up",
                     "oortclean://overview?task=flush-dns", "oortclean://settings/tune-up"]
        links += TuneUpTask.allCases.flatMap { ["oortclean://" + $0.rawValue, "oortclean://overview/" + $0.rawValue] }
        for l in links {
            let p = AppLink.place(URL(string: l)!, scheme: "oortclean")
            #expect(p == nil || p == .tab(.overview) && !l.contains("tune") && !l.contains("task"), "\(l) gave \(String(describing: p))")
            #expect(p == nil, "\(l) is not a plain tab link")
        }
    }
}
