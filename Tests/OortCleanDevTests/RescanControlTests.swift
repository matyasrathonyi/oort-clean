// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The person can scan again whenever they wish (the owner, 2026-12-08): on the Overview, Junk and Apps every result,
// an empty one and a failed one has one quiet rescan in the button row, Details or Review open or not. While a scan
// runs it waits in its place, disabled, so the row never moves. In hosted windows that are never shown, on dummy Macs.

import AppKit
import OortCleanCore
@testable import OortCleanDev
@testable import OortCleanUI
import SwiftUI
import Testing

@MainActor @Suite(.serialized) struct RescanControlTests {
    /// The page's rescan: "Look again" on Apps, the word its app page and a running app's line use; "Scan again" else.
    static func title(_ tab: OortCleanUI.Tab) -> String { tab == .apps ? "Look again" : "Scan again" }

    static func tab(of state: String) -> OortCleanUI.Tab {
        state.hasPrefix("junk") ? .junk : state.hasPrefix("apps") ? .apps : .overview
    }

    func drawn(_ m: AppModel, _ size: CGSize = Size.window) async -> (StageProbe, NSWindow) {
        let probe = StageProbe()
        let w = Hosted.window(m, size, probe: probe)
        await Hosted.settle(w)
        return (probe, w)
    }

    func rescans(_ probe: StageProbe, _ tab: OortCleanUI.Tab) -> [QuietButtonSample] {
        probe.quietButtons.filter { $0.title == Self.title(tab) }
    }

    nonisolated static let results = ["overview", "overview details", "overview nothing left", "overview old result",
                          "junk pile", "junk review list", "junk nothing left", "junk old result",
                          "apps", "apps details"]
    // "apps old result" is left out: the dummy Mac keeps no saved read of the apps, so that state is Apps before a scan.

    @Test(arguments: results)
    func aResultHasOneRescanAndItCanBePressed(_ name: String) async throws {
        let m = try await #require(StageStates.all.first { $0.name == name }).model()
        let tab = Self.tab(of: name)
        m.tab = tab
        let (probe, w) = await drawn(m)
        let found = rescans(probe, tab)
        #expect(found.count == 1, "\(name): \(found.count) of \"\(Self.title(tab))\", buttons: \(probe.quietButtons.map(\.title))")
        #expect(found.first?.enabled == true, "\(name): the rescan cannot be pressed")
        // In the button row, at the foot of the stage: not inside Details, Review or the detail line.
        if let b = found.first, let row = probe.frames[.buttons] {
            #expect(row.insetBy(dx: -1, dy: -1).contains(b.frame), "\(name): the rescan at \(b.frame), the row at \(row)")
        }
        withExtendedLifetime(w) {}
    }

    @Test(arguments: ["overview before a scan", "junk before a scan", "apps before a scan"])
    func beforeAScanTheFilledScanIsTheOnlyOne(_ name: String) async throws {
        let m = try await #require(StageStates.all.first { $0.name == name }).model()
        let tab = Self.tab(of: name)
        m.tab = tab
        let (probe, w) = await drawn(m)
        #expect(rescans(probe, tab).isEmpty, "\(name): nothing to scan again before a scan")
        withExtendedLifetime(w) {}
    }

    /// A dummy Mac read at once, then slowed, so a rescan is caught while it runs.
    func readThenSlowed(_ tab: OortCleanUI.Tab) async throws -> (AppModel, DummyClock) {
        let clock = DummyClock(.instant)
        let s = DummyDisk(DummyScenario.make(.typical256), clock: clock).services()
        let (o, f) = try s.overviewWithFolders?() ?? (try s.overview(), nil)
        let m = AppModel(overview: OverviewModel(services: s, overview: o, folders: f), junk: JunkModel(services: s))
        await m.refreshMap()
        m.tab = tab
        await m.junk.scan()
        await m.apps.scan()
        await m.refreshMap()
        clock.timing = .slow
        return (m, clock)
    }

    @Test(arguments: [OortCleanUI.Tab.overview, .junk, .apps])
    func whileAScanRunsTheRescanWaitsInItsPlace(_ tab: OortCleanUI.Tab) async throws {
        let (m, clock) = try await readThenSlowed(tab)
        let (probe, w) = await drawn(m)
        let before = try #require(rescans(probe, tab).first, "\(tab): no rescan on the result")
        #expect(before.enabled)
        let run = Task {
            switch tab {
            case .overview: await m.scanAgain()
            case .junk: await m.junk.scan()
            case .apps: await m.apps.scan()
            }
        }
        await Task.yield()
        await Hosted.settle(w)
        switch tab {
        case .overview: #expect(m.isScanning)
        case .junk: #expect(m.junk.phase == .scanning)
        case .apps: #expect(m.apps.phase == .scanning)
        }
        let during = rescans(probe, tab)
        #expect(during.count == 1, "\(tab): the rescan left the row while the scan runs")
        #expect(during.first?.enabled == false, "\(tab): the rescan can be pressed while the scan runs")
        // In the same place: the row does not jump.
        if let d = during.first { #expect(abs(d.frame.minX - before.frame.minX) < 0.5, "\(tab): moved from \(before.frame) to \(d.frame)") }
        // The read ends at once, and the rescan can be pressed again.
        clock.timing = .instant
        await run.value
        m.overview.stop()
        await Hosted.settle(w)
        #expect(rescans(probe, tab).first?.enabled == true, "\(tab): the rescan stays disabled after the scan")
        withExtendedLifetime(w) {}
    }

    /// At the least window with Details or Review open, neither the rescan nor the button that opens or hides Details
    /// or Review is cut (DESIGN section 7 records one that was, before 2026-12-07). The Overview's "What is in System
    /// Data" is left out: at 800 pt with Details open it was cut before this control moved, and still is.
    static let whole: Set<String> = ["Scan again", "Look again", "Details", "Hide details", "Review", "Hide"]

    @Test(arguments: ["overview details", "junk review list", "apps details", "overview", "junk pile", "apps"])
    func noLabelIsCutAtTheLeastWidth(_ name: String) async throws {
        let m = try await #require(StageStates.all.first { $0.name == name }).model()
        m.tab = Self.tab(of: name)
        let (probe, w) = await drawn(m, Size.windowMin)
        let row = try #require(probe.frames[.buttons])
        let inRow = probe.quietButtons.filter { Self.whole.contains($0.title) && row.insetBy(dx: -1, dy: -1).contains($0.frame) }
        #expect(inRow.count == 2, "\(name): \(inRow.map(\.title))")
        for b in inRow {
            let whole = NSHostingView(rootView: QuietButton(title: b.title) {}.fixedSize()).fittingSize.width
            #expect(b.frame.width >= whole - 0.5, "\(name): \"\(b.title)\" is \(b.frame.width) wide of \(whole)")
        }
        withExtendedLifetime(w) {}
    }

    @Test func commandRAndTheButtonAgree() async throws {
        for name in Self.results {
            let m = try await #require(StageStates.all.first { $0.name == name }).model()
            m.tab = Self.tab(of: name)
            #expect(m.canRescan, "\(name): Command-R is off where the button can be pressed")
        }
    }
}
