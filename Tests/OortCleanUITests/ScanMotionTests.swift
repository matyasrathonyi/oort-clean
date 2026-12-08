// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// A scan builds its result in front of the person (docs/DESIGN.md section 4, "A scan"): the rules' findings reach the
// page rule by rule, at a fixed low rate, the figure only rises, the last state while the read ran is its result, and
// nothing arrives after the end. Real rules on a temporary home folder each test makes and removes.

import Foundation
import OortCleanCore
@testable import OortCleanUI
import Testing

/// The services of `services(_:)`, with Junk's read rule by rule (`Services.junkReading`), each matched rule followed
/// by `pause` seconds, as a real home folder's rules take time.
func streaming(_ t: TempHome, pause: Double = 0) throws -> Services {
    var s = try services(t)
    let rules = s.rules, deny = try DenyList.loadBundled(), home = t.home
    s.junkReading = { event in
        Matcher(rules: rules, denyList: deny, home: home, liveState: FakeLive(), runner: RefusingCommandRunner()).report { e in
            event(e)
            if case .matched = e, pause > 0 { Thread.sleep(forTimeInterval: pause) }
        }
    }
    return s
}

@MainActor @Suite(.serialized) struct ScanMotionTests {

    func seeded() -> TempHome {
        let t = TempHome()
        t.write("Library/Caches/com.example.browser/cache.db", bytes: 300_000)
        t.write("Library/Caches/com.example.music/art.bin", bytes: 200_000)
        t.write("Library/Developer/Xcode/DerivedData/Sample-abc/Build/x.o", bytes: 400_000)
        t.write("Library/Caches/Google/Chrome/Default/Cache/Cache_Data/f_000001", bytes: 250_000)
        t.write("Downloads/Old.dmg", bytes: 100_000)
        return t
    }

    /// The matcher tells each rule as it starts and its group once matched, in the rules' order, and its report is the
    /// same with or without being told.
    @Test func theMatcherTellsEachRuleAndItsGroupInOrder() throws {
        let t = seeded()
        let rules = try RuleLoader.loadBundled(), deny = try DenyList.loadBundled()
        let m = Matcher(rules: rules, denyList: deny, home: t.home, liveState: FakeLive(), runner: RefusingCommandRunner())
        var events: [JunkScanEvent] = []
        let told = m.report { events.append($0) }
        let plain = m.report()
        #expect(told.groups == plain.groups)
        // First how many rules it reads (ScanProgressTests), then each rule and its group.
        guard case .starts(let n) = events.first, n == told.groups.count else { Issue.record("no count first"); return }
        events.removeFirst()
        #expect(events.count == 2 * told.groups.count)
        for (k, g) in told.groups.enumerated() {
            guard case .reading(let id, _) = events[2 * k], case .matched(let mg) = events[2 * k + 1] else {
                Issue.record("event \(k) out of order"); return
            }
            #expect(id == g.ruleId)
            #expect(mg == g)
        }
    }

    /// A read rule by rule ends exactly where a whole read ends: the same groups, ticks, sizes and figure.
    @Test func aReadRuleByRuleEndsWhereAWholeReadEnds() async throws {
        let t = seeded()
        let whole = JunkModel(services: try services(t))
        await whole.scan()
        let byRule = JunkModel(services: try streaming(t))
        await byRule.scan()
        #expect(byRule.phase == .ready)
        #expect(byRule.running == nil && byRule.readingLine == nil)
        #expect(byRule.report?.groups == whole.report?.groups)
        #expect(byRule.ticked == whole.ticked)
        #expect(byRule.tickedCommands == whole.tickedCommands)
        #expect(byRule.privateBytes == whole.privateBytes)
        #expect(byRule.total == whole.total && byRule.total > 0)
    }

    /// The last state shown while the read ran is its result: every group taken in as it arrived gives the same
    /// figure, ticks and sizes as the end's whole report, so the hand-over changes nothing.
    @Test func theLastPartialIsTheResult() async throws {
        let t = seeded()
        let s = try services(t)
        let report = try s.junkReport()
        let m = JunkModel(services: s)
        let n = m.beginRead()
        var all: [String: PrivateSize.Reading?] = [:]
        var totals: [Int64] = []
        for g in report.groups {
            let sizes = s.freesReadings(g.items.filter { $0.blockers.isEmpty }.map(\.path))
            all.merge(sizes) { a, _ in a }
            m.absorb([JunkModel.Found(group: g, sizes: sizes)], read: n)
            totals.append(m.total)
        }
        // The figure only rises while the read runs.
        #expect(totals == totals.sorted())
        let partial = (m.total, m.ticked, m.tickedCommands, m.privateBytes, PileItem.items(m))
        m.endRead(n, .success((report, all)))
        #expect(m.phase == .ready)
        #expect(m.total == partial.0)
        #expect(m.ticked == partial.1)
        #expect(m.tickedCommands == partial.2)
        #expect(m.privateBytes == partial.3)
        #expect(PileItem.items(m) == partial.4)
    }

    /// While the rules are read the page hears at most about six times a second, the figure never falls, and after the
    /// end nothing more arrives: a late delivery of the same read is dropped, and the model stays still.
    @Test func findingsArriveAtALowRateAndNothingAfterTheEnd() async throws {
        let t = seeded()
        let m = JunkModel(services: try streaming(t, pause: 0.012))
        let started = Date()
        let task = Task { await m.scan() }
        var states: [Int] = []
        var totals: [Int64] = []
        while m.phase != .ready {
            if m.running != nil {
                let count = m.report?.groups.count ?? 0
                if states.last != count { states.append(count) }
                totals.append(m.total)
            }
            try await Task.sleep(for: .milliseconds(3))
        }
        await task.value
        let seconds = Date().timeIntervalSince(started)
        // It streamed: more than one state was shown before the end.
        #expect(states.count >= 3)
        // At a fixed low rate: one state at the press, then at most one per interval, and one trailing.
        #expect(Double(states.count) <= seconds / JunkModel.feedInterval + 2)
        #expect(totals == totals.sorted())
        // Nothing after the end.
        let groups = m.report?.groups, total = m.total, ticked = m.ticked
        m.absorb([JunkModel.Found(group: groups![0], sizes: [:])], read: 1)
        try await Task.sleep(for: .milliseconds(500))
        #expect(m.report?.groups == groups && m.total == total && m.ticked == ticked)
        #expect(m.running == nil && m.readingLine == nil)
    }

    /// The figure while the rules are read is what can go so far, the same on Junk, the Overview and the sidebar;
    /// when the read ends "so far" goes and the figure stays.
    @Test func theFigureSaysSoFarAndKeepsItsValueAtTheEnd() async throws {
        let t = seeded()
        let s = try services(t)
        let report = try s.junkReport()
        let app = AppModel(overview: OverviewModel(services: s), junk: JunkModel(services: s))
        let m = app.junk
        let n = m.beginRead()
        #expect(CanGo.figure(m).text == "Looking…")
        var all: [String: PrivateSize.Reading?] = [:]
        for g in report.groups {
            let sizes = s.freesReadings(g.items.filter { $0.blockers.isEmpty }.map(\.path))
            all.merge(sizes) { a, _ in a }
            m.absorb([JunkModel.Found(group: g, sizes: sizes)], read: n)
        }
        let during = CanGo.figure(m)
        #expect(during.qualifier == "can go so far")
        #expect(CanGo.overviewFigure(app) == during)
        #expect(CanGo.sidebar(m) == during.text)
        m.endRead(n, .success((report, all)))
        let after = CanGo.figure(m)
        #expect(after.text == during.text && after.value == during.value)
        #expect(after.qualifier == "can go")
    }

    /// Over an earlier result, its blocks stay on the pile as outlines with no figure until their rule is read, the
    /// pile cannot be pressed while it is read, and an outline never becomes a chip.
    @Test func earlierBlocksAreOutlinesUntilTheirRuleIsRead() async throws {
        let t = seeded()
        let s = try services(t)
        let report = try s.junkReport()
        let m = JunkModel(services: s)
        await m.scan()
        let before = PileItem.items(m)
        #expect(before.count >= 2)
        let n = m.beginRead()
        #expect(PileItem.items(m).allSatisfy { $0.unread })
        #expect(Set(PileItem.items(m).map(\.id)) == Set(before.map(\.id)))
        let first = try #require(report.groups.first { g in before.contains { $0.id == g.ruleId } })
        let upTo = try #require(report.groups.firstIndex { $0.ruleId == first.ruleId })
        for g in report.groups[...upTo] {
            m.absorb([JunkModel.Found(group: g, sizes: s.freesReadings(g.items.filter { $0.blockers.isEmpty }.map(\.path)))], read: n)
        }
        let items = PileItem.items(m)
        #expect(items.first { $0.id == first.ruleId }?.unread == false)
        #expect(items.filter { $0.unread }.count == before.count - 1)
        let layout = JunkScene.layout(model: m, phase: JunkScenePhase(m), meter: nil, size: CGSize(width: 800, height: 400))
        #expect(layout.blocks.allSatisfy { $0.content.opens == nil })
        #expect(layout.blocks.filter { $0.content.unread }.allSatisfy { $0.content.figure.isEmpty })
        #expect(layout.pile?.chips.contains { $0.unread } == false)
    }

    /// The line under the headline names the rule read now, in plain words, and every rule has one.
    @Test func theLineNamesTheRuleInPlainWords() throws {
        #expect(JunkModel.readingWords("App caches") == "Reading app caches…")
        #expect(JunkModel.readingWords("Xcode build data (DerivedData)") == "Reading Xcode build data…")
        #expect(JunkModel.readingWords("uv cache, unused entries") == "Reading uv cache…")
        #expect(JunkModel.readingWords("Old iOS device support") == "Reading old iOS device support…")
        for r in try RuleLoader.loadBundled().rules {
            let line = JunkModel.readingWords(r.title)
            #expect(line.hasPrefix("Reading ") && line.hasSuffix("…") && !line.contains("(") && !line.contains(","))
        }
    }

    /// A first walk of the disk draws the used space from its first sizes: what is not read yet is one outline, so the
    /// Map's whole stays the used space and a block only grows while the outline gives way.
    @Test func aFirstWalkKeepsTheMapsScaleAndBlocksOnlyGrow() {
        let gb: Int64 = 1_000_000_000
        let volume = VolumeFacts(mountPoint: "/", fileSystem: "apfs", device: 1, totalCapacity: 500 * gb, available: 200 * gb,
                                 availableForImportantUsage: nil, availableForOpportunisticUsage: nil, volumeUsed: 280 * gb)
        func progress(_ k: Int64) -> OverviewProgress {
            let parts = [OverviewPart(path: "/Applications", bytes: 10 * gb * k, dealtWith: "Apps tab", partlyRefused: false),
                         OverviewPart(path: "/Users/sample/Pictures", bytes: 20 * gb * k, dealtWith: "", partlyRefused: false)]
            return OverviewProgress(seconds: Double(k), entries: 0, namedSoFar: 30 * gb * k, parts: parts, volume: volume)
        }
        var previous: [MapID: Int64] = [:]
        for k in Int64(1)...5 {
            let tree = MapAdapter.tree(progress: progress(k), home: "/Users/sample")
            #expect(tree.bytes == 300 * gb)
            let unread = tree.children.first { $0.id == MapAdapter.unreadID }
            #expect(unread?.unread == true)
            #expect(unread?.bytes == 280 * gb - 30 * gb * k)
            var now: [MapID: Int64] = [:]
            func walk(_ n: MapNode) { if !n.unread { now[n.id] = n.bytes }; n.children.forEach(walk) }
            walk(tree)
            for (id, b) in previous { #expect((now[id] ?? 0) >= b) }
            previous = now
        }
    }
}
