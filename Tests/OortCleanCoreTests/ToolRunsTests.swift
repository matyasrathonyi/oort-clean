// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// When a tool's own cleanup is due again (docs/SPEC.md section 2, "Junk", 2026-12-09): never ran, 7 days passed, or
// its folder grew by a tenth and at least 100 MB since; and the record survives a relaunch as a file in the app's
// own folder. Only in a temporary folder.

import Foundation
@testable import OortCleanCore
import Testing

@Suite struct ToolRunsTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let gb: Int64 = 1_000_000_000

    @Test func aToolThatRanIsNotDueUntilItsWindowEndsOrItsFolderGrows() {
        var r = ToolRuns()
        #expect(r.isDue("sim", folderBytes: 2 * gb, now: t0), "never ran: due")
        r.ran("sim", folderBytes: 2 * gb, at: t0)
        #expect(!r.isDue("sim", folderBytes: 2 * gb, now: t0.addingTimeInterval(60)))
        #expect(!r.isDue("sim", folderBytes: nil, now: t0.addingTimeInterval(60)), "folder unknown: only the time counts")
        #expect(r.isDue("sim", folderBytes: 2 * gb, now: t0.addingTimeInterval(ToolRuns.window)))
        // A clock set back is not trusted to keep it unticked.
        #expect(r.isDue("sim", folderBytes: 2 * gb, now: t0.addingTimeInterval(-60)))
        // The read after the run measured the folder smaller: growth counts from there.
        let lowered = r.measured("sim", folderBytes: 600_000_000, readAt: t0.addingTimeInterval(30))
        let larger = r.measured("sim", folderBytes: 700_000_000, readAt: t0.addingTimeInterval(40))
        let older = r.measured("sim", folderBytes: 100, readAt: t0.addingTimeInterval(-1))
        #expect(lowered)
        #expect(!larger, "only a smaller size changes it")
        #expect(!older, "a read older than the run measures nothing")
        // 100 MB is the least growth that counts; for a large folder, a tenth of it.
        #expect(!r.isDue("sim", folderBytes: 600_000_000 + 99_999_999, now: t0.addingTimeInterval(120)))
        #expect(r.isDue("sim", folderBytes: 700_000_000, now: t0.addingTimeInterval(120)))
        r.ran("big", folderBytes: 5 * gb, at: t0)
        #expect(!r.isDue("big", folderBytes: 5 * gb + 400_000_000, now: t0.addingTimeInterval(120)))
        #expect(r.isDue("big", folderBytes: 5 * gb + 500_000_000, now: t0.addingTimeInterval(120)))
        #expect(!r.isDue("big", folderBytes: gb, now: t0.addingTimeInterval(120)), "a smaller folder is not growth")
    }

    @Test func theRecordIsReadBackFromTheAppsFolder() throws {
        let d = TempDir()
        let folder = d.path + "/Library/Application Support/oort clean"
        #expect(ToolRuns.load(folder: folder) == ToolRuns(), "nothing saved: an empty record, nothing due is hidden")
        var r = ToolRuns()
        r.ran("sim", folderBytes: 2 * gb, at: t0)
        r.ran("cache", folderBytes: nil, at: t0.addingTimeInterval(5))
        try r.save(folder: folder)
        #expect(ToolRuns.load(folder: folder) == r)
        // Not a file the app wrote: read as nothing, so the tools are offered as on a first read.
        try Data("not json".utf8).write(to: URL(fileURLWithPath: folder + "/" + ToolRuns.name + ".json"))
        #expect(ToolRuns.load(folder: folder) == ToolRuns())
        // A link is never followed.
        let other = d.path + "/elsewhere.json"
        try JSONEncoder().encode(r).write(to: URL(fileURLWithPath: other))
        unlink(folder + "/" + ToolRuns.name + ".json")
        symlink(other, folder + "/" + ToolRuns.name + ".json")
        #expect(ToolRuns.load(folder: folder) == ToolRuns())
    }
}
