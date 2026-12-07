// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// What a person sees of an item whose delete began and could not finish (SPEC section 3 rule 8). A third review of
// the removal engine found such an item hidden: the result said it stayed in Recently removed, Recently removed did not
// list it, no figure counted it, nothing offered to free it, and it was tried again only after its clean's 7 days.
// Real engine, temporary home; a locked file (`chflags uchg`) inside a cache folder makes the delete fail.

import Darwin
import Foundation
@testable import OortCleanCore
@testable import OortCleanUI
import Testing

@MainActor @Suite struct NotDeletedModelTests {
    /// Unlocks every locked file under the temporary home, so it can be removed.
    func unlockAll(_ t: TempHome) {
        guard let en = FileManager.default.enumerator(atPath: t.root) else { return }
        while let rel = en.nextObject() as? String {
            if (rel as NSString).lastPathComponent.hasPrefix("locked") { chflags(t.root + "/" + rel, 0) }
        }
    }

    func lockedHome() -> (TempHome, String) {
        let t = TempHome()
        t.write("Library/Caches/com.example.browser/cache.db", bytes: 300_000)
        let locked = t.write("Library/Caches/com.example.browser/locked.db", bytes: 40_000)
        chflags(locked, UInt32(UF_IMMUTABLE))
        return (t, locked)
    }

    func cleaned(_ t: TempHome, now: Date = Date()) async throws -> JunkModel {
        let m = JunkModel(services: try services(t, now: now))
        await m.scan()
        m.askToClean()
        await m.confirmClean()
        return m
    }

    @Test func aDeleteThatCouldNotFinishIsListedCountedAndTriedAgain() async throws {
        let (t, _) = lockedHome()
        defer { unlockAll(t) }
        let m = try await cleaned(t)
        guard case .freed = m.step else { Issue.record("not freed: \(m.step)"); return }
        // The result line says what happened, and never that it stays held.
        let note = try #require(CleanParts(flow: m, step: m.step, progress: 1).note)
        #expect(note.contains(CleanParts.notDeletedLine(1)))
        #expect(!note.contains("could not be deleted or put back"))
        // Recently removed lists the clean, with the item that could not finish and its size; nothing to put back.
        let h = try #require(m.held.first)
        #expect(m.held.count == 1 && h.entries.isEmpty && h.bytes == 0)
        #expect(h.notDeleted.map(\.originalPath) == [t.home + "/Library/Caches/com.example.browser"])
        // Its size is what is left of it: the cache file was deleted, the locked file (40 KB) was not.
        #expect(h.notDeletedBytes > 0 && h.notDeletedBytes < 300_000)

        // At the next launch, its clean's 7 days not over, the delete is tried once more. Still locked: still listed,
        // nothing said, nothing freed at launch.
        let lines = { try Receipt.lines(FileManager.default.contents(atPath: h.folder + "/" + Receipt.logFileName)!).filter { $0.t == .notDeleted }.count }
        let before = try lines()
        let launch = JunkModel(services: try services(t, now: Date().addingTimeInterval(86_400)))
        await launch.freeExpired()
        #expect(try lines() == before + 1)
        #expect(launch.freedAtLaunch.isEmpty && launch.held.first?.notDeleted.count == 1 && launch.step == .none)

        // "Free now" on its row tries again: it fails and says so, once.
        await launch.freeNow(h.folder, onlyNotDeleted: true)
        #expect(try lines() == before + 2)
        #expect(CleanParts(flow: launch, step: launch.step, progress: 1).note?.contains(CleanParts.notDeletedLine(1)) == true)

        // Unlocked, the next launch frees it, a day after the clean.
        unlockAll(t)
        let next = JunkModel(services: try services(t, now: Date().addingTimeInterval(2 * 86_400)))
        await next.freeExpired()
        #expect(next.held.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: h.folder + "/" + Receipt.itemsFolder).isEmpty)
        #expect(!t.exists("Library/Caches/com.example.browser"))
    }

    /// Held beside one that could not finish (the Settings switch on): its row's "Free now" tries only that one, and
    /// the launch pass before the 7 days frees nothing held.
    @Test func tryingAgainLeavesWhatIsHeld() async throws {
        let (t, _) = lockedHome()
        defer { unlockAll(t) }
        t.write("Library/Caches/com.example.music/art.bin", bytes: 200_000)
        let m = JunkModel(services: try services(t))
        m.services.keepsRemoved = true
        await m.scan()
        m.askToClean()
        await m.confirmClean()
        await m.done()
        let h = try #require(m.held.first)
        let e = try #require(try services(t).engine(false) as? RemovalEngine)
        let browser = try #require(e.receipt(cleanFolder: h.folder).entries.first { $0.originalPath.hasSuffix("com.example.browser") })
        _ = try e.withRemovalLock { e.freeHeld(cleanFolder: h.folder, mode: .remove, only: [browser.heldName]) }.get()
        await m.loadHeld()
        let now = try #require(m.held.first)
        #expect(now.entries.count == 1 && now.notDeleted.count == 1)
        let launch = JunkModel(services: try services(t, now: Date().addingTimeInterval(86_400)))
        await launch.freeExpired()
        #expect(launch.held.first?.entries.count == 1 && launch.held.first?.notDeleted.count == 1)
        unlockAll(t)
        await launch.freeNow(h.folder, onlyNotDeleted: true)
        #expect(launch.held.first?.entries.count == 1 && launch.held.first?.notDeleted.isEmpty == true)
        #expect(t.exists("Library/Caches/com.example.music") == false)  // held, not at its place
        await launch.putBack(try #require(launch.held.first))
        #expect(t.exists("Library/Caches/com.example.music/art.bin"))
    }

    /// The tab a clean belongs to is read from every entry, so a Files clean whose only item could not finish deleting
    /// stays in Files, not in Junk.
    @Test func aCleanThatHoldsNothingKeepsItsTab() throws {
        let id = ItemIdentity(device: 1, inode: 1, type: .file, size: 1, mtimeNanos: 0)
        var r = Receipt(schemaVersion: 2, cleanId: "c", planId: "p", createdAt: Date(), keepUntil: Date(), entries: [], freed: false)
        r.freedEntries = [ReceiptEntry(ruleId: HeldClean.ownFilesRule, originalPath: "/x", parentDevice: 1, parentInode: 1, heldName: "0",
                                       identity: id, allocated: 1, putBack: false, freeing: true)]
        #expect(HeldClean.kind(r) == .files)
    }
}
