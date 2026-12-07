// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The Junk tab's model with the real rules, the real deny list and the real removal engine, pointed at a home
// folder inside a temporary folder each test makes and removes.

import Darwin
import Foundation
import OortCleanCore
@testable import OortCleanUI
import Testing

/// A temporary home folder. Removed when the test ends.
final class TempHome {
    let root: String
    let home: String

    init() {
        let base = (NSTemporaryDirectory() as NSString).appendingPathComponent("oortclean-ui-tests-" + UUID().uuidString)
        try! FileManager.default.createDirectory(atPath: base + "/home", withIntermediateDirectories: true)
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
        root = realpath(base, &buf) != nil ? String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) : base
        home = root + "/home"
    }

    deinit { try? FileManager.default.removeItem(atPath: root) }

    @discardableResult
    func write(_ rel: String, bytes: Int = 64 * 1024, days: Double = 0) -> String {
        let p = home + "/" + rel
        try! FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: p, contents: Data(repeating: 0x41, count: bytes))
        return p
    }

    func exists(_ rel: String) -> Bool { FileManager.default.fileExists(atPath: home + "/" + rel) }
}

/// Live state with fixed answers.
struct FakeLive: LiveStateChecking {
    var running: [String] = []
    var open: [String] = []
    func runningMatches(bundleIds: [String], processNames: [String]) -> [String]? {
        running.filter { bundleIds.contains($0) || processNames.contains($0) }
    }
    func openHolders(of path: String) -> [String]? {
        open.filter { $0 == path || $0.hasPrefix(path + "/") }.map { _ in "Editor (42)" }
    }
}

/// The app's services for a temporary home, with fixed live state, a clock, and no owner commands.
func services(_ t: TempHome, live: FakeLive = FakeLive(), now: Date = Date()) throws -> Services {
    let rules = try RuleLoader.loadBundled()
    let deny = try DenyList.loadBundled()
    let home = t.home
    return Services(
        home: home, rules: rules,
        overview: { throw CocoaError(.featureUnsupported) },
        junkReport: { Matcher(rules: rules, denyList: deny, home: home, liveState: live, runner: RefusingCommandRunner()).report() },
        privateSizes: { PrivateSize.read(paths: $0) },
        freesReadings: { PrivateSize.readings(paths: $0) },
        engine: { create in
            if create { try EngineConfiguration.makeHoldingFolder(home: home) }
            else if !FileManager.default.fileExists(atPath: EngineConfiguration.holdingFolder(home: home)) { return nil }
            return try RemovalEngine(EngineConfiguration.environment(home: home, rules: rules, denyList: deny, liveState: live,
                                                                     runner: RefusingCommandRunner()))
        },
        now: { now },
        openSettings: { _ in })
}

@MainActor @Suite struct JunkModelTests {

    func seeded() -> TempHome {
        let t = TempHome()
        t.write("Library/Caches/com.example.browser/cache.db", bytes: 300_000)
        t.write("Library/Caches/com.example.music/art.bin", bytes: 200_000)
        t.write("Library/Caches/somefolder/x.bin", bytes: 100_000)          // not a bundle id: listed, not ticked
        t.write("Library/Caches/com.apple.Maps/x.bin", bytes: 100_000)    // on the deny list
        t.write("Downloads/Old.dmg", bytes: 100_000)                        // old installers are never ticked
        return t
    }

    /// Browser caches (docs/RULES.md): one group per browser, ticked while it is closed; with it open each row says
    /// "Quit Chrome to clean this" and cannot be ticked; each item names its profile; the group says what comes after.
    @Test func browserCachesShowAsOneGroupPerBrowser() async throws {
        let t = TempHome()
        t.write("Library/Caches/Google/Chrome/Default/Cache/Cache_Data/f_000001", bytes: 300_000)
        t.write("Library/Caches/Google/Chrome/Profile 1/Code Cache/js/index", bytes: 200_000)
        t.write("Library/Caches/Firefox/Profiles/x.default-release/cache2/entries/A", bytes: 200_000)
        t.write("Library/Application Support/Google/Chrome/Default/Cookies", bytes: 100_000)
        for running in [false, true] {
            let m = JunkModel(services: try services(t, live: FakeLive(running: running ? ["com.google.Chrome"] : [])))
            await m.scan()
            let chrome = try #require(m.report?.groups.first { $0.ruleId == "chrome-cache" })
            #expect(chrome.group == "Chrome cache")
            #expect(chrome.afterwards == "Pages load a little slower the first time. Nobody is signed out.")
            #expect(chrome.items.map(m.title).sorted() == ["Default / Cache", "Profile 1 / Code Cache"])
            let firefox = try #require(m.report?.groups.first { $0.ruleId == "firefox-cache" })
            #expect(firefox.items.allSatisfy(m.isTicked))
            for i in chrome.items {
                #expect(m.isTicked(i) == !running)
                #expect(m.canTick(i) == !running)
                if running { #expect(m.reason(i) == "Quit Chrome to clean this") }
            }
            #expect(m.sections.map(\.name).contains("Chrome cache"))
            // App caches does not list the browsers' folders: each is its own rule's.
            let caches = m.report?.groups.first { $0.ruleId == "user-caches" }
            #expect(!(caches?.items ?? []).contains { $0.path.contains("/Google") || $0.path.contains("/Firefox") })
        }
    }

    @Test func onlyWhatRebuildsIsTickedAndTheTotalIsOneFigure() async throws {
        let t = seeded()
        let m = JunkModel(services: try services(t))
        await m.scan()
        #expect(m.phase == .ready)
        let caches = try #require(m.report?.groups.first { $0.ruleId == "user-caches" })
        let ticked = caches.items.filter(m.isTicked).map { Format.name($0.path) }.sorted()
        #expect(ticked == ["com.example.browser", "com.example.music"])
        let installers = try #require(m.report?.groups.first { $0.ruleId == "old-installers" })
        #expect(installers.items.allSatisfy { !m.isTicked($0) })
        // One total: the same in the summary, the group, the plan and the list shown before removal.
        let plan = try #require(m.plan())
        #expect(m.total == m.tickedBytes(caches))
        #expect(m.bytes(of: plan) == m.total)
        #expect(m.total > 0)
        m.askToClean()
        guard case .confirming(let shown) = m.step else { Issue.record("no list shown"); return }
        #expect(shown.items.map(\.path).sorted() == plan.items.map(\.path).sorted())
        #expect(t.exists("Library/Caches/com.example.browser"))   // nothing moved before confirming
    }

    /// Simple first (docs/DESIGN.md section 7): the tiles add up to the one figure, with any number of groups, and
    /// the detail level a person opened is remembered for the next launch, on both pages.
    @Test func tilesAddUpToTheTotalAndTheDetailLevelIsRemembered() async throws {
        let t = seeded()
        let s = try services(t)
        let m = JunkModel(services: s)
        await m.scan()
        #expect(m.total > 0)
        for limit in [1, 2, 3, 8] {
            let tiles = m.tiles(limit: limit)
            #expect(tiles.count <= limit)
            #expect(tiles.reduce(0) { $0 + $1.chosen } == m.total)
            #expect(tiles.reduce(0) { $0 + $1.found } == m.found)
        }
        #expect(!m.detail)
        m.detail = true
        #expect(JunkModel(services: s).detail)
        let o = OverviewModel(services: s)
        #expect(!o.detail)
        o.detail = true
        #expect(OverviewModel(services: s).detail)
        o.detail = false
        #expect(!OverviewModel(services: s).detail)
    }

    @Test func itemsThatCannotBeTickedSayWhy() async throws {
        let t = seeded()
        let openPath = t.home + "/Library/Caches/com.example.music"
        let m = JunkModel(services: try services(t, live: FakeLive(running: ["com.example.browser"], open: [openPath + "/art.bin"])))
        await m.scan()
        let items = try #require(m.report?.groups.first { $0.ruleId == "user-caches" }).items
        func item(_ n: String) -> JunkItem { items.first { Format.name($0.path) == n }! }
        #expect(m.reason(item("com.apple.Maps")) == "On the deny list")
        #expect(m.reason(item("com.example.browser")) == "Open in com.example.browser")
        #expect(m.reason(item("com.example.music")) == "Open in Editor")
        #expect(m.reason(item("somefolder")) == "Its app is not known")
        for n in ["com.apple.Maps", "com.example.browser", "com.example.music"] {
            #expect(!m.canTick(item(n)))
            m.toggle(item(n))
            #expect(!m.isTicked(item(n)))
        }
        // A caution may be ticked by hand.
        #expect(m.canTick(item("somefolder")))
        m.toggle(item("somefolder"))
        #expect(m.isTicked(item("somefolder")))
        let installers = try #require(m.report?.groups.first { $0.ruleId == "old-installers" }).items
        #expect(m.reason(installers[0]) == "Changed in the last 14 days")
    }

    /// The Settings switch on (SPEC rule 8): the clean holds what it removed for 7 days.
    @Test func withTheSwitchOnACleanHoldsThenPutBackOneThenFree() async throws {
        let t = seeded()
        let m = JunkModel(services: try services(t))
        m.services.keepsRemoved = true
        await m.scan()
        m.askToClean()
        await m.confirmClean()
        guard case .cleaned(let o) = m.step else { Issue.record("no outcome: \(m.step)"); return }
        #expect(o.moved.count == 2 && o.notMoved.isEmpty)
        #expect(o.movedBytes == m.bytes(of: try #require(m.plan())) || o.movedBytes > 0)
        #expect(!t.exists("Library/Caches/com.example.browser") && !t.exists("Library/Caches/com.example.music"))
        #expect(t.exists("Library/Caches/somefolder") && t.exists("Library/Caches/com.apple.Maps") && t.exists("Downloads/Old.dmg"))
        // The items are held under the holding folder, not gone.
        let folder = try #require(o.cleanFolder)
        #expect(folder.hasPrefix(EngineConfiguration.holdingFolder(home: t.home) + "/"))
        #expect(m.held.count == 1 && m.held[0].entries.count == 2)

        // Done: kept for 7 days. Then put one back.
        await m.done()
        #expect(m.step == .none)
        let held = m.held[0]
        let one = try #require(held.entries.first { $0.originalPath.hasSuffix("com.example.music") })
        await m.putBack(held, only: one)
        #expect(t.exists("Library/Caches/com.example.music/art.bin"))
        #expect(!t.exists("Library/Caches/com.example.browser"))
        #expect(m.held.count == 1 && m.held[0].entries.count == 1)

        // Free the rest.
        await m.freeNow(m.held[0].folder)
        guard case .freed(let f) = m.step else { Issue.record("not freed: \(m.step)"); return }
        #expect(f.freedItems == 1 && f.failed.isEmpty)
        #expect(f.gained != nil)
        #expect(m.held.isEmpty)
        #expect(t.exists("Library/Caches/com.example.music/art.bin"))
        #expect(!t.exists("Library/Caches/com.example.browser"))
    }

    /// The moment a clean finishes, the Junk total (the headline, the Clean button and the sidebar) drops by exactly
    /// what moved: the moved items leave the report and their ticks, without waiting for a rescan.
    @Test func theTotalDropsTheMomentTheCleanFinishes() async throws {
        let t = seeded()
        let m = JunkModel(services: try services(t))
        await m.scan()
        let before = m.total, foundBefore = m.found
        let plan = try #require(m.plan())
        let planned = m.bytes(of: plan)
        #expect(planned == before && before > 0)
        await m.clean()
        guard case .freed(let o) = m.step else { Issue.record("no outcome: \(m.step)"); return }
        #expect(o.expected == planned)
        #expect(m.total == before - o.expected)
        #expect(m.found == foundBefore - o.expected)
        let moved = Set(o.removed.map(\.path))
        #expect(m.report?.groups.flatMap(\.items).contains { moved.contains($0.path) } == false)
        #expect(!m.canClean)
        // What was not ticked is still listed.
        #expect(m.report?.groups.flatMap(\.items).contains { Format.name($0.path) == "somefolder" } == true)
    }

    /// The default (the owner, 2026-12-05): one press frees the space. Nothing is asked, nothing stays held, and the
    /// holding folder keeps nothing of the clean.
    @Test func theDefaultCleanFreesAndLeavesTheHoldingFolderEmpty() async throws {
        let t = seeded()
        let m = JunkModel(services: try services(t))
        await m.scan()
        #expect(m.canClean)
        await m.clean()
        guard case .freed(let f) = m.step else { Issue.record("not freed: \(m.step)"); return }
        #expect(f.freedItems == 2 && f.failed.isEmpty && f.putBack.isEmpty && f.notRemoved.isEmpty)
        #expect(f.gained != nil && f.freeBefore != nil && f.freeAfter != nil)
        #expect(!t.exists("Library/Caches/com.example.browser") && !t.exists("Library/Caches/com.example.music"))
        #expect(t.exists("Library/Caches/somefolder") && t.exists("Library/Caches/com.apple.Maps"))
        #expect(m.held.isEmpty)
        let holding = EngineConfiguration.holdingFolder(home: t.home)
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: holding)) ?? []).isEmpty)
    }

    /// With the switch on, "Free now" from the result frees what the clean held.
    @Test func withTheSwitchOnFreeNowFromTheResult() async throws {
        let t = seeded()
        let m = JunkModel(services: try services(t))
        m.services.keepsRemoved = true
        await m.scan()
        await m.clean()
        guard case .cleaned = m.step else { Issue.record("not held: \(m.step)"); return }
        await m.freeNowAfterClean()
        guard case .freed(let f) = m.step else { Issue.record("not freed: \(m.step)"); return }
        #expect(f.freedItems == 2)
        #expect(m.held.isEmpty)
    }

    @Test func cancelMovesNothing() async throws {
        let t = seeded()
        let m = JunkModel(services: try services(t))
        await m.scan()
        m.askToClean()
        m.cancel()
        #expect(m.step == .none)
        await m.confirmClean()  // no list is shown, so nothing runs
        #expect(t.exists("Library/Caches/com.example.browser"))
        #expect(!FileManager.default.fileExists(atPath: EngineConfiguration.holdingFolder(home: t.home)))
    }

    @Test func atLaunchOnlyCleansPastSevenDaysAreFreed() async throws {
        let t = seeded()
        let m = JunkModel(services: try services(t))
        m.services.keepsRemoved = true
        await m.scan()
        m.askToClean()
        await m.confirmClean()
        await m.done()
        let folder = m.held[0].folder

        // A day later nothing is freed.
        let soon = JunkModel(services: try services(t, now: Date().addingTimeInterval(86_400)))
        await soon.freeExpired()
        #expect(soon.freedAtLaunch.isEmpty)
        #expect(soon.held.count == 1)

        // Something the receipt does not list is in the held items: nothing is freed, even past 7 days.
        let stranger = folder + "/" + Receipt.itemsFolder + "/stranger"
        FileManager.default.createFile(atPath: stranger, contents: Data([1]))
        let late = JunkModel(services: try services(t, now: Date().addingTimeInterval(8 * 86_400)))
        await late.freeExpired()
        #expect(late.freedAtLaunch.isEmpty)
        #expect(FileManager.default.fileExists(atPath: stranger))
        #expect(late.held.count == 1)

        // Without it, past 7 days the receipt's items are freed.
        try FileManager.default.removeItem(atPath: stranger)
        await late.freeExpired()
        #expect(late.freedAtLaunch == [folder])
        #expect(late.held.isEmpty)
        #expect(!t.exists("Library/Caches/com.example.browser"))
    }

    @Test func groupTickTicksOnlyWhatCanBeTicked() async throws {
        let t = seeded()
        let m = JunkModel(services: try services(t))
        await m.scan()
        let g = try #require(m.report?.groups.first { $0.ruleId == "user-caches" })
        #expect(m.groupTick(g) == .some)       // the unknown owner is not ticked by default
        m.toggleGroup(g)
        #expect(m.groupTick(g) == .all)
        #expect(!g.items.filter { !m.canTick($0) }.contains(where: m.isTicked))
        m.toggleGroup(g)
        #expect(m.groupTick(g) == .none)
        #expect(m.total == 0)
        #expect(m.canClean == !m.tickedCommands.isEmpty)
    }

    /// A cache folder whose file has another name outside it frees nothing, and says why in one sentence. A
    /// folder that holds every name of its file frees it.
    @Test func aHardLinkWithAnotherNameFreesNothing() async throws {
        let t = TempHome()
        let lib = t.home + "/Library/Caches"
        try FileManager.default.createDirectory(atPath: lib + "/com.example.linked", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: lib + "/com.example.both", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: t.home + "/Elsewhere", withIntermediateDirectories: true)
        var d = Data(count: 3 << 20); d.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) }
        FileManager.default.createFile(atPath: lib + "/com.example.linked/blob", contents: d)
        #expect(link(lib + "/com.example.linked/blob", t.home + "/Elsewhere/blob") == 0)
        FileManager.default.createFile(atPath: lib + "/com.example.both/one", contents: d)
        #expect(link(lib + "/com.example.both/one", lib + "/com.example.both/two") == 0)
        let m = JunkModel(services: try services(t))
        await m.scan()
        let g = try #require(m.report?.groups.first { $0.ruleId == "user-caches" })
        let linked = try #require(g.items.first { Format.name($0.path) == "com.example.linked" })
        #expect(linked.allocated > 0)
        #expect(m.frees(linked) == 0)
        #expect(!m.canTick(linked))
        #expect(m.reason(linked) == "Another name for this file stays, so removing this one frees no space.")
        let both = try #require(g.items.first { Format.name($0.path) == "com.example.both" })
        #expect(m.frees(both) > 0)
        #expect(m.reason(both) == nil || m.reason(both) != JunkModel.otherNameStays)
    }

    /// Seen in a test guest: "App caches" showed a partial tick while the figure said "Zero KB chosen". An empty
    /// cache folder was ticked by default; it frees nothing, so it is now never ticked and says why.
    @Test func anItemThatFreesNothingIsNeverTicked() async throws {
        let t = TempHome()
        try FileManager.default.createDirectory(atPath: t.home + "/Library/Caches/com.example.empty", withIntermediateDirectories: true)
        let m = JunkModel(services: try services(t))
        await m.scan()
        let g = try #require(m.report?.groups.first { $0.ruleId == "user-caches" })
        let empty = try #require(g.items.first { Format.name($0.path) == "com.example.empty" })
        #expect(m.frees(empty) == 0)
        #expect(!m.isTicked(empty))
        #expect(!m.canTick(empty))
        #expect(m.reason(empty) == "Frees no space")
        #expect(m.groupTick(g) == .none)
        #expect(m.total == 0)
        m.toggleGroup(g)
        #expect(!m.isTicked(empty))
        #expect(m.plan()?.items.isEmpty == true)
    }

    /// The owner's choice of 2026-12-05 ("Clean, say it comes later"): an item a local snapshot holds stays ticked by
    /// default with two true figures, the total is the "up to" figure with one line that splits it, and the done
    /// state shows the disk's measured gain and names the rest as later, never as gained. A snapshot cannot be made
    /// in a test, so the readings stand for one (`freesReadings`); the real case is checked in a guest.
    @Test func anItemASnapshotHoldsIsTickedWithBothFiguresAndItsSpaceComesLater() async throws {
        let t = TempHome()
        t.write("Library/Caches/com.example.held/a.bin", bytes: 300_000)
        t.write("Library/Caches/com.example.part/b.bin", bytes: 200_000)
        t.write("Library/Caches/com.example.free/c.bin", bytes: 100_000)
        var s = try services(t)
        s.freesReadings = { paths in
            var out = PrivateSize.readings(paths: paths)
            for (p, r) in out {
                guard let r else { continue }
                if p.hasSuffix("com.example.held") { out[p] = .some(PrivateSize.Reading(frees: 0, heldBySnapshots: r.frees)) }
                if p.hasSuffix("com.example.part") { out[p] = .some(PrivateSize.Reading(frees: r.frees / 2, heldBySnapshots: r.frees - r.frees / 2)) }
            }
            return out
        }
        let box = GainBox()
        s.engine = GainEngine.wrap(s.engine, gainOf: { _ in box.gain })
        let m = JunkModel(services: s)
        await m.scan()
        let g = try #require(m.report?.groups.first { $0.ruleId == "user-caches" })
        let held = try #require(g.items.first { Format.name($0.path) == "com.example.held" })
        let part = try #require(g.items.first { Format.name($0.path) == "com.example.part" })
        let free = try #require(g.items.first { Format.name($0.path) == "com.example.free" })
        #expect(m.frees(held) == 0 && m.later(held) > 0 && m.upTo(held) == m.later(held))
        #expect(m.isTicked(held) && m.canTick(held) && m.isTicked(part) && m.isTicked(free))
        #expect(m.reason(held) == "Frees nothing now, up to \(Format.bytes(m.upTo(held))) once macOS removes its snapshots.")
        #expect(m.reason(part) == "Frees \(Format.bytes(m.frees(part))) now, up to \(Format.bytes(m.upTo(part))) once macOS removes its snapshots.")
        #expect(m.reason(free) == nil)
        // One total: the "up to" figure, split by one line.
        #expect(m.total == m.totalNow + m.totalLater)
        #expect(m.totalLater == m.later(held) + m.later(part))
        #expect(m.totalNow == m.frees(part) + m.frees(free))
        #expect(m.totalSplitLine == "\(Format.bytes(m.totalNow)) comes back at once, up to \(Format.bytes(m.totalLater)) more once macOS removes its snapshots.")
        let plan = try #require(m.plan())
        #expect(m.bytes(of: plan) == m.total && plan.heldBySnapshots == m.totalLater)
        // The review says once when macOS removes a snapshot.
        m.askToClean()
        let review = try #require(CleanParts(flow: m, step: m.step, progress: 1).sentence)
        #expect(review.contains(try #require(m.totalSplitLine)) && review.contains(JunkModel.snapshotWhen))
        m.cancel()
        // The done state: the measured gain is the figure; the held part is named as later, never as gained.
        let later = m.totalLater, now = m.totalNow
        // The disk gains what freed at once; the held part stays held (a fixed gain: the real one is the host's).
        box.gain = now
        await m.clean()
        guard case .freed(let o) = m.step else { Issue.record("not freed: \(m.step)"); return }
        #expect(o.later == later)
        #expect(o.expected == now)
        let parts = CleanParts(flow: m, step: m.step, progress: 1)
        #expect(parts.figure?.value == Double(max(0, o.gained ?? 0)))
        #expect(try #require(parts.sentence).hasSuffix("Up to \(Format.bytes(later)) more comes back once macOS removes its snapshots."))
        #expect(!t.exists("Library/Caches/com.example.held"))
    }

    /// No snapshot holds anything: no split line, no "later" sentence, the rows as before.
    @Test func withoutASnapshotNothingSaysLater() async throws {
        let t = seeded()
        let m = JunkModel(services: try services(t))
        await m.scan()
        #expect(m.totalLater == 0 && m.totalSplitLine == nil && m.total == m.totalNow)
        await m.clean()
        guard case .freed(let o) = m.step else { Issue.record("not freed"); return }
        #expect(o.later == 0)
        #expect(CleanParts(flow: m, step: m.step, progress: 1).sentence?.contains("snapshot") == false)
    }

    /// Three caches: one a Time Machine snapshot holds whole, one another app's snapshot holds whole, one another app's
    /// snapshot holds half of. The readings stand for the snapshots (a test cannot make one); `seen` is what the
    /// readings saw, `now` what a read at clean time sees, `gain` the disk's measured gain.
    func snapshotHome(seen: SnapshotState, now: SnapshotState, gain: @escaping @Sendable (Int64) -> Int64?) throws -> (TempHome, JunkModel) {
        let t = TempHome()
        t.write("Library/Caches/com.example.tm/a.bin", bytes: 300_000)
        t.write("Library/Caches/com.example.app/b.bin", bytes: 200_000)
        t.write("Library/Caches/com.example.half/c.bin", bytes: 200_000)
        var s = try services(t)
        s.freesReadings = { paths in
            var out = PrivateSize.readings(paths: paths)
            for (p, r) in out {
                guard let r else { continue }
                if p.hasSuffix("com.example.tm") { out[p] = .some(PrivateSize.Reading(frees: 0, heldBySnapshots: r.frees, snapshots: seen)) }
                if p.hasSuffix("com.example.app") { out[p] = .some(PrivateSize.Reading(frees: 0, heldByOtherSnapshots: r.frees, snapshots: seen)) }
                if p.hasSuffix("com.example.half") {
                    out[p] = .some(PrivateSize.Reading(frees: r.frees / 2, heldByOtherSnapshots: r.frees - r.frees / 2, snapshots: seen))
                }
            }
            return out
        }
        s.snapshots = { _ in now }
        s.engine = GainEngine.wrap(s.engine, gainOf: gain)
        return (t, JunkModel(services: s))
    }

    func item(_ m: JunkModel, _ name: String) throws -> JunkItem {
        try #require(m.report?.groups.first { $0.ruleId == "user-caches" }?.items.first { Format.name($0.path) == name })
    }

    /// Re-check problem 1: only Time Machine's snapshots make a "later" figure and its sentence. An item another app's
    /// snapshot holds says so in one sentence, has no later figure, and is not ticked by default; the review then has
    /// no Time Machine sentence.
    @Test func anotherAppsSnapshotIsNamedAndNotTickedOrPromisedAsLater() async throws {
        let seen = SnapshotState.listed(SnapshotTimes(timeMachine: 2_000_000_000, otherApp: 2_000_000_000))
        let (t, m) = try snapshotHome(seen: seen, now: seen, gain: { $0 })
        _ = t
        await m.scan()
        let tm = try item(m, "com.example.tm"), app = try item(m, "com.example.app"), half = try item(m, "com.example.half")
        #expect(m.isTicked(tm) && m.later(tm) > 0)
        #expect(!m.isTicked(app) && !m.isTicked(half))
        #expect(m.later(app) == 0 && m.later(half) == 0 && m.upTo(half) == m.frees(half))
        #expect(m.reason(app) == "Frees nothing while another app's snapshot holds it.")
        #expect(m.reason(half) == "Frees only \(Format.bytes(m.frees(half))) while another app's snapshot holds the rest.")
        #expect(m.reason(app)?.contains("macOS") == false && m.reason(half)?.contains("Time Machine") == false)
        // Fully held: ticking it would change no figure, so it cannot be ticked; half held: the person may tick it.
        #expect(!m.canTick(app) && m.canTick(half))
        // Only the item another app's snapshot holds is ticked: no split line, no Time Machine sentence in the review.
        m.toggle(tm); m.toggle(half)
        #expect(m.totalLater == 0 && m.totalSplitLine == nil)
        m.askToClean()
        let parts = CleanParts(flow: m, step: m.step, progress: 1)
        #expect(parts.sentence?.contains(JunkModel.snapshotWhen) == false)
        #expect(parts.rows.first { $0.id.hasSuffix("com.example.half") }?.line == m.reason(half))
        m.cancel()
    }

    /// Re-check problem 2: the snapshot was deleted between the scan and the press. The measured gain has its space, so
    /// the done state promises nothing more; and even when the read at clean time misses it, "gained" plus "later"
    /// never add up to more than the removed items took.
    @Test func aSnapshotGoneBeforeThePressIsNotPromisedAgain() async throws {
        let seen = SnapshotState.timeMachine(2_000_000_000)
        // The snapshot went: the read at clean time finds none, and the whole item came back.
        let (t1, gone) = try snapshotHome(seen: seen, now: .none, gain: { $0 })
        _ = t1
        await gone.scan()
        let tm = try item(gone, "com.example.tm")
        #expect(gone.later(tm) > 0)
        await gone.clean()
        guard case .freed(let o1) = gone.step else { Issue.record("not freed: \(gone.step)"); return }
        #expect(o1.later == 0)
        #expect(CleanParts(flow: gone, step: gone.step, progress: 1).sentence?.contains("Up to") == false)
        // The read at clean time still lists it, but the disk gained everything the item took: nothing is left to come.
        let (t2, still) = try snapshotHome(seen: seen, now: seen, gain: { $0 })
        _ = t2
        await still.scan()
        await still.clean()
        guard case .freed(let o2) = still.step else { Issue.record("not freed: \(still.step)"); return }
        #expect(o2.freedItems > 0 && o2.later == 0)
        // Still held, and the disk gained only what freed at once: the later line stays.
        let (t3, held) = try snapshotHome(seen: seen, now: .timeMachine(2_000_003_600), gain: { _ in 0 })
        _ = t3
        await held.scan()
        let later = held.totalLater
        await held.clean()
        guard case .freed(let o3) = held.step else { Issue.record("not freed: \(held.step)"); return }
        #expect(later > 0 && o3.later == later)
        #expect(try #require(CleanParts(flow: held, step: held.step, progress: 1).sentence).hasSuffix(JunkModel.laterLine(later)))
    }

    /// Re-check problem 3: the done list's row says what the review's row said, in the same words, past tense: the same
    /// figure (now plus later), and the same line.
    @Test func theDoneListSaysWhatTheReviewSaid() async throws {
        let seen = SnapshotState.timeMachine(2_000_000_000)
        let (t, m) = try snapshotHome(seen: seen, now: seen, gain: { _ in 0 })
        _ = t
        await m.scan()
        m.toggle(try item(m, "com.example.half"))
        m.askToClean()
        let review = CleanParts(flow: m, step: m.step, progress: 1).rows
        await m.confirmClean()
        guard case .freed = m.step else { Issue.record("not freed: \(m.step)"); return }
        let done = CleanParts(flow: m, step: m.step, progress: 1).rows
        #expect(review.count == 2 && done.count == 2)
        for r in review {
            let d = try #require(done.first { $0.id == r.id })
            #expect(d.bytes == r.bytes, "\(r.id): review \(r.bytes), done \(d.bytes)")
            #expect(d.line == r.line?.replacingOccurrences(of: "Frees", with: "Freed"), "\(r.id): \(d.line ?? "")")
        }
        let tm = try #require(done.first { $0.id.hasSuffix("com.example.tm") })
        #expect(tm.bytes > 0 && tm.line?.hasPrefix("Freed nothing now, up to \(Format.bytes(tm.bytes)) once macOS removes its snapshots.") == true)
        let half = try #require(done.first { $0.id.hasSuffix("com.example.half") })
        #expect(half.line?.hasPrefix("Freed only ") == true && half.line?.hasSuffix(" while another app's snapshot holds the rest.") == true)
    }
}

/// An engine that reports a fixed measured gain instead of the host volume's, which other work on the host moves.
/// `gainOf` takes what the freed items took. Nil: the engine's own reading.
final class GainEngine: CleanEngine, @unchecked Sendable {
    let inner: any CleanEngine
    let gainOf: (@Sendable (Int64) -> Int64?)?
    init(_ inner: any CleanEngine, gainOf: (@Sendable (Int64) -> Int64?)?) { self.inner = inner; self.gainOf = gainOf }

    static func wrap(_ make: @escaping @Sendable (Bool) throws -> (any CleanEngine)?,
                     gainOf: (@Sendable (Int64) -> Int64?)?) -> @Sendable (Bool) throws -> (any CleanEngine)? {
        { create in try make(create).map { GainEngine($0, gainOf: gainOf) } }
    }

    func run(_ plan: CleanPlan, mode: RemovalMode) -> RemovalReport { inner.run(plan, mode: mode) }
    func cleanFolders() -> [String] { inner.cleanFolders() }
    func receipt(cleanFolder: String) throws -> Receipt { try inner.receipt(cleanFolder: cleanFolder) }
    func putBack(cleanFolder: String, only: Set<String>?, mode: RemovalMode) -> RemovalReport { inner.putBack(cleanFolder: cleanFolder, only: only, mode: mode) }
    func freeNow(cleanFolder: String, mode: RemovalMode) -> RemovalReport { inner.freeNow(cleanFolder: cleanFolder, mode: mode) }
    func finishDeletes(cleanFolder: String) -> RemovalReport { inner.finishDeletes(cleanFolder: cleanFolder) }
    func runAndFree(_ plan: CleanPlan) -> RemovalReport {
        var rep = inner.runAndFree(plan)
        let took = rep.items.filter { $0.status == .freed }.reduce(Int64(0)) { $0 + $1.allocated }
        if let g = gainOf?(took) { rep.availableBefore = 1 << 40; rep.availableAfter = (1 << 40) + g }
        return rep
    }
}

final class GainBox: @unchecked Sendable { var gain: Int64? }
