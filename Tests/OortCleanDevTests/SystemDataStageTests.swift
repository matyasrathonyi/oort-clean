// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// "What is in System Data", a state of the Overview: its blocks add up to its figure, it opens from the Map's hatched
// block, each block's action is the one safe thing, and it adds no colour.

import Foundation
import OortCleanCore
@testable import OortCleanDev
@testable import OortCleanUI
import Testing

final class URLBox: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []
    func add(_ u: URL) { lock.lock(); urls.append(u); lock.unlock() }
    var all: [URL] { lock.lock(); defer { lock.unlock() }; return urls }
}

@MainActor @Suite struct SystemDataStageTests {
    func app(_ k: DummyScenario.Kind, opened: URLBox? = nil) throws -> (AppModel, SystemDataReport) {
        let disk = DummyDisk(DummyScenario.make(k), clock: DummyClock(.instant))
        var s = disk.services()
        if let opened { s.openSettings = { opened.add($0) }; s.openURL = { opened.add($0) } }
        let (o, f) = try s.overviewWithFolders!()
        let m = AppModel(overview: OverviewModel(services: s, overview: o, folders: f), junk: JunkModel(services: s), tab: .overview)
        return (m, try #require(o.systemData))
    }

    @Test(arguments: DummyScenario.Kind.allCases) func everyDummyMacAddsUp(_ k: DummyScenario.Kind) throws {
        let (_, r) = try app(k)
        #expect(r.addsUp, "\(k)")
        // The blocks are the headline figure, to the byte.
        #expect(SystemDataModel.blocks(r).reduce(0) { $0 + $1.bytes } == r.total, "\(k)")
    }

    @Test func theThreeScenariosTellTheirStory() throws {
        let (_, snaps) = try app(.systemSnapshots)
        #expect(snaps.causes.first { $0.id == "snapshots" }?.count == 25)
        #expect(SystemDataModel.blocks(snaps).first?.id == SystemDataModel.unexplainedID)
        let (_, update) = try app(.systemUpdate)
        #expect((update.causes.first { $0.id == "macosUpdates" }?.bytes ?? 0) > 13_000_000_000)
        let (_, hidden) = try app(.systemUnexplained)
        #expect(!hidden.fullDiskAccess)
        #expect(hidden.causes.first { $0.id == "mail" }?.bytes == nil)
        #expect(hidden.causes.first { $0.id == "mail" }?.needs == [.fullDiskAccess])
        #expect(hidden.unexplained > hidden.total / 2)
    }

    @Test func theHatchedBlockOpensItAndBackCloses() throws {
        let (m, _) = try app(.systemSnapshots)
        #expect(!m.systemData.isOpen)
        _ = m.map.onPick?(mapID("something else"))
        #expect(!m.systemData.isOpen)
        _ = m.map.onPick?(MapAdapter.remainderID)
        #expect(m.systemData.isOpen && m.systemData.selected == nil)
        m.systemData.press("cachesAndLogs")
        #expect(m.systemData.selected == "cachesAndLogs")
        m.systemData.press("cachesAndLogs")
        #expect(m.systemData.selected == nil)
        m.systemData.close()
        #expect(!m.systemData.isOpen)
    }

    @Test func eachBlockHasItsSentenceAndOneSafeAction() throws {
        let opened = URLBox()
        let (m, r) = try app(.systemUpdate, opened: opened)
        let sd = m.systemData
        sd.open()
        // At rest no sentence explains the picture; the blocks' hover and press say they can be pressed.
        #expect(sd.sentence(r) == nil)
        #expect(sd.action(r) == nil && sd.note(r) == nil)
        sd.press("macosUpdates")
        #expect(sd.sentence(r) == r.causes.first { $0.id == "macosUpdates" }?.what)
        let a = try #require(sd.action(r))
        #expect(a.kind == .settings && a.target == SystemDataCatalog.Pane.softwareUpdate)
        sd.perform(a)
        #expect(opened.all.map(\.absoluteString) == [SystemDataCatalog.Pane.softwareUpdate])
        // Junk's causes go to the Junk tab and close the state.
        sd.press("cachesAndLogs")
        sd.perform(try #require(sd.action(r)))
        #expect(m.tab == .junk && !sd.isOpen)
        // "Nothing to do" has no button, and says so.
        sd.open()
        sd.press("sleepImage")
        #expect(sd.action(r) == nil)
        // A settings action that is not a System Settings URL opens nothing.
        sd.perform(SystemDataAction(kind: .settings, label: "x", target: "https://example.com"))
        #expect(opened.all.count == 1)
    }

    @Test func withoutAccessTheHatchedBlockOffersFullDiskAccess() throws {
        let (m, r) = try app(.systemUnexplained)
        m.systemData.open()
        m.systemData.press(SystemDataModel.unexplainedID)
        #expect(m.systemData.sentence(r)?.hasPrefix("Without Full Disk Access") == true)
        #expect(m.systemData.action(r)?.target == Services.fullDiskAccessURL.absoluteString)
        #expect(m.systemData.note(r) == "It holds 1 local snapshot. macOS frees it when it needs the space.")
    }

    /// The simple page has no more words than the other stages (docs/DESIGN.md section 7: 25 on Files and Apps).
    @Test func theSimplePageKeepsToTheWordBudget() throws {
        let (m, r) = try app(.systemSnapshots)
        m.systemData.open()
        let words = ["What is in System Data", Format.bytes(r.total), SystemDataModel.qualifier, m.systemData.sentence(r) ?? "", "Back"]
            .joined(separator: " ").split(whereSeparator: \.isWhitespace).count
        #expect(words <= 25, "\(words) words")
    }

    /// Only the palette's system colour, its step, and the unseen grey; every label at 4.5:1 or more.
    @Test func itsTonesAreThePalettesAndTheirLabelsRead() {
        for k in [SystemDataModel.Block.Kind.cause, .other, .unexplained] {
            for dark in [false, true] {
                let fill = SystemDataTone.fill(k, dark: dark)
                #expect([Category.fill(.system, step: 0, dark: dark), Category.fill(.system, step: 1, dark: dark),
                         Category.fill(.notVisible, step: 0, dark: dark)].contains(fill))
                #expect(Category.contrast(Category.label(on: fill), fill) >= 4.5)
            }
        }
    }
}
