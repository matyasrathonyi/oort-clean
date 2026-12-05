// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// Every control of Settings changes what the app does, at once, as docs/SPEC.md section 9 says; "Reset to defaults"
// puts each section back; a malformed stored value reads as the default. On dummy Macs, whose preferences are in
// memory, never this Mac's.

import AppKit
import OortCleanCore
@testable import OortCleanDev
@testable import OortCleanUI
import SwiftUI
import Testing

@MainActor @Suite struct SettingsControls {
    func model(_ name: String = "settings") async throws -> AppModel {
        let s = try #require(StageStates.all.first { $0.name == name })
        return await s.model()
    }

    func rule(_ m: AppModel, _ id: String) throws -> SettingsModel.RuleChoice {
        try #require(m.settings.junkRules.flatMap(\.rules).first { $0.id == id }, "no rule \(id)")
    }

    // MARK: Cleaning

    @Test func neverTickingARuleUnticksItsItemsAtOnceAndOtherTicksStay() async throws {
        let m = try await model()
        let r = try rule(m, "xcode-derived-data")
        #expect(m.settings.ticksByDefault(r))
        let theirs = Set(m.junk.report?.groups.first { $0.ruleId == r.id }?.items.map(JunkModel.key) ?? [])
        #expect(!theirs.isEmpty && !m.junk.ticked.isDisjoint(with: theirs))
        let others = m.junk.ticked.subtracting(theirs)
        m.settings.setTicksByDefault(r, false)
        #expect(m.junk.ticked.isDisjoint(with: theirs), "the rule's items stayed ticked")
        #expect(m.junk.ticked == others, "another rule's ticks changed")
        #expect(m.junk.services.prefs.get(Prefs.junkTicks) == [r.id: false])
        // A new read ticks by the person's default too.
        await m.junk.scan()
        #expect(m.junk.ticked.isDisjoint(with: theirs))
        // Reset: the rule's own default again, and nothing stored.
        m.settings.resetCleaning()
        #expect(!m.junk.ticked.isDisjoint(with: theirs))
        #expect(m.junk.services.prefs.raw(Prefs.junkTicks.key) == nil)
    }

    @Test func aRuleOfThePersonsOwnFilesCannotBeTickedByDefault() async throws {
        let m = try await model()
        let r = SettingsModel.RuleChoice(id: "old-installers", group: "Old installers", title: "Old installers", ruleDefault: false, why: "")
        m.settings.setTicksByDefault(r, true)
        #expect(!m.settings.ticksByDefault(r))
        #expect(m.junk.services.prefs.get(Prefs.junkTicks)["old-installers"] == nil)
    }

    @Test func askBeforeEveryCleanShowsTheListInsteadOfCleaning() async throws {
        let m = try await model("junk pile")
        m.settings.setAskBeforeClean(true)
        let before = m.junk.total
        await m.junk.clean(from: .overview)
        guard case .confirming = m.junk.step else { Issue.record("no list was shown: \(m.junk.step)"); return }
        #expect(m.junk.origin == .overview, "the list shows where Clean was pressed")
        #expect(m.junk.total == before && m.junk.held.isEmpty, "something was removed before the list")
        m.junk.cancel()
        // Off: one press cleans, as before.
        m.settings.setAskBeforeClean(false)
        await m.junk.clean(from: .junk)
        if case .confirming = m.junk.step { Issue.record("the list showed with the switch off") }
    }

    @Test func keepRemovedOnHoldsAndFreeNowFreesEverythingHeld() async throws {
        let m = try await model("junk pile")
        m.keepsRemoved = true
        await m.junk.clean(from: .junk)
        await m.junk.done()
        await m.settings.readHeld()
        #expect(m.settings.heldBytes > 0)
        await m.settings.freeAllHeld()
        await m.settings.readHeld()
        #expect(m.settings.heldBytes == 0)
    }

    // MARK: Files

    @Test func largeMeansHidesSmallerFilesFromTheLargestListOnly() async throws {
        let m = try await model("files map")
        let idx = try #require(m.files.index)
        let all = m.files.rows.count
        let sizes = m.files.rows.map { idx.files[Int($0)].allocated }
        m.settings.setLargeMinMB(100)
        #expect(m.files.rows.count == sizes.filter { $0 >= 100 << 20 }.count)
        #expect(m.files.rows.allSatisfy { idx.files[Int($0)].allocated >= 100 << 20 })
        #expect(m.files.services.prefs.get(Prefs.largeMinMB) == 100)
        m.settings.resetFiles()
        #expect(m.files.rows.count == all)
        #expect(m.files.services.prefs.raw(Prefs.largeMinMB.key) == nil)
    }

    @Test func oldMeansIsKeptAndTheDetailsSegmentsChangeTheSameChoice() async throws {
        let m = try await model("files map")
        m.settings.setOldAfterDays(730)
        #expect(m.files.oldAfter == .twoYears && m.files.services.prefs.get(Prefs.oldAfterDays) == 730)
        m.files.oldAfter = .halfYear
        #expect(m.settings.oldAfterDays == 182 && m.files.services.prefs.get(Prefs.oldAfterDays) == 182)
        // A new Files model on the same preferences starts from the choice.
        let again = FilesModel(services: m.files.services)
        #expect(again.oldAfter == .halfYear)
    }

    @Test func hiddenFilesAreAPathWithADotBelowTheChosenFolder() {
        #expect(FilesModel.isHidden("/Users/me/Movies/.cache/a.mov", roots: ["/Users/me/Movies"]))
        #expect(FilesModel.isHidden("/Users/me/Movies/.a.mov", roots: ["/Users/me/Movies"]))
        #expect(!FilesModel.isHidden("/Users/me/Movies/a.mov", roots: ["/Users/me/Movies"]))
        // The chosen folder itself may have a dot in its path: only what is below it counts.
        #expect(!FilesModel.isHidden("/Users/me/.work/clips/a.mov", roots: ["/Users/me/.work"]))
    }

    @Test func duplicatesFromLeavesSmallerCopiesOut() async throws {
        // The dummy Mac's copies are all over 1 GB: two made-up groups, 5 MB and 50 MB, show the filter.
        let d = DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant))
        var s = d.services()
        func copy(_ p: String, _ n: Int64) -> DuplicateCopy {
            DuplicateCopy(path: DummyDisk.home + p, identity: ItemIdentity(device: 1, inode: UInt64(p.hashValue & 0xFFFF), type: .file, size: n, mtimeNanos: 0),
                          allocated: n, privateBytes: n, created: Date(), modified: Date(), sharesSpace: false)
        }
        let mb: Int64 = 1 << 20
        let small = DuplicateGroup(id: "small", size: 5 * mb, copies: [copy("/Movies/s1", 5 * mb), copy("/Movies/s2", 5 * mb)], sharesSpace: false)
        let big = DuplicateGroup(id: "big", size: 50 * mb, copies: [copy("/Movies/b1", 50 * mb), copy("/Movies/b2", 50 * mb)], sharesSpace: false)
        s.findDuplicates = { idx, _ in
            DuplicateReport(roots: idx.roots, minSize: mb, groups: [big, small], compared: 4, bytesRead: 0, skipped: .init(), cancelled: false, seconds: 0)
        }
        let m = AppModel(services: s)
        await m.files.appear()
        await m.files.showDuplicates()
        #expect(m.files.dupes?.report?.groups.map(\.id) == ["big", "small"])
        m.settings.setDuplicatesMinMB(10)
        #expect(m.files.dupes == nil, "the open Duplicates were not closed for the new size")
        await m.files.showDuplicates()
        #expect(m.files.dupes?.report?.groups.map(\.id) == ["big"])
        #expect(m.files.dupes?.report?.minSize == 10 * mb)
    }

    // MARK: Scanning, appearance, agents, oort

    @Test func scanningSwitchesAreKeptAndSavedMapOffForgets() async throws {
        let m = try await model()
        final class Calls: @unchecked Sendable { var v: [Bool] = [] }
        let calls = Calls()
        var s = m.junk.services
        s.forgetScans = { calls.v.append($0) }
        // The services are a value: the model under test gets the counting one.
        let app = AppModel(services: s)
        app.settings.setKeepSavedMap(false)
        #expect(calls.v == [false] && app.settings.scanNote != nil)
        app.settings.forgetScans()
        #expect(calls.v == [false, true])
        app.settings.setScanAtOpen(false)
        #expect(s.prefs.get(Prefs.scanAtOpen) == false)
        app.settings.resetScanning()
        #expect(s.prefs.get(Prefs.scanAtOpen) && s.prefs.get(Prefs.keepSavedMap))
    }

    @Test func scanAtOpenOffLeavesJunkUnreadUntilItsTabIsShown() async throws {
        let d = DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant))
        let s = d.services()
        s.prefs.set(Prefs.scanAtOpen, false)
        let m = AppModel(services: s)
        await m.junk.freeExpired()
        #expect(m.junk.phase == .idle)
        m.select(.junk)
        for _ in 0..<200 where m.junk.phase != .ready { await Task.yield() }
        try await Task.sleep(for: .milliseconds(50))
        #expect(m.junk.phase == .ready)
    }

    @Test func theLookIsKeptAndHandedToTheApp() async throws {
        let m = try await model()
        var seen: [Int] = []
        m.settings.applyAppearance = { seen.append($0) }
        m.settings.setAppearance(2)
        #expect(seen == [2] && m.junk.services.prefs.get(Prefs.appearance) == 2)
        #expect(SettingsModel.nsAppearance(2)?.name == .darkAqua && SettingsModel.nsAppearance(1)?.name == .aqua)
        #expect(SettingsModel.nsAppearance(0) == nil)
        m.settings.resetAppearance()
        #expect(seen == [2, 0])
    }

    @Test func agentsAndOfferSwitchesAndTheCounts() async throws {
        let m = try await model()
        m.settings.setAgentsAnswer(false)
        #expect(!m.junk.services.prefs.get(Prefs.agentsAnswer))
        m.settings.resetAgents()
        #expect(m.junk.services.prefs.get(Prefs.agentsAnswer))
        m.settings.setOffer(false)
        #expect(!m.files.offerEnabled && !m.files.services.prefs.get(Prefs.showOortOffer))
        m.settings.resetOort()
        #expect(m.files.offerEnabled)
        m.files.services.offerCounter.record(.shown)
        m.files.services.offerCounter.record(.pressed)
        m.settings.readCounts()
        #expect(m.settings.countsLine == "Shown once, pressed once.")
        m.settings.resetCounts()
        #expect(m.settings.countsLine == "Shown never, pressed never.")
    }

    @Test func theLocalCounterSetsItsCountsToZero() {
        final class Box: @unchecked Sendable { var v: [String: Int] = [:] }
        let b = Box()
        let c = LocalOfferCounter(read: { b.v[$0] ?? 0 }, write: { b.v[$0] = $1 })
        c.record(.shown); c.record(.pressed); c.record(.pressed)
        #expect(c.count(.pressed) == 2)
        c.reset()
        #expect(OfferEvent.allCases.allSatisfy { c.count($0) == 0 })
    }

    // MARK: Never touch, defaults, malformed values

    @Test func neverTouchThisFromARowLandsOnTheKeepList() async throws {
        let m = try await model("junk pile")
        let item = try #require(m.junk.report?.groups.flatMap(\.items).first)
        m.neverTouch(item.path)
        #expect(m.settings.lists.lists.keep.contains(PersonalListsModel.resolved(item.path)))
    }

    @Test func everyPreferenceStartsAtItsDefaultAndMalformedValuesReadAsIt() async throws {
        let d = DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant))
        let s = d.services()
        for k in Prefs.allKeys { s.prefs.setRaw(k, "not a value") }
        let m = AppModel(services: s)
        let st = m.settings!
        #expect(!m.keepsRemoved && !st.askBeforeClean && st.junkTicks.isEmpty)
        #expect(st.largeMinMB == 1 && st.oldAfterDays == 365 && st.duplicatesMinMB == 1 && st.listsHidden)
        #expect(st.scanAtOpen && st.keepSavedMap && st.appearance == 0 && st.agentsAnswer && m.files.offerEnabled)
        #expect(!st.cleaningChanged && !st.filesChanged && !st.scanningChanged && !st.appearanceChanged && !st.agentsChanged && !st.oortChanged)
    }

    @Test func everySectionResetsToItsDefaults() async throws {
        let m = try await model()
        let st = m.settings!
        m.keepsRemoved = true; st.setAskBeforeClean(true)
        st.setLargeMinMB(10); st.setOldAfterDays(182); st.setDuplicatesMinMB(10); st.setListsHidden(false)
        st.setScanAtOpen(false); st.setKeepSavedMap(false); st.setAppearance(1); st.setAgentsAnswer(false); st.setOffer(false)
        #expect(st.cleaningChanged && st.filesChanged && st.scanningChanged && st.appearanceChanged && st.agentsChanged && st.oortChanged)
        st.resetCleaning(); st.resetFiles(); st.resetScanning(); st.resetAppearance(); st.resetAgents(); st.resetOort()
        #expect(!st.cleaningChanged && !st.filesChanged && !st.scanningChanged && !st.appearanceChanged && !st.agentsChanged && !st.oortChanged)
        for k in Prefs.allKeys { #expect(m.junk.services.prefs.raw(k) == nil, "\(k) still stored after reset") }
    }

    @Test func theSignatureLineReadsWithoutTheNetwork() {
        // The test runner's own bundle: some line comes back, and nothing throws.
        let line = SettingsModel.signatureLine(Bundle.main.bundleURL)
        #expect(!line.isEmpty)
        #expect(SettingsModel.signatureLine(URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)")) == "This copy could not be read.")
    }
}
