// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The menu bar part's readings (docs/MENU-BAR.md). Each is one cheap public call: no private API, no entitlement, no
// root, no prompt. Temperature in degrees has no public API, so only macOS's own heat state is read.

import Darwin
import Foundation
import IOKit.ps

/// Free and total space of the volume that holds a path.
public struct DiskSpace: Equatable, Sendable {
    public var free: Int64
    public var total: Int64
    public init(free: Int64, total: Int64) { self.free = free; self.total = total }
}

public enum DiskReader {
    /// One `statfs`: the space a normal process may use, as the app's Overview shows it (`volumeAvailableCapacity`).
    public static func read(_ path: String) -> DiskSpace? {
        var s = statfs()
        guard statfs(path, &s) == 0 else { return nil }
        let block = Int64(s.f_bsize)
        return DiskSpace(free: Int64(s.f_bavail) * block, total: Int64(s.f_blocks) * block)
    }
}

/// Memory in use, as Activity Monitor adds it up: app memory, wired and compressed.
public struct MemoryUse: Equatable, Sendable {
    public var used: Int64
    public var total: Int64
    public init(used: Int64, total: Int64) { self.used = used; self.total = total }
}

public enum MemoryReader {
    /// One send right for the life of the process: `mach_host_self()` adds a reference at every call.
    nonisolated(unsafe) static let host = mach_host_self()

    public static func read() -> MemoryUse? {
        var s = vm_statistics64()
        var n = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let r = withUnsafeMutablePointer(to: &s) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics64(host, HOST_VM_INFO64, $0, &n) }
        }
        guard r == KERN_SUCCESS else { return nil }
        let page = Int64(sysconf(_SC_PAGESIZE))
        let app = Int64(s.internal_page_count) - Int64(s.purgeable_count)
        let used = (max(0, app) + Int64(s.wire_count) + Int64(s.compressor_page_count)) * page
        return MemoryUse(used: used, total: Int64(ProcessInfo.processInfo.physicalMemory))
    }
}

/// macOS's memory pressure: how hard the system works to find memory.
public enum MemoryPressure: Int, Sendable, Equatable {
    case normal = 1, warning = 2, critical = 4

    /// `kern.memorystatus_vm_pressure_level`. The agent reads it once, then follows the dispatch event.
    public static func read() -> MemoryPressure? {
        var v: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &v, &size, nil, 0) == 0 else { return nil }
        return MemoryPressure(rawValue: Int(v))
    }

    public var words: String {
        switch self {
        case .normal: "normal"
        case .warning: "high"
        case .critical: "critical"
        }
    }
}

/// The share of all cores in use between two readings.
public struct CPUReader: Sendable {
    public struct Ticks: Equatable, Sendable {
        public var busy: UInt64
        public var all: UInt64
        public init(busy: UInt64, all: UInt64) { self.busy = busy; self.all = all }
    }
    private var last: Ticks?

    public init() {}

    /// `host_statistics(HOST_CPU_LOAD_INFO)`: the ticks of all cores, added up by the kernel.
    public static func ticks() -> Ticks? {
        var info = host_cpu_load_info()
        var n = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics(MemoryReader.host, HOST_CPU_LOAD_INFO, $0, &n) }
        }
        guard r == KERN_SUCCESS else { return nil }
        let t = info.cpu_ticks
        let user = UInt64(t.0), system = UInt64(t.1), idle = UInt64(t.2), nice = UInt64(t.3)
        return Ticks(busy: user + system + nice, all: user + system + idle + nice)
    }

    /// The busy share since the previous reading, 0 to 1. Nil at the first reading: there is nothing to compare.
    public mutating func sample(_ now: Ticks? = CPUReader.ticks()) -> Double? {
        guard let now else { return nil }
        defer { last = now }
        return Self.share(from: last, to: now)
    }

    public static func share(from a: Ticks?, to b: Ticks) -> Double? {
        guard let a, b.all > a.all, b.busy >= a.busy else { return nil }
        return min(1, Double(b.busy - a.busy) / Double(b.all - a.all))
    }

    /// Forgets the last reading, so a reading after a long pause is not an average over the pause.
    public mutating func reset() { last = nil }
}

/// The internal battery, when there is one.
public struct Battery: Equatable, Sendable {
    public var percent: Int
    public var charging: Bool
    public var onPower: Bool
    public var charged: Bool
    public init(percent: Int, charging: Bool, onPower: Bool, charged: Bool) {
        self.percent = percent; self.charging = charging; self.onPower = onPower; self.charged = charged
    }

    /// `IOPSCopyPowerSourcesInfo`. Nil on a Mac with no battery.
    public static func read() -> Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            return from(d)
        }
        return nil
    }

    /// The reading from one power source's description, so the arithmetic can be tested.
    public static func from(_ d: [String: Any]) -> Battery? {
        guard let cur = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { return nil }
        return Battery(percent: Swift.max(0, Swift.min(100, Int((Double(cur) / Double(max) * 100).rounded()))),
                       charging: d[kIOPSIsChargingKey] as? Bool ?? false,
                       onPower: d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                       charged: d[kIOPSIsChargedKey] as? Bool ?? false)
    }
}

/// Bytes in and out per second over every network interface but loopback.
public struct NetworkReader: Sendable {
    public struct Counts: Equatable, Sendable {
        /// Per interface: bytes in and out, as the kernel's 32-bit counters give them.
        public var byInterface: [String: (UInt32, UInt32)]
        public var at: Double
        public init(byInterface: [String: (UInt32, UInt32)], at: Double) { self.byInterface = byInterface; self.at = at }
        public static func == (a: Counts, b: Counts) -> Bool {
            a.at == b.at && a.byInterface.count == b.byInterface.count
                && a.byInterface.allSatisfy { k, v in b.byInterface[k].map { $0 == v } ?? false }
        }
    }
    public struct Rate: Equatable, Sendable {
        public var inPerSecond: Double
        public var outPerSecond: Double
        public init(inPerSecond: Double, outPerSecond: Double) { self.inPerSecond = inPerSecond; self.outPerSecond = outPerSecond }
    }
    private var last: Counts?

    public init() {}

    /// `getifaddrs` with each link's `if_data`. Reads counters only; opens no connection.
    public static func counts(at now: Double = MenuClock.seconds()) -> Counts? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else { return nil }
        defer { freeifaddrs(first) }
        var out: [String: (UInt32, UInt32)] = [:]
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let i = p {
            defer { p = i.pointee.ifa_next }
            guard let addr = i.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
                  i.pointee.ifa_flags & UInt32(IFF_LOOPBACK) == 0, i.pointee.ifa_flags & UInt32(IFF_UP) != 0,
                  let data = i.pointee.ifa_data else { continue }
            let d = data.assumingMemoryBound(to: if_data.self).pointee
            out[String(cString: i.pointee.ifa_name)] = (d.ifi_ibytes, d.ifi_obytes)
        }
        return Counts(byInterface: out, at: now)
    }

    public mutating func sample(_ now: Counts? = NetworkReader.counts()) -> Rate? {
        guard let now else { return nil }
        defer { last = now }
        return Self.rate(from: last, to: now)
    }

    /// The rate between two readings. A counter that wrapped past 4 GB is counted across the wrap; an interface that
    /// appeared since the last reading counts from the next one.
    public static func rate(from a: Counts?, to b: Counts) -> Rate? {
        guard let a, b.at > a.at else { return nil }
        var i: UInt64 = 0, o: UInt64 = 0
        for (name, now) in b.byInterface {
            guard let was = a.byInterface[name] else { continue }
            i += UInt64(now.0 &- was.0)
            o += UInt64(now.1 &- was.1)
        }
        let s = b.at - a.at
        return Rate(inPerSecond: Double(i) / s, outPerSecond: Double(o) / s)
    }

    public mutating func reset() { last = nil }
}

public enum MenuClock {
    /// Seconds on a clock that never goes back.
    public static func seconds() -> Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 }
}

/// macOS's heat state. The only public reading of heat; degrees need private calls.
public enum Heat {
    public static func words(_ s: ProcessInfo.ThermalState) -> String? {
        switch s {
        case .nominal, .fair: nil
        case .serious: "running hot"
        case .critical: "slowed by heat"
        @unknown default: nil
        }
    }
}
