// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// Nothing scans until the person asks (the owner, 2026-12-07; docs/SPEC.md section 2, Overview): a launch, a tab, a
// change of access or of the keep list reads nothing of the disk; one Scan reads the Overview, Junk and Apps; a Clean
// on an earlier run's result reads the rules again first. And the Overview's headline is what can go, the same number
// as Junk's headline, the Clean button and the sidebar in every state (`CanGo`). On dummy Macs only.

import Foundation
import OortCleanCore
@testable import OortCleanDev
@testable import OortCleanMenu
@testable import OortCleanUI
import Testing

/// Counts what reads the disk.
final class ReadCount: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]
    func add(_ k: String) { lock.lock(); counts[k, default: 0] += 1; lock.unlock() }
    subscript(_ k: String) -> Int { lock.lock(); defer { lock.unlock() }; return counts[k] ?? 0 }
}

@MainActor @Suite struct ScanOnRequest {
    /// A dummy Mac whose reads are counted: Junk's rules, the apps, and each Overview session that may read the disk.
    func counted(savedMap: Bool = true, kind: DummyScenario.Kind = .typical256) -> (AppModel, ReadCount, DummyDisk) {
        var sc = DummyScenario.make(kind)
        sc.savedMap = savedMap
        let d = DummyDisk(sc, clock: DummyClock(.instant))
        var s = d.services()
        let n = ReadCount()
        let junk = s.junkReport, apps = s.appsReport, session = s.session
        s.junkReport = { n.add("junk"); return try junk() }
        // A scan reads Junk rule by rule (`Services.junkReading`); that is the same one read.
        if let reading = s.junkReading { s.junkReading = { event in n.add("junk"); return try reading(event) } }
        s.appsReport = { n.add("apps"); return try apps() }
        s.session = { savedOnly in n.add(savedOnly ? "saved" : "scan"); return session!(savedOnly) }
        return (AppModel(services: s), n, d)
    }

    func settle(_ until: @MainActor () -> Bool) async {
        for _ in 0..<400 where !until() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    @Test func theDefaultIsOffAndALaunchReadsNothing() async throws {
        #expect(Prefs.scanAtOpen.defaultValue == false)
        let (m, n, _) = counted(savedMap: false)
        m.begin()
        await m.start()
        await m.refreshMap()
        #expect(n["junk"] == 0 && n["apps"] == 0 && n["scan"] == 0)
        #expect(m.overview.overview == nil && !m.overview.isScanning && m.junk.phase == .idle)
        // The free space and the volume's size are facts of the file system, read without a scan.
        #expect(m.map.free != nil && m.map.capacity != nil)
        // Showing a tab reads nothing either.
        m.select(.junk)
        m.select(.apps)
        await m.apps.appear()
        m.select(.overview)
        try await Task.sleep(for: .milliseconds(30))
        #expect(n["junk"] == 0 && n["apps"] == 0 && n["scan"] == 0)
        #expect(m.needsScan(.overview) && m.needsScan(.junk) && m.needsScan(.apps))
    }

    @Test func nothingElseStartsAReadBeforeTheFirstScan() async throws {
        let (m, n, _) = counted()
        await m.start()
        // More access, and a change of the keep or skip list, read nothing until a scan was asked for.
        await m.access.onGained?()
        await m.personalListsChanged(skipChanged: true)
        try await Task.sleep(for: .milliseconds(30))
        #expect(n["junk"] == 0 && n["apps"] == 0 && n["scan"] == 0)
    }

    @Test func oneScanFeedsTheOverviewJunkAndApps() async throws {
        let (m, n, _) = counted(savedMap: false)
        await m.start()
        await m.scan()
        await settle { m.overview.overview != nil }
        #expect(n["junk"] == 1 && n["apps"] == 1 && n["scan"] == 1)
        #expect(m.overview.overview != nil && m.junk.phase == .ready && m.apps.phase == .ready)
        #expect(!m.needsScan(.overview) && !m.needsScan(.junk) && !m.needsScan(.apps))
        m.overview.stop()
    }

    /// After the scan the person asked for, the app is idle: files changing under it start no read, no totals and no
    /// save (the lead's measurement of 2026-12-07: the old live follow redid the whole disk's totals on every batch).
    /// In both modes of "Scan when oort clean opens".
    @Test func anIdleAppFollowsNoChangeAfterItsScan() async throws {
        for atOpen in [false, true] {
            let (m, n, d) = counted(savedMap: false)
            m.overview.services.prefs.set(Prefs.scanAtOpen, atOpen)
            let started = Task { await m.start() }
            if !atOpen { await started.value; await m.scan() }
            await settle { m.overview.overview != nil && !m.overview.isScanning && m.junk.phase == .ready && (atOpen || m.apps.phase == .ready) }
            try await Task.sleep(for: .milliseconds(50))
            let builds = d.overviewBuilds, reads = (n["junk"], n["apps"], n["scan"])
            #expect(builds >= 1)
            for _ in 0..<5 { d.otherProgramWrote() }
            try await Task.sleep(for: .milliseconds(200))
            #expect(d.overviewBuilds == builds, "atOpen \(atOpen)")
            #expect(n["junk"] == reads.0 && n["apps"] == reads.1 && n["scan"] == reads.2, "atOpen \(atOpen)")
            m.overview.stop(); started.cancel()
        }
    }

    @Test func theSwitchOnReadsAtLaunchAsBefore() async throws {
        let (m, n, _) = counted()
        m.overview.services.prefs.set(Prefs.scanAtOpen, true)
        let started = Task { await m.start() }
        await settle { m.junk.phase == .ready && !m.overview.isScanning }
        #expect(n["junk"] == 1 && n["scan"] == 1)
        m.overview.stop(); started.cancel()
    }

    @Test func anEarlierRunsResultShowsWithItsAgeAndIsNeverCleanedFrom() async throws {
        let (m, n, d) = counted()
        await m.start()
        await m.refreshMap()
        #expect(n["junk"] == 0 && n["saved"] == 1)
        // The Map and Junk's figure of the earlier run, said with their age.
        #expect(m.overview.savedAt != nil && m.junk.savedAt != nil && m.junk.total > 0)
        let age = try #require(CanGo.overviewAge(m))
        #expect(age.hasPrefix("Scanned ") && age.contains("hours ago"))
        // The sidebar says the same figure as the page; the page says its age.
        #expect(CanGo.sidebar(m.junk) == Format.bytes(m.junk.total))
        // A Clean reads the rules again first and takes only what that read finds of what was ticked.
        let shown = m.junk.ticked
        await m.junk.clean(from: .overview)
        #expect(n["junk"] == 1)
        #expect(m.junk.savedAt == nil)
        guard case .freed(let o) = m.junk.step else { Issue.record("no clean: \(m.junk.step)"); return }
        let ids = Set(shown.compactMap { $0.split(separator: "\u{0}", maxSplits: 1).last.map(String.init) })
        #expect(!o.removed.isEmpty && o.removed.allSatisfy { ids.contains($0.path) })
        _ = d
    }

    @Test func eachReadIsSavedForTheNextLaunch() async throws {
        let (m, _, d) = counted(savedMap: false)
        await m.start()
        await m.scan()
        let total = m.junk.total
        m.overview.stop()
        // The next launch on the same Mac shows that read, without reading.
        let next = AppModel(services: d.services())
        next.junk.showSaved()
        #expect(next.junk.phase == .ready && next.junk.savedAt != nil && next.junk.total == total)
    }

    // MARK: one figure

    /// Every state: the Overview's headline, Junk's, the Clean button and the sidebar say the same number.
    @Test func theHeadlineTheCleanButtonAndTheSidebarCannotDisagree() async throws {
        let names = ["overview before a scan", "overview old result", "overview old result updating", "overview", "overview nothing left",
                     "overview nothing ticked", "overview without full access", "overview after a clean", "overview after done", "junk pile",
                     "junk old result"]
        for name in names {
            let st = try #require(StageStates.all.first { $0.name == name }, "no state \(name)")
            let m = await st.model()
            let j = m.junk
            let fig = CanGo.overviewFigure(m)
            if CanGo.hasResult(j) {
                if j.found == 0 {
                    #expect(fig?.text == "Nothing left", "\(name)")
                } else {
                    #expect(fig == CanGo.figure(j), "\(name): the Overview and Junk say one figure")
                    if !j.nothingTicked && j.toolBytes == 0 { #expect(fig?.value == Double(j.total), "\(name)") }
                }
                #expect(CanGo.cleanTitle(j) == (j.total > 0 ? "Clean \(Format.bytes(j.total))" : "Clean"), "\(name)")
                // The sidebar shows the same figure whenever there is one, an earlier run's included, also while it is
                // read again.
                if j.total > 0 { #expect(CanGo.sidebar(j) == Format.bytes(j.total), "\(name)") }
                else { #expect(CanGo.sidebar(j) == nil, "\(name)") }
            } else {
                // No result: never a zero or a made-up figure; the free space, said as such.
                #expect(fig?.qualifier.hasPrefix("free of") == true, "\(name)")
                #expect(fig?.value == Double(CanGo.free(m) ?? -1), "\(name)")
                #expect(CanGo.sidebar(j) == nil, "\(name)")
            }
            m.overview.stop()
        }
    }

    /// A tool's own cleanup ticked alone, never run from this app: the pile, Review and the Overview say it in the same
    /// words, never "Zero KB chosen" and never its folder's size as what goes (2026-12-09); the Clean button and the
    /// sidebar carry no figure, since the tool decides what goes.
    @Test func aToolsOwnCleanupAloneIsOneStory() async throws {
        let st = try #require(StageStates.all.first { $0.name == "junk after done" })
        let m = await st.model()
        let j = m.junk
        #expect(j.onlyToolsTicked && j.total == 0 && j.toolBytes > 0)
        let fig = CanGo.figure(j)
        #expect(fig == CanGo.toolsOnly(j.tickedToolTitles.count) && fig.text.hasSuffix(j.tickedToolTitles.count == 1 ? "tool cleanup" : "tool cleanups"))
        #expect(CanGo.reviewFigure(j) == fig)
        #expect(CanGo.overviewFigure(m) == fig)
        #expect(CanGo.cleanTitle(j) == "Clean")
        #expect(CanGo.sidebar(j) == nil)
        #expect(!j.tickedToolTitles.isEmpty)
        #expect(JunkView.toolsLine(j.tickedToolTitles, pile: true).hasPrefix(Format.list(j.tickedToolTitles)))
        // With items ticked as well, Review says what is chosen of what was found.
        let n = await (try #require(StageStates.all.first { $0.name == "junk pile" })).model()
        #expect(CanGo.reviewFigure(n.junk).qualifier == "chosen of \(Format.bytes(n.junk.found)) found")
        m.overview.stop(); n.overview.stop()
    }

    /// "This Mac's disk" says the headline's free space, and its used figure is the disk less that.
    @Test func theDisksSectionAgreesWithTheHeadline() async throws {
        for name in ["overview details", "overview without full access"] {
            let m = await (try #require(StageStates.all.first { $0.name == name })).model()
            let d = try #require(CanGo.disk(m))
            let free = try #require(CanGo.free(m)), cap = try #require(CanGo.capacity(m))
            #expect(d.capacity == cap && d.used == cap - free, "\(name)")
            #expect(d.parts.first { $0.kind == .free }?.bytes == free, "\(name)")
            #expect(d.parts.reduce(0) { $0 + $1.bytes } == cap, "\(name): the parts add up to the disk")
            m.overview.stop()
        }
    }

    /// After a removal of the person's own files, the meter's "Your files" says what the Map above it says.
    @Test func theMetersYourFilesFollowsARemoval() async throws {
        let m = await (try #require(StageStates.all.first { $0.name == "overview duplicates freed" })).model()
        guard case .freed(let o) = m.files.step else { Issue.record("not freed: \(m.files.step)"); return }
        let parts = CleanParts(flow: m.files, step: m.files.step, progress: 1)
        let before = try #require(DiskBand.from(m.map.tree).first { $0.kind == .yourFiles }?.bytes)
        let after = try #require(DiskBand.meter(m, parts).first { $0.kind == .yourFiles }?.bytes)
        #expect(after == before - o.removed.reduce(0) { $0 + $1.upTo })
        let lens = try #require(DiskBand.from(m.files.map.tree).first { $0.kind == .yourFiles }?.bytes)
        #expect(abs(after - lens) <= lens / 100, "the band \(Format.bytes(after)) and the Map \(Format.bytes(lens))")
        m.overview.stop()
    }

    @Test func theMenuBarPanelSaysTheAgeOfItsFigure() {
        #expect(ScanAge.ago(30) == "just now" && ScanAge.ago(60) == "1 minute ago" && ScanAge.ago(2 * 3600 + 5) == "2 hours ago")
        #expect(ScanAge.ago(3 * 86_400) == "3 days ago")
        #expect(MenuText.junk(3_214_000_000, scannedAgo: 7200) == "Junk: 3.21 GB can go, 2 hours ago…")
        #expect(MenuText.junk(0, scannedAgo: 7200) == "Junk: nothing to clean, 2 hours ago")
        // The summary carries the read's time, and an old read is not shown as current: it ages out by its scan's time.
        let s = MenuSummary(savedAt: 1_000_000, canGo: 1, ownFilesOffer: nil, scannedAt: 1_000_000 - 8 * 86_400)
        #expect(s.checked(now: Date(timeIntervalSince1970: 1_000_000), disk: DiskSpace(free: 10, total: 100)) == nil)
    }
}
