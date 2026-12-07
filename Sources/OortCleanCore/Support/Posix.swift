// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation

/// The kind of a file-system object, from its mode bits.
public enum ObjectType: String, Codable, Sendable {
    case file, directory, symlink, other

    init(mode: mode_t) {
        switch mode & S_IFMT {
        case S_IFREG: self = .file
        case S_IFDIR: self = .directory
        case S_IFLNK: self = .symlink
        default: self = .other
        }
    }
}

/// What makes an item the same item: device, inode, type, size and modification time.
/// `size` is the logical size from lstat. `mtimeNanos` is nanoseconds since 1970.
public struct ItemIdentity: Codable, Equatable, Sendable {
    public var device: Int32
    public var inode: UInt64
    public var type: ObjectType
    public var size: Int64
    public var mtimeNanos: Int64

    public init(device: Int32, inode: UInt64, type: ObjectType, size: Int64, mtimeNanos: Int64) {
        self.device = device; self.inode = inode; self.type = type; self.size = size; self.mtimeNanos = mtimeNanos
    }

    /// The identity of the item at `path` now, without following a last symlink. Nil when it is not there.
    public static func read(_ path: String) -> ItemIdentity? { lstatItem(path).map(ItemIdentity.init) }

    init(_ st: stat) {
        device = st.st_dev
        inode = st.st_ino
        type = ObjectType(mode: st.st_mode)
        size = Int64(st.st_size)
        mtimeNanos = Int64(st.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(st.st_mtimespec.tv_nsec)
    }
}

/// lstat that never follows the last component.
func lstatItem(_ path: String) -> stat? {
    var st = stat()
    return lstat(path, &st) == 0 ? st : nil
}

func errnoText(_ e: Int32) -> String { String(cString: strerror(e)) }

/// Monotonic seconds, for timing.
public func monotonicSeconds() -> Double {
    var ts = timespec()
    clock_gettime(CLOCK_MONOTONIC_RAW, &ts)
    return Double(ts.tv_sec) + Double(ts.tv_nsec) / 1e9
}

let sfDataless = UInt32(SF_DATALESS)
let sfFirmlink = UInt32(SF_FIRMLINK)

/// Splits an absolute path into components. Returns nil for a path that is not absolute, has an empty
/// component, a "." or ".." component, or a control character. "/" gives an empty array.
func strictComponents(_ path: String) -> [String]? {
    guard path.hasPrefix("/") else { return nil }
    if path == "/" { return [] }
    if path.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) { return nil }
    var body = Substring(path.dropFirst())
    if body.hasSuffix("/") { body = body.dropLast() }
    let parts = body.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    for p in parts where p.isEmpty || p == "." || p == ".." { return nil }
    return parts
}

/// True when `path` equals `root` or lies under it, compared by whole components.
func isSameOrUnder(_ path: String, _ root: String) -> Bool {
    if root == "/" { return path.hasPrefix("/") }
    return path == root || path.hasPrefix(root + "/")
}

/// Resolves every symlink in an existing path. Returns nil if the path does not exist.
func resolvedPath(_ path: String) -> String? {
    guard let r = realpath(path, nil) else { return nil }
    defer { free(r) }
    return String(cString: r)
}
