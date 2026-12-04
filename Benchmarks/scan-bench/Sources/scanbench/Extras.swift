import CoreServices
import Darwin
import Foundation

// MARK: synthetic tree

/// fanout^depth leaf folders, files spread evenly, 40 % empty, the rest 1 to 2000 bytes.
/// Plus 1,000 hard links and 100 full clones of one 1 MiB file, to exercise the honest sizes.
func makeSynthetic(_ base: String, files: Int, fanout: Int = 10, depth: Int = 4) {
    var leaves: [String] = [base]
    mkdir(base, 0o755)
    for _ in 0..<depth {
        var next: [String] = []
        for p in leaves { for i in 0..<fanout { let c = p + "/d\(i)"; mkdir(c, 0o755); next.append(c) } }
        leaves = next
    }
    let perLeaf = files / leaves.count
    var rng: UInt64 = 0x9E3779B97F4A7C15
    var bytes = [UInt8](repeating: 0x61, count: 2000)
    bytes.withUnsafeMutableBytes { _ in }
    var made = 0
    var firstFiles: [String] = []
    for leaf in leaves {
        for j in 0..<perLeaf {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            let r = Int(rng >> 33)
            let size = (r % 10) < 4 ? 0 : 1 + (r % 2000)
            let path = leaf + "/f\(j).txt"
            let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
            if fd < 0 { fatal("create \(path)") }
            if size > 0 { _ = bytes.withUnsafeBytes { write(fd, $0.baseAddress, size) } }
            close(fd)
            made += 1
            if firstFiles.count < 1000 && size > 0 { firstFiles.append(path) }
        }
    }
    let links = base + "/hardlinks"; mkdir(links, 0o755)
    for (i, f) in firstFiles.enumerated() { link(f, links + "/l\(i)") }
    let clones = base + "/clones"; mkdir(clones, 0o755)
    let big = clones + "/original.bin"
    let fd = open(big, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
    var mb = [UInt8](repeating: 0, count: 1 << 20)
    for i in 0..<mb.count { mb[i] = UInt8(truncatingIfNeeded: i &* 31) }
    _ = mb.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
    close(fd)
    for i in 0..<100 { clonefile(big, clones + "/clone\(i).bin", 0) }
    print("{\"files\":\(made),\"leafDirs\":\(leaves.count),\"hardlinks\":\(firstFiles.count),\"clones\":100}")
}

// MARK: volume capabilities and searchfs

func volumeCaps(_ path: String) -> (searchfs: Bool, cloneMapping: Bool) {
    var al = attrlist()
    al.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
    al.volattr = attrgroup_t(ATTR_VOL_INFO) | attrgroup_t(ATTR_VOL_CAPABILITIES)
    var buf = [UInt8](repeating: 0, count: 64)
    let rc = buf.withUnsafeMutableBytes { getattrlist(path, &al, $0.baseAddress, $0.count, 0) }
    if rc != 0 { fatal("getattrlist volume: \(String(cString: strerror(errno)))") }
    return buf.withUnsafeBytes { b in
        // u32 length, then vol_capabilities_attr_t: capabilities[4], valid[4]
        let fmt = b.loadUnaligned(fromByteOffset: 4 + 4 * Int(VOL_CAPABILITIES_FORMAT), as: UInt32.self)
        let intf = b.loadUnaligned(fromByteOffset: 4 + 4 * Int(VOL_CAPABILITIES_INTERFACES), as: UInt32.self)
        return (intf & UInt32(VOL_CAP_INT_SEARCHFS) != 0, fmt & UInt32(VOL_CAP_FMT_CLONE_MAPPING) != 0)
    }
}

/// Counts every object searchfs returns on the whole volume (it cannot search a subtree).
func searchWholeVolume(_ vol: String) -> String {
    var ret = attrlist()
    ret.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
    ret.commonattr = attrgroup_t(ATTR_CMN_OBJTYPE) | attrgroup_t(ATTR_CMN_FILEID) | attrgroup_t(ATTR_CMN_PARENTID)
    ret.fileattr = attrgroup_t(ATTR_FILE_ALLOCSIZE)
    var block = fssearchblock()
    block.searchattrs.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
    block.searchattrs.commonattr = attrgroup_t(ATTR_CMN_FILEID)
    // getattrlist layout: u32 length, then the u64 file id.
    var lower: [UInt32] = [12, 0, 0]
    var upper: [UInt32] = [12, 0xFFFF_FFFF, 0xFFFF_FFFF]
    let bufSize = 1 << 20
    let buf = UnsafeMutableRawPointer.allocate(byteCount: bufSize, alignment: 8)
    defer { buf.deallocate() }
    var state = searchstate()
    var files = 0, dirs = 0, other = 0, calls = 0, alloc: Int64 = 0
    var options = UInt32(SRCHFS_START | SRCHFS_MATCHFILES | SRCHFS_MATCHDIRS)
    let t0 = now()
    var err: Int32 = 0
    lower.withUnsafeMutableBytes { lo in upper.withUnsafeMutableBytes { up in
        withUnsafeMutablePointer(to: &ret) { retp in
            block.returnattrs = retp
            block.returnbuffer = buf
            block.returnbuffersize = bufSize
            block.maxmatches = 50_000
            block.timelimit = timeval(tv_sec: 1, tv_usec: 0)
            block.searchparams1 = lo.baseAddress; block.sizeofsearchparams1 = 12
            block.searchparams2 = up.baseAddress; block.sizeofsearchparams2 = 12
            repeat {
                var matches: UInt = 0
                let rc = searchfs(vol, &block, &matches, 0x0800_0103, options, &state)
                err = rc == 0 ? 0 : errno
                calls += 1
                if err == 0 || err == EAGAIN {
                    var p = UnsafeRawPointer(buf)
                    for _ in 0..<Int(matches) {
                        let len = Int(p.load(as: UInt32.self))
                        let type = p.loadUnaligned(fromByteOffset: 4, as: UInt32.self)
                        if type == VDIR.rawValue { dirs += 1 } else if type == VREG.rawValue { files += 1 } else { other += 1 }
                        // u32 length, objtype u32, file id u64, parent id u64, then allocsize for non-directories
                        if type != VDIR.rawValue && len >= 32 { alloc += p.loadUnaligned(fromByteOffset: 24, as: Int64.self) }
                        p += len
                    }
                }
                options &= ~UInt32(SRCHFS_START)
            } while err == EAGAIN
        }
    } }
    let secs = now() - t0
    return "{\"walker\":\"searchfs\",\"volume\":\"\(vol)\",\"seconds\":\(String(format: "%.3f", secs)),\"files\":\(files),\"dirs\":\(dirs),\"other\":\(other),\"allocated\":\(alloc),\"calls\":\(calls),\"lastErrno\":\(err),\"lastError\":\"\(String(cString: strerror(err)))\"}"
}

// MARK: incremental rescans with FSEvents

struct DirSum: Codable {
    var nonDirs: Int, dirs: Int, logical: Int64, alloc: Int64, subs: [String]
}
struct ScanState: Codable {
    var root: String, eventId: UInt64, dev: Int32, map: [String: DirSum]
}

private func scanOne(_ s: BulkScanner, _ dir: String, _ dev: Int32) -> DirSum {
    var t = Totals(), d = Dedupe(), subs: [String] = []
    s.scan(dir, dev: dev, &t, &d, &subs)
    return DirSum(nonDirs: t.files + t.links + t.other, dirs: t.dirs, logical: t.logical, alloc: t.allocated,
                  subs: subs.map { String($0.dropFirst(dir.count + 1)) })
}

private func scanTree(_ s: BulkScanner, _ dir: String, _ dev: Int32, into map: inout [String: DirSum]) {
    var stack = [dir]
    while let d = stack.popLast() {
        let sum = scanOne(s, d, dev)
        map[d] = sum
        for n in sum.subs { stack.append(d + "/" + n) }
    }
}

private func removeTree(_ dir: String, from map: inout [String: DirSum]) {
    let prefix = dir + "/"
    for k in map.keys where k == dir || k.hasPrefix(prefix) { map[k] = nil }
}

private func stateTotals(_ st: ScanState) -> (entries: Int, dirs: Int, logical: Int64, alloc: Int64) {
    var e = 1, dirs = 1, l: Int64 = 0, a: Int64 = 0
    for v in st.map.values { e += v.nonDirs + v.dirs; dirs += v.dirs; l += v.logical; a += v.alloc }
    return (e, dirs, l, a)
}

func incrSave(_ root: String, _ statePath: String) {
    let eventId = FSEventsGetCurrentEventId()
    let t0 = now()
    var st = stat(); lstat(root, &st)
    var map: [String: DirSum] = [:]
    scanTree(BulkScanner(honest: false), root, st.st_dev, into: &map)
    let scanSecs = now() - t0
    let state = ScanState(root: root, eventId: eventId, dev: st.st_dev, map: map)
    let enc = PropertyListEncoder(); enc.outputFormat = .binary
    let data = try! enc.encode(state)
    try! data.write(to: URL(fileURLWithPath: statePath))
    let tot = stateTotals(state)
    print("{\"step\":\"save\",\"scanSeconds\":\(String(format: "%.3f", scanSecs)),\"dirsInState\":\(map.count),\"stateBytes\":\(data.count),\"entries\":\(tot.entries),\"logical\":\(tot.logical),\"allocated\":\(tot.alloc),\"eventId\":\(eventId)}")
}

final class EventCollector {
    var paths: [String: UInt32] = [:]
    var events = 0
    var historyDone = false
    var lateEvents = 0
    let done = DispatchSemaphore(value: 0)
    let late = DispatchSemaphore(value: 0)
}

func incrUpdate(_ statePath: String) {
    let t0 = now()
    var state = try! PropertyListDecoder().decode(ScanState.self, from: Data(contentsOf: URL(fileURLWithPath: statePath)))
    let tLoad = now()
    let c = EventCollector()
    var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(c).toOpaque(), retain: nil, release: nil, copyDescription: nil)
    let cb: FSEventStreamCallback = { _, info, n, paths, flags, _ in
        let c = Unmanaged<EventCollector>.fromOpaque(info!).takeUnretainedValue()
        let arr = unsafeBitCast(paths, to: NSArray.self)
        for i in 0..<n {
            let f = flags[i]
            if f & UInt32(kFSEventStreamEventFlagHistoryDone) != 0 { c.historyDone = true; c.done.signal(); continue }
            c.events += 1
            if c.historyDone { c.lateEvents += 1; c.late.signal() }
            var p = arr[i] as! String
            while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
            c.paths[p, default: 0] |= f
        }
    }
    guard let stream = FSEventStreamCreate(nil, cb, &ctx, [state.root] as CFArray, state.eventId, 0.0,
                                           UInt32(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)) else { fatal("FSEventStreamCreate") }
    let q = DispatchQueue(label: "fsevents")
    FSEventStreamSetDispatchQueue(stream, q)
    FSEventStreamStart(stream)
    let waited = c.done.wait(timeout: .now() + 60)
    let tHistory = now()
    // Events from the last moments before the replay arrive live after HistoryDone. Keep listening until
    // no event has come for `settle` seconds. A running app keeps its stream open, so it never pays this.
    let settle = Double(ProcessInfo.processInfo.environment["SCANBENCH_SETTLE"] ?? "1.5") ?? 1.5
    var lastLate = tHistory
    while c.late.wait(timeout: .now() + settle) == .success { lastLate = now() }
    FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream)
    let tReplay = tHistory
    let tSettled = now()
    if waited == .timedOut { fatal("no HistoryDone within 60 s") }

    let s = BulkScanner(honest: false)
    let mustScanMask = UInt32(kFSEventStreamEventFlagMustScanSubDirs) | UInt32(kFSEventStreamEventFlagRootChanged)
    let tApply0 = now()
    let changed = q.sync { c.paths }.filter { $0.key == state.root || $0.key.hasPrefix(state.root + "/") }
    var rescannedDirs = 0, recursiveRescans = 0
    for (p, f) in changed.sorted(by: { $0.key.count < $1.key.count }) {
        var st = stat()
        if lstat(p, &st) != 0 || st.st_mode & S_IFMT != S_IFDIR { removeTree(p, from: &state.map); continue }
        if f & mustScanMask != 0 || state.map[p] == nil {
            removeTree(p, from: &state.map); scanTree(s, p, state.dev, into: &state.map); recursiveRescans += 1; continue
        }
        let old = state.map[p]!
        let new = scanOne(s, p, state.dev)
        rescannedDirs += 1
        let oldSet = Set(old.subs), newSet = Set(new.subs)
        for gone in oldSet.subtracting(newSet) { removeTree(p + "/" + gone, from: &state.map) }
        for added in newSet.subtracting(oldSet) { scanTree(s, p + "/" + added, state.dev, into: &state.map) }
        state.map[p] = new
    }
    let tDone = now()
    if ProcessInfo.processInfo.environment["SCANBENCH_SAVE_UPDATED"] != nil {
        let enc = PropertyListEncoder(); enc.outputFormat = .binary
        try! enc.encode(state).write(to: URL(fileURLWithPath: statePath + ".updated"))
    }
    let tot = stateTotals(state)
    print("{\"step\":\"update\",\"loadSeconds\":\(String(format: "%.3f", tLoad - t0)),\"replaySeconds\":\(String(format: "%.3f", tReplay - tLoad)),\"applySeconds\":\(String(format: "%.3f", tDone - tApply0)),\"lateEvents\":\(c.lateEvents),\"lastLateAfterHistoryMs\":\(Int((lastLate - tHistory) * 1000)),\"settleSeconds\":\(String(format: "%.3f", tSettled - tHistory)),\"totalWithoutSettleSeconds\":\(String(format: "%.3f", (tDone - t0) - (tSettled - tHistory))),\"events\":\(c.events),\"changedDirs\":\(changed.count),\"rescannedDirs\":\(rescannedDirs),\"recursiveRescans\":\(recursiveRescans),\"entries\":\(tot.entries),\"logical\":\(tot.logical),\"allocated\":\(tot.alloc)}")
}
