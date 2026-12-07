// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The Overview's line offering oort in dummy mode (SPEC section 7): a Mac filled by the person's own files with
// little junk shows it; a nearly full Mac with a lot of junk, a Mac filled by developer leftovers, and every first
// launch, do not.

import Foundation
import OortCleanCore
@testable import OortCleanDev
@testable import OortCleanUI
import Testing

@MainActor @Suite struct OortOfferDummyTests {
    /// The app's models on a made-up Mac, with the Overview the dummy disk reports and Junk's read done.
    func started(_ k: DummyScenario.Kind) async -> AppModel {
        let d = DummyDisk(DummyScenario.make(k), clock: DummyClock(.instant))
        let s = d.services()
        let (o, f) = d.overview()
        let m = AppModel(overview: OverviewModel(services: s, overview: o, folders: f), junk: JunkModel(services: s))
        await m.junk.scan()
        await m.refreshMap()
        return m
    }

    @Test func aMacFullOfOwnFilesShowsTheLine() async throws {
        let m = await started(.ownFiles)
        let own = try #require(m.ownFilesOffer)
        let bands = DiskBand.from(m.map.tree)
        #expect(bands.first { $0.kind == .yourFiles }?.bytes == own)
        #expect(bands.allSatisfy { $0.kind == .yourFiles || $0.bytes < own })
        // Little can go: the cleaner cannot help much here.
        let used = try #require(m.overview.overview?.used)
        #expect(Double(m.junk.total) < Double(used) * OortOffer.littleJunkShare)
        // Pressing it opens the offer's pane on the Overview with the same size, and counts one press.
        let before = m.files.services.offerCounter.count(.pressed)
        m.files.showOffer(own)
        #expect(m.tab == .overview)
        #expect(m.files.offer == own)
        #expect(m.files.services.offerCounter.count(.pressed) == before + 1)
        // Never during a clean.
        m.files.closeOffer()
        m.junk.askToClean()
        #expect(m.ownFilesOffer == nil)
    }

    /// A big Mac of own files with little junk shows it too.
    @Test func aBigMacWithLittleJunkShowsTheLine() async {
        let m = await started(.big2TB)
        #expect(m.ownFilesOffer != nil)
    }

    /// The cleaner helps first (the owner, 2026-12-05): a nearly full Mac with a lot of junk shows no line, even when
    /// its own files are the largest part.
    @Test func aNearlyFullMacWithMuchJunkShowsNoLine() async throws {
        let m = await started(.typical256)
        let used = try #require(m.overview.overview?.used)
        #expect(Double(m.junk.total) >= Double(used) * OortOffer.littleJunkShare)
        #expect(m.ownFilesOffer == nil)
    }

    @Test func aMacFilledByDeveloperLeftoversShowsNoLine() async {
        let m = await started(.developer)
        #expect(m.map.tree != nil)
        let bands = DiskBand.from(m.map.tree)
        let own = bands.first { $0.kind == .yourFiles }?.bytes ?? 0
        #expect(bands.contains { $0.kind != .yourFiles && $0.bytes >= own })
        #expect(m.ownFilesOffer == nil)
    }

    /// A first launch streams its first scan in: no line in that session, whatever fills the disk.
    @Test func aFirstLaunchShowsNoLine() async throws {
        let d = DummyDisk(DummyScenario.make(.firstLaunch), clock: DummyClock(.instant))
        let m = AppModel(services: d.services())
        let session = Task { await m.overview.start() }
        defer { m.overview.stop(); session.cancel() }
        for _ in 0..<500 where m.overview.overview == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(m.overview.overview != nil)
        await m.junk.scan()
        await m.refreshMap()
        #expect(m.overview.firstEverScan)
        // The lists' "Keep in oort" waits too.
        #expect(m.files.firstLaunch && !m.files.offerShows)
        #expect(m.map.tree != nil)
        #expect(m.ownFilesOffer == nil)
        // The same Mac with a saved Map, as at the next launch, shows it.
        let (o, f) = d.overview()
        let next = AppModel(overview: OverviewModel(services: d.services(), overview: o, folders: f), junk: JunkModel(services: d.services()))
        await next.refreshMap()
        #expect(!next.overview.firstEverScan)
    }
}
