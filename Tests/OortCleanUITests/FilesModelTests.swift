// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The Files tab's model with the real rules, deny list and removal engine, in a temporary home folder.

import Foundation
import OortCleanCore
@testable import OortCleanUI
import Testing

func filesServices(_ t: TempHome, live: FakeLive = FakeLive(), counter: OfferCounting = MemoryOfferCounter(),
                   chosen: [String] = []) throws -> Services {
    var s = try services(t, live: live)
    let rules = s.rules, home = t.home
    let deny = try DenyList.loadBundled()
    s.denyList = deny
    s.chosenFolders = .memory(chosen.map { ChosenFolder(path: home + "/" + $0) })
    s.filesStorePath = t.root + "/files.ocfiles"
    s.offerCounter = counter
    s.filesEngine = { chosen, create in
        if create { try EngineConfiguration.makeHoldingFolder(home: home) }
        else if !FileManager.default.fileExists(atPath: EngineConfiguration.holdingFolder(home: home)) { return nil }
        return try RemovalEngine(EngineConfiguration.filesEnvironment(chosen: chosen, home: home, rules: rules, denyList: deny, liveState: live))
    }
    return s
}

@MainActor @Suite struct FilesModelTests {
    static let mb = 1 << 20

    func seeded() -> TempHome {
        let t = TempHome()
        t.write("Documents/Report.pdf", bytes: 3 * Self.mb)
        t.write("Documents/Old/Archive.zip", bytes: 2 * Self.mb)
        t.write("Movies/Holiday.mov", bytes: 6 * Self.mb)
        t.write("Downloads/Installer.dmg", bytes: 2 * Self.mb)
        return t
    }

    @Test func nothingIsReadOrSelectedUntilChosen() async throws {
        let t = seeded()
        let m = FilesModel(services: try filesServices(t))
        await m.appear()
        #expect(m.index == nil && m.selection.isEmpty)
        #expect(m.folders.allSatisfy { $0.status == .notLooked })
        await m.choose(t.home + "/Movies")
        #expect(m.index?.files.count == 1)
        #expect(m.selection.isEmpty)
        #expect(m.folders.first { $0.name == "Movies" }?.status == .read(m.index!.totalBytes))
        // Folders not chosen stay not looked at, never guessed.
        #expect(m.folders.first { $0.name == "Documents" }?.status == .notLooked)
    }

    @Test func choosingTheHomeFolderTheLibraryOrACloudFolderIsRefused() async throws {
        let t = seeded()
        let m = FilesModel(services: try filesServices(t))
        #expect(m.refusal(t.home) != nil)
        #expect(m.refusal(t.home + "/Library") != nil)
        #expect(m.refusal(t.home + "/Library/Mobile Documents") == FilesModel.cloudText)
        #expect(m.refusal(t.home + "/Pictures/Photos Library.photoslibrary") != nil)
        #expect(m.refusal(t.home + "/Documents") == nil)
    }

    @Test func removeKeepPutBackAndFreeThroughTheEngine() async throws {
        let t = seeded()
        let m = FilesModel(services: try filesServices(t, chosen: ["Documents", "Movies"]))
        await m.appear()
        let idx = try #require(m.index)
        let mov = Int32(try #require(idx.files.firstIndex { $0.name == "Holiday.mov" }))
        let pdf = Int32(try #require(idx.files.firstIndex { $0.name == "Report.pdf" }))
        m.selection = [mov, pdf]
        // The Map shows the selection in the colour of what goes.
        #expect(m.map.tree?.bytes(of: .canGo) == idx.files[Int(mov)].allocated + idx.files[Int(pdf)].allocated)
        m.askToRemove()
        guard case .confirming(let plan) = m.step else { Issue.record("no review"); return }
        #expect(plan.items.count == 2 && plan.items.allSatisfy { $0.ruleId == "own-files" })
        #expect(m.reviewSentence(plan).contains("your own files"))
        await m.confirmClean()
        guard case .cleaned(let o) = m.step else { Issue.record("not cleaned: \(m.step)"); return }
        #expect(o.moved.count == 2)
        #expect(!t.exists("Movies/Holiday.mov") && !t.exists("Documents/Report.pdf"))
        #expect(m.held.count == 1)
        // Keep 7 days, then put one back.
        await m.keep()
        let h = try #require(m.held.first)
        await m.putBack(h, only: try #require(h.entries.first { $0.originalPath.hasSuffix("Report.pdf") }))
        #expect(t.exists("Documents/Report.pdf"))
        // Free the rest.
        await m.freeNow(try #require(m.held.first).folder)
        guard case .freed(let f) = m.step else { Issue.record("not freed"); return }
        #expect(f.freedItems == 1)
        #expect(m.held.isEmpty)
        #expect(!t.exists("Movies/Holiday.mov"))
    }

    @Test func junkDoesNotListFilesCleans() async throws {
        let t = seeded()
        let s = try filesServices(t, chosen: ["Movies"])
        let m = FilesModel(services: s)
        await m.appear()
        m.selection = [0]
        m.askToRemove()
        await m.confirmClean()
        let j = JunkModel(services: s)
        await j.loadHeld()
        #expect(j.held.isEmpty)
        #expect(m.held.count == 1)
    }

    @Test func theSavedReadIsShownAtOnce() async throws {
        let t = seeded()
        let s = try filesServices(t, chosen: ["Documents"])
        let a = FilesModel(services: s)
        await a.appear()
        // The save is written off the main actor; write it here so the test does not race it.
        try a.index!.save(to: s.filesStorePath!)
        let b = FilesModel(services: s)
        await b.appear()
        #expect(b.index?.files.count == 2)
    }

    @Test func theOfferCountsShownOncePressedAndNeverPurchases() async throws {
        let t = seeded()
        let c = MemoryOfferCounter()
        let m = FilesModel(services: try filesServices(t, counter: c, chosen: ["Movies"]))
        await m.appear()
        m.selection = [0]
        m.showOffer(m.selectedBytes)
        #expect(m.offer == m.selectedBytes)
        #expect(c.count(.pressed) == 1 && c.count(.purchased) == 0)
        #expect(c.payload(.shown) == #"{"event":"shown"}"#)
        final class Store: @unchecked Sendable { var v: [String: Int] = [:] }
        let store = Store()
        let local = LocalOfferCounter(read: { store.v[$0] ?? 0 }, write: { store.v[$0] = $1 })
        local.record(.shown); local.record(.shown)
        #expect(local.count(.shown) == 1)
        // Turned off, the offer does not show or count.
        m.closeOffer()
        m.offerEnabled = false
        m.showOffer(10)
        #expect(m.offer == nil && c.count(.pressed) == 1)
        #expect(OortOffer.website.absoluteString == "https://oortdrive.com/?from=oortclean")
    }

    @Test func oldFilesAreReadByTheirLastChange() async throws {
        let t = seeded()
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-800 * 86_400)],
                                              ofItemAtPath: t.home + "/Documents/Old/Archive.zip")
        let m = FilesModel(services: try filesServices(t, chosen: ["Documents"]))
        await m.appear()
        m.show = .old
        #expect(m.rows.count == 1)
        #expect(m.index!.files[Int(m.rows[0])].name == "Archive.zip")
        m.oldAfter = .twoYears
        #expect(m.rows.count == 1)
    }

    @Test func aHundredThousandFilesSortAndMapQuickly() throws {
        var idx = FilesIndex()
        idx.roots = ["/Users/x/Documents"]
        idx.folders = [FilesIndex.Folder(name: "/Users/x/Documents", parent: -1, looseBytes: 0, looseFiles: 0, notEntered: .entered)]
        for d in 0..<500 { idx.folders.append(FilesIndex.Folder(name: "f\(d)", parent: 0, looseBytes: 0, looseFiles: 0, notEntered: .entered)) }
        for i in 0..<100_000 {
            idx.files.append(FileRecord(folder: Int32(1 + i % 500), name: "file \(i).mov", allocated: Int64(1 + (i * 7919) % 100_000) << 12,
                                        size: 1, modified: Int64(i) * 1_000_000_000, device: 1, inode: UInt64(i), links: 1, kind: .movie))
        }
        let t0 = Date()
        let r = FilesMap.tree(idx, selected: [1, 2, 3]) { _ in Date() }
        let ms = Date().timeIntervalSince(t0) * 1000
        #expect(r.tree.count < 6000, "\(r.tree.count) blocks")
        #expect(ms < 2000, "\(ms) ms")
    }
}
