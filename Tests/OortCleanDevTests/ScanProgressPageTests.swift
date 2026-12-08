// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The scan's progress indicator on the pages (docs/DESIGN.md section 4, "A scan"): not there before a scan, there
// while it runs on Junk and the Overview, only rising, and gone after it, for a first scan and for Scan again from a
// result. On a dummy Mac at its realistic pace (Junk's rules over 1.5 s, a first walk over about 3 s).

import OortCleanCore
@testable import OortCleanDev
@testable import OortCleanUI
import Testing

@MainActor @Suite(.serialized) struct ScanProgressPageTests {
    func mac(savedMap: Bool) -> AppModel {
        var sc = DummyScenario.make(.typical256)
        sc.savedMap = savedMap
        return AppModel(services: DummyDisk(sc, clock: DummyClock(.realistic)).services())
    }

    func reading(_ s: ScanReading) -> Double? { if case .reading(let f) = s { f } else { nil } }

    /// Runs `scan` and samples both indicators while it runs.
    func sample(_ m: AppModel, _ scan: @escaping @MainActor () async -> Void) async throws -> (junk: [Double], overview: [Double]) {
        var junk: [Double] = [], overview: [Double] = []
        let task = Task { await scan() }
        // The press starts the reads; under a loaded test run that can take a while.
        for _ in 0..<1000 where !m.isScanning { try await Task.sleep(for: .milliseconds(2)) }
        while m.isScanning {
            if let f = reading(ScanReading.junk(m.junk)), junk.last != f { junk.append(f) }
            if let f = reading(m.overviewScan), overview.last != f { overview.append(f) }
            try await Task.sleep(for: .milliseconds(10))
        }
        await task.value
        return (junk, overview)
    }

    @Test(arguments: [false, true])
    func theIndicatorIsThereOnlyWhileAScanRuns(_ savedMap: Bool) async throws {
        let m = mac(savedMap: savedMap)
        await m.start()
        #expect(reading(ScanReading.junk(m.junk)) == nil)
        #expect(reading(m.overviewScan) == nil)
        #expect(reading(ScanReading.apps(m.apps)) == nil)

        let first = try await sample(m) { await m.scan() }
        // The walk goes on after the last read returns: wait for it.
        for _ in 0..<600 where m.overview.isScanning { try await Task.sleep(for: .milliseconds(10)) }
        #expect(first.junk.count >= 2, "Junk's indicator was seen \(first.junk.count) times")
        #expect(first.overview.count >= 2, "the Overview's indicator was seen \(first.overview.count) times")
        #expect(first.junk == first.junk.sorted())
        #expect(first.overview == first.overview.sorted())
        #expect(reading(ScanReading.junk(m.junk)) == nil)
        #expect(reading(m.overviewScan) == nil)
        #expect(m.scanMeter.joined.isEmpty)

        // Scan again from the result: the same measures, from nothing.
        let again = try await sample(m) { await m.scanAgain() }
        for _ in 0..<600 where m.overview.isScanning { try await Task.sleep(for: .milliseconds(10)) }
        #expect(again.junk.count >= 2)
        #expect(again.junk == again.junk.sorted())
        #expect(again.overview == again.overview.sorted())
        #expect((again.overview.first ?? 1) < 0.5)
        #expect(reading(ScanReading.junk(m.junk)) == nil)
        #expect(reading(m.overviewScan) == nil)
    }
}
