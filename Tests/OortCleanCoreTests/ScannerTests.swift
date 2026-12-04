// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation
import Testing
@testable import OortCleanCore

@Suite struct ScannerTests {
    /// A generated tree: folders, files of mixed sizes, a hard link pair, a clone pair.
    func makeTree(_ t: TempDir, files: Int = 400) -> String {
        let root = t.mkdirs("tree")
        for i in 0..<files {
            t.write("tree/d\(i % 7)/e\(i % 3)/f\(i).bin", bytes: (i * 977) % 20_000, byte: UInt8(i % 250))
        }
        return root
    }

    func du(_ path: String) -> Int64 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/du")
        p.arguments = ["-skx", path]
        let out = Pipe()
        p.standardOutput = out
        try! p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let s = String(decoding: data, as: UTF8.self)
        return Int64(s.split(separator: "\t").first!.trimmingCharacters(in: .whitespaces))! * 1024
    }

    @Test func totalsMatchDu() {
        let t = TempDir()
        let root = makeTree(t)
        link(root + "/d0/e0/f0.bin", root + "/hardlink.bin")
        t.write("tree/big.bin", bytes: 1 << 20, byte: 7)
        #expect(clonefile(root + "/big.bin", root + "/clone.bin", 0) == 0)
        for threads in [1, 4] {
            var o = ScanOptions(); o.threads = threads
            let r = Scanner(options: o).scan(root)
            // du counts a hard link once and each clone on its own, so compare with that figure.
            #expect(r.totals.allocatedClonesSeparately == du(root))
            #expect(r.totals.files == 403)
            #expect(r.totals.errors == 0 && r.totals.refused == 0)
        }
    }

    @Test func hardLinkPairCountedOnce() {
        let t = TempDir()
        let a = t.write("h/a.bin", bytes: 100_000)
        let one = Scanner().scan(t.path + "/h").totals.allocated
        #expect(link(a, t.path + "/h/b.bin") == 0)
        let r = Scanner().scan(t.path + "/h")
        #expect(r.totals.files == 2)
        #expect(r.totals.allocated == one)
        #expect(r.totals.hardLinkEntries == 2 && r.totals.hardLinkInodes == 1)
        // The index puts the inode in one folder only.
        #expect(r.index!.totalAllocated[0] == one)
    }

    @Test func clonePairCountedOnce() {
        let t = TempDir()
        let a = t.write("c/a.bin", bytes: 1 << 20, byte: 3)
        let one = Scanner().scan(t.path + "/c").totals.allocated
        #expect(clonefile(a, t.path + "/c/b.bin", 0) == 0)
        let r = Scanner().scan(t.path + "/c")
        #expect(r.totals.files == 2)
        #expect(r.totals.allocated == one)
        #expect(r.totals.allocatedClonesSeparately == 2 * one)
        #expect(r.totals.cloneGroups == 1 && r.totals.cloneEntries == 2)
        // A fresh clone shares every block, so deleting either frees nothing.
        #expect(PrivateSize.read(a) == 0)
        var o = ScanOptions(); o.privateSizes = true
        #expect(Scanner(options: o).scan(t.path + "/c").totals.privateBytes == 0)
    }

    @Test func privateSizeOnlyOnRequest() {
        let t = TempDir()
        t.write("p/a.bin", bytes: 50_000)
        #expect(Scanner().scan(t.path + "/p").totals.privateBytes == nil)
        var o = ScanOptions(); o.privateSizes = true
        let r = Scanner(options: o).scan(t.path + "/p")
        #expect(r.totals.privateBytes == r.totals.allocated)
        let sizes = PrivateSize.read(paths: [t.path + "/p", t.path + "/p/a.bin"])
        #expect(sizes[t.path + "/p"]! == r.totals.allocated)
        #expect(sizes[t.path + "/p/a.bin"]! == r.totals.allocated)
    }

    @Test func mountPointIsNotEntered() {
        let t = TempDir()
        t.write("m/keep.bin", bytes: 4096)
        let mnt = t.mkdirs("m/volume")
        t.write("m/volume/inside.bin", bytes: 1 << 20)
        var o = ScanOptions()
        o.hooks = ScanHooks(isMountPoint: { $0 == mnt })
        let r = Scanner(options: o).scan(t.path + "/m")
        #expect(r.totals.mountPointsSkipped == 1)
        #expect(r.totals.files == 1)
        let idx = r.index!
        let id = idx.id(of: mnt, children: idx.childLists())!
        #expect(idx.isMountPoint(id) && idx.wasNotRead(id))
    }

    @Test func cloudOnlyFolderIsNotEntered() {
        let t = TempDir()
        let cloud = t.mkdirs("c/cloud")
        t.write("c/cloud/x.bin", bytes: 10_000)
        var o = ScanOptions()
        o.hooks = ScanHooks(isCloudOnly: { $0 == cloud })
        let r = Scanner(options: o).scan(t.path + "/c")
        #expect(r.totals.cloudOnlyFoldersSkipped == 1)
        #expect(r.totals.files == 0)
    }

    @Test func noDownloadPolicyIsSet() throws {
        try forbidCloudDownloads()
        #expect(cloudDownloadsForbidden())
    }

    @Test func refusedFoldersAreCountedAndReturned() {
        let t = TempDir()
        t.write("r/open/a.bin")
        let closed = t.mkdirs("r/closed")
        t.write("r/closed/b.bin")
        chmod(closed, 0)
        defer { chmod(closed, 0o755) }
        let r = Scanner().scan(t.path + "/r")
        #expect(r.totals.refused == 1)
        #expect(r.refusedPaths == [closed])
        let idx = r.index!
        #expect(idx.isRefused(idx.id(of: closed, children: idx.childLists())!))
    }

    @Test func cancelStopsTheWalk() {
        let t = TempDir()
        let root = makeTree(t, files: 200)
        let c = ScanCancellation()
        c.cancel()
        let r = Scanner().scan(root, cancellation: c)
        #expect(r.cancelled)
        #expect(r.totals.files < 200)
    }

    @Test func indexSumsSubtrees() {
        let t = TempDir()
        t.write("i/a/x.bin", bytes: 8192)
        t.write("i/a/b/y.bin", bytes: 8192)
        let r = Scanner().scan(t.path + "/i")
        let idx = r.index!
        let kids = idx.childLists()
        let a = idx.id(of: t.path + "/i/a", children: kids)!
        let b = idx.id(of: t.path + "/i/a/b", children: kids)!
        #expect(idx.totalAllocated[a] == idx.ownAllocated[a] + idx.totalAllocated[b])
        #expect(idx.totalAllocated[0] == r.totals.allocated)
        #expect(idx.path(b) == t.path + "/i/a/b")
        #expect(idx.totalFiles[0] == 2)
    }
}
