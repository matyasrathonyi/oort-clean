// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The safety review of 2026-12-05, in the app's models: kept files are never offered (finding 8). The findings about
// agents' proposals went with the proposals (2026-12-05). Temporary home only.

import Darwin
import Foundation
import OortCleanCore
@testable import OortCleanUI
import Testing

@MainActor @Suite struct ReviewFixModelTests {
    static let mb = 1 << 20

    /// Files with distinct contents, so only the copies the test makes are copies.
    func write(_ t: TempHome, _ rel: String, bytes: Int, seed: UInt8) -> String {
        let p = t.home + "/" + rel
        try! FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        var data = Data(count: bytes)
        data.withUnsafeMutableBytes { b in for i in 0..<bytes { b[i] = UInt8(truncatingIfNeeded: i &* 13) ^ seed } }
        FileManager.default.createFile(atPath: p, contents: data)
        return p
    }

    /// Review finding 8: a file under a keep entry is not listed in the Overview's views, cannot be selected, and in Duplicates it is
    /// the copy that stays and cannot be ticked.
    @Test func keptFilesAreNeverOffered() async throws {
        let t = TempHome()
        let kept = write(t, "Movies/Kept/a.mov", bytes: 2 * Self.mb, seed: 1)
        let copy = write(t, "Movies/b.mov", bytes: 2 * Self.mb, seed: 1)
        let other = write(t, "Movies/c.mov", bytes: 3 * Self.mb, seed: 2)
        let lists = PersonalListsStore.memory(try PersonalLists(keep: [t.home + "/Movies/Kept"]))
        var s = try filesServices(t, folders: ["Movies"])
        s.personalLists = lists
        let home = t.home
        s.findDuplicates = { idx, cancel in DuplicateFinder(home: home, denyList: try? DenyList.loadBundled()).find(in: idx, cancellation: cancel) }
        let m = AppModel(services: s)
        await m.files.appear()
        let listed = m.files.rows.map { m.files.path(row: $0) }
        #expect(!listed.contains(kept) && listed.contains(copy) && listed.contains(other))
        let idx = try #require(m.files.index)
        let keptRow = try #require(idx.files.indices.first { idx.path(file: $0) == kept })
        m.files.selection = [Int32(keptRow)]
        #expect(m.files.selection.isEmpty)
        await m.files.open(.duplicates)
        let d = try #require(m.files.dupes)
        let g = try #require(d.report?.groups.first)
        #expect(d.keeps(g) == kept)
        m.files.toggleDuplicate(kept)
        m.files.keepInstead(copy)
        #expect(m.files.dupes?.keeps(g) == kept && m.files.dupes?.ticked.isEmpty == true)
        m.files.toggleDuplicate(copy)
        #expect(m.files.dupes?.ticked == [copy])
        // Taken off the list, it is listed again, and nothing is ticked by it.
        try lists.save(PersonalLists())
        await m.files.listsChanged()
        #expect(m.files.rows.map { m.files.path(row: $0) }.contains(kept))
        #expect(m.files.selection.isEmpty)
    }
}
