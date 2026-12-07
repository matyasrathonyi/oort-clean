// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// A block's menu in dummy mode: "Remove" on a block of the Overview's Map opens the Files page's exact list for that
// folder, the dummy engine removes it, and the free space and the Map follow, as with the real engine.

import Foundation
import OortCleanCore
@testable import OortCleanDev
@testable import OortCleanUI
import Testing

@MainActor @Suite struct MapMenuDummyTests {
    @Test func removingABlockOfTheOverviewInDummyMode() async throws {
        let d = DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant))
        let s = d.services()
        let (o, f) = d.overview()
        let m = AppModel(overview: OverviewModel(services: s, overview: o, folders: f), junk: JunkModel(services: s))
        await m.junk.scan()
        await m.refreshMap()
        // The first block, biggest first, whose Remove is enabled.
        func all(_ n: MapNode) -> [MapNode] { [n] + n.children.flatMap(all) }
        let nodes = all(try #require(m.map.tree)).sorted { $0.bytes > $1.bytes }
        let block = try #require(nodes.first { m.overviewMenu($0.id).canRemove })
        // Every block has a menu; at least one is a place whose Remove is disabled (a group).
        #expect(nodes.contains { !m.overviewMenu($0.id).canRemove })
        let path = try #require(m.overviewMenu(block.id).path)
        let freeBefore = s.freeSpace() ?? 0
        let chosenBefore = s.chosenFolders.load().map(\.path)
        m.overviewMenu(block.id).remove()
        await m.files.menuTask?.value
        guard case .confirming(let plan) = m.files.step else { Issue.record("no review: \(m.files.step)"); return }
        #expect(m.tab == .files)
        #expect(plan.items.map(\.path) == [path])
        await m.files.confirmClean()
        guard case .freed = m.files.step else { Issue.record("not freed: \(m.files.step)"); return }
        #expect((s.freeSpace() ?? 0) > freeBefore)
        // The Files Map, where the person is now, closed over the folder without a new read.
        #expect(m.files.map.tree?.find(mapID("folder:" + path)) == nil)
        await m.files.done()
        await m.files.menuTask?.value
        // The folder chosen only for this removal is dropped again.
        #expect(s.chosenFolders.load().map(\.path) == chosenBefore)
    }
}
