// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The menu bar part's own cost, read with `proc_pid_rusage` for its budget (scripts/budgets.sh --agent): CPU time,
// interrupt wakeups and memory footprint of this process. Used only behind the agent's `--measure-usage` flag.

import Darwin
import Foundation

public struct SelfUsage: Equatable, Sendable {
    /// CPU time, user and system, in nanoseconds.
    public var cpuNanos: UInt64
    public var interruptWakeups: UInt64
    public var footprint: UInt64
    public var at: Double

    public static func read() -> SelfUsage? {
        var info = rusage_info_v4()
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        guard r == 0 else { return nil }
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        let ticks = info.ri_user_time + info.ri_system_time
        return SelfUsage(cpuNanos: ticks * UInt64(tb.numer) / UInt64(max(1, tb.denom)),
                         interruptWakeups: info.ri_interrupt_wkups, footprint: info.ri_phys_footprint, at: MenuClock.seconds())
    }

    /// Between two readings: CPU as a percent of one core, wakeups per second, and the footprint at the end in MB.
    public struct Window: Equatable, Sendable {
        public var cpuPercentOfOneCore: Double
        public var wakeupsPerSecond: Double
        public var footprintMB: Double
        public var seconds: Double

        public var json: String {
            String(format: #"{"seconds":%.1f,"cpuPercentOfOneCore":%.4f,"wakeupsPerSecond":%.3f,"footprintMB":%.1f}"#,
                   seconds, cpuPercentOfOneCore, wakeupsPerSecond, footprintMB)
        }
    }

    public static func window(from a: SelfUsage, to b: SelfUsage) -> Window {
        let s = max(0.001, b.at - a.at)
        return Window(cpuPercentOfOneCore: Double(b.cpuNanos &- a.cpuNanos) / 1e9 / s * 100,
                      wakeupsPerSecond: Double(b.interruptWakeups &- a.interruptWakeups) / s,
                      footprintMB: Double(b.footprint) / 1_048_576, seconds: s)
    }
}
