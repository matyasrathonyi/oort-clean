// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The Dev build's dummy mode: it never reaches the file system or the core's engine, its figures stay consistent
// through a clean, a put-back and freeing, and every scenario loads.

import Foundation
import OortCleanCore
@testable import OortCleanDev
@testable import OortCleanUI
import SwiftUI
import Testing

let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// Strips `//` comments, so a word in a comment does not count as a call.
func code(_ text: String) -> String {
    text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> Substring in
        guard let r = line.range(of: "//") else { return line }
        return line[..<r.lowerBound]
    }.joined(separator: "\n")
}

@Suite struct DummyCannotTouchTheDisk {
    /// The words that would reach a real file, process, preference or the network. None may appear in the dummy's code.
    static let forbidden = [
        "RemovalEngine", "OverviewSession", "Scanner", "Matcher", "ProcessCommandRunner", "ProcessSnapshot", "PrivateSize",
        "VolumeFacts.read", "SnapshotList.read", "FileManager", "FileHandle", "IndexStore", "LastOpened", "NSWorkspace",
        "URLSession", "Process(", "Services.live", "UserDefaults", "Bundle.", "fopen", "open(", "unlink", "rename(", "rmdir",
        "contentsOf", "write(to", "EngineConfiguration", "ProtectedPlaces", "OortOffer.installedURL", "RuleLoader", "DenyList.load",
        "AppsReader", "LaunchServicesLookup", "AppRuleLoader", "AppBundleReader", "AppsRemoval", "DuplicateFinder(", "sameEdges",
        "FilesScanner", "CleanJournal", "JournalRun",
    ]

    @Test func theDummyCodeNamesNothingReal() throws {
        let dir = repo.appendingPathComponent("Sources/OortCleanDev/Dummy")
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".swift") }
        #expect(files.count >= 4)
        for f in files {
            let text = code(try String(contentsOf: dir.appendingPathComponent(f), encoding: .utf8))
            for w in Self.forbidden { #expect(!text.contains(w), "\(f) names \(w)") }
        }
    }

    @Test func theServicesAreTheFakes() throws {
        let s = DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant)).services()
        let engine = try s.engine(true), files = try s.filesEngine(["/"], true), session = s.session?(false)
        #expect(engine is DummyEngine && !(engine is RemovalEngine))
        #expect(files is DummyEngine && !(files is RemovalEngine))
        #expect(session is DummySession && !(session is OverviewSession))
        session?.cancel()
        // The home sits under a file, so no folder can exist there.
        #expect(s.home.hasPrefix("/dev/null/"))
        #expect(s.filesStorePath == nil)
        // These answer from the made-up disk: a real call on a path that cannot exist would say no.
        #expect(s.canOpenFolder(s.home + "/Downloads"))
        #expect(!s.filesRead([s.home + "/Downloads"], FilesScanOptions()).files.isEmpty)
        #expect(s.freeSpace() != nil)
    }

    /// The whole flow, Junk and Files, while every folder the core's scanners and matcher open is listened to.
    @MainActor @Test func aWholeFlowOpensNoFolder() async throws {
        let opened = Opened()
        let token = FolderOpens.listen { p in opened.add(p) }
        defer { FolderOpens.stopListening(token) }
        let disk = DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant))
        let m = AppModel(services: disk.services())
        await m.junk.freeExpired()
        await m.junk.scan()
        m.junk.askToClean()
        await m.junk.confirmClean()
        await m.junk.freeNowAfterClean()
        await m.files.appear()
        m.files.selection = Set(m.files.rows.prefix(1))
        m.files.askToRemove()
        await m.files.confirmClean()
        if let h = m.files.held.first { await m.files.putBack(h) }
        await m.apps.scan()
        if let a = m.apps.report?.apps.first(where: { !$0.running }) {
            await m.apps.openPage(a)
            m.apps.askToRemoveApp()
            await m.apps.confirmClean()
        }
        #expect(opened.all.isEmpty)
    }
}

final class Opened: @unchecked Sendable {
    private let lock = NSLock()
    private var paths: [String] = []
    func add(_ p: String) { lock.lock(); paths.append(p); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return paths }
}

@Suite struct DummyDiskStaysConsistent {
    /// The Map's whole-disk block is everything in use in the container, held items included.
    func checkMap(_ d: DummyDisk) {
        let (o, f) = d.overview()
        let t = MapAdapter.tree(overview: o, folders: f, facts: MapFacts(held: d.heldBytes))
        #expect(t.bytes == o.volume.containerUsed)
        #expect(o.used + o.volume.available + d.scenario.otherVolumes == d.scenario.capacity)
        #expect(o.named == o.bands[0].parts.reduce(0) { $0 + ($1.bytes ?? 0) })
    }

    /// The default (the owner, 2026-12-05): one press frees the space, and nothing more is held.
    @MainActor @Test func aCleanFreesAtOnce() async throws {
        let d = DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant))
        let m = AppModel(services: d.services())
        await m.junk.loadHeld()
        let held0 = d.heldBytes, heldCount = m.junk.held.count
        await m.junk.scan()
        m.junk.tickedCommands = []
        let total = m.junk.total, free0 = d.available
        #expect(total > 0)
        await m.junk.clean(from: .junk)
        guard case .freed(let o) = m.junk.step else { Issue.record("not freed: \(m.junk.step)"); return }
        #expect(o.expected == total && o.gained == total)
        #expect(d.available == free0 + total)
        #expect(d.heldBytes == held0 && m.junk.held.count == heldCount)
        checkMap(d)
    }

    /// Each tab shows only its own clean (the owner's screenshot of 2026-12-05 showed the Overview saying "Moved to
    /// Recently removed" over the Map while a Junk clean waited): a clean started in Junk is no state of the Overview,
    /// and the reverse.
    @MainActor @Test func eachTabShowsOnlyItsOwnClean() async throws {
        let d = DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant))
        let m = AppModel(services: d.services())
        await m.junk.scan()
        m.junk.tickedCommands = []
        await m.junk.clean(from: .junk)
        #expect(m.junk.step(on: .junk) != .none)
        #expect(m.junk.step(on: .overview) == .none)
        await m.junk.done()
        m.junk.toggleGroup(try #require(m.junk.report?.groups.first { m.junk.foundBytes($0) > 0 }))
        #expect(m.junk.canClean)
        await m.junk.clean(from: .overview)
        #expect(m.junk.step(on: .overview) != .none)
        #expect(m.junk.step(on: .junk) == .none)
    }

    /// The Settings switch on: the clean holds, then frees or puts back.
    @MainActor @Test func cleanKeepFreeAndPutBack() async throws {
        let d = DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant))
        let m = AppModel(services: d.services())
        m.keepsRemoved = true
        checkMap(d)
        await m.junk.loadHeld()
        let heldAtStart = d.heldBytes
        #expect(m.junk.held.count == 1)
        let free0 = d.available, used0 = d.used
        await m.junk.scan()
        // Owner commands free space at once and cannot be put back; they have their own test.
        m.junk.tickedCommands = []
        let found0 = m.junk.found
        let total = m.junk.total
        #expect(total > 0)
        m.junk.askToClean()
        guard case .confirming(let plan) = m.junk.step else { Issue.record("no review"); return }
        #expect(m.junk.bytes(of: plan) == total)
        await m.junk.confirmClean()
        guard case .cleaned(let moved) = m.junk.step else { Issue.record("no result"); return }
        // Moving frees nothing yet: the items are held on the same disk.
        #expect(moved.movedBytes == total)
        #expect(d.available == free0 && d.used == used0)
        #expect(d.heldBytes == heldAtStart + total)
        #expect(m.junk.held.count == 2)
        checkMap(d)
        // Keep: Junk scans again and no longer finds what moved.
        await m.junk.done()
        #expect(m.junk.found == found0 - total)
        // Free the newest clean: the space comes back, exactly.
        let newest = try #require(m.junk.held.first)
        await m.junk.freeNow(newest.folder)
        guard case .freed(let f) = m.junk.step else { Issue.record("not freed"); return }
        #expect(f.gained == total)
        #expect(f.expected == total)
        #expect(f.freeAfter == free0 + total)
        #expect(d.available == free0 + total && d.used == used0 - total)
        #expect(d.heldBytes == heldAtStart)
        checkMap(d)
        // Put back the clean that was there at the start: every item returns, Junk finds it again.
        let old = try #require(m.junk.held.first)
        await m.junk.putBack(old)
        #expect(d.heldBytes == 0)
        #expect(m.junk.held.isEmpty)
        #expect(m.junk.found == found0 - total + old.bytes)
        #expect(d.available == free0 + total)
        checkMap(d)
    }

    @MainActor @Test func filesRemoveAndPutBack() async throws {
        let d = DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant))
        let m = AppModel(services: d.services())
        m.keepsRemoved = true
        await m.files.appear()
        let roots: Set<String> = Set(m.files.index?.roots ?? [])
        let wanted: Set<String> = [DummyDisk.home + "/Downloads", DummyDisk.home + "/Movies"]
        #expect(roots.isSuperset(of: wanted))
        let first = try #require(m.files.rows.first)
        let path = m.files.path(row: first)
        let bytes = d.bytes(under: path)
        m.files.selection = [first]
        m.files.askToRemove()
        await m.files.confirmClean()
        #expect(!d.contains(path))
        #expect(d.heldBytes == DummyScenario.make(.typical256).held.flatMap(\.leaves).reduce(0) { $0 + $1.bytes } + bytes)
        let h = try #require(m.files.held.first)
        #expect(h.entries.map(\.originalPath) == [path])
        await m.files.putBack(h)
        #expect(d.contains(path))
        #expect(m.files.held.isEmpty)
        checkMap(d)
    }

    @MainActor @Test func duplicatesRemoveACopyAndKeepTheOther() async throws {
        let d = DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant))
        let m = AppModel(services: d.services())
        await m.files.appear()
        await m.files.open(.duplicates)
        let r = try #require(m.files.dupes?.report)
        #expect(r.groups.count == 2)
        #expect(m.files.dupes?.ticked.isEmpty == true)
        // The copy in Movies keeps; the one in Downloads goes.
        let g = try #require(r.groups.first { $0.copies.contains { $0.path.hasSuffix("Holiday footage.mov") } })
        #expect(g.keepsByDefault == DummyDisk.home + "/Movies/Holiday footage.mov")
        let gone = g.copies[1].path
        m.files.toggleDuplicate(gone)
        m.files.askToRemoveDuplicates()
        await m.files.confirmClean()
        #expect(!d.contains(gone) && d.contains(g.keepsByDefault))
        #expect(m.files.dupes?.report?.groups.count == 1)
        // A plan that names a copy in the same plan as the one that stays is refused, as by the real engine.
        let other = try #require(m.files.dupes?.report?.groups.first)
        let a = other.copies[0], b = other.copies[1]
        let plan = CleanPlan(rulesVersion: "t", denyListVersion: "", home: DummyDisk.home, items: [
            PlanItem(ruleId: "own-files", path: a.path, identity: a.identity, allocated: a.allocated, keeps: KeptCopy(path: b.path, identity: b.identity)),
            PlanItem(ruleId: "own-files", path: b.path, identity: b.identity, allocated: b.allocated, keeps: KeptCopy(path: a.path, identity: a.identity)),
        ], commands: [])
        let rep = try #require(try d.services().filesEngine([], true)).run(plan, mode: .remove)
        #expect(rep.items.allSatisfy { $0.status == .skipped && $0.reasons.first?.code == "lastCopy" })
        #expect(d.contains(a.path) && d.contains(b.path))
        checkMap(d)
    }

    @MainActor @Test func anOwnerCommandFreesSpaceAtOnce() async throws {
        let d = DummyDisk(DummyScenario.make(.developer), clock: DummyClock(.instant))
        let m = AppModel(services: d.services())
        await m.junk.scan()
        m.junk.ticked = []
        m.junk.tickedCommands = ["simulators-unavailable"]
        let free0 = d.available
        await m.junk.clean(from: .junk)
        guard case .freed(let o) = m.junk.step else { Issue.record("no result: \(m.junk.step)"); return }
        #expect(o.commands.map(\.status) == [.ran])
        #expect(o.freedItems == 0)
        #expect(o.gained == d.available - free0)
        #expect(d.available > free0)
        checkMap(d)
    }

    @MainActor @Test func removeAnAppAndPutItBack() async throws {
        let d = DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant))
        let m = AppModel(services: d.services())
        m.keepsRemoved = true
        let apps = m.apps
        await apps.scan()
        let r = try #require(apps.report)
        #expect(r.apps.count >= 4)
        #expect(r.leftovers.count == 2)
        let a = try #require(r.apps.first { $0.bundle.name == "Photo Studio" })
        #expect(a.parts.count == 2)
        let free0 = d.available, bytes = a.trueSize
        let held0 = d.heldBytes
        await apps.openPage(a)
        apps.askToRemoveApp()
        await apps.confirmClean()
        #expect(d.bytes(under: a.bundle.path) == 0)
        #expect(d.heldBytes == held0 + bytes)
        #expect(d.available == free0)
        // The clean is the Apps tab's, not Junk's or Files'.
        let h = try #require(apps.held.first)
        #expect(m.junk.held.allSatisfy { $0.folder != h.folder })
        checkMap(d)
        await apps.putBack(h)
        #expect(d.bytes(under: a.bundle.path) > 0)
        #expect(d.heldBytes == held0)
        checkMap(d)
    }

    @MainActor @Test func skippedAndFailedItems() async throws {
        let d = DummyDisk(DummyScenario.make(.skippedAndFailed), clock: DummyClock(.instant))
        let m = AppModel(services: d.services())
        await m.junk.scan()
        await m.junk.clean(from: .junk)
        guard case .freed(let o) = m.junk.step else { Issue.record("no result: \(m.junk.step)"); return }
        #expect(o.notRemoved.contains { $0.status == .skipped })
        #expect(o.notRemoved.contains { $0.status == .failed })
        #expect(o.freedItems > 0)
        // What was not removed is still in its place, and the result says so.
        for i in o.notRemoved { #expect(d.contains(i.path)) }
        #expect(CleanParts(flow: m.junk, step: m.junk.step, progress: 1).note?.contains("not removed") == true)
        checkMap(d)
    }

    @MainActor @Test func anExpiredCleanIsFreedAtLaunch() async throws {
        let d = DummyDisk(DummyScenario.make(.developer), clock: DummyClock(.instant))
        let free0 = d.available
        let m = AppModel(services: d.services())
        await m.junk.freeExpired()
        #expect(m.junk.freedAtLaunch.count == 1)
        #expect(d.available > free0)
        checkMap(d)
    }
}

@Suite struct DummyScenarios {
    @Test(arguments: DummyScenario.Kind.allCases) func loads(_ k: DummyScenario.Kind) throws {
        let s = DummyScenario.make(k)
        let d = DummyDisk(s, clock: DummyClock(.instant))
        #expect(d.available > 0)
        #expect(s.notVisible > 0)
        // Every thing on the made-up disk sits in a top folder, so the Map and the Overview count all of it.
        for l in s.leaves { #expect(s.tops.contains { under(l.path, $0.path) }, "\(l.path) is in no top folder") }
        for f in s.folders { #expect(s.folders.contains(d.parent(of: f)) || s.tops.contains { $0.path == d.parent(of: f) }, "\(f)") }
        let (o, _) = d.overview()
        #expect(o.volume.totalCapacity == s.capacity)
        let r = d.junkReport()
        let items = r.groups.flatMap(\.items).count
        switch k {
        case .nothingLeft: #expect(items == 0)
        default: #expect(items > 0)
        }
        #expect(d.hasSavedScan == (k != .firstLaunch && s.access == nil))
        if k == .partlyHidden {
            #expect(o.bands[1].parts.contains { $0.bytes == nil })
            #expect(r.groups.contains { $0.items.isEmpty && !$0.refused.isEmpty })
        }
        // Nothing but the made-up home and the volume's own folders.
        for l in s.leaves { #expect(l.path.hasPrefix(DummyDisk.home + "/") || ["/Applications", "/Library", "/private", "/opt", "/System"].contains { under(l.path, $0) }) }
    }

    @Test func aTypicalMacIsNearlyFull() {
        let d = DummyDisk(DummyScenario.make(.typical256))
        #expect(d.available < 12_000_000_000)
        let big = DummyDisk(DummyScenario.make(.big2TB))
        #expect(big.available > 900_000_000_000)
        #expect(big.junkReport().allocated < 1_000_000_000)
    }

    @Test func theSessionStreamsTheSavedMapThenAFreshOne() async {
        let d = DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant))
        let s = DummySession(d)
        var kinds: [String] = []
        for await u in s.updates(forceFullScan: false) {
            switch u {
            case .saved: kinds.append("saved")
            case .ready(_, let src, _): kinds.append(src.rawValue)
            case .progress: kinds.append("progress")
            case .failed: kinds.append("failed")
            }
            if kinds.count == 2 { break }
        }
        s.cancel()
        #expect(kinds == ["saved", "replay"])
    }

    @Test func aFirstLaunchStreamsAScanBiggestFirst() async {
        let d = DummyDisk(DummyScenario.make(.firstLaunch), clock: DummyClock(.instant))
        let s = DummySession(d)
        var parts: [Int] = []
        var done = false
        for await u in s.updates(forceFullScan: false) {
            if case .progress(let p) = u {
                parts.append(p.parts.count)
                let sizes = p.parts.compactMap(\.bytes)
                #expect(sizes == sizes.sorted(by: >))
            }
            if case .ready(_, .fullScan, _) = u { done = true; break }
        }
        s.cancel()
        #expect(done)
        // About 3 s of sizes at six a second, the rate the app takes a walk's sizes at.
        #expect(parts.count >= 15)
        #expect(parts.first! < parts.last!)
    }

    @Test func aChangeOnTheDiskSendsAFreshOverview() async throws {
        let d = DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant))
        let s = DummySession(d)
        s.watchChanges = true
        var sawLive = false
        var n = 0
        for await u in s.updates(forceFullScan: false) {
            n += 1
            if n == 2 {
                let held = try #require(d.cleanFolders().first)
                _ = d.freeNow(held)
            }
            if case .ready(let o, .liveChange, _) = u {
                sawLive = true
                #expect(o.volume.available == d.available)
                break
            }
        }
        s.cancel()
        #expect(sawLive)
    }

    @Test func realisticTimingWaitsAndInstantDoesNot() {
        let c = DummyClock(.instant)
        var t = Date()
        c.wait(0.2)
        #expect(Date().timeIntervalSince(t) < 0.1)
        c.timing = .realistic
        t = Date()
        c.wait(0.2)
        #expect(Date().timeIntervalSince(t) >= 0.19)
    }
}

@Suite struct DevLaunchFlags {
    @Test func dummyUnlessRealIsAsked() {
        #expect(DevLaunch(arguments: ["app"], saved: nil).mode == .dummy)
        // A launch with no flag (a system relaunch, the Dock) comes back in the mode last chosen; a flag wins.
        #expect(DevLaunch(arguments: ["app"], saved: .real).mode == .real)
        #expect(DevLaunch(arguments: ["app", "--dummy"], saved: .real).mode == .dummy)
        #expect(DevLaunch(arguments: ["app", "--real"], saved: .dummy).mode == .real)
        #expect(DevLaunch(arguments: ["app", "--dummy"]).mode == .dummy)
        #expect(DevLaunch(arguments: ["app", "--real"]).mode == .real)
        #expect(DevLaunch(arguments: ["app", "--scenario", "developer"]).scenario == .developer)
        #expect(DevLaunch(arguments: ["app", "--scenario", "nonsense"]).scenario == .typical256)
    }

    @Test func mapFoldersFromATreeSurviveTheirCoding() throws {
        let (_, f) = DummyDisk(DummyScenario.make(.developer)).overview()
        let back = try #require(MapFolders(decoding: f.encoded()))
        #expect(back.count == f.count)
    }

    @MainActor @Test func reduceMotionCanBeSetForTheAppOnly() {
        final class Seen { var value: Bool? }
        let seen = Seen()
        struct Probe: View {
            let seen: Seen
            @Environment(\.accessibilityReduceMotion) var reduce
            var body: some View { seen.value = reduce; return Color.clear.frame(width: 2, height: 2) }
        }
        _ = ImageRenderer(content: Probe(seen: seen).environment(\._accessibilityReduceMotion, true)).cgImage
        #expect(seen.value == true)
    }
}

@Suite struct TheReleaseHasNoDevCode {
    /// The released target in project.yml neither links the Dev module nor sets the Dev flag.
    @Test func theReleaseTargetDoesNotLinkIt() throws {
        let yml = try String(contentsOf: repo.appendingPathComponent("project.yml"), encoding: .utf8)
        let lines = yml.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let start = try #require(lines.lastIndex(of: "  OortClean:"))
        let end = lines[(start + 1)...].firstIndex { $0.hasPrefix("  ") && !$0.hasPrefix("   ") } ?? lines.count
        let block = lines[start..<end].joined(separator: "\n")
        #expect(block.contains("product: OortCleanUI"))
        #expect(!block.contains("OortCleanDev"))
        #expect(!block.contains("OORTCLEAN_DEV"))
        // The Dev target is a separate app with its own name and bundle id.
        #expect(yml.contains("PRODUCT_BUNDLE_IDENTIFIER: com.oortdrive.clean.dev"))
    }

    /// In the app's own sources every mention of the Dev module sits inside `#if OORTCLEAN_DEV`.
    @Test func theAppMentionsItOnlyBehindTheFlag() throws {
        let dir = repo.appendingPathComponent("App")
        for f in try FileManager.default.contentsOfDirectory(atPath: dir.path) where f.hasSuffix(".swift") {
            var depth = 0, inDev = [Bool]()
            for line in try String(contentsOf: dir.appendingPathComponent(f), encoding: .utf8).split(separator: "\n") {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("#if") { inDev.append(t == "#if OORTCLEAN_DEV"); depth += 1; continue }
                if t.hasPrefix("#else"), inDev.popLast() != nil { inDev.append(false); continue }
                if t.hasPrefix("#endif") { _ = inDev.popLast(); depth -= 1; continue }
                let dev = inDev.contains(true)
                for w in ["OortCleanDev", "DevSettings", "DevLaunch", "DevRootView", "DevWindowController", "Dummy", "dev."] where t.contains(w) && !t.hasPrefix("//") {
                    #expect(dev, "\(f): \(t)")
                }
            }
            #expect(depth == 0)
        }
    }
}

/// The first-launch choice in dummy mode (docs/DEV.md): the screen, the simulated grant, one refusal, all refused.
@MainActor @Suite struct DummyFirstLaunchAccess {
    func model(_ k: DummyScenario.Kind) -> (AppModel, DummyDisk) {
        let d = DummyDisk(DummyScenario.make(k), clock: DummyClock(.instant))
        let m = AppModel(services: d.services())
        m.access.pollSeconds = 0.01
        return (m, d)
    }

    @Test(arguments: [DummyScenario.Kind.accessChoice, .accessOneRefused, .accessAllRefused])
    func theChoiceComesFirst(_ k: DummyScenario.Kind) {
        let (m, d) = model(k)
        #expect(m.access.screen == .choice)
        #expect(!m.access.fullAccess)
        // Without full access, what only it opens, and Desktop, Documents and Downloads, are in the hatched part.
        let (o, _) = d.overview()
        #expect(!o.bands[0].parts.contains { $0.path == DummyDisk.home + "/Documents" })
        #expect(o.used + o.volume.available + d.scenario.otherVolumes == d.scenario.capacity)
    }

    @Test func allowGrantsAfterAWhileAndTheMapSeesMore() async throws {
        let (m, d) = model(.accessChoice)
        let before = d.overview().0
        m.access.chooseFull()
        #expect(m.access.screen == .waiting)
        await m.access.waitUntilChosen()
        #expect(m.access.screen == .none && m.access.fullAccess)
        let after = d.overview().0
        #expect(after.named > before.named)
        #expect(after.used == before.used)
        #expect(after.bands[0].parts.contains { $0.path == DummyDisk.home + "/Documents" })
    }

    @Test func folderByFolderWithOneRefusal() async {
        let (m, d) = model(.accessOneRefused)
        m.access.chooseFolders()
        #expect(await m.access.askRemaining())
        #expect(m.access.record.allowed == ["Desktop", "Downloads"])
        #expect(m.access.refused == ["Documents"])
        #expect(m.access.mapLine == "Documents and the hatched part need Full Disk Access.")
        let parts = d.overview().0.bands[0].parts.map(\.path)
        #expect(parts.contains(DummyDisk.home + "/Downloads") && !parts.contains(DummyDisk.home + "/Documents"))
        // Never asked again.
        #expect(!(await m.access.askRemaining()))
    }

    @Test func everythingRefusedStillWorks() async {
        let (m, d) = model(.accessAllRefused)
        m.access.chooseFolders()
        #expect(!(await m.access.askRemaining()))
        #expect(m.access.refused == AccessModel.folders)
        await m.junk.scan()
        #expect(m.junk.phase == .ready)
        #expect(d.overview().0.named > 0)
    }
}
