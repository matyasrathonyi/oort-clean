import Darwin
import Foundation

// (a) FileManager.enumerator with prefetched resource keys.
func walkFileManager(_ roots: [String]) -> Totals {
    var t = Totals()
    let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isVolumeKey,
                                  .fileSizeKey, .totalFileAllocatedSizeKey]
    let keySet = Set(keys)
    for root in roots {
        guard countRoot(root, &t) != nil else { continue }
        var errors = 0
        guard let e = FileManager.default.enumerator(
            at: URL(fileURLWithPath: root, isDirectory: true), includingPropertiesForKeys: keys, options: [],
            errorHandler: { _, _ in errors += 1; return true }) else { t.errors += 1; continue }
        while true {
            let done: Bool = autoreleasepool {
                guard let u = e.nextObject() as? URL else { return true }
                guard let v = try? u.resourceValues(forKeys: keySet) else { t.errors += 1; return false }
                if v.isSymbolicLink == true {
                    t.links += 1
                } else if v.isDirectory == true {
                    t.dirs += 1
                    if v.isVolume == true { t.mounts += 1; e.skipDescendants() }
                    return false
                } else if v.isRegularFile == true {
                    t.files += 1
                } else {
                    t.other += 1
                }
                t.logical += Int64(v.fileSize ?? 0)
                t.allocated += Int64(v.totalFileAllocatedSize ?? 0)
                return false
            }
            if done { break }
        }
        t.errors += errors
    }
    return t
}

// (b) fts(3), physical, no chdir, does not cross devices.
func walkFts(_ roots: [String]) -> Totals {
    var t = Totals()
    var argv: [UnsafeMutablePointer<CChar>?] = roots.map { strdup($0) } + [nil]
    defer { argv.forEach { free($0) } }
    guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { fatal("fts_open") }
    var rootDev: Int32 = 0
    while let ent = fts_read(fts) {
        let e = ent.pointee
        switch Int32(e.fts_info) {
        case FTS_D:
            t.dirs += 1
            let st = e.fts_statp.pointee
            if e.fts_level == 0 { rootDev = st.st_dev }
            if st.st_dev != rootDev { t.mounts += 1 }  // FTS_XDEV will not enter it
            if st.st_flags & SF_DATALESS_U32 != 0 { t.datalessDirs += 1; fts_set(fts, ent, FTS_SKIP) }
            else if st.st_flags & SF_FIRMLINK_U32 != 0 { t.firmlinks += 1; fts_set(fts, ent, FTS_SKIP) }
        case FTS_DC: t.dirs += 1
        case FTS_DP: break
        case FTS_DNR: t.errors += 1          // follows FTS_D, the directory was already counted
        case FTS_NS, FTS_ERR: t.errors += 1
        case FTS_F, FTS_SL, FTS_SLNONE, FTS_DEFAULT: t.addStat(e.fts_statp.pointee)
        default: t.other += 1
        }
    }
    fts_close(fts)
    return t
}

// (b2) nftw(3), physical, does not cross mounts. C callback, so state is global.
nonisolated(unsafe) private var nftwTotals = Totals()
func walkNftw(_ roots: [String]) -> Totals {
    nftwTotals = Totals()
    for root in roots {
        let rc = nftw(root, { _, sb, flag, _ in
            switch flag {
            case FTW_D, FTW_DP: nftwTotals.dirs += 1
            case FTW_DNR: nftwTotals.dirs += 1; nftwTotals.errors += 1
            case FTW_NS: nftwTotals.errors += 1
            default: if let sb = sb { nftwTotals.addStat(sb.pointee) }
            }
            return 0
        }, 128, FTW_PHYS | FTW_MOUNT)
        if rc != 0 { nftwTotals.errors += 1 }
    }
    return nftwTotals
}
