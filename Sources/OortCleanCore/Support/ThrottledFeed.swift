// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Dispatch
import Foundation

/// Hands what a running read finds to whoever shows it, at most once per `interval` (docs/DESIGN.md section 4, "A
/// scan"). The work adds values from any thread; `deliver` gets every value added since the last delivery, in order,
/// at once when the interval has passed, else when it passes. `finish()` ends it: what was not delivered is returned
/// to the caller, nothing is delivered after it returns, and no timer is left behind, so nothing runs once the read is
/// over. `deliver` is called with the feed's lock held: keep it short (hand the values to another queue) and never
/// call back into the feed from it.
public final class ThrottledFeed<Value: Sendable>: @unchecked Sendable {
    public let interval: Double
    private let deliver: @Sendable ([Value]) -> Void
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "oortclean.feed", qos: .userInitiated)
    private var pending: [Value] = []
    private var last = -Double.infinity
    private var timerSet = false
    private var finished = false
    private var count = 0

    public init(interval: Double, deliver: @escaping @Sendable ([Value]) -> Void) {
        self.interval = interval
        self.deliver = deliver
    }

    /// Deliveries made so far.
    public var deliveries: Int { lock.lock(); defer { lock.unlock() }; return count }

    public func add(_ v: Value) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return }
        pending.append(v)
        let now = monotonicSeconds()
        if now - last >= interval && !timerSet {
            send(now)
        } else if !timerSet {
            // The trailing edge: what came in since the last delivery goes when the interval has passed, even when
            // nothing more comes (a rule that takes long after one that found something).
            timerSet = true
            let wait = max(0, last + interval - now)
            queue.asyncAfter(deadline: .now() + wait) { [weak self] in self?.fire() }
        }
    }

    private func fire() {
        lock.lock()
        defer { lock.unlock() }
        timerSet = false
        guard !finished, !pending.isEmpty else { return }
        send(monotonicSeconds())
    }

    /// Called with the lock held.
    private func send(_ now: Double) {
        let out = pending
        pending = []
        last = now
        count += 1
        deliver(out)
    }

    /// Ends the feed and returns what was not delivered. Nothing is delivered after this returns.
    @discardableResult
    public func finish() -> [Value] {
        lock.lock()
        defer { lock.unlock() }
        finished = true
        let out = pending
        pending = []
        return out
    }
}
