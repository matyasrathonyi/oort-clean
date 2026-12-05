// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation
import Testing
@testable import OortCleanCore

/// The "frees" figure of hard-linked files (SPEC section 4): removing one of two names frees nothing, so a link
/// counts only when every one of its names is in the same removal. Only inside a temporary folder.
@Suite struct HardLinkFreesTests {
    static let mib = 1 << 20

    /// A random file of `bytes` (so nothing compresses) with a second name at `other`.
    func linked(_ t: TempDir, _ rel: String, other: String, bytes: Int) -> String {
        let p = t.path + "/" + rel
        try! FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: p, contents: PrivateSizeTests.random(bytes))
        t.mkdirs((other as NSString).deletingLastPathComponent)
        precondition(link(p, t.path + "/" + other) == 0)
        return p
    }

    func allocated(_ path: String) -> Int64 { Int64(lstatItem(path)!.st_blocks) * 512 }

    @Test func oneOfTwoNamesFreesNothing() throws {
        let t = TempDir()
        let a = linked(t, "A/big", other: "B/big", bytes: 4 * Self.mib)
        let alloc = allocated(a)
        let r = PrivateSize.readings(paths: [t.path + "/A", t.path + "/B", a])
        for p in [t.path + "/A", t.path + "/B", a] {
            let x = try #require(r[p] ?? nil)
            #expect(x.frees == 0, "\(p)")
            #expect(x.heldByOtherNames == alloc, "\(p)")
        }
        #expect(PrivateSize.read(a) == 0)
        #expect(PrivateSize.read(paths: [t.path + "/A"])[t.path + "/A"]! == 0)
    }

    @Test func everyNameInTheRemovalFreesTheFile() throws {
        let t = TempDir()
        let a = linked(t, "C/one", other: "C/two", bytes: 4 * Self.mib)
        linked(t, "D/x/three", other: "D/y/four", bytes: 2 * Self.mib)
        let alloc = allocated(a)
        let r = PrivateSize.readings(paths: [t.path + "/C", t.path + "/D", t.path])
        let c = try #require(r[t.path + "/C"] ?? nil)
        #expect(c.heldByOtherNames == 0)
        if PrivateSizeTests().noSnapshotHolds(a) { #expect(c.frees == alloc) } else { #expect(c.frees <= alloc) }
        let d = try #require(r[t.path + "/D"] ?? nil)
        #expect(d.heldByOtherNames == 0)
        #expect(d.frees > 0)
        let all = try #require(r[t.path] ?? nil)
        #expect(all.frees == c.frees + d.frees)
    }

    /// A name outside the walked folder is never seen; the link count from stat still says it is there.
    @Test func aNameOutsideWhatWasScannedIsCounted() throws {
        let t = TempDir()
        // Three names: two inside the folder, one outside it.
        let a = linked(t, "E/one", other: "E/two", bytes: 3 * Self.mib)
        #expect(link(a, t.path + "/outside") == 0)
        let r = try #require(PrivateSize.readings(paths: [t.path + "/E"])[t.path + "/E"] ?? nil)
        #expect(r.frees == 0)
        #expect(r.heldByOtherNames == allocated(a))
    }

    /// The link count rides in the padding of the record: still 40 bytes, and it survives the saved index.
    @Test func recordStaysFortyBytesAndKeepsTheCount() throws {
        #expect(MemoryLayout<SharedEntry>.stride == 40)
        let t = TempDir()
        linked(t, "p/one", other: "q/two", bytes: 1 * Self.mib)
        var o = ScanOptions(); o.keepIndex = true
        let r = Scanner(options: o).scan(t.path)
        let s = try #require(r.state)
        #expect(s.shared.contains { $0.kind == .link && $0.links == 2 })
        let back = try #require(IndexStore.decode(IndexStore.encode(s)))
        #expect(back.shared == s.shared)
    }
}
