// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The offer's pane (SPEC section 7, the owner's option B of 2026-12-07): the amount its entry names, the pane's
// figure and what the Map lights are one number in every state, and its button opens oort's address and nothing else.

import Foundation
import OortCleanCore
@testable import OortCleanDev
@testable import OortCleanUI
import Testing

@MainActor @Suite struct OortOfferPaneTests {
    final class Opened: @unchecked Sendable {
        var urls: [URL] = []
    }

    func files(_ k: DummyScenario.Kind = .typical256, opened: Opened? = nil) async -> AppModel {
        let d = DummyDisk(DummyScenario.make(k), clock: DummyClock(.instant))
        var s = d.services()
        if let opened {
            s.openURL = { opened.urls.append($0) }
            s.oortAppURL = { nil }
        }
        let (o, f) = d.overview()
        let m = AppModel(overview: OverviewModel(services: s, overview: o, folders: f), junk: JunkModel(services: s))
        await m.junk.scan()
        await m.refreshMap()
        m.tab = .files
        await m.files.appear()
        return m
    }

    /// What the Files Map lights: the file blocks of the offer's files.
    func lit(_ f: FilesModel) -> Int64 {
        guard let t = f.map.tree, let set = f.offerLit else { return -1 }
        func sum(_ n: MapNode) -> Int64 {
            if let i = f.mapFiles[n.id] { return set.contains(i) ? n.bytes : 0 }
            return n.children.reduce(0) { $0 + sum($1) }
        }
        return sum(t)
    }

    func opens(_ m: AppModel, _ s: FilesModel.OfferSubject) -> Int64 {
        m.files.showOffer(s)
        let shown = m.files.offer ?? -1
        #expect(lit(m.files) == shown)
        return shown
    }

    @Test func besideReviewTheEntryThePaneAndTheMapAgree() async throws {
        let m = await files()
        let s = try #require(m.files.offerSubject)
        #expect(s.bytes == m.files.oldBytes)
        #expect(s.qualifier == "not opened in a year")
        #expect(opens(m, s) == s.bytes)
        // Only the old files are lit; the rest of each folder is a quiet block.
        func asides(_ n: MapNode) -> Int { (n.place == FilesMap.offerAside.place ? 1 : 0) + n.children.reduce(0) { $0 + asides($1) } }
        #expect(asides(try #require(m.files.map.tree)) > 0)
        m.files.closeOffer()
        #expect(m.files.offerLit == nil && m.files.offer == nil)
    }

    /// PR 74 found the case: Details remembered on with Largest picked, the headline was the list's total and the
    /// offer named the old files. The offer now names the list, which is the headline.
    @Test func inDetailsTheOfferIsTheList() async throws {
        let m = await files()
        m.files.show = .largest
        m.files.detail = true
        let s = try #require(m.files.offerSubject)
        #expect(s.bytes == m.files.rowsBytes)
        #expect(s.bytes != m.files.oldBytes)
        #expect(opens(m, s) == m.files.rowsBytes)
    }

    @Test func aSelectionIsOfferedForItsOwnSize() async throws {
        let m = await files()
        m.files.selection = Set(m.files.rows.prefix(3))
        let s = try #require(m.files.selectionOffer)
        #expect(s.bytes == m.files.selectedBytes)
        #expect(s.qualifier == "in 3 files you chose")
        #expect(opens(m, s) == m.files.selectedBytes)
    }

    @Test func zoomedIntoAFolderTheOfferIsItsFiles() async throws {
        let m = await files()
        let folder = try #require(m.files.map.tree?.children.first { !$0.children.isEmpty })
        m.files.map.zoom(to: folder.id)
        let s = try #require(m.files.offerSubject)
        #expect(s.bytes <= folder.bytes)
        #expect(opens(m, s) == s.bytes)
    }

    /// From the Overview's line: the disk's Map with the own files lit, and exactly the line's amount lit.
    @Test func fromTheOverviewTheDiskLightsTheOwnFiles() async throws {
        let m = await files(.ownFiles)
        let own = try #require(m.ownFilesOffer)
        m.files.showOffer(own)
        #expect(m.files.offer == own)
        #expect(m.files.offerQualifier == "of your own files")
        let t = try #require(m.files.offerMap?.tree)
        func lit(_ n: MapNode) -> Int64 {
            if n.tint == Category.FileTint.setAside.rawValue { return 0 }
            if n.kind == .yourFiles { return n.bytes }
            return n.children.reduce(0) { $0 + lit($1) }
        }
        #expect(t.children.reduce(0) { $0 + lit($1) } == own)
        #expect(t.bytes == m.map.tree?.bytes)
        m.files.closeOffer()
        #expect(m.files.offerMap == nil)
    }

    /// What the offer's Map draws as lit: every block at the bottom of the tree that is not the quiet set-aside
    /// block. The Files Map draws each one in `FilesMap.offerTint`; the disk's Map draws them as own files. Returns
    /// the lit total, or -1 when a lit block is drawn in another way.
    func drawnLit(_ m: AppModel) -> Int64 {
        let disk = m.files.offerMap?.tree
        guard let t = disk ?? m.files.map.tree else { return -1 }
        var total: Int64 = 0
        var odd = false
        func walk(_ n: MapNode) {
            guard n.children.isEmpty else { n.children.forEach(walk); return }
            if n.tint == Category.FileTint.setAside.rawValue { return }
            total += n.bytes
            if disk != nil { if n.kind != .yourFiles { odd = true } }
            else if n.tint != FilesMap.offerTint.rawValue || m.files.mapFiles[n.id] == nil { odd = true }
        }
        t.children.forEach(walk)
        return odd ? -1 : total
    }

    /// The owner's rule after option B: every file the figure counts is lit the same way, and nothing else is, in
    /// every state of the offer. PR 76's render showed an archive drawn pale beside lit movies.
    @Test(arguments: StageStates.all.filter { $0.name.hasPrefix("offer") })
    func whatIsLitIsTheFigure(_ s: StageStates.State) async throws {
        let m = await s.model()
        let shown = try #require(m.files.offer)
        #expect(drawnLit(m) == shown)
    }

    @Test func zoomedWhatIsLitIsTheFigure() async throws {
        let m = await files()
        let folder = try #require(m.files.map.tree?.children.first { !$0.children.isEmpty })
        m.files.map.zoom(to: folder.id)
        m.files.showOffer(try #require(m.files.offerSubject))
        #expect(drawnLit(m) == m.files.offer)
    }

    /// The button opens oort's address as it ships, in the default browser, and nothing else.
    @Test func theButtonOpensTheSameAddress() async throws {
        let opened = Opened()
        let m = await files(opened: opened)
        let s = try #require(m.files.offerSubject)
        m.files.showOffer(s)
        m.files.openOort()
        #expect(opened.urls == [URL(string: "https://oortdrive.com/?from=oortclean")!])
        #expect(OortOffer.learnTitle == "Learn about oort in your browser")
    }

    /// The pane's words: the title, three marks, one button. No sentences.
    @Test func thePaneSaysThreeThings() {
        #expect(OortOffer.marks.map(\.text) == ["Encrypted on this Mac", "Still in Finder", "oort clean stays free"])
        #expect(OortOffer.marks.map(\.icon) == [.encrypted, .cloud, .done])
    }
}
