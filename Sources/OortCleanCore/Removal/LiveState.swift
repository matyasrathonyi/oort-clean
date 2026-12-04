// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation

/// Answers the live-state questions of SPEC section 3 rule 6. "Unknown" is an answer, and callers treat it as
/// "do not remove".
public protocol LiveStateChecking: Sendable {
    /// Running processes that match any of the bundle ids or executable names. Nil when it cannot be told.
    func runningMatches(bundleIds: [String], processNames: [String]) -> [String]?
    /// Processes that hold the path, or anything inside it, open. Nil when it cannot be told.
    func openHolders(of path: String) -> [String]?
}

/// A snapshot of running processes and their open files, read with libproc. Only processes of this user can be
/// inspected without root; the count of the others is kept.
public final class ProcessSnapshot: LiveStateChecking, @unchecked Sendable {
    public struct Proc: Sendable {
        public var pid: Int32
        public var executable: String
        public var bundleId: String?
        /// Open vnode paths, the current folder included. Nil when the process could not be inspected.
        public var openPaths: [String]?
    }

    public let processes: [Proc]
    public let uninspected: Int

    public init(processes: [Proc], uninspected: Int) {
        self.processes = processes; self.uninspected = uninspected
    }

    /// Reads every process now. With `openFiles` false, only names and bundle ids are read.
    public static func take(openFiles: Bool = true) -> ProcessSnapshot? {
        let n = proc_listallpids(nil, 0)
        guard n > 0 else { return nil }
        var pids = [Int32](repeating: 0, count: Int(n) + 64)
        let got = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard got > 0 else { return nil }
        let me = getuid()
        var out: [Proc] = []
        var uninspected = 0
        var bundleCache: [String: String?] = [:]
        var pathBuf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        for pid in pids.prefix(Int(got)) where pid > 0 {
            let len = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
            guard len > 0 else { uninspected += 1; continue }
            let exe = String(decoding: pathBuf.prefix(Int(len)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            let bid: String?
            if let c = bundleCache[exe] { bid = c } else { bid = bundleId(forExecutable: exe); bundleCache[exe] = bid }
            var paths: [String]? = nil
            if openFiles {
                var info = proc_bsdshortinfo()
                let r = proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdshortinfo>.size))
                if r == Int32(MemoryLayout<proc_bsdshortinfo>.size) && info.pbsi_uid == me {
                    paths = openPathsOf(pid)
                }
                if paths == nil { uninspected += 1 }
            }
            out.append(Proc(pid: pid, executable: exe, bundleId: bid, openPaths: paths))
        }
        return ProcessSnapshot(processes: out, uninspected: uninspected)
    }

    static func openPathsOf(_ pid: Int32) -> [String]? {
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { return size == 0 ? [] : nil }
        let count = Int(size) / MemoryLayout<proc_fdinfo>.size + 16
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: count)
        let got = fds.withUnsafeMutableBytes { proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count)) }
        guard got >= 0 else { return nil }
        var paths: [String] = []
        for fd in fds.prefix(Int(got) / MemoryLayout<proc_fdinfo>.size) where fd.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
            var vi = vnode_fdinfowithpath()
            let r = proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &vi, Int32(MemoryLayout<vnode_fdinfowithpath>.size))
            if r == Int32(MemoryLayout<vnode_fdinfowithpath>.size) {
                let p = withUnsafeBytes(of: vi.pvip.vip_path) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
                if !p.isEmpty { paths.append(p) }
            }
        }
        var cwd = proc_vnodepathinfo()
        if proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &cwd, Int32(MemoryLayout<proc_vnodepathinfo>.size)) == Int32(MemoryLayout<proc_vnodepathinfo>.size) {
            let p = withUnsafeBytes(of: cwd.pvi_cdir.vip_path) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
            if !p.isEmpty { paths.append(p) }
        }
        return paths
    }

    /// The bundle id of the app whose executable this is, read from its Info.plist. No AppKit.
    static func bundleId(forExecutable exe: String) -> String? {
        guard let r = exe.range(of: ".app/Contents/MacOS/", options: .backwards) else { return nil }
        let plist = String(exe[..<r.lowerBound]) + ".app/Contents/Info.plist"
        guard let d = FileManager.default.contents(atPath: plist),
              let obj = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any] else { return nil }
        return obj["CFBundleIdentifier"] as? String
    }

    public func runningMatches(bundleIds: [String], processNames: [String]) -> [String]? {
        var hits: [String] = []
        for p in processes {
            let name = (p.executable as NSString).lastPathComponent
            if let b = p.bundleId, bundleIds.contains(b) { hits.append(b) }
            else if processNames.contains(name) { hits.append(name) }
        }
        return Array(Set(hits)).sorted()
    }

    /// Paths are compared after resolving symlinks, because the kernel reports resolved paths.
    public func openHolders(of path: String) -> [String]? {
        let target = resolvedPath(path) ?? path
        var hits: [String] = []
        for p in processes {
            guard let paths = p.openPaths else { continue }
            if paths.contains(where: { isSameOrUnder($0, target) }) {
                hits.append("\((p.executable as NSString).lastPathComponent) (\(p.pid))")
            }
        }
        return hits
    }
}
