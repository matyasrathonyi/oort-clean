// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// Duplicates of the person's own files, with the real finder, rules, deny list and own-files engine, in a temporary home folder.

import Foundation
import OortCleanCore
@testable import OortCleanUI
import Testing

@MainActor @Suite struct DuplicatesModelTests {
    static let mb = 1 << 20

    func model() async throws -> (TempHome, FilesModel) {
        let t = TempHome()
        // Same size and same bytes: copies. Another size: not a copy.
        t.write("Documents/Talk.mov", bytes: 3 * Self.mb)
        t.write("Downloads/Talk.mov", bytes: 3 * Self.mb)
        t.write("Documents/Backup/Talk copy.mov", bytes: 3 * Self.mb)
        t.write("Documents/Other.zip", bytes: 2 * Self.mb)
        var s = try filesServices(t, folders: ["Documents", "Downloads"])
        let home = t.home, deny = s.denyList
        s.findDuplicates = { idx, c in DuplicateFinder(home: home, denyList: deny).find(in: idx, cancellation: c) }
        let m = FilesModel(services: s)
        await m.appear()
        await m.open(.duplicates)
        return (t, m)
    }

    @Test func nothingIsTickedAndTheCopyOutsideDownloadsKeeps() async throws {
        let (t, m) = try await model()
        let d = try #require(m.dupes)
        let r = try #require(d.report)
        #expect(r.groups.count == 1)
        #expect(r.groups[0].copies.count == 3)
        #expect(d.ticked.isEmpty)
        #expect(!d.keeps(r.groups[0]).hasPrefix(t.home + "/Downloads/"))
        #expect(d.tickedFrees == 0)
        // Nothing ticked: no plan.
        m.askToRemoveDuplicates()
        #expect(m.step == .none)
    }

    @Test func theKeptCopyCannotBeTicked() async throws {
        let (_, m) = try await model()
        let g = m.dupes!.report!.groups[0]
        m.toggleDuplicate(m.dupes!.keeps(g))
        #expect(m.dupes!.ticked.isEmpty)
        // Making a ticked copy the kept one unticks it.
        let other = g.copies.first { $0.path != m.dupes!.keeps(g) }!.path
        m.toggleDuplicate(other)
        #expect(m.dupes!.ticked == [other])
        m.keepInstead(other)
        #expect(m.dupes!.ticked.isEmpty && m.dupes!.keeps(g) == other)
    }

    @Test func theButtonSaysTheTrueGainAndThePlanKeepsACopy() async throws {
        let (t, m) = try await model()
        let g = m.dupes!.report!.groups[0]
        let keep = m.dupes!.keeps(g)
        for c in g.copies { m.toggleDuplicate(c.path) }
        #expect(m.dupes!.ticked.count == 2)
        #expect(m.dupes!.tickedFrees == g.copies.filter { $0.path != keep }.reduce(0) { $0 + $1.frees })
        m.askToRemoveDuplicates()
        guard case .confirming(let plan) = m.step else { Issue.record("no review"); return }
        #expect(plan.items.count == 2)
        #expect(plan.items.allSatisfy { $0.keeps?.path == keep && $0.ruleId == "own-files" })
        #expect(!plan.items.contains { $0.path == keep })
        #expect(m.bytes(of: plan) == m.dupes!.tickedFrees)
        #expect(m.reviewSentence(plan).hasPrefix("One copy of each file stays"))
        // A person's own copies: the review says once, plainly, that this cannot be undone.
        #expect(m.reviewSentence(plan).hasSuffix("This cannot be undone."))
        // Through the same own-files engine: freed at once, and the copy that stays stays.
        await m.confirmClean()
        guard case .freed(let o) = m.step else { Issue.record("not freed: \(m.step)"); return }
        #expect(o.freedItems == 2 && o.putBack.isEmpty && o.failed.isEmpty)
        #expect(FileManager.default.fileExists(atPath: keep))
        #expect(!g.copies.filter { $0.path != keep }.contains { FileManager.default.fileExists(atPath: $0.path) })
        #expect(m.held.isEmpty)
        // The group lost its copies and is gone from the pane.
        #expect(m.dupes?.report?.groups.isEmpty == true)
        _ = t
    }

    @Test func backClosesThePane() async throws {
        let (_, m) = try await model()
        m.closeDuplicates()
        #expect(m.dupes == nil)
    }
}
