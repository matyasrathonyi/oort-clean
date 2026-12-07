// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The menu of a block of the Map (the owner, 2026-12-07): every block gets one; "Remove" is enabled only for a file or
// folder that may go, and hands exactly that block's path to the one removal flow of the person's own files, in place
// on the Overview, with the real rules, deny list and engine in a temporary home folder.

import Foundation
import OortCleanCore
@testable import OortCleanUI
import Testing

@MainActor @Suite struct MapMenuTests {
    static let mb = 1 << 20

    func seeded() -> TempHome {
        let t = TempHome()
        t.write("Documents/Report.pdf", bytes: 3 * Self.mb)
        t.write("Documents/Code/site/node_modules/a/index.js", bytes: 2 * Self.mb)
        t.write("Documents/Code/site/README.md", bytes: 2 * Self.mb)
        t.write("Documents/Code/site/small.txt", bytes: 300)
        t.write("Documents/Code/other/notes.pdf", bytes: 2 * Self.mb)
        t.write("Documents/Kept/plan.pdf", bytes: 2 * Self.mb)
        return t
    }

    func id(_ m: MapModel, _ name: String) -> MapID? {
        func walk(_ n: MapNode) -> MapID? {
            if n.name == name { return n.id }
            for c in n.children { if let x = walk(c) { return x } }
            return nil
        }
        return m.tree.flatMap(walk)
    }

    @Test func theMenuHasFilesListItemsAfterRemoveInOrder() {
        #expect(MapMenu.titles == ["Remove", "Quick Look", "Show in Finder", "Copy Path", "Never Touch This"])
        let none = MapMenu.none
        #expect(none.states.allSatisfy { !$0.enabled }, "a block that is no place still has the menu, all disabled")
        #expect(none.states.map(\.title) == MapMenu.titles)
    }

    @Test func filesBlocksThatMayGoAndThoseThatMayNot() async throws {
        let t = seeded()
        var s = try filesServices(t, folders: ["Documents"])
        s.personalLists = .memory(try PersonalLists(keep: [t.home + "/Documents/Kept"]))
        let m = FilesModel(services: s)
        await m.appear()
        // A folder inside a folder read, at any depth.
        let site = try #require(id(m.map, "site"))
        #expect(m.blockMenu(site).canRemove && m.blockMenu(site).path == t.home + "/Documents/Code/site")
        #expect(m.blockMenu(try #require(id(m.map, "node_modules"))).canRemove)
        // A file.
        let pdf = try #require(id(m.map, "Report.pdf"))
        #expect(m.blockMenu(pdf).canRemove && m.blockMenu(pdf).path == t.home + "/Documents/Report.pdf")
        // The folder read itself, the aggregate of small files and the root: a menu, Remove disabled.
        #expect(!m.blockMenu(try #require(id(m.map, "Documents"))).canRemove)
        #expect(m.blockMenu(FilesMap.rootID).path == nil && !m.blockMenu(FilesMap.rootID).canRemove)
        if let smaller = id(m.map, "Smaller files") { #expect(!m.blockMenu(smaller).canRemove) }
        // A folder on the keep list is not listed by Files; a folder that holds a kept one cannot go either.
        #expect(id(m.map, "Kept") == nil || !m.blockMenu(id(m.map, "Kept")!).canRemove)
        // While a review is open, no block's Remove starts a second one.
        m.blockMenu(pdf).remove()
        try await waitForReview(m)
        #expect(!m.blockMenu(site).canRemove)
    }

    func waitForReview(_ m: FilesModel) async throws {
        await m.menuTask?.value
        if case .confirming = m.step { return }
        Issue.record("no review: \(m.step)")
    }

    @Test func removeHandsExactlyTheFilesPathToTheFlow() async throws {
        let t = seeded()
        let m = FilesModel(services: try filesServices(t, folders: ["Documents"]))
        await m.appear()
        let pdf = try #require(id(m.map, "Report.pdf"))
        m.blockMenu(pdf).remove()
        try await waitForReview(m)
        guard case .confirming(let plan) = m.step else { return }
        #expect(plan.items.map(\.path) == [t.home + "/Documents/Report.pdf"])
        #expect(plan.items[0].ruleId == "own-files" && plan.items[0].itemCount == nil)
        #expect(m.selection.isEmpty, "the menu acts on its block, not on the selection")
    }

    @Test func removeAFolderBlockGoesWholeAndTheMapClosesWithoutANewRead() async throws {
        let t = seeded()
        var s = try filesServices(t, folders: ["Documents"])
        let reads = Locked(0)
        let read = s.filesRead
        s.filesRead = { r, o in reads.with { $0 += 1 }; return read(r, o) }
        let m = FilesModel(services: s)
        await m.appear()
        let readsBefore = reads.value
        let site = try #require(id(m.map, "site"))
        m.blockMenu(site).remove()
        guard case .confirming(let plan) = m.step else { Issue.record("no review: \(m.step)"); return }
        #expect(plan.items.map(\.path) == [t.home + "/Documents/Code/site"])
        // The folder, its subfolders and the files in it: node_modules, a, index.js, README.md, small.txt.
        #expect(plan.items[0].itemCount == 5)
        #expect(m.reviewSentence(plan) == "These are your own files. This folder and the 5 items in it are deleted for good. This cannot be undone.")
        // The review's Map draws the folder as going.
        #expect(m.map.tree?.bytes(of: .canGo) == plan.items[0].allocated)
        await m.confirmClean()
        guard case .freed = m.step else { Issue.record("not freed: \(m.step)"); return }
        #expect(!t.exists("Documents/Code/site") && t.exists("Documents/Code/other/notes.pdf"))
        #expect(id(m.map, "site") == nil && id(m.map, "Report.pdf") != nil)
        #expect(reads.value == readsBefore, "the Map closed over the folder without a new read")
    }

    @Test func theOverviewRemovesAFolderInPlace() async throws {
        let t = seeded()
        t.write(".tooldata/cache/blob.bin", bytes: 1)
        t.write("Developer/studio/website/index.bin", bytes: 1)
        t.write("Code/web/build/out.bin", bytes: 3 * Self.mb)
        t.write("Code/web/src/app.bin", bytes: 2 * Self.mb)
        t.write("Code/other/x.bin", bytes: 2 * Self.mb)
        let m = try await overviewApp(t)
        let web = try #require(id(m.map, "web"))
        let menu = m.overviewMenu(web)
        #expect(menu.path == t.home + "/Code/web" && menu.canRemove)
        // A group: Remove disabled.
        // A folder right in the home folder: Remove disabled (Documents also holds a "Code").
        func children(_ n: MapNode) -> [MapNode] { [n] + n.children.flatMap(children) }
        let top = try #require(m.map.tree.map(children)?.first { $0.name == "Code" && m.overviewMenu($0.id).path == t.home + "/Code" })
        #expect(!m.overviewMenu(top.id).canRemove)
        #expect(!m.overviewMenu(mapID("group:\(MapKind.yourFiles)")).canRemove)
        #expect(m.overviewMenu(MapAdapter.remainderID).path == nil)
        #expect(m.overviewRemoveRefusal(t.home + "/Library/Developer/Xcode", kind: .developer) != nil)
        // As before the merge: a folder inside a dot folder or inside Developer can be removed from its menu.
        #expect(m.overviewRemoveRefusal(t.home + "/.tooldata/cache", kind: .developer) == nil)
        #expect(m.overviewRemoveRefusal(t.home + "/Developer/studio/website", kind: .developer) == nil)
        menu.remove()
        // In place: the Overview stays, with the exact list and the block drawn as going.
        #expect(m.tab == .overview)
        await m.files.menuTask?.value
        guard case .confirming(let plan) = m.files.step else { Issue.record("no review: \(m.files.step)"); return }
        #expect(plan.items.map(\.path) == [t.home + "/Code/web"])
        // The folder, its two subfolders and the two files in them.
        #expect(plan.items[0].itemCount == 4)
        #expect(m.files.reviewSentence(plan).hasSuffix("This cannot be undone."))
        #expect(m.files.showsMap && m.files.map.tree?.find(web)?.node.kind == .canGo)
        m.files.cancel()
        #expect(m.files.diskGoing == nil && !m.files.showsMap)
        #expect(t.exists("Code/web/build/out.bin"))
        // The removal read only that folder: no view was opened, so nothing else is read.
        #expect(m.files.index == nil)
    }

    @Test func doneAfterAnOverviewRemovalLeavesNothingBehind() async throws {
        let t = seeded()
        t.write("Code/web/build/out.bin", bytes: 3 * Self.mb)
        t.write("Code/web/src/app.bin", bytes: 2 * Self.mb)
        t.write("Code/other/x.bin", bytes: 2 * Self.mb)
        let m = try await overviewApp(t)
        let web = try #require(id(m.map, "web"))
        await m.files.askToRemove(diskFolder: t.home + "/Code/web", id: web)
        await m.files.confirmClean()
        guard case .freed = m.files.step else { Issue.record("not freed: \(m.files.step)"); return }
        #expect(!t.exists("Code/web") && t.exists("Code/other/x.bin"))
        await m.files.done()
        #expect(m.files.step == .none && m.files.index == nil && m.files.diskGoing == nil)
    }

    @Test func withHoldingOnAnOverviewRemovalCanBePutBack() async throws {
        let t = seeded()
        t.write("Code/web/build/out.bin", bytes: 3 * Self.mb)
        t.write("Code/web/src/app.bin", bytes: 2 * Self.mb)
        t.write("Code/other/x.bin", bytes: 2 * Self.mb)
        let m = try await overviewApp(t)
        m.files.services.keepsRemoved = true
        let web = try #require(id(m.map, "web"))
        await m.files.askToRemove(diskFolder: t.home + "/Code/web", id: web)
        await m.files.confirmClean()
        guard case .cleaned(let o) = m.files.step else { Issue.record("not cleaned: \(m.files.step)"); return }
        #expect(o.moved.count == 1 && !t.exists("Code/web"))
        await m.files.done()
        let h = try #require(m.files.held.first)
        await m.files.putBack(h)
        #expect(t.exists("Code/web/build/out.bin"))
    }

    /// A chain of single folders is drawn as one block named for all of them; its menu acts on the folder the name ends
    /// with, the one the person reads (seen in a guest, 2026-12-07: "~/Developer/proj/other" pointed at ~/Developer).
    @Test func aChainOfFoldersDrawnAsOneBlockStandsForItsLastFolder() async throws {
        let t = TempHome()
        t.write("Developer/proj/other/data.bin", bytes: 4 * Self.mb)
        let m = try await overviewApp(t)
        let block = try #require(id(m.map, "Developer/proj/other"))
        let menu = m.overviewMenu(block)
        #expect(menu.path == t.home + "/Developer/proj/other" && menu.canRemove)
    }

    func overviewApp(_ t: TempHome) async throws -> AppModel {
        let scan = Scanner().scan(t.root)
        let total: Int64 = 1_000_000_000
        let volume = VolumeFacts(mountPoint: t.root, fileSystem: "apfs", device: 1, totalCapacity: total, available: total / 2,
                                 availableForImportantUsage: nil, availableForOpportunisticUsage: nil, volumeUsed: total / 2)
        let snaps = SnapshotList.read(mountPoint: t.root, runner: NoSnapshots(), home: t.home)
        let o = OverviewBuilder.build(volume: volume, snapshots: snaps, scan: scan, home: t.home)
        let folders = scan.index.map { MapFolders.read(index: $0, home: t.home, holdingFolder: nil) }
        var s = try filesServices(t)
        s.access = .memory(AccessRecord(choice: .folders))
        let m = AppModel(overview: OverviewModel(services: s, overview: o, folders: folders), junk: JunkModel(services: s))
        await m.refreshMap()
        return m
    }
}
