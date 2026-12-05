// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Reading what other programs control without being led astray: a small file is read at most up to a bound, from the
// descriptor that was checked, and a path is resolved one part at a time, stopping before it enters a place macOS
// guards with a prompt, a cloud folder, a file not downloaded, or another volume.

import Darwin
import Foundation

/// Small files other programs write: launchd plists, Info.plists, a container's record.
public enum SmallFile {
    /// A launchd plist is a few KB. Anything bigger is not read.
    public static let plistMax = 1 << 20
    /// An app's Info.plist or a container's record can carry long lists; still far below this.
    public static let infoPlistMax = 4 << 20

    /// The file's bytes, or nil. Opened without following a link at its last part and without waiting (a FIFO opens
    /// at once and is then refused), checked with `fstat` on that same descriptor to be a regular file of at most
    /// `max` bytes, and read from it, never more than `max` bytes.
    public static func read(_ path: String, max: Int) -> Data? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size >= 0, st.st_size <= Int64(max) else { return nil }
        let want = Int(st.st_size)
        var data = Data(count: want + 1)
        var got = 0
        let ok = data.withUnsafeMutableBytes { (buf: UnsafeMutableRawBufferPointer) -> Bool in
            guard let base = buf.baseAddress else { return want == 0 }
            while got <= want {
                let n = Darwin.read(fd, base + got, want + 1 - got)
                if n < 0 { if errno == EINTR { continue }; return false }
                if n == 0 { break }
                got += n
            }
            return true
        }
        // A file that grew past its size since fstat is not the file that was checked.
        guard ok, got <= want else { return nil }
        return data.prefix(got)
    }

    /// A property list dictionary from a small file, or nil.
    public static func plist(_ path: String, max: Int = plistMax) -> [String: Any]? {
        guard let d = read(path, max: max) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: d, format: nil)) as? [String: Any]
    }
}

/// A path resolved one part at a time, so nothing is opened, stat'd or read inside a guarded place on the way.
public enum SafePath {
    public enum Resolved: Equatable, Sendable {
        /// The real path, with every link followed and every `.` and `..` gone. Its last part exists.
        case real(String)
        /// A part does not exist.
        case missing
        /// The path, or a link on its way, leads into a place macOS guards with a prompt, a cloud folder, or to a
        /// file or folder not downloaded. Nothing inside was touched.
        case guarded
        /// On another volume, which may be unplugged or slow: not looked at.
        case otherVolume
        /// Not absolute, too many links, or the system refused a look.
        case unreadable
    }

    static let maxLinks = 32

    /// The home folder as written and as its real path, for the guarded-place check.
    public static func homes(_ home: String) -> [String] {
        guard case .real(let r) = resolve(home, homes: []), r != home else { return [home] }
        return [home, r]
    }

    /// True when `path` is a guarded place of one of `homes` (`ProtectedPlaces`, the scan engine's list), lies inside
    /// one, or is in a cloud folder.
    public static func isGuarded(_ path: String, homes: [String]) -> Bool {
        homes.contains { ProtectedPlaces.isProtected(path, home: $0) } || CloudPlaces.containsCloudComponent(path)
    }

    public static func resolve(_ path: String, home: String) -> Resolved { resolve(path, homes: homes(home)) }

    /// Each part is checked against the guarded places before it is looked at, and a link's target goes through the
    /// same checks. A dataless part stops the walk before anything inside it is looked at.
    public static func resolve(_ path: String, homes: [String]) -> Resolved {
        guard path.hasPrefix("/"), !path.unicodeScalars.contains(where: { $0.value == 0 }) else { return .unreadable }
        var pending = path.split(separator: "/").map(String.init)
        var done: [String] = []
        var links = 0
        while !pending.isEmpty {
            let c = pending.removeFirst()
            if c == "." { continue }
            if c == ".." { if !done.isEmpty { done.removeLast() }; continue }
            let p = "/" + (done + [c]).joined(separator: "/")
            if isGuarded(p, homes: homes) { return .guarded }
            if done == ["Volumes"] { return .otherVolume }
            var st = stat()
            guard lstat(p, &st) == 0 else {
                let e = errno
                return e == ENOENT || e == ENOTDIR ? .missing : .unreadable
            }
            if st.st_mode & S_IFMT == S_IFLNK {
                links += 1
                guard links <= maxLinks else { return .unreadable }
                var buf = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
                let n = readlink(p, &buf, Int(PATH_MAX))
                guard n > 0 else { return .unreadable }
                let target = String(decoding: buf[0..<n].map { UInt8(bitPattern: $0) }, as: UTF8.self)
                if target.hasPrefix("/") { done = [] }
                pending = target.split(separator: "/").map(String.init) + pending
                continue
            }
            if st.st_flags & sfDataless != 0 { return .guarded }
            done.append(c)
        }
        return .real("/" + done.joined(separator: "/"))
    }
}
