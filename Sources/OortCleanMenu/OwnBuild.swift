// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Whether the menu bar part still runs the build that sits at its own path (docs/MENU-BAR.md, "After an update").
// macOS starts the login item once and keeps that process; without these checks it ran the old build until logout
// while the app was updated or rebuilt under it. Two checks, one on each side:
//
// - The menu bar part's own: its build is its executable file as it was when the process started (device, inode,
//   size and modification time). A new copy of the app, a rebuild or a new signature gives the file at that path
//   another inode, size or time. One `stat`, made when the app posts its notice (at the app's launch, and when a
//   switch changes). No timer and no file watch: nothing runs while nothing changes.
// - The app's, which also catches a menu bar part from before this check existed: the process started before its
//   executable file was last created or changed (the file's status change time, which a copy cannot carry over).

import Darwin
import Foundation

/// A file as `stat` sees it: enough to tell another file, or the same file rewritten, at the same path.
public struct FileIdentity: Equatable, Sendable {
    public var device: Int64
    public var inode: UInt64
    public var size: Int64
    public var modifiedSeconds: Int
    public var modifiedNanoseconds: Int

    init(_ s: stat) {
        device = Int64(s.st_dev); inode = UInt64(s.st_ino); size = Int64(s.st_size)
        modifiedSeconds = Int(s.st_mtimespec.tv_sec); modifiedNanoseconds = Int(s.st_mtimespec.tv_nsec)
    }

    /// The file at `path`, following links, or nil when there is none.
    public static func at(_ path: String) -> FileIdentity? {
        var s = stat()
        return stat(path, &s) == 0 ? FileIdentity(s) : nil
    }
}

/// When the process `pid` started, as the kernel keeps it; nil when it cannot be read.
public func processStart(pid: pid_t) -> Date? {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
    return Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000)
}

/// True when the file at `path` was created or changed after `date` (its status change time), or is gone.
public func fileChanged(_ path: String, after date: Date) -> Bool {
    var s = stat()
    guard stat(path, &s) == 0 else { return true }
    return Double(s.st_ctimespec.tv_sec) + Double(s.st_ctimespec.tv_nsec) / 1_000_000_000 > date.timeIntervalSince1970
}

/// The executable this process started from, read once at its start.
public struct OwnBuild: Sendable {
    public let executable: String
    public let identity: FileIdentity?

    public init(executable: String) {
        self.executable = executable
        identity = FileIdentity.at(executable)
    }

    /// The running process's own executable (`Bundle.main.executablePath`, else its first argument).
    public static func current() -> OwnBuild {
        OwnBuild(executable: Bundle.main.executablePath ?? CommandLine.arguments[0])
    }

    /// True when the file at the executable's path is no longer the one this process started from, or is gone.
    /// False when the start could not be read: never quit on a guess.
    public var replaced: Bool {
        guard let identity else { return false }
        return FileIdentity.at(executable) != identity
    }
}
