// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// A press on a tab's row takes that tab back to its top layer (the owner, 2026-12-05), and another tab opens at its
// top layer, with ticks kept and a running clean or freeing never touched.

@testable import OortCleanDev
@testable import OortCleanUI
import Testing

@MainActor @Suite struct TabTopLayerTests {
    func state(_ name: String) async throws -> AppModel {
        try await #require(StageStates.all.first { $0.name == name }).model()
    }

    @Test func theOverviewGoesBackToTheWholeMap() async throws {
        let m = try await state("overview")
        let root = try #require(m.map.tree?.id)
        let inner = try #require(m.map.tree?.children.first { !$0.children.isEmpty })
        m.map.zoom(to: inner.id)
        m.overview.detail = true
        m.select(.overview)
        #expect(m.map.focus == root)
        #expect(!m.overview.detail)
        // System Data closes too.
        let sd = try await state("system data")
        #expect(sd.systemData.isOpen)
        sd.select(.overview)
        #expect(!sd.systemData.isOpen)
    }

    @Test func theOverviewsReviewCloses() async throws {
        let m = try await state("overview review")
        let ticked = m.junk.total
        m.select(.overview)
        #expect(m.junk.step == .none)
        #expect(m.junk.total == ticked) // the ticks stay
    }

    @Test func junkGoesBackToThePile() async throws {
        for name in ["junk rule", "junk review list", "junk clean review"] {
            let m = try await state(name)
            let ticked = m.junk.total
            m.select(.junk)
            #expect(m.junk.openRule == nil, "\(name)")
            #expect(!m.junk.detail, "\(name)")
            #expect(m.junk.step == .none, "\(name)")
            #expect(m.junk.total == ticked, "\(name): the ticks stay")
        }
    }

    @Test func theOverviewsViewsGoBackToItsMap() async throws {
        for name in ["overview largest review", "overview duplicates", "offer", "overview largest", "overview block remove"] {
            let m = try await state(name)
            m.select(.overview)
            #expect(m.files.step == .none, "\(name)")
            #expect(m.files.dupes == nil, "\(name)")
            #expect(m.files.offer == nil, "\(name)")
            #expect(m.files.lens == nil && !m.overview.detail, "\(name)")
            #expect(!m.files.showsMap, "\(name)")
        }
    }

    @Test func appsGoesBackToTheGrid() async throws {
        for name in ["app page", "app review", "leftovers", "apps details"] {
            let m = try await state(name)
            m.select(.apps)
            #expect(m.apps.open == nil, "\(name)")
            #expect(!m.apps.leftoversOpen, "\(name)")
            #expect(m.apps.step == .none, "\(name)")
            #expect(!m.apps.detail, "\(name)")
        }
    }

    @Test func anotherTabOpensAtItsTopLayer() async throws {
        let m = try await state("junk rule")
        #expect(m.junk.openRule != nil)
        m.select(.overview)
        #expect(m.tab == .overview)
        m.select(.junk)
        #expect(m.tab == .junk)
        #expect(m.junk.openRule == nil)
    }

    @Test func nothingHappensWhileACleanOrAFreeingRuns() async throws {
        for name in ["junk cleaning", "junk freeing"] {
            let m = try await state(name)
            let step = m.junk.step
            m.junk.detail = true
            m.select(.junk)
            #expect(m.junk.step == step, "\(name)")
            #expect(m.junk.detail, "\(name): untouched while it runs")
            m.overview.detail = true
            m.select(.overview)
            #expect(m.junk.step == step, "\(name)")
            #expect(m.overview.detail, "\(name): untouched while it runs")
        }
    }
}
