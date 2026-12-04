import Darwin
import Foundation

/// Reads one directory, counts its entries into `t`, and returns the subdirectories to enter.
protocol DirScanner {
    init(honest: Bool)
    func scan(_ dir: String, dev: Int32, _ t: inout Totals, _ d: inout Dedupe, _ subdirs: inout [String])
}

/// Optional record of what was found, to measure what holding a result tree costs in memory.
final class Keeper {
    enum Mode { case none, dirs, files }
    let mode: Mode
    var dirPaths: [String] = []
    var dirAlloc: [Int64] = []
    var nameArena: [UInt8] = []
    var fileNameOffset: [UInt32] = []
    var fileAlloc: [Int64] = []
    var fileDir: [UInt32] = []
    init(_ mode: Mode) { self.mode = mode }
    var count: Int { dirPaths.count + fileAlloc.count }
}

// (c) readdir(3) plus fstatat(2) on each entry.
struct ReaddirScanner: DirScanner {
    init(honest: Bool) {}
    func scan(_ dir: String, dev: Int32, _ t: inout Totals, _ d: inout Dedupe, _ subdirs: inout [String]) {
        let fd = open(dir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 { t.errors += 1; return }
        guard let dp = fdopendir(fd) else { close(fd); t.errors += 1; return }
        defer { closedir(dp) }
        var st = stat()
        while let ent = readdir(dp) {
            let skip: Bool = withUnsafePointer(to: &ent.pointee.d_name) { p in
                p.withMemoryRebound(to: CChar.self, capacity: 3) { n in
                    n[0] == 46 && (n[1] == 0 || (n[1] == 46 && n[2] == 0))
                }
            }
            if skip { continue }
            let ok = withUnsafePointer(to: &ent.pointee.d_name) { p in
                p.withMemoryRebound(to: CChar.self, capacity: 1024) { n in
                    fstatat(fd, n, &st, AT_SYMLINK_NOFOLLOW) == 0
                }
            }
            if !ok { t.errors += 1; continue }
            if st.st_mode & S_IFMT == S_IFDIR {
                t.dirs += 1
                if st.st_dev != dev { t.mounts += 1; continue }
                if st.st_flags & SF_DATALESS_U32 != 0 { t.datalessDirs += 1; continue }
                if st.st_flags & SF_FIRMLINK_U32 != 0 { t.firmlinks += 1; continue }
                let name = withUnsafePointer(to: &ent.pointee.d_name) {
                    $0.withMemoryRebound(to: CChar.self, capacity: 1024) { String(cString: $0) }
                }
                subdirs.append(dir + "/" + name)
            } else {
                t.addStat(st)
            }
        }
    }
}

// (d, e) getattrlistbulk(2). Attribute names and order are from sys/attr.h and getattrlist(2):
// common, then directory, then file, then the extended common group (forkattr with FSOPT_ATTR_CMN_EXTENDED).
final class BulkScanner: DirScanner {
    let honest: Bool
    var attrs = attrlist()
    let bufSize = 128 * 1024
    let buf: UnsafeMutableRawPointer
    var keeper: Keeper?

    init(honest: Bool) {
        self.honest = honest
        buf = UnsafeMutableRawPointer.allocate(byteCount: bufSize, alignment: 8)
        attrs.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attrs.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME)
            | attrgroup_t(ATTR_CMN_ERROR) | attrgroup_t(ATTR_CMN_DEVID) | attrgroup_t(ATTR_CMN_OBJTYPE)
            | attrgroup_t(ATTR_CMN_FLAGS) | attrgroup_t(ATTR_CMN_FILEID)
        attrs.dirattr = attrgroup_t(ATTR_DIR_MOUNTSTATUS)
        attrs.fileattr = attrgroup_t(ATTR_FILE_LINKCOUNT) | attrgroup_t(ATTR_FILE_ALLOCSIZE)
            | attrgroup_t(ATTR_FILE_DATALENGTH)
        if honest {
            attrs.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE) | attrgroup_t(ATTR_CMNEXT_CLONEID)
                | attrgroup_t(ATTR_CMNEXT_EXT_FLAGS)
            // To price the private size alone: SCANBENCH_NO_PRIVATE=1 keeps clone id and flags only.
            if ProcessInfo.processInfo.environment["SCANBENCH_NO_PRIVATE"] != nil {
                attrs.forkattr &= ~attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
            }
        }
    }
    deinit { buf.deallocate() }

    func scan(_ dir: String, dev: Int32, _ t: inout Totals, _ d: inout Dedupe, _ subdirs: inout [String]) {
        let fd = open(dir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 { t.errors += 1; return }
        defer { close(fd) }
        let options = UInt64(FSOPT_NOFOLLOW) | (honest ? UInt64(FSOPT_ATTR_CMN_EXTENDED) : 0)
        var dirIndex: UInt32 = 0
        if let k = keeper, k.mode != .none {
            dirIndex = UInt32(k.dirPaths.count); k.dirPaths.append(dir); k.dirAlloc.append(0)
        }
        while true {
            let n = getattrlistbulk(fd, &attrs, buf, bufSize, options)
            if n < 0 { t.errors += 1; return }
            if n == 0 { return }
            var p = UnsafeRawPointer(buf)
            for _ in 0..<n {
                let len = Int(p.load(as: UInt32.self))
                var q = p + 4
                let rCommon = q.loadUnaligned(as: UInt32.self)
                let rDir = q.loadUnaligned(fromByteOffset: 8, as: UInt32.self)
                let rFile = q.loadUnaligned(fromByteOffset: 12, as: UInt32.self)
                let rFork = q.loadUnaligned(fromByteOffset: 16, as: UInt32.self)
                q += 20
                var err: UInt32 = 0
                if rCommon & UInt32(ATTR_CMN_ERROR) != 0 { err = q.loadUnaligned(as: UInt32.self); q += 4 }
                let nameRef = q
                q += 8  // attrreference_t, ATTR_CMN_NAME is always returned
                var devid: Int32 = dev
                if rCommon & UInt32(ATTR_CMN_DEVID) != 0 { devid = q.loadUnaligned(as: Int32.self); q += 4 }
                var objtype: UInt32 = 0
                if rCommon & UInt32(ATTR_CMN_OBJTYPE) != 0 { objtype = q.loadUnaligned(as: UInt32.self); q += 4 }
                var flags: UInt32 = 0
                if rCommon & UInt32(ATTR_CMN_FLAGS) != 0 { flags = q.loadUnaligned(as: UInt32.self); q += 4 }
                var fileid: UInt64 = 0
                if rCommon & UInt32(ATTR_CMN_FILEID) != 0 { fileid = q.loadUnaligned(as: UInt64.self); q += 8 }
                if err != 0 { t.errors += 1 }
                if objtype == VDIR.rawValue {
                    var mnt: UInt32 = 0
                    if rDir & UInt32(ATTR_DIR_MOUNTSTATUS) != 0 { mnt = q.loadUnaligned(as: UInt32.self); q += 4 }
                    t.dirs += 1
                    if mnt & UInt32(DIR_MNTSTATUS_MNTPOINT) != 0 || devid != dev { t.mounts += 1 }
                    else if flags & SF_DATALESS_U32 != 0 { t.datalessDirs += 1 }
                    else if flags & SF_FIRMLINK_U32 != 0 { t.firmlinks += 1 }
                    else if err == 0 {
                        let off = Int(nameRef.loadUnaligned(as: Int32.self))
                        let name = String(cString: (nameRef + off).assumingMemoryBound(to: CChar.self))
                        subdirs.append(dir + "/" + name)
                    }
                } else if err == 0 || rFile != 0 {
                    var nlink: UInt32 = 1, alloc: Int64 = 0, logical: Int64 = 0
                    if rFile & UInt32(ATTR_FILE_LINKCOUNT) != 0 { nlink = q.loadUnaligned(as: UInt32.self); q += 4 }
                    if rFile & UInt32(ATTR_FILE_ALLOCSIZE) != 0 { alloc = q.loadUnaligned(as: Int64.self); q += 8 }
                    if rFile & UInt32(ATTR_FILE_DATALENGTH) != 0 { logical = q.loadUnaligned(as: Int64.self); q += 8 }
                    if objtype == VREG.rawValue { t.files += 1 } else if objtype == VLNK.rawValue { t.links += 1 } else { t.other += 1 }
                    t.logical += logical
                    t.allocated += alloc
                    if honest {
                        var priv: Int64 = 0, cloneid: UInt64 = 0, ext: UInt64 = 0
                        if rFork & UInt32(ATTR_CMNEXT_PRIVATESIZE) != 0 { priv = q.loadUnaligned(as: Int64.self); q += 8 }
                        if rFork & UInt32(ATTR_CMNEXT_CLONEID) != 0 { cloneid = q.loadUnaligned(as: UInt64.self); q += 8 }
                        if rFork & UInt32(ATTR_CMNEXT_EXT_FLAGS) != 0 { ext = q.loadUnaligned(as: UInt64.self); q += 8 }
                        if nlink > 1 { d.inodePrivate[fileid] = priv } else { t.privateSize += priv }
                        if flags & SF_DATALESS_U32 != 0 { t.datalessFiles += 1; t.datalessLogical += logical }
                        if ext & UInt64(EF_IS_PURGEABLE) != 0 { t.purgeable += 1; t.purgeableAlloc += alloc }
                        if ext & UInt64(EF_MAY_SHARE_BLOCKS) != 0 { t.mayShare += 1 }
                        let sharesAll = ext & UInt64(EF_SHARES_ALL_BLOCKS) != 0
                        if sharesAll { t.fullClones += 1 }
                        if nlink > 1 {
                            t.multiLink += 1; t.multiLinkAllocRaw += alloc; d.inodes[fileid] = alloc
                        } else if sharesAll {
                            d.clones[cloneid] = alloc
                        } else {
                            t.allocSingleNonClone += alloc
                        }
                    } else if nlink > 1 {
                        t.multiLink += 1; t.multiLinkAllocRaw += alloc; d.inodes[fileid] = alloc
                    }
                    if let k = keeper, k.mode != .none {
                        k.dirAlloc[Int(dirIndex)] += alloc
                        if k.mode == .files {
                            let off = Int(nameRef.loadUnaligned(as: Int32.self))
                            let nlen = Int(nameRef.loadUnaligned(fromByteOffset: 4, as: UInt32.self))
                            k.fileNameOffset.append(UInt32(k.nameArena.count))
                            k.nameArena.append(contentsOf: UnsafeRawBufferPointer(start: nameRef + off, count: max(0, nlen - 1)))
                            k.fileAlloc.append(alloc)
                            k.fileDir.append(dirIndex)
                        }
                    }
                }  // an entry with an error and no file attributes is only counted in errors
                p += len
            }
        }
    }
}

// The walk engines. One thread with a stack, or N threads sharing a LIFO queue of directories.
func walkSerial<S: DirScanner>(_ type: S.Type, _ roots: [String], honest: Bool, keeper: Keeper? = nil) -> (Totals, Dedupe) {
    var t = Totals(), d = Dedupe()
    let s = S(honest: honest)
    (s as? BulkScanner)?.keeper = keeper
    var stack: [(String, Int32)] = []
    var subs: [String] = []
    for r in roots { if let dev = countRoot(r, &t) { stack.append((r, dev)) } }
    while let (dir, dev) = stack.popLast() {
        subs.removeAll(keepingCapacity: true)
        s.scan(dir, dev: dev, &t, &d, &subs)
        for x in subs { stack.append((x, dev)) }
    }
    return (t, d)
}

final class WorkQueue {
    private var items: [(String, Int32)] = []
    private var pending = 0
    private let cond = NSCondition()
    func push(_ xs: [String], dev: Int32) {
        if xs.isEmpty { return }
        cond.lock()
        for x in xs { items.append((x, dev)) }
        pending += xs.count
        cond.broadcast()
        cond.unlock()
    }
    func pop() -> (String, Int32)? {
        cond.lock(); defer { cond.unlock() }
        while items.isEmpty && pending > 0 { cond.wait() }
        return items.popLast()
    }
    func finished() {
        cond.lock()
        pending -= 1
        if pending == 0 { cond.broadcast() }
        cond.unlock()
    }
}

func walkParallel<S: DirScanner>(_ type: S.Type, _ roots: [String], threads: Int, honest: Bool) -> (Totals, Dedupe) {
    var total = Totals(), dedupe = Dedupe()
    let q = WorkQueue()
    for r in roots { if let dev = countRoot(r, &total) { q.push([r], dev: dev) } }
    let mergeLock = NSLock()
    let group = DispatchGroup()
    for _ in 0..<threads {
        group.enter()
        let th = Thread {
            var t = Totals(), d = Dedupe(), subs: [String] = []
            let s = S(honest: honest)
            while let (dir, dev) = q.pop() {
                subs.removeAll(keepingCapacity: true)
                s.scan(dir, dev: dev, &t, &d, &subs)
                q.push(subs, dev: dev)
                q.finished()
            }
            mergeLock.lock(); total.merge(t); dedupe.merge(d); mergeLock.unlock()
            group.leave()
        }
        th.stackSize = 1 << 20
        th.start()
    }
    group.wait()
    return (total, dedupe)
}
