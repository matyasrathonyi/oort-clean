// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The scan's progress indicator (docs/DESIGN.md section 4, "A scan"; the owner, 2026-12-08): how far a scan is, as a
// count of what is done out of what there is. Junk counts its rules, Apps the apps sized out of the apps listed, the
// Overview's walk the bytes read out of the used bytes. It only rises, reaches the whole at the end, and is not there
// before or after a scan. Real rules on a temporary home folder each test makes and removes.

import Foundation
import OortCleanCore
@testable import OortCleanUI
import Testing

@MainActor @Suite(.serialized) struct ScanProgressTests {

    func seeded() -> TempHome {
        let t = TempHome()
        t.write("Library/Caches/com.example.browser/cache.db", bytes: 300_000)
        t.write("Library/Developer/Xcode/DerivedData/Sample-abc/Build/x.o", bytes: 400_000)
        t.write("Downloads/Old.dmg", bytes: 100_000)
        return t
    }

    /// The matcher says how many rules it reads before the first, and every one of them is matched once.
    @Test func theMatcherSaysHowManyRulesItReads() throws {
        let t = seeded()
        let rules = try RuleLoader.loadBundled(), deny = try DenyList.loadBundled()
        let m = Matcher(rules: rules, denyList: deny, home: t.home, liveState: FakeLive(), runner: RefusingCommandRunner())
        var events: [JunkScanEvent] = []
        let r = m.report { events.append($0) }
        guard case .starts(let n) = events.first else { Issue.record("no count first"); return }
        let expected = rules.rules.filter { $0.target.kind != .chosenFiles }.count
        #expect(n == expected)
        #expect(n == r.groups.count)
        #expect(events.filter { if case .matched = $0 { true } else { false } }.count == n)
    }

    /// Junk's fraction is the rules done out of the rules to read: right for a known count, only rising, 1 at the
    /// last rule, and nil before the read and after it.
    @Test func junkCountsItsRules() async throws {
        let t = seeded()
        let s = try services(t)
        let report = try s.junkReport()
        let m = JunkModel(services: s)
        #expect(m.readFraction == nil)
        #expect(ScanReading.junk(m) == .done)
        let n = m.beginRead()
        #expect(m.readFraction == 0)
        let total = report.groups.count
        var seen: [Double] = []
        for (k, g) in report.groups.enumerated() {
            m.absorb([JunkModel.Found(group: g, sizes: [:], done: k + 1, of: total)], read: n)
            let f = try #require(m.readFraction)
            #expect(abs(f - Double(k + 1) / Double(total)) < 1e-9)
            seen.append(f)
        }
        #expect(seen == seen.sorted())
        #expect(seen.last == 1)
        // A late or repeated count never takes it back.
        m.absorb([JunkModel.Found(group: report.groups[0], sizes: [:], done: 1, of: total)], read: n)
        #expect(m.readFraction == 1)
        m.endRead(n, .success((report, [:])))
        #expect(m.readFraction == nil)
        #expect(ScanReading.junk(m) == .done)
    }

    /// A whole read rule by rule, as the app runs it: the fraction the page saw only rose and the read ended on nil.
    @Test func aRealReadOnlyRises() async throws {
        let t = seeded()
        let m = JunkModel(services: try streaming(t, pause: 0.01))
        let task = Task { await m.scan() }
        var seen: [Double] = []
        while m.phase != .ready {
            if let f = m.readFraction, seen.last != f { seen.append(f) }
            try await Task.sleep(for: .milliseconds(2))
        }
        await task.value
        #expect(seen.count >= 2)
        #expect(seen == seen.sorted())
        #expect(m.readFraction == nil)
    }

    /// A failed read: the indicator fades where it is, it does not fill.
    @Test func aFailedReadSaysFailed() throws {
        let t = seeded()
        let m = JunkModel(services: try services(t))
        let n = m.beginRead()
        m.endRead(n, .failure(CocoaError(.fileReadUnknown)))
        #expect(ScanReading.junk(m) == .failed)
    }

    /// The Overview's walk: the bytes read out of the volume's used bytes, the "Not read yet" outline's measure.
    @Test func theWalkCountsBytesOutOfTheUsedBytes() throws {
        let t = seeded()
        let o = OverviewModel(services: try services(t))
        #expect(o.walkFraction == nil)
        o.filmStarts()
        #expect(o.walkFraction == 0)
        let gb: Int64 = 1 << 30
        let v = VolumeFacts(mountPoint: "/", fileSystem: "apfs", device: 1, totalCapacity: 500 * gb, available: 300 * gb,
                            availableForImportantUsage: nil, availableForOpportunisticUsage: nil, volumeUsed: 160 * gb)
        for (named, want) in [(Int64(40), 0.25), (80, 0.5), (160, 1.0), (200, 1.0)] {
            o.receive(OverviewModel.Received(.progress(OverviewProgress(seconds: 1, entries: 1, namedSoFar: named * gb, parts: [], volume: v))))
            #expect(o.walkFraction == want)
        }
        o.receive(OverviewModel.Received(.failed("stopped")))
        #expect(o.walkFraction == nil)
    }

    /// The Overview's scan: each read that joins is an equal share; one that ends counts whole until all are over;
    /// nothing running is no scan, and the next starts from nothing.
    @Test func theOverviewsScanIsEqualSharesOfItsReads() {
        var m = ScanMeter()
        func near(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 1e-9 } ?? false }
        #expect(m.take([:]) == nil)
        #expect(near(m.take([.walk: 0.2, .rules: 0.6]), 0.4))
        // Junk ends first: its share stays whole.
        #expect(near(m.take([.walk: 0.5]), 0.75))
        // Apps joins late.
        #expect(near(m.take([.walk: 0.5, .apps: 0.0]), 0.5))
        #expect(near(m.take([.walk: 1.0, .apps: 1.0]), 1))
        #expect(m.take([:]) == nil)
        #expect(m.joined.isEmpty)
        #expect(near(m.take([.rules: 0.1]), 0.1))
    }

    /// The bar's fill: it never moves back, even when its target would; it reaches the whole at the end and fades; a
    /// failed scan fades where it is; Reduce Motion steps. Sampled at 120 Hz through a scan's hand-overs.
    @Test func theFillNeverMovesBackAndEndsFull() {
        var track = ScanBarTrack()
        var at = 0.0
        var fills: [Double] = []
        let states: [ScanReading] = [.reading(0), .reading(0.1), .reading(0.12), .reading(0.4), .reading(0.3), .reading(0.41), .reading(0.9), .done]
        for (k, s) in states.enumerated() {
            let t0 = Double(k) / 6
            track = track.toward(s, at: t0 - at, reduceMotion: false)
            at = t0
            for i in 0..<20 { fills.append(track.at(Double(i) / 120, reduceMotion: false).fill) }
        }
        for i in 1..<fills.count { #expect(fills[i] >= fills[i - 1] - 1e-12, "moved back at \(i): \(fills[i - 1]) to \(fills[i])") }
        // A target that fell (0.4 then 0.3) holds.
        #expect(track.to == 1)
        let end = track.at(1, reduceMotion: false)
        #expect(abs(end.fill - 1) < 1e-3)
        #expect(end.opacity == 0)
        // A new scan after the end starts from nothing.
        let next = track.toward(.reading(0.05), at: 1, reduceMotion: false)
        #expect(next.from == 0 && next.to == 0.05 && next.toOpacity == 1)

        let failed = ScanBarTrack.shown(.reading(0.3)).toward(.failed, at: 0, reduceMotion: false)
        #expect(failed.to == 0.3 && failed.at(1, reduceMotion: false).opacity == 0)
        let stepped = ScanBarTrack.shown(.reading(0.3)).toward(.reading(0.6), at: 0, reduceMotion: true)
        #expect(stepped.at(0.001, reduceMotion: true).fill == 0.6)
        // Never shown, nothing to fade: an end leaves it as it was.
        #expect(ScanBarTrack().toward(.done, at: 0, reduceMotion: false) == ScanBarTrack())
    }

    /// A read of the apps behind a shown grid tells how far it is only when it moved by a fiftieth, and at the end.
    @Test func appsBehindAShownGridHearFiftieths() {
        let h = AppsModel.HowFar()
        let bundles = (0..<200).map { i in
            AppBundle(path: "/dev/null/App \(i).app", bundleId: "com.example.a\(i)", name: "App \(i)", version: nil, teamId: nil,
                      groupIds: [], nestedIds: [], executables: [], fromAppStore: false, hasSystemExtension: false, movable: true,
                      moveBlock: nil, identity: ItemIdentity(device: 1, inode: UInt64(i + 1), type: .directory, size: 0, mtimeNanos: 0))
        }
        var told: [(Int, Int)] = []
        if let c = h.step(.listed(bundles)) { told.append(c) }
        for b in bundles { if let c = h.step(.sized(path: b.path, trueSize: 1)) { told.append(c) } }
        #expect(told.count == 51)
        #expect(told.first! == (0, 200))
        #expect(told.last! == (200, 200))
        #expect(told.map(\.0) == told.map(\.0).sorted())
    }
}
