// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation

/// The APFS private size: bytes not shared with a clone or a snapshot, which a delete would free at once
/// (ATTR_CMNEXT_PRIVATESIZE in getattrlist(2)). Read only on request, for the items a person may remove.
public enum PrivateSize {
    /// What removing one object gives back, without following a symlink: its private size, plus the resource fork
    /// and compressed storage the private size leaves out when the file provably owns them (`frees`). Nil when it
    /// cannot be read.
    public static func read(_ path: String) -> Int64? { reading(path)?.frees }

    /// `read`, with what the file gives back once macOS removes the snapshots that hold its blocks
    /// (`heldBySnapshots`). Nil when it cannot be read.
    public static func reading(_ path: String) -> Reading? {
        var al = attrlist()
        al.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        al.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_CRTIME)
        al.fileattr = attrgroup_t(ATTR_FILE_LINKCOUNT) | attrgroup_t(ATTR_FILE_ALLOCSIZE)
        al.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE) | attrgroup_t(ATTR_CMNEXT_EXT_FLAGS)
        var buf = [UInt8](repeating: 0, count: 128)
        let rc = buf.withUnsafeMutableBytes {
            getattrlist(path, &al, $0.baseAddress, $0.count, UInt32(FSOPT_NOFOLLOW) | UInt32(FSOPT_ATTR_CMN_EXTENDED))
        }
        if rc != 0 { return nil }
        let r = buf.withUnsafeBytes { b -> (priv: Int64?, born: Double?, links: UInt32?, alloc: Int64?, ext: UInt64?) in
            // u32 length, attribute_set_t (5 x u32), then the attributes in the order of getattrlist(2).
            let rCommon = b.loadUnaligned(fromByteOffset: 4, as: UInt32.self)
            let rFile = b.loadUnaligned(fromByteOffset: 4 + 12, as: UInt32.self)
            let rFork = b.loadUnaligned(fromByteOffset: 4 + 16, as: UInt32.self)
            var q = 24
            var born: Double? = nil, links: UInt32? = nil, alloc: Int64? = nil, priv: Int64? = nil, ext: UInt64? = nil
            if rCommon & UInt32(ATTR_CMN_CRTIME) != 0 {
                born = Double(b.loadUnaligned(fromByteOffset: q, as: Int.self)) + Double(b.loadUnaligned(fromByteOffset: q + 8, as: Int.self)) / 1e9
                q += 16
            }
            if rFile & UInt32(ATTR_FILE_LINKCOUNT) != 0 { links = b.loadUnaligned(fromByteOffset: q, as: UInt32.self); q += 4 }
            if rFile & UInt32(ATTR_FILE_ALLOCSIZE) != 0 { alloc = b.loadUnaligned(fromByteOffset: q, as: Int64.self); q += 8 }
            if rFork & UInt32(ATTR_CMNEXT_PRIVATESIZE) != 0 { priv = b.loadUnaligned(fromByteOffset: q, as: Int64.self); q += 8 }
            if rFork & UInt32(ATTR_CMNEXT_EXT_FLAGS) != 0 { ext = b.loadUnaligned(fromByteOffset: q, as: UInt64.self) }
            return (priv, born, links, alloc, ext)
        }
        guard let priv = r.priv else { return nil }
        // Another name for this file stays, so removing this one gives nothing back (the private size of a
        // hard-linked file reads as if it had one name).
        if let links = r.links, links > 1 { return Reading(frees: 0, heldByOtherNames: r.alloc ?? 0) }
        guard let links = r.links, let alloc = r.alloc, let ext = r.ext, alloc > priv else { return Reading(frees: priv) }
        let mayShare = ext & UInt64(EF_MAY_SHARE_BLOCKS) != 0
        let snaps = VolumeSnapshots.state(forPath: path)
        let f = frees(privateBytes: priv, allocated: alloc, links: links, mayShare: mayShare, born: r.born, snapshots: snaps)
        return Reading(frees: f, heldBySnapshots: heldBySnapshots(frees: f, allocated: alloc, links: links, mayShare: mayShare,
                                                                  born: r.born, snapshots: snaps))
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

    /// What removing one file gives back. The APFS private size leaves out a resource fork and the storage of a
    /// file kept with transparent compression (it reads 0 for those; measured on an APFS disk image). That part
    /// counts only when the file provably owns it: one link, never a clone, and no snapshot taken since the file
    /// was made. Otherwise the private size stays, as a lower bound. Never above the allocated size.
    static func frees(privateBytes: Int64, allocated: Int64, links: UInt32, mayShare: Bool, born: @autoclosure () -> Double?,
                      snapshots: SnapshotState) -> Int64 {
        let priv = min(max(0, privateBytes), max(0, allocated))
        guard allocated > priv, links <= 1, !mayShare else { return priv }
        switch snapshots {
        case .none: return allocated
        case .newest(let t):
            // A second of margin, so a file made in the same second as a snapshot counts as held by it.
            if let b = born(), b > t + 1 { return allocated }
            return priv
        case .unknown: return priv
        }
    }

    /// What removing one file gives back once macOS removes the snapshots that hold its blocks, beyond `frees`.
    /// Counted only on evidence (SPEC section 4): the volume has a snapshot taken after the file was made, the file
    /// frees less than it takes, it has one name, and APFS does not flag it as able to share blocks with another
    /// file (a clone's shared part stays with the clone, snapshot or not). Otherwise 0: when the snapshots cannot be
    /// listed, only what is known is said.
    static func heldBySnapshots(frees: Int64, allocated: Int64, links: UInt32, mayShare: Bool, born: @autoclosure () -> Double?,
                                snapshots: SnapshotState) -> Int64 {
        guard allocated > max(0, frees), links <= 1, !mayShare, case .newest(let t) = snapshots else { return 0 }
        // The same second of margin as `frees`: a file made in the second of a snapshot counts as held by it.
        guard let b = born(), b <= t + 1 else { return 0 }
        return allocated - max(0, frees)
    }

    /// What removing one item gives back, and why part of it gives nothing back.
    public struct Reading: Sendable, Equatable {
        /// Bytes the disk gets back (`read`).
        public var frees: Int64
        /// Allocated bytes of hard-linked files in the item that keep another name outside it. Removing the item
        /// frees none of them, and `frees` counts them as 0.
        public var heldByOtherNames: Int64
        /// Bytes a local snapshot holds, which removing the item gives back once macOS removes that snapshot, beyond
        /// `frees` (`heldBySnapshots`). Not counted in `frees`: "frees" is what the disk gets back at once.
        public var heldBySnapshots: Int64
        public init(frees: Int64, heldByOtherNames: Int64 = 0, heldBySnapshots: Int64 = 0) {
            self.frees = frees; self.heldByOtherNames = heldByOtherNames; self.heldBySnapshots = heldBySnapshots
        }
        /// What the item gives back once macOS removes its snapshots: `frees` plus `heldBySnapshots`.
        public var upTo: Int64 { frees + heldBySnapshots }
    }

    /// Private bytes of a file, or of a whole folder tree, for each given path. A folder is walked with the
    /// scanner in private-size mode. Paths that cannot be read map to nil.
    public static func read(paths: [String], threads: Int = 4) -> [String: Int64?] {
        readings(paths: paths, threads: threads).mapValues { $0?.frees }
    }

    /// `read(paths:)`, with the bytes that other names keep. A hard-linked file counts only when every one of
    /// its names is inside the item (as many as its link count, so a name outside what was walked is never missed).
    public static func readings(paths: [String], threads: Int = 4) -> [String: Reading?] {
        var out: [String: Reading?] = [:]
        var opts = ScanOptions()
        opts.privateSizes = true
        opts.keepIndex = false
        opts.threads = threads
        let scanner = Scanner(options: opts)
        for p in paths {
            guard let st = lstatItem(p) else { out[p] = .some(nil); continue }
            if st.st_mode & S_IFMT == S_IFDIR {
                let t = scanner.scan(p).totals
                out[p] = .some(t.privateBytes.map {
                    Reading(frees: $0, heldByOtherNames: t.privateHeldByOtherNames ?? 0, heldBySnapshots: t.privateHeldBySnapshots ?? 0)
                })
            } else {
                let held = st.st_mode & S_IFMT == S_IFREG && st.st_nlink > 1 ? Int64(st.st_blocks) * 512 : 0
                out[p] = .some(reading(p).map { var r = $0; r.heldByOtherNames = held; return r })
            }
        }
        return out
    }
}
