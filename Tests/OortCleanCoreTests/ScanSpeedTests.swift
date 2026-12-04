// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation
import Testing
@testable import OortCleanCore

/// The faster, smaller scanner (docs/PERFORMANCE.md, "Speed and memory, round 2") must give the same totals as
/// before: hard links once, clones once, large partial copies by their private size, sparse files by their
/// blocks, mount points and cloud-only folders not entered.
@Suite struct ScanSpeedTests {
    /// Every case on one temporary tree. Sizes are whole 4 KB blocks so the expected bytes are exact.
    func kitchenSink(_ t: TempDir) -> (root: String, mount: String, cloud: String) {
        let root = t.mkdirs("k")
        for i in 0..<300 { t.write("k/plain/p\(i % 9)/f\(i).bin", bytes: 4096 * (1 + i % 3), byte: UInt8(i % 200)) }
        // 1,500 inodes with two names each, in two folders: more than one chunk of records.
        for i in 0..<1500 {
            let a = t.write("k/links/src/s\(i % 5)/l\(i).bin", bytes: 4096, byte: 1)
            t.mkdirs("k/links/dst/d\(i % 7)")
            link(a, t.path + "/k/links/dst/d\(i % 7)/l\(i).bin")
        }
        // A pure clone group of three.
        let c = t.write("k/clones/a.bin", bytes: 4096 * 8, byte: 2)
        clonefile(c, t.path + "/k/clones/b.bin", 0)
        t.mkdirs("k/clones/deeper")
        clonefile(c, t.path + "/k/clones/deeper/c.bin", 0)
        // A large file and a partial copy of it, which shares most blocks.
        let big = t.write("k/vm/a/disk.img", bytes: 16 << 20, byte: 3)
        t.mkdirs("k/vm/b")
        clonefile(big, t.path + "/k/vm/b/disk.img", 0)
        let fh = FileHandle(forWritingAtPath: t.path + "/k/vm/b/disk.img")!
        try? fh.seek(toOffset: 1 << 20)
        fh.write(Data(repeating: 9, count: 1 << 20))
        try? fh.close()
        // A sparse file: 64 MB long, one block written.
        let sp = t.path + "/k/sparse.bin"
        let fd = open(sp, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        ftruncate(fd, 64 << 20)
        _ = [UInt8](repeating: 5, count: 4096).withUnsafeBytes { pwrite(fd, $0.baseAddress, 4096, 32 << 20) }
        close(fd)
        symlink("plain/p0/f0.bin", t.path + "/k/link-to-f0")
        let mount = t.mkdirs("k/volume")
        t.write("k/volume/inside.bin", bytes: 1 << 20)
        let cloud = t.mkdirs("k/cloud")
        t.write("k/cloud/inside.bin", bytes: 1 << 20)
        return (root, mount, cloud)
    }

    func options(_ mount: String, _ cloud: String, threads: Int) -> ScanOptions {
        var o = ScanOptions()
        o.threads = threads
        o.hooks = ScanHooks(isMountPoint: { $0 == mount }, isCloudOnly: { $0 == cloud })
        return o
    }

    /// The totals the way the scanner counted them before this change: a dictionary of groups per kind.
    func referenceTotals(_ s: ScanState) -> ScanTotals {
        var t = ScanTotals()
        for i in 0..<s.parent.count { t.allocated += s.ownAllocated[i]; t.logical += s.ownLogical[i] }
        t.allocatedClonesSeparately = t.allocated
        var links: [UInt64: (Int64, Int64, Int)] = [:], clones: [UInt64: Int64] = [:], large: [UInt64: Shared] = [:]
        for e in s.shared {
            if e.kind == .link {
                t.hardLinkEntries += 1
                if let l = links[e.key] { links[e.key] = (l.0, l.1, l.2 + 1) } else { links[e.key] = (e.allocated, e.logical, 1) }
            } else {
                t.cloneEntries += 1; t.allocatedClonesSeparately += e.allocated; t.logical += e.logical
                if clones[e.key] == nil { clones[e.key] = e.allocated }
            }
        }
        for e in s.large {
            t.cloneEntries += 1; t.allocatedClonesSeparately += e.allocated; t.logical += e.logical
            let m = Shared(allocated: e.allocated, logical: e.logical, privateBytes: e.privateBytes, dir: e.dir, entries: 1)
            if var g = large[e.key] { g.dir = min(g.dir, m.dir); g.entries += 1; g.privateBytes = min(g.privateBytes, m.privateBytes); large[e.key] = g }
            else { large[e.key] = m }
        }
        t.hardLinkInodes = links.count
        t.cloneGroups = clones.count + large.count
        for l in links.values { t.allocated += l.0; t.allocatedClonesSeparately += l.0; t.logical += l.1 }
        for c in clones.values { t.allocated += c }
        t.allocated += ScanState.countShared(large).reduce(0) { $0 + $1.allocated }
        return t
    }

    @Test func everyTrueSizeRuleHoldsAtEveryThreadCount() throws {
        let t = TempDir()
        let (root, mount, cloud) = kitchenSink(t)
        let first = Scanner(options: options(mount, cloud, threads: 1)).scan(root)
        let tot = first.totals
        // Exact figures from the tree itself.
        let plain = (0..<300).reduce(Int64(0)) { $0 + Int64(4096 * (1 + $1 % 3)) }
        #expect(tot.hardLinkEntries == 3000 && tot.hardLinkInodes == 1500)
        // Three pure clones are one group; the large file and its partial copy have a clone id each.
        #expect(tot.cloneEntries == 5 && tot.cloneGroups == 3 && tot.sharedLargeFiles == 2, "\(tot)")
        #expect(tot.mountPointsSkipped == 1 && tot.cloudOnlyFoldersSkipped == 1)
        #expect(tot.files == 300 + 3000 + 3 + 2 + 1 && tot.symlinks == 1)
        // Plain files, each hard-linked inode once, the clone group once, the sparse file by its blocks, not its
        // 64 MB length, and the symlink by its own blocks.
        let sparse = try #require(lstatItem(root + "/sparse.bin")), sym = try #require(lstatItem(root + "/link-to-f0"))
        #expect(Int64(sparse.st_blocks) * 512 < 1 << 20)
        var noLarge = options(mount, cloud, threads: 1)
        noLarge.avoid = [root + "/vm"]
        let nl = Scanner(options: noLarge).scan(root).totals.allocated
        let expected = plain + 1500 * 4096 + 8 * 4096 + Int64(sparse.st_blocks) * 512 + Int64(sym.st_blocks) * 512
        #expect(nl == expected, "\(nl) \(expected)")
        // The two 16 MB files: 16 MB shared once plus the copy's own changed 1 MB (APFS may round up a little).
        let largeCounted = Scanner(options: options(mount, cloud, threads: 1)).scan(root + "/vm").totals.allocated
        #expect(largeCounted >= 17 << 20 && largeCounted <= 18 << 20, "large files counted \(largeCounted)")
        #expect(tot.logical >= 64 << 20)
        // Grouping by sorting equals the earlier dictionary grouping, field by field.
        let state = try #require(first.state)
        let ref = referenceTotals(state)
        #expect(ref.allocated == tot.allocated && ref.logical == tot.logical)
        #expect(ref.allocatedClonesSeparately == tot.allocatedClonesSeparately)
        #expect(ref.hardLinkEntries == tot.hardLinkEntries && ref.hardLinkInodes == tot.hardLinkInodes)
        #expect(ref.cloneEntries == tot.cloneEntries && ref.cloneGroups == tot.cloneGroups)
        // The same with more threads, after a save and load, and after an update that reads every folder again.
        for n in [2, 6, ScanOptions.defaultThreads, 12] {
            let r = Scanner(options: options(mount, cloud, threads: n)).scan(root)
            #expect(r.totals == tot, "threads \(n)")
            #expect(r.index!.totalAllocated[0] == tot.allocated)
        }
        let back = try #require(IndexStore.decode(IndexStore.encode(state)))
        let opts = options(mount, cloud, threads: 6)
        let all = (0..<state.parent.count).filter { state.flags[$0] & FolderFlags.notEntered == 0 }.map { state.path($0) }
        let updated = Scanner(options: opts).update(back, changed: all)
        #expect(updated.totals == tot)
    }

    @Test func chunkedArrayBehavesLikeAnArray() {
        var a: [Int] = []
        var c = ChunkedArray<Int>()
        for i in 0..<5000 { a.append(i * 7 % 1013); c.append(i * 7 % 1013) }
        #expect(Array(c) == a && c.count == a.count)
        a.removeAll { $0 % 3 == 0 }; c.removeAll { $0 % 3 == 0 }
        #expect(Array(c) == a && c.count == a.count)
        c[17] = -1; a[17] = -1
        #expect(c[17] == -1 && Array(c) == a)
        a.removeAll { _ in true }; c.removeAll { _ in true }
        #expect(c.isEmpty && Array(c) == a)
        c.append(4)
        #expect(Array(c) == [4])
    }

    @Test func volumeObjectCountsAreReadAtOnce() throws {
        let t = TempDir()
        let facts = try VolumeFacts.read(path: t.path)
        let c = try #require(VolumeObjectCounts.read(mountPoint: facts.mountPoint))
        #expect(c.objects > 0 && c.files > 0 && c.folders > 0)
        #expect(c.files + c.folders <= c.objects)
    }

    @Test func defaultThreadsAreBetweenFourAndEight() {
        #expect((4...8).contains(ScanOptions.defaultThreads))
        #expect(ScanOptions().threads == ScanOptions.defaultThreads)
    }
}
