// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The dummy scenarios drive the stage's scenes (docs/DESIGN.md section 8): the pile arrives after Junk's scan, a
// clean folds it into the held block, freeing flows it into the meter, and the meter shows a small gain magnified.

import Foundation
import OortCleanCore
@testable import OortCleanDev
@testable import OortCleanUI
import SwiftUI
import Testing

@MainActor @Suite struct StageSceneTests {
    let size = CGSize(width: 672, height: 440)

    func run(_ k: DummyScenario.Kind) async throws -> (pile: Int, magnified: Bool, gained: Int64) {
        let d = DummyDisk(DummyScenario.make(k), clock: DummyClock(.instant))
        let m = AppModel(services: d.services())
        // Before the read: the calm picture, no blocks.
        #expect(JunkScenePhase(m.junk) == .reading)
        await m.junk.scan()
        m.junk.tickedCommands = []
        #expect(JunkScenePhase(m.junk) == .pile)
        let cap = d.scenario.capacity, free = d.available
        let meter = MeterFigures(capacity: cap, before: free, after: free)
        let pile = JunkScene.layout(model: m.junk, phase: .pile, meter: meter, size: size).blocks
        // The ticked blocks add up to the Clean button's figure.
        let ticked = PileItem.items(m.junk).filter(\.ticked).reduce(0) { $0 + $1.bytes }
        #expect(ticked == m.junk.total)
        // Every ticked block heads for the held block when the clean moves it.
        #expect(pile.filter { $0.content.tone == .ticked }.allSatisfy { $0.leaveTo != nil })
        m.junk.askToClean()
        #expect(JunkScenePhase(m.junk) == .review)
        await m.junk.confirmClean()
        #expect(JunkScenePhase(m.junk) == .held)
        let held = JunkScene.layout(model: m.junk, phase: .held, meter: meter, size: size)
        #expect(held.blocks.map(\.id) == [JunkScene.heldID])
        #expect(held.meterRect != nil)
        await m.junk.freeNowAfterClean()
        #expect(JunkScenePhase(m.junk) == .freed)
        guard case .freed(let o) = m.junk.step, let b = o.freeBefore, let a = o.freeAfter else { Issue.record("no figures"); return (0, false, 0) }
        return (pile.count, DiskMeter.magnifies(capacity: cap, before: b, after: a, width: size.width), a - b)
    }

    @Test func aNearlyFullMacFreesABigSlice() async throws {
        let r = try await run(.typical256)
        #expect(r.pile >= 2)
        #expect(r.gained > 0)
    }

    @Test func aBigMacWithLittleJunkShowsTheGainMagnified() async throws {
        let r = try await run(.big2TB)
        #expect(r.pile >= 1)
        #expect(r.magnified)
    }

    @Test func nothingLeftIsACalmPicture() async throws {
        let d = DummyDisk(DummyScenario.make(.nothingLeft), clock: DummyClock(.instant))
        let m = AppModel(services: d.services())
        await m.junk.scan()
        #expect(JunkScenePhase(m.junk) == .empty)
        #expect(JunkScene.layout(model: m.junk, phase: .empty, meter: nil, size: size).blocks.isEmpty)
    }
}
