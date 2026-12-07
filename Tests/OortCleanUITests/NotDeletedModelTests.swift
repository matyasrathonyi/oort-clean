// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// What a person sees of an item whose delete began and could not finish (SPEC section 3 rule 8). A third review of
// the removal engine found such an item hidden: the result said it stayed in Recently removed, Recently removed did not
// list it, no figure counted it, nothing offered to free it, and it was tried again only after its clean's 7 days.
// Real engine, temporary home; a locked file (`chflags uchg`) inside a cache folder makes the delete fail.
// A later review (PR 87) found: a possibly hollow item on the keep list showed "Free now ... tries again" though the
// keep list blocks any free; the size read of what is left ignored "Don't look inside" and would cross a mount point;
// a clean with a held item and a stuck item showed two "Free now". Each test below failed before its fix.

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

    /// One clean folder and its receipt, served as an engine would, so `HeldClean.read` can be asked about any shape.
    final class ReceiptEngine: CleanEngine, @unchecked Sendable {
        let folder: String
        let r: Receipt
        init(folder: String, _ r: Receipt) { self.folder = folder; self.r = r }
        func none() -> RemovalReport {
            RemovalReport(mode: .remove, planId: "", items: [], commands: [], holdingFolder: nil, receiptPath: nil, availableBefore: nil, availableAfter: nil)
        }
        func run(_ plan: CleanPlan, mode: RemovalMode) -> RemovalReport { none() }
        func cleanFolders() -> [String] { [folder] }
        func receipt(cleanFolder: String) throws -> Receipt { r }
        func putBack(cleanFolder: String, only: Set<String>?, mode: RemovalMode) -> RemovalReport { none() }
        func freeNow(cleanFolder: String, mode: RemovalMode) -> RemovalReport { none() }
        func runAndFree(_ plan: CleanPlan) -> RemovalReport { none() }
        func finishDeletes(cleanFolder: String) -> RemovalReport { none() }
    }

    func receipt(held: [String], begun: [(String, hollow: Bool)]) -> Receipt {
        let id = ItemIdentity(device: 1, inode: 1, type: .directory, size: 1, mtimeNanos: 0)
        func entry(_ path: String, _ n: Int) -> ReceiptEntry {
            ReceiptEntry(ruleId: "user-caches", originalPath: path, parentDevice: 1, parentInode: 1, heldName: "\(n)",
                         identity: id, allocated: 1000, putBack: false)
        }
        var r = Receipt(schemaVersion: 2, cleanId: "c", planId: "p", createdAt: Date(), keepUntil: Date(),
                        entries: held.enumerated().map { entry($1, $0) }, freed: false)
        r.freedEntries = begun.enumerated().map { i, b in
            var e = entry(b.0, held.count + i)
            e.freeing = true
            e.mayBeHollow = b.hollow ? true : nil
            return e
        }
        return r
    }

    /// Finding (a): a possibly hollow item on the keep list is marked kept, so its row says the keep list and has no
    /// "Free now", and the result of a free names the keep list instead of "Free now ... tries again".
    @Test func aKeptPossiblyHollowItemSaysTheKeepList() async throws {
        let r = receipt(held: [], begun: [("/k/a", hollow: true), ("/k/b", hollow: false)])
        let lists = try PersonalLists(keep: ["/k/a", "/k/b"])
        let h = try #require(HeldClean.read(ReceiptEngine(folder: "/nowhere/c", r), kind: .junk, lists: lists).first)
        // Only the possibly hollow one is kept: a delete under its second name is finished whatever the lists say.
        #expect(h.notDeleted.map(\.kept) == [true, false])
        #expect(h.freeRow == h.notDeleted[1].id)
        let free = try #require(HeldClean.read(ReceiptEngine(folder: "/nowhere/c", r), kind: .junk, lists: PersonalLists()).first)
        #expect(free.notDeleted.map(\.kept) == [false, false])

        let t = TempHome()
        let m = JunkModel(services: try services(t))
        let kept = ItemOutcome(ruleId: "user-caches", path: "/k/a", status: .skipped,
                               reasons: [Finding("keptMayBeHollow", "On your keep list, so it is not freed.")], allocated: 1000)
        m.step = .freed(FreeOutcome(freedItems: 0, failed: [kept], expected: 0, gained: nil))
        let note = try #require(CleanParts(flow: m, step: m.step, progress: 1).note)
        #expect(note == CleanParts.keptNotDeletedLine(1))
        #expect(!note.contains("tries again") && note.contains("keep list"))
    }

    /// Finding (d): one "Free now" per clean. A clean that holds items has its own, which tries the stuck deletes too;
    /// one that holds nothing else has it on its first stuck row, never on a kept one.
    @Test func aCleanHasOneFreeNow() throws {
        let mixed = receipt(held: ["/c/held"], begun: [("/c/stuck", hollow: false), ("/c/stuck2", hollow: false)])
        let h = try #require(HeldClean.read(ReceiptEngine(folder: "/nowhere/c", mixed), kind: .junk, lists: PersonalLists()).first)
        #expect(h.entries.count == 1 && h.notDeleted.count == 2 && h.freeRow == nil)
        let alone = receipt(held: [], begun: [("/k/a", hollow: true), ("/c/stuck", hollow: false), ("/c/stuck2", hollow: false)])
        let a = try #require(HeldClean.read(ReceiptEngine(folder: "/nowhere/c", alone), kind: .junk, lists: try PersonalLists(keep: ["/k"])).first)
        #expect(a.freeRow == a.notDeleted[1].id)
    }

    /// Finding (c): the size read of what is left never enters a folder on "Don't look inside", never reads an item
    /// that is or lies in one, and never counts or enters what is on another device (a mount point).
    @Test func theSizeLeftRespectsDontLookInsideAndStaysOnItsVolume() throws {
        let t = TempHome()
        let item = t.home + "/items/0"
        t.write("items/0/a.bin", bytes: 100_000)
        t.write("items/0/inside/b.bin", bytes: 400_000)
        let original = "/Users/someone/Library/Caches/com.example.app"
        let all = try #require(HeldClean.allocatedLeft(item, original: original, skipped: { _ in false }))
        #expect(all >= 500_000)
        // A folder inside it is on the list: it is not entered.
        let skipInside = try PersonalLists(keep: [], skip: [original + "/inside"])
        let some = try #require(HeldClean.allocatedLeft(item, original: original, skipped: skipInside.isSkipped))
        #expect(some >= 100_000 && some < 400_000)
        // The item itself, or a folder above it, is on the list: nothing of it is read.
        #expect(HeldClean.allocatedLeft(item, original: original, skipped: try PersonalLists(keep: [], skip: ["/Users/someone/Library"]).isSkipped) == nil)
        // Another device than its folder's: not read. Inside, what is on another device is neither counted nor entered.
        var st = stat()
        #expect(lstat(item, &st) == 0)
        #expect(HeldClean.allocatedLeft(item, original: original, skipped: { _ in false }, device: st.st_dev &+ 1) == nil)
        #expect(HeldClean.allocatedLeft(item, original: original, skipped: { _ in false }, device: st.st_dev) == all)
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
