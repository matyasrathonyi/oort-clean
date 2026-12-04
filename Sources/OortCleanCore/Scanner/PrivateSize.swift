// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation

/// The APFS private size: bytes not shared with a clone or a snapshot, which a delete would free at once
/// (ATTR_CMNEXT_PRIVATESIZE in getattrlist(2)). Read only on request, for the items a person may remove.
public enum PrivateSize {
    /// Private size of one object, without following a symlink. Nil when it cannot be read.
    public static func read(_ path: String) -> Int64? {
        var al = attrlist()
        al.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        al.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS)
        al.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
        var buf = [UInt8](repeating: 0, count: 64)
        let rc = buf.withUnsafeMutableBytes {
            getattrlist(path, &al, $0.baseAddress, $0.count, UInt32(FSOPT_NOFOLLOW) | UInt32(FSOPT_ATTR_CMN_EXTENDED))
        }
        if rc != 0 { return nil }
        return buf.withUnsafeBytes { b -> Int64? in
            // u32 length, attribute_set_t (5 x u32), then the off_t.
            let returnedFork = b.loadUnaligned(fromByteOffset: 4 + 16, as: UInt32.self)
            guard returnedFork & UInt32(ATTR_CMNEXT_PRIVATESIZE) != 0 else { return nil }
            return b.loadUnaligned(fromByteOffset: 24, as: Int64.self)
        }
    }

    /// Private size of `name` inside the open folder `dirFd`, without following a symlink. Nil when it cannot be
    /// read. Used by the scanner for large files that may share blocks.
    static func read(dirFd: Int32, name: UnsafePointer<CChar>) -> Int64? {
        var al = attrlist()
        al.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        al.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS)
        al.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
        var buf = (UInt64(0), UInt64(0), UInt64(0), UInt64(0), UInt64(0), UInt64(0), UInt64(0), UInt64(0))
        let size = MemoryLayout.size(ofValue: buf)
        return withUnsafeMutableBytes(of: &buf) { b -> Int64? in
            let rc = getattrlistat(dirFd, name, &al, b.baseAddress, size, UInt(FSOPT_NOFOLLOW) | UInt(FSOPT_ATTR_CMN_EXTENDED))
            if rc != 0 { return nil }
            let returnedFork = b.loadUnaligned(fromByteOffset: 4 + 16, as: UInt32.self)
            guard returnedFork & UInt32(ATTR_CMNEXT_PRIVATESIZE) != 0 else { return nil }
            return b.loadUnaligned(fromByteOffset: 24, as: Int64.self)
        }
    }

    /// Private bytes of a file, or of a whole folder tree, for each given path. A folder is walked with the
    /// scanner in private-size mode. Paths that cannot be read map to nil.
    public static func read(paths: [String], threads: Int = 4) -> [String: Int64?] {
        var out: [String: Int64?] = [:]
        var opts = ScanOptions()
        opts.privateSizes = true
        opts.keepIndex = false
        opts.threads = threads
        let scanner = Scanner(options: opts)
        for p in paths {
            guard let st = lstatItem(p) else { out[p] = .some(nil); continue }
            if st.st_mode & S_IFMT == S_IFDIR {
                out[p] = .some(scanner.scan(p).totals.privateBytes)
            } else {
                out[p] = .some(read(p))
            }
        }
        return out
    }
}
