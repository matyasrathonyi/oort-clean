// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation
import OortCleanCore
@testable import OortCleanUI
import Testing

final class Opened: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []
    func add(_ u: URL) { lock.lock(); urls.append(u); lock.unlock() }
    var all: [URL] { lock.lock(); defer { lock.unlock() }; return urls }
}

/// Answers `tmutil listlocalsnapshots` with no snapshots. Runs nothing.
struct NoSnapshots: CommandRunner {
    func run(executable: String, arguments: [String], environment: [String: String]) throws -> CommandResult {
        CommandResult(status: 0, stdout: "", stderr: "")
    }
}

@MainActor @Suite struct OverviewModelTests {

    func overview(_ t: TempHome) -> Overview {
        t.write("Documents/a.bin", bytes: 1_000_000)
        t.write("Library/Caches/com.example.a/b.bin", bytes: 500_000)
        let scan = Scanner().scan(t.root)
        let volume = VolumeFacts(mountPoint: t.root, fileSystem: "apfs", device: 1, totalCapacity: 100_000_000,
                                 available: 60_000_000, availableForImportantUsage: nil,
                                 availableForOpportunisticUsage: nil, volumeUsed: 30_000_000)
        let snaps = SnapshotList.read(mountPoint: t.root, runner: NoSnapshots(), home: t.home)
        return OverviewBuilder.build(volume: volume, snapshots: snaps,
                                     scan: scan, home: t.home)
    }

    @Test func theBarAddsUpToTheVolumeAndTheRemainderIsReal() async throws {
        let t = TempHome()
        let o = overview(t)
        let opened = Opened()
        var s = try services(t)
        s.overview = { o }
        s.openSettings = { opened.add($0) }
        let m = OverviewModel(services: s)
        await m.scan()
        let parts = m.barParts
        #expect(parts.map(\.kind) == [.named, .remainder, .otherVolumes, .free])
        #expect(parts.reduce(0) { $0 + $1.bytes } == 100_000_000)
        #expect(parts[0].bytes + parts[1].bytes == 30_000_000)
        #expect(parts[1].bytes == o.remainder && o.remainder > 0)
        #expect(o.bands.count == 4)

        // The temporary home has no protected folders, so Full Disk Access would show more, and its button opens
        // the Full Disk Access pane. Nothing presses it at launch.
        #expect(opened.all.isEmpty)
        #expect(m.fullDiskAccessWouldHelp)
        m.openFullDiskAccessSettings()
        #expect(opened.all == [Services.fullDiskAccessURL])
        #expect(Services.fullDiskAccessURL.absoluteString.contains("Privacy_AllFiles"))
    }

    @Test func aFailedReadIsShownNotHidden() async throws {
        let t = TempHome()
        let m = OverviewModel(services: try services(t))
        await m.scan()
        guard case .failed = m.phase else { Issue.record("expected a failure"); return }
        #expect(m.barParts.isEmpty)
    }
}
