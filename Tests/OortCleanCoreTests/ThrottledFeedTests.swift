// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation
@testable import OortCleanCore
import Testing

/// The feed that hands a running read's findings to the page (docs/DESIGN.md section 4, "A scan").
@Suite struct ThrottledFeedTests {
    final class Log: @unchecked Sendable {
        let lock = NSLock()
        var batches: [(at: Double, values: [Int])] = []
        func add(_ v: [Int]) { lock.lock(); batches.append((monotonicSeconds(), v)); lock.unlock() }
        var all: [(at: Double, values: [Int])] { lock.lock(); defer { lock.unlock() }; return batches }
    }

    /// At most one delivery per interval, every value once and in order, the first at once and the last when the
    /// interval has passed even when nothing more comes.
    @Test func deliversAtMostOncePerIntervalInOrder() throws {
        let log = Log()
        let feed = ThrottledFeed<Int>(interval: 0.1) { log.add($0) }
        let t0 = monotonicSeconds()
        for i in 0..<60 { feed.add(i); Thread.sleep(forTimeInterval: 0.01) }
        // The trailing delivery comes without another value.
        Thread.sleep(forTimeInterval: 0.25)
        let b = log.all
        #expect(b.flatMap(\.values) == Array(0..<60))
        #expect(b.first?.values == [0])
        #expect(b.first!.at - t0 < 0.05)
        for k in 1..<b.count { #expect(b[k].at - b[k - 1].at >= 0.1 - 0.005) }
        #expect(b.count <= Int((monotonicSeconds() - t0) / 0.1) + 1)
        #expect(feed.finish().isEmpty)
    }

    /// `finish` returns what was not delivered and nothing is delivered after it, not even by a timer already set.
    @Test func nothingIsDeliveredAfterFinish() throws {
        let log = Log()
        let feed = ThrottledFeed<Int>(interval: 0.2) { log.add($0) }
        feed.add(1)
        feed.add(2)
        feed.add(3)
        let left = feed.finish()
        #expect(left == [2, 3])
        feed.add(4)
        Thread.sleep(forTimeInterval: 0.35)
        #expect(log.all.flatMap(\.values) == [1])
        #expect(feed.deliveries == 1)
    }
}
