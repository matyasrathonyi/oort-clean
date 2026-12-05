// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The Files tab's model with the real rules, deny list and removal engine, in a temporary home folder.

import Foundation
import OortCleanCore
@testable import OortCleanUI
import Testing

func filesServices(_ t: TempHome, live: FakeLive = FakeLive(), counter: OfferCounting = MemoryOfferCounter(),
                   chosen: [String] = [], scoped: Bool = true) throws -> Services {
    var s = try services(t, live: live)
    let rules = s.rules, home = t.home
    let deny = try DenyList.loadBundled()
    s.denyList = deny
    // As the open panel leaves them: a security-scoped bookmark each. The fake bookmark is the path itself.
    s.chosenFolders = .memory(chosen.map { ChosenFolder(path: home + "/" + $0, bookmark: Data((home + "/" + $0).utf8), scoped: scoped) })
    s.openScopedBookmark = { String(decoding: $0, as: UTF8.self) }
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

    /// Launch and the Files tab raise no prompt: a remembered folder in a place macOS guards is opened at launch only
    /// through the open panel's security-scoped bookmark. Without one it waits for a press, and nothing inside it is
    /// opened, not even the probe that would make macOS ask.
    @Test func aRememberedGuardedFolderIsNotOpenedAtLaunchWithoutItsBookmark() async throws {
        let t = seeded()
        var s = try filesServices(t, chosen: ["Documents", "Movies"], scoped: false)
        let probes = Locked<[String]>([])
        s.canOpenFolder = { p in probes.with { $0.append(p) }; return true }
        let opened = Locked<[String]>([])
        let home = t.home
        let token = FolderOpens.listen { p in if p.hasPrefix(home + "/") { opened.with { $0.append(p) } } }
        defer { FolderOpens.stopListening(token) }
        let m = FilesModel(services: s)
        await m.appear()
        #expect(m.folders.first { $0.name == "Documents" }?.status == .askAgain)
        #expect(m.index?.roots == [t.home + "/Movies"])
        #expect(probes.value.isEmpty)
        #expect(!opened.value.contains { $0.hasPrefix(t.home + "/Documents") })
        #expect(opened.value.contains { $0.hasPrefix(t.home + "/Movies") })
        // The press reads it, and only then.
        await m.press(t.home + "/Documents")
        #expect(probes.value == [t.home + "/Documents"])
        if case .read = m.folders.first(where: { $0.name == "Documents" })?.status {} else { Issue.record("Documents not read") }
        #expect(Set(m.index?.roots ?? []) == [t.home + "/Documents", t.home + "/Movies"])
    }

    @Test func aRememberedGuardedFolderOpensThroughItsScopedBookmark() async throws {
        let t = seeded()
        var s = try filesServices(t, chosen: ["Documents"], scoped: true)
        let used = Locked<Int>(0)
        s.openScopedBookmark = { d in used.with { $0 += 1 }; return String(decoding: d, as: UTF8.self) }
        let m = FilesModel(services: s)
        await m.appear()
        #expect(used.value == 1)
        #expect(m.index?.roots == [t.home + "/Documents"])
        // A bookmark that cannot be used: the folder waits for a press instead.
        var s2 = try filesServices(t, chosen: ["Documents"], scoped: true)
        s2.openScopedBookmark = { _ in nil }
        let m2 = FilesModel(services: s2)
        await m2.appear()
        #expect(m2.folders.first { $0.name == "Documents" }?.status == .askAgain)
        #expect(m2.index == nil)
    }

    /// Pressing Desktop, Documents or Downloads opens the system's open panel at that folder before anything is
    /// opened; what the panel returns is saved with its scoped bookmark.
    @Test func pressingAGuardedFolderOpensThePanelFirst() async throws {
        let t = seeded()
        var s = try filesServices(t)
        let probes = Locked<[String]>([])
        s.canOpenFolder = { p in probes.with { $0.append(p) }; return true }
        let m = FilesModel(services: s)
        var asked: [String?] = []
        m.openPanel = { at in asked.append(at); return nil }
        await m.press(t.home + "/Documents")
        #expect(asked == [t.home + "/Documents"])
        #expect(probes.value.isEmpty && m.index == nil)
        m.openPanel = { at in ChosenFolder(path: at!, bookmark: Data(at!.utf8), scoped: true) }
        await m.press(t.home + "/Documents")
        #expect(s.chosenFolders.load().first?.scoped == true)
        #expect(m.index?.roots == [t.home + "/Documents"])
        // Movies is not guarded: no panel, read at once.
        m.openPanel = { _ in Issue.record("panel for Movies"); return nil }
        await m.press(t.home + "/Movies")
        #expect(m.index?.roots.count == 2)
    }

    /// Simple first: the headline figure is the detailed list's total with "Old".
    @Test func theHeadlineEqualsTheOldListsTotal() async throws {
        let t = seeded()
        let m = FilesModel(services: try filesServices(t, chosen: ["Documents", "Movies", "Downloads"]))
        await m.appear()
        m.show = .old
        #expect(m.rowsBytes == m.oldBytes)
        m.show = .largest
        #expect(m.rowsBytes == m.index!.files.reduce(0) { $0 + $1.allocated })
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

    /// With "Keep removed things for 7 days" on: held, put back, freed.
    @Test func removeKeepPutBackAndFreeThroughTheEngine() async throws {
        let t = seeded()
        let m = FilesModel(services: try filesServices(t, chosen: ["Documents", "Movies"]))
        m.services.keepsRemoved = true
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
        await m.done()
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
        s.keepsRemoved = true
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

/// A value shared with a closure that may run on another thread.
final class Locked<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var v: T
    init(_ v: T) { self.v = v }
    var value: T { lock.lock(); defer { lock.unlock() }; return v }
    func with(_ f: (inout T) -> Void) { lock.lock(); f(&v); lock.unlock() }
}

@MainActor @Suite struct OwnFilesReview {
    func seeded() -> TempHome {
        let t = TempHome()
        t.write("Movies/Holiday.mov", bytes: 6 << 20)
        return t
    }

    /// A person's own files always pass their review before the irreversible press (SPEC rule 8): no press removes
    /// them without the review shown, and the review says once that this cannot be undone.
    @Test func ownFilesAlwaysPassTheReview() async throws {
        let t = seeded()
        let m = FilesModel(services: try filesServices(t, chosen: ["Movies"]))
        await m.appear()
        let row = try #require(m.rows.first)
        let p = m.path(row: row)
        m.selection = [row]
        await m.confirmClean()
        #expect(m.step == .none && FileManager.default.fileExists(atPath: p))
        m.askToRemove()
        guard case .confirming(let plan) = m.step else { Issue.record("no review: \(m.step)"); return }
        #expect(m.reviewSentence(plan).hasSuffix("This cannot be undone."))
        await m.confirmClean()
        guard case .freed(let o) = m.step else { Issue.record("not freed: \(m.step)"); return }
        #expect(o.freedItems == 1 && !FileManager.default.fileExists(atPath: p))
        #expect(m.held.isEmpty)
    }
}
