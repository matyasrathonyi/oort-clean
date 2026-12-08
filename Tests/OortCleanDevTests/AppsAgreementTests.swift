// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The Apps pages say one thing one way: the figures equal the rows they add up, the review names the parts as the
// app's page does, the bar of parts follows the list, the result's disk names only what it knows, and the render
// tool's states reach the state they are named for.

import CoreGraphics
import Foundation
import OortCleanCore
@testable import OortCleanDev
@testable import OortCleanUI
import Testing

@MainActor @Suite struct AppsAgreementTests {
    // MARK: figures and their rows

    /// A size said as its row says it stands for the same figure: `bytes(shown(b)) == bytes(b)`.
    @Test func aShownSizeReadsAsTheSize() {
        var b: Int64 = 0
        var values: [Int64] = [0, 1, 999, 1000, 1499, 1500, 33_792, 29_696, 999_499, 999_500, 999_999, 1_000_000, 1_049_999,
                               40_900_000, 999_949_999, 999_950_000, 6_299_000_000, 6_304_999_999, 91_710_000_000]
        while b < 2_000_000_000_000 { values.append(b); b = b * 3 + 7_919 }
        for v in values { #expect(Format.bytes(Format.shown(v)) == Format.bytes(v), "\(v)") }
    }

    /// Two rows of 34 KB and 30 KB make 64 KB, though their bytes make 63.5 KB (the owner's eight tiny leftovers).
    @Test func aTotalIsItsRowsAsShown() {
        #expect(Format.bytes(33_792) == Format.bytes(34_000))
        #expect(Format.bytes(29_696) == Format.bytes(30_000))
        #expect(Format.bytes(Format.total([33_792, 29_696])) == Format.bytes(64_000))
        #expect(Format.bytes(Format.total([33_792, 0])) == Format.bytes(34_000))
        #expect(Format.total([]) == 0)
        // Rows in mixed units: the bytes' total, the figure the app's tile and the result say (40.9 MB, not 41 MB).
        let app: [Int64] = [31_500_000, 950_000, 3_800_000, 4_650_000, 4_000, 12_000]
        #expect(Format.total(app) == app.reduce(0, +))
    }

    static func part(_ id: String, _ place: String, _ title: String, _ bytes: Int64, home: String, n: Int) -> AppPart {
        AppPart(placeId: place, title: title, path: home + "/Library/Containers/\(id)-\(n)", evidence: .containerMetadata, evidenceId: id,
                because: "Its own record names the app.", identity: ItemIdentity(device: 1, inode: UInt64(500 + n), type: .directory, size: 0, mtimeNanos: 0),
                allocated: bytes, privateBytes: nil, removable: true, tickedByDefault: false, note: nil, sharedWith: [])
    }

    /// A dummy Mac whose leftovers are two tiny removed apps, as on the owner's Mac.
    static func tinyLeftovers() async throws -> AppModel {
        let m = AppModel(services: DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant)).services())
        m.tab = .apps
        m.apps.readsWhenShown = true
        await m.apps.appear()
        var r = try #require(m.apps.report)
        let home = m.apps.home
        r.leftovers = [Leftover(bundleId: "dev.spike.masprobe.client", parts: [part("dev.spike.masprobe.client", "app-container", "Container", 33_792, home: home, n: 1)],
                                why: "No app with this identifier is on this Mac, and macOS made a container for it."),
                       Leftover(bundleId: "dev.spike.masinapp", parts: [part("dev.spike.masinapp", "app-container", "Container", 29_696, home: home, n: 2)],
                                why: "No app with this identifier is on this Mac, and macOS made a container for it.")]
        m.apps.apply(r)
        return m
    }

    /// The leftovers' button, the review's figure and the review's button equal the ticked rows as shown, added.
    @Test func theLeftoversButtonEqualsItsRows() async throws {
        let m = try await Self.tinyLeftovers()
        for l in m.apps.leftovers { m.apps.toggleLeftoverApp(l) }
        let rows = m.apps.leftovers.flatMap(\.parts).filter { m.apps.leftoverTicked.contains($0.id) }.map { Format.bytes(m.apps.upTo($0)) }
        #expect(rows == ["34 KB", "30 KB"])
        #expect(Format.bytes(m.apps.leftoverTickedShown) == "64 KB")
        // What removed apps left, as the Apps page's button and the leftovers' sentence say it.
        #expect(Format.bytes(m.apps.leftoverBytes) == "64 KB")
        await m.apps.askToRemoveLeftovers()
        guard case .confirming(let plan) = m.apps.step else { Issue.record("no review"); return }
        let parts = CleanParts(flow: m.apps, step: m.apps.step, progress: 0)
        let shown = Format.total(parts.rows.map(\.bytes))
        #expect(m.apps.reviewFigure(of: plan) == shown)
        #expect(Format.bytes(m.apps.reviewFigure(of: plan)) == Format.bytes(m.apps.leftoverTickedShown))
        #expect(parts.figure?.text == Format.bytes(shown))
    }

    /// An app's page: its figure and button are its ticked rows as shown, added.
    @Test func anAppsFigureEqualsItsRows() async throws {
        let m = AppModel(services: DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant)).services())
        m.tab = .apps
        m.apps.readsWhenShown = true
        await m.apps.appear()
        let a = try #require(m.apps.apps.first)
        await m.apps.openPage(a)
        let ticked = a.parts.filter { m.apps.ticked.contains($0.id) }
        #expect(!ticked.isEmpty)
        #expect(m.apps.tickedShown == Format.total(ticked.map(m.apps.upTo)))
    }

    // MARK: one vocabulary

    /// The review and the result name an app's parts as its page does ("Container", "Saved windows"), never by their
    /// folders' file names.
    @Test func theReviewNamesThePartsAsThePageDoes() async throws {
        let m = AppModel(services: DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant)).services())
        m.tab = .apps
        m.apps.readsWhenShown = true
        await m.apps.appear()
        let a = try #require(m.apps.apps.first { $0.parts.count > 1 && $0.notRemovable == nil })
        await m.apps.openPage(a)
        m.apps.askToRemoveApp()
        guard case .confirming = m.apps.step else { Issue.record("no review"); return }
        let rows = CleanParts(flow: m.apps, step: m.apps.step, progress: 0).rows
        #expect(!rows.isEmpty)
        for r in rows {
            let p = try #require(a.parts.first { $0.path == r.id })
            #expect(r.name.name == PartRow.name(p), "\(r.id)")
            #expect(r.mark == PartLook.mark(p))
        }
    }

    // MARK: pictures

    /// The bar of an app's parts runs in the list's order; parts too thin to draw join one block at its end.
    @Test func theBarOfPartsFollowsTheList() {
        let parts = [ShareBar.Part(id: "app", bytes: 600, chosen: 600), ShareBar.Part(id: "support", bytes: 140, chosen: 0),
                     ShareBar.Part(id: "caches", bytes: 190, chosen: 0), ShareBar.Part(id: "prefs", bytes: 3, chosen: 0),
                     ShareBar.Part(id: "windows", bytes: 3, chosen: 0)]
        let ids = ShareBar.blocks(parts, width: 600, inOrder: true).map(\.id)
        #expect(ids == ["app", "support", "caches", "rest"])
        #expect(ShareBar.blocks(parts, width: 600).map(\.id) == ["app", "caches", "support", "rest"])
        let w = ShareBar.blocks(parts, width: 600, inOrder: true).reduce(0) { $0 + $1.width }
        #expect(abs(w - (600 - ShareBar.gap * 3)) < 0.5)
    }

    /// Tiles too low for their name and size show their icon alone, whatever their width: two columns of nearly one
    /// size never set their words two ways, and no tile shows a size without its name (2026-12-08).
    @Test func lowTilesOfNearlyOneSizeLookAlike() {
        #expect(AppTile.words(width: 155, height: 96) == AppTile.words(width: 126, height: 96))
        for w in stride(from: CGFloat(64), through: 320, by: 4) {
            for h in stride(from: CGFloat(64), to: AppTile.nameTall, by: 4) { #expect(AppTile.words(width: w, height: h) == .none, "\(w)x\(h)") }
        }
    }

    /// Without the Map's reading the result's disk is one plain "Used" block: never the hatched kind, which exists
    /// only without Full Disk Access (SPEC section 2, The Map).
    @Test func theResultsDiskNamesOnlyWhatItKnows() {
        let g = DiskPicture.geometry(size: CGSize(width: 600, height: 300), capacity: 245_000_000_000, before: 38_000_000_000,
                                     given: 41_000_000, bands: [], progress: 1)
        #expect(g.blocks.contains { $0.role == .used && $0.rect.width > 100 })
        #expect(!g.blocks.contains { $0.role == .band(.notVisible) })
    }

    // MARK: a kept read

    /// The read kept for the next launch carries what the fresh one shows: a tile's help says "Last opened ..." the
    /// same after a relaunch, though the kept read asks Spotlight nothing.
    @Test func aKeptReadGivesTheSameTileHelpAsAFreshOne() async throws {
        final class Box: @unchecked Sendable { var saved: SavedAppsRead? }
        let box = Box()
        let opened = Date(timeIntervalSince1970: 1_780_000_000)
        var s = DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant)).services()
        s.savedApps = { box.saved }
        s.saveApps = { box.saved = $0 }
        s.lastOpened = { _ in opened }
        let fresh = AppsModel(services: s)
        await fresh.scan()
        for _ in 0..<2000 where box.saved == nil { await Task.yield() }
        let saved = try #require(box.saved)
        #expect(!fresh.apps.isEmpty)
        // A relaunch: the kept read shows at once, and nothing is asked of Spotlight.
        s.lastOpened = { _ in nil }
        let kept = AppsModel(services: s)
        kept.showSaved()
        #expect(kept.savedAt == Date(timeIntervalSince1970: saved.scannedAt))
        for a in fresh.apps {
            let b = try #require(kept.apps.first { $0.bundle.path == a.bundle.path })
            let now = AppTile.detail(a, lastUsed: fresh.lastUsed[a.bundle.path])
            let then = AppTile.detail(b, lastUsed: kept.lastUsed[b.bundle.path])
            #expect(now == then, "\(a.bundle.name)")
            #expect(then.sentence == "Last opened \(Format.day(opened)).")
        }
    }

    // MARK: the render tool's states

    /// Each Apps state the fill pass draws reaches the state it is named for (since scans run on request, a model
    /// made for a render showed "Not scanned yet" in all four).
    @Test func theRenderStatesReachTheirState() async throws {
        let reading = await AppsStillStates.reading()
        #expect(reading.model.apps.phase == .scanning)
        #expect(reading.model.apps.report == nil)
        reading.release()

        let failed = await AppsStillStates.failed()
        guard case .failed = failed.model.apps.phase else { Issue.record("not failed: \(failed.model.apps.phase)"); return }

        let search = await AppsStillStates.searchNone()
        #expect(search.model.apps.phase == .ready)
        #expect(!search.model.apps.apps.isEmpty && search.model.apps.shown.isEmpty)

        let held = await AppsStillStates.detailsHeld()
        #expect(held.model.apps.phase == .ready && held.model.apps.detail)
        #expect(!held.model.apps.held.isEmpty)
        #expect(held.model.apps.report?.unseen.isEmpty == false)

        let none = await AppsStillStates.filled(0)
        #expect(none.model.apps.phase == .ready && none.model.apps.apps.isEmpty)
    }
}
