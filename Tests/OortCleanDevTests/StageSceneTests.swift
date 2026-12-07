// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The dummy scenarios drive the stage's scenes (docs/DESIGN.md section 8): the pile arrives after Junk's scan, a
// clean sends the ticked blocks straight into the disk and the slice opens (the default since 2026-12-05); with the
// Settings switch on, it folds them into the held block first. A small gain's figure stands in a callout above the disk.

import Foundation
import OortCleanCore
@testable import OortCleanDev
@testable import OortCleanUI
import SwiftUI
import Testing

@MainActor @Suite struct StageSceneTests {
    let size = CGSize(width: 672, height: 440)

    func run(_ k: DummyScenario.Kind, keep: Bool = false) async throws -> (pile: Int, callout: Bool, gained: Int64) {
        let d = DummyDisk(DummyScenario.make(k), clock: DummyClock(.instant))
        let m = AppModel(services: d.services())
        m.keepsRemoved = keep
        // Before the read: the calm picture, no blocks (nothing scans until the person asks, 2026-12-07).
        #expect(JunkScenePhase(m.junk) == .notScanned)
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
        if !keep {
            // Freeing at once: every ticked block heads straight for the part of the disk that goes.
            let into = DiskPicture.geometry(size: size, capacity: cap, before: free, given: m.junk.total, bands: [], progress: 0).landing
            #expect(pile.filter { $0.content.tone == .ticked }.allSatisfy { $0.leaveTo == CGPoint(x: into.midX, y: into.midY) })
            // While the engine works nothing rests over the disk's blocks.
            #expect(JunkScene.layout(model: m.junk, phase: .freeing, meter: meter, size: size).blocks.isEmpty)
            await m.junk.clean(from: .junk)
            #expect(JunkScenePhase(m.junk) == .freed)
            #expect(m.junk.held.count == d.scenario.held.count)
            guard case .freed(let o) = m.junk.step, let b = o.freeBefore, let a = o.freeAfter else { Issue.record("no figures"); return (0, false, 0) }
            let g = DiskPicture.geometry(size: size, capacity: cap, before: b, given: a - b, bands: [], progress: 1)
            return (pile.count, g.callout != nil, a - b)
        }
        m.junk.askToClean()
        #expect(JunkScenePhase(m.junk) == .review)
        await m.junk.confirmClean()
        #expect(JunkScenePhase(m.junk) == .held)
        let held = JunkScene.layout(model: m.junk, phase: .held, meter: meter, size: size)
        // The moved step is in the pile's frame: the held block first and largest, what was not ticked beside it, quiet.
        #expect(held.blocks.first?.id == JunkScene.heldID)
        #expect(held.blocks.dropFirst().allSatisfy { $0.content.dimmed && $0.content.tone == .notTicked })
        let heldRect = try #require(held.blocks.first?.rect)
        #expect(held.blocks.dropFirst().allSatisfy { $0.rect.width * $0.rect.height <= heldRect.width * heldRect.height })
        #expect(held.pile?.blocks.allSatisfy { PileArrangement.fits($0.rect) } == true)
        // Freeing: the held block heads for its place on the disk, which fills the frame.
        let freeing = JunkScene.layout(model: m.junk, phase: .freeing, meter: meter, size: size)
        #expect(freeing.disk != nil)
        // It rests on the disk's own held block, between the used part and the free space, over no band.
        let disk = try #require(freeing.disk)
        let dg = DiskPicture.geometry(size: size, capacity: disk.capacity, before: disk.before, given: disk.given, bands: [], progress: 0, fromHeld: true)
        let rest = try #require(freeing.blocks.first?.rect)
        #expect(rest == dg.held)
        #expect(dg.blocks.allSatisfy { $0.role == .held || $0.rect.width < 0.5 || !$0.rect.intersects(rest) })
        await m.junk.freeNowAfterClean()
        #expect(JunkScenePhase(m.junk) == .freed)
        guard case .freed(let o) = m.junk.step, let b = o.freeBefore, let a = o.freeAfter else { Issue.record("no figures"); return (0, false, 0) }
        let g = DiskPicture.geometry(size: size, capacity: cap, before: b, given: a - b, bands: [], progress: 1)
        return (pile.count, g.callout != nil, a - b)
    }

    @Test func aNearlyFullMacFreesABigSlice() async throws {
        let r = try await run(.typical256)
        #expect(r.pile >= 2)
        #expect(r.gained > 0)
    }

    @Test func aBigMacWithLittleJunkShowsTheGainInACallout() async throws {
        let r = try await run(.big2TB)
        #expect(r.pile >= 1)
        #expect(r.callout)
    }

    /// The Settings switch on: the held block, then freeing it into the disk.
    @Test func withTheSwitchOnTheCleanFoldsIntoTheHeldBlock() async throws {
        let r = try await run(.typical256, keep: true)
        #expect(r.pile >= 2)
        #expect(r.gained > 0)
    }

    /// One chain of figures (docs/DESIGN.md section 8): the plan's figure, what the disk gained and the drop of the
    /// Junk figure in the sidebar are the same number, and the sidebar drops the moment the clean ends.
    @Test(arguments: [DummyScenario.Kind.typical256, .big2TB])
    func theFiguresAreOneChain(_ k: DummyScenario.Kind) async throws {
        let d = DummyDisk(DummyScenario.make(k), clock: DummyClock(.instant))
        let m = AppModel(services: d.services())
        await m.junk.scan()
        m.junk.tickedCommands = []
        let sidebarBefore = m.junk.total
        let freeBefore = d.available
        let plan = try #require(m.junk.plan())
        let planned = m.junk.bytes(of: plan)
        #expect(planned == sidebarBefore && planned > 0)
        await m.junk.clean(from: .junk)
        guard case .freed(let f) = m.junk.step, let b = f.freeBefore, let a = f.freeAfter else { Issue.record("no figures"); return }
        #expect(b == freeBefore)
        #expect(f.gained == a - b)
        #expect(f.gained == planned)
        #expect(m.junk.total == sidebarBefore - planned)
    }

    @Test func nothingLeftIsACalmPicture() async throws {
        let d = DummyDisk(DummyScenario.make(.nothingLeft), clock: DummyClock(.instant))
        let m = AppModel(services: d.services())
        await m.junk.scan()
        #expect(JunkScenePhase(m.junk) == .empty)
        #expect(JunkScene.layout(model: m.junk, phase: .empty, meter: nil, size: size).blocks.isEmpty)
    }
}
