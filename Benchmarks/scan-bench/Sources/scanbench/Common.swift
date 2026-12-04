import Darwin
import Foundation

/// What every walker returns. Every object is counted once per path, roots included.
/// Sizes are summed over non-directory objects only (regular files, symlinks, others).
struct Totals {
    var files = 0, dirs = 0, links = 0, other = 0
    var logical: Int64 = 0, allocated: Int64 = 0
    var errors = 0          // directories that could not be opened or read, entries with no attributes
    var mounts = 0          // mount points seen and not entered
    var datalessDirs = 0    // cloud-only directories seen and not entered
    var firmlinks = 0       // firmlinks seen and not entered
    // Only the getattrlistbulk walkers in honest mode fill these.
    var datalessFiles = 0, datalessLogical: Int64 = 0
    var multiLink = 0       // entries with a link count above 1
    var multiLinkAllocRaw: Int64 = 0
    var privateSize: Int64 = 0
    var fullClones = 0, mayShare = 0
    var purgeable = 0, purgeableAlloc: Int64 = 0
    var allocSingleNonClone: Int64 = 0

    mutating func merge(_ o: Totals) {
        files += o.files; dirs += o.dirs; links += o.links; other += o.other
        logical += o.logical; allocated += o.allocated
        errors += o.errors; mounts += o.mounts; datalessDirs += o.datalessDirs; firmlinks += o.firmlinks
        datalessFiles += o.datalessFiles; datalessLogical += o.datalessLogical
        multiLink += o.multiLink; multiLinkAllocRaw += o.multiLinkAllocRaw; privateSize += o.privateSize
        fullClones += o.fullClones; mayShare += o.mayShare
        purgeable += o.purgeable; purgeableAlloc += o.purgeableAlloc
        allocSingleNonClone += o.allocSingleNonClone
    }

    /// Counts a non-directory object from an lstat result.
    mutating func addStat(_ st: stat) {
        switch st.st_mode & S_IFMT {
        case S_IFREG: files += 1
        case S_IFLNK: links += 1
        default: other += 1
        }
        logical += Int64(st.st_size)
        allocated += Int64(st.st_blocks) * 512
    }
}

/// Hard-link and clone bookkeeping, one per worker, merged at the end.
struct Dedupe {
    var inodes: [UInt64: Int64] = [:]   // file id -> allocated, for link count > 1
    var inodePrivate: [UInt64: Int64] = [:]  // file id -> private size, honest mode
    var clones: [UInt64: Int64] = [:]   // clone id -> allocated, for full clones
    mutating func merge(_ o: Dedupe) {
        for (k, v) in o.inodes { inodes[k] = v }
        for (k, v) in o.inodePrivate { inodePrivate[k] = v }
        for (k, v) in o.clones { clones[k] = v }
    }
}

/// Never let this process (or a child it execs) download a cloud-only file or folder.
/// Documented in setiopolicy_np(3): IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES.
func forbidMaterialization() {
    let rc = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS,
                            IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
    if rc != 0 { fatal("setiopolicy_np failed: \(String(cString: strerror(errno)))") }
    let now = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS)
    if now != IOPOL_MATERIALIZE_DATALESS_FILES_OFF { fatal("materialization policy is \(now), expected OFF") }
}

func raiseFileLimit() {
    var rl = rlimit()
    getrlimit(RLIMIT_NOFILE, &rl)
    rl.rlim_cur = min(rl.rlim_max, 10240)
    setrlimit(RLIMIT_NOFILE, &rl)
}

func fatal(_ s: String) -> Never {
    FileHandle.standardError.write((s + "\n").data(using: .utf8)!)
    exit(2)
}

func now() -> Double {
    var ts = timespec()
    clock_gettime(CLOCK_MONOTONIC_RAW, &ts)
    return Double(ts.tv_sec) + Double(ts.tv_nsec) / 1e9
}

let SF_DATALESS_U32 = UInt32(SF_DATALESS)
let SF_FIRMLINK_U32 = UInt32(SF_FIRMLINK)

/// Counts a root with lstat. Returns its device if it is a directory to enter, nil otherwise.
func countRoot(_ path: String, _ t: inout Totals) -> Int32? {
    var st = stat()
    if lstat(path, &st) != 0 { t.errors += 1; return nil }
    if st.st_mode & S_IFMT == S_IFDIR {
        t.dirs += 1
        if st.st_flags & SF_DATALESS_U32 != 0 { t.datalessDirs += 1; return nil }
        return st.st_dev
    }
    t.addStat(st)
    return nil
}

func totalsJSON(_ walker: String, _ t: Totals, _ d: Dedupe?, seconds: Double, extra: [String: Any] = [:]) -> String {
    var o: [String: Any] = [
        "walker": walker, "ms": Int((seconds * 1000).rounded()),
        "files": t.files, "dirs": t.dirs, "links": t.links, "other": t.other,
        "entries": t.files + t.dirs + t.links + t.other,
        "logical": t.logical, "allocated": t.allocated,
        "errors": t.errors, "mounts": t.mounts, "datalessDirs": t.datalessDirs, "firmlinks": t.firmlinks,
    ]
    if let d = d {
        let hardlinkAlloc = d.inodes.values.reduce(0, +)
        let cloneAlloc = d.clones.values.reduce(0, +)
        o["multiLink"] = t.multiLink
        o["uniqueInodes"] = d.inodes.count
        o["datalessFiles"] = t.datalessFiles
        o["datalessLogical"] = t.datalessLogical
        o["privateSize"] = t.privateSize + d.inodePrivate.values.reduce(0, +)
        o["fullClones"] = t.fullClones
        o["cloneIds"] = d.clones.count
        o["mayShare"] = t.mayShare
        o["purgeable"] = t.purgeable
        o["purgeableAlloc"] = t.purgeableAlloc
        // Allocated with each hard-linked inode counted once (what du reports).
        o["allocUniqueInodes"] = t.allocated - t.multiLinkAllocRaw + hardlinkAlloc
        // Plus each set of full clones counted once.
        o["allocDedupedClones"] = t.allocSingleNonClone + cloneAlloc + hardlinkAlloc
    }
    for (k, v) in extra { o[k] = v }
    let data = try! JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])
    return String(data: data, encoding: .utf8)!
}
