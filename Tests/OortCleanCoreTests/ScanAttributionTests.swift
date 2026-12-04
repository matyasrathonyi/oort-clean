// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation
import Testing
@testable import OortCleanCore

/// Which folder shows a hard-linked file, a set of clones or the shared part of large copies must not depend on the
/// order the scan's threads found folders in (docs/PERFORMANCE.md, "Which folder shows a hard-linked file").
@Suite struct ScanAttributionTests {
    /// A package store whose files have names in three projects too, a clone group spread over folders, and a large
    /// file with a partial copy. Many folders, so threads race.
    func tree(_ t: TempDir) -> String {
        let root = t.mkdirs("a")
        for p in 0..<60 {
            for f in 0..<6 {
                let src = t.write("a/store/pkg\(p)/lib/f\(f).js", bytes: 4096 * (1 + (p + f) % 4), byte: UInt8(f))
                for proj in ["zeta", "alpha", "mid"] {
                    t.mkdirs("a/\(proj)/node_modules/pkg\(p)/lib")
                    link(src, "\(t.path)/a/\(proj)/node_modules/pkg\(p)/lib/f\(f).js")
                }
            }
        }
        for s in 0..<80 { t.write("a/alpha/src/m\(s)/s.swift", bytes: 4096) }
        let c = t.write("a/zeta/clones/c.bin", bytes: 4096 * 8, byte: 2)
        t.mkdirs("a/alpha/clones")
        clonefile(c, t.path + "/a/alpha/clones/c.bin", 0)
        clonefile(c, t.path + "/a/mid/c.bin", 0)
        let big = t.write("a/zeta/vm/disk.img", bytes: 16 << 20, byte: 3)
        t.mkdirs("a/alpha/vm")
        clonefile(big, t.path + "/a/alpha/vm/disk.img", 0)
        return root
    }

    /// Every folder's own and total bytes, by path.
    func perFolder(_ root: String, threads: Int) throws -> [String: [Int64]] {
        var o = ScanOptions()
        o.threads = threads
        let r = Scanner(options: o).scan(root)
        let ix = try #require(r.index)
        var out: [String: [Int64]] = [:]
        for i in 0..<ix.count { out[ix.path(i)] = [ix.ownAllocated[i], ix.totalAllocated[i]] }
        return out
    }

    @Test func sameFoldersEveryRunAtEveryThreadCount() throws {
        let t = TempDir()
        let root = tree(t)
        let first = try perFolder(root, threads: 1)
        let threadCounts = [1, 2, 3, 4, 5, 6, 7, 8, 12, 16]
        for run in 0..<20 {
            let n = threadCounts[run % threadCounts.count]
            let again = try perFolder(root, threads: n)
            #expect(again == first, "run \(run) with \(n) threads put bytes in other folders")
        }
        // The rule itself: the store's path sorts before every project's but "alpha", so the links show under
        // alpha's node_modules, and nothing of them under the store, mid or zeta.
        let store = try #require(first[root + "/store"]), alphaNM = try #require(first[root + "/alpha/node_modules"])
        #expect(store[1] == 0)
        #expect(alphaNM[1] > 0)
        #expect(first[root + "/mid/node_modules"]?[1] == 0)
        #expect(first[root + "/zeta/node_modules"]?[1] == 0)
        // The clone group and the shared part of the copies show under alpha too.
        #expect((first[root + "/alpha/clones"]?[1] ?? 0) >= 4096 * 8)
        #expect(first[root + "/zeta/clones"]?[1] == 0)
    }

    @Test func pathOrderIsByPartsNotByWholeString() throws {
        let t = TempDir()
        // "a-b" sorts before "a/b" as a string ('-' is 0x2D, '/' is 0x2F) but after "a" as parts, so the link shows
        // under "a/b".
        let src = t.write("r/a-b/f.bin", bytes: 4096)
        t.mkdirs("r/a/b")
        link(src, t.path + "/r/a/b/f.bin")
        let f = try perFolder(t.path + "/r", threads: 4)
        #expect(f[t.path + "/r/a/b"]?[0] == 4096)
        #expect(f[t.path + "/r/a-b"]?[0] == 0)
    }

    @Test func aFolderSortsBeforeWhatItHolds() throws {
        let t = TempDir()
        let src = t.write("r/x/y/f.bin", bytes: 4096)
        link(src, t.path + "/r/x/f.bin")
        let f = try perFolder(t.path + "/r", threads: 4)
        #expect(f[t.path + "/r/x"]?[0] == 4096)
        #expect(f[t.path + "/r/x/y"]?[0] == 0)
    }
}
