// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation
import Testing
@testable import OortCleanCore

@Suite struct SystemDataTests {
    func facts(used: Int64, container: Int64 = 0) -> VolumeFacts {
        let total: Int64 = 1000 * 1_000_000_000
        return VolumeFacts(mountPoint: "/", fileSystem: "apfs", device: 1, totalCapacity: total,
                           available: total - max(used, container), availableForImportantUsage: total - max(used, container) + 5_000_000,
                           availableForOpportunisticUsage: nil, volumeUsed: used)
    }

    /// A small Mac in a temporary folder: the person's files, apps with a macOS installer, a virtual machine in a
    /// hidden folder, caches, Xcode data, a sleep image and a staged update.
    func sampleMac() -> (TempDir, String) {
        let t = TempDir()
        let home = t.mkdirs("Users/me")
        t.write("Users/me/Documents/report.bin", bytes: 300_000)
        t.write("Users/me/Parallels/Win.pvm/disk.hds", bytes: 700_000)
        t.write("Users/me/.tart/vms/a/disk.img", bytes: 900_000)
        t.write("Users/me/.npm/_cacache/x", bytes: 200_000)
        t.write("Users/me/loose.txt", bytes: 10_000)
        t.write("Users/me/Library/Caches/com.example/c", bytes: 150_000)
        t.write("Users/me/Library/Developer/Xcode/DerivedData/p/x", bytes: 250_000)
        t.write("Users/me/Library/Application Support/Example/db", bytes: 50_000)
        t.write("Users/me/Library/Preferences/p.plist", bytes: 5_000)
        t.write("Applications/Tool.app/Contents/MacOS/tool", bytes: 400_000)
        t.write("Applications/Install macOS Example.app/Contents/SharedSupport/s.dmg", bytes: 600_000)
        t.write("private/var/vm/sleepimage", bytes: 120_000)
        t.write("Library/Updates/staged/u.pkg", bytes: 80_000)
        t.write("System/Library/AssetsV2/com_apple_MobileAsset_MacSoftwareUpdate/a/payload", bytes: 90_000)
        t.write("System/Library/AssetsV2/com_apple_MobileAsset_Font/f", bytes: 30_000)
        t.write("usr/local/bin/tool", bytes: 20_000)
        return (t, home)
    }

    func size(_ scan: ScanResult, _ path: String) -> Int64 {
        let idx = scan.index!
        return idx.totalAllocated[idx.id(of: path, children: idx.childLists())!]
    }

    func cause(_ r: SystemDataReport, _ id: String) -> SystemDataCause { r.causes.first { $0.id == id }! }

    @Test func thePartsAddUpToTheVolumesUsedSpace() {
        let (t, home) = sampleMac()
        let scan = Scanner().scan(t.path)
        let used = scan.totals.allocated + 3_000_000
        let r = SystemDataBuilder.build(volume: facts(used: used, container: used + 7_000_000), scan: scan, home: home,
                                        inputs: SystemDataInputs(snapshots: SnapshotList.parse("")))
        #expect(r.addsUp)
        #expect(r.yourFiles + r.apps + r.causesBytes + r.other + r.unexplained == used)
        #expect(r.total == used - r.yourFiles - r.apps)
        #expect(r.unexplained == 3_000_000)
        #expect(r.otherVolumes == 7_000_000)
        #expect(!r.namedExceedsUsed)
        #expect(r.purgeable == 5_000_000)
    }

    @Test func eachCauseIsItsFoldersTrueSizeAndNothingIsCountedTwice() {
        let (t, home) = sampleMac()
        let scan = Scanner().scan(t.path)
        let r = SystemDataBuilder.build(volume: facts(used: scan.totals.allocated), scan: scan, home: home,
                                        inputs: SystemDataInputs(snapshots: SnapshotList.parse("")))
        // Virtual machines: the hidden .tart folder and ~/Parallels go here, not to hidden folders or your files.
        #expect(cause(r, "virtualMachines").bytes == size(scan, home + "/.tart") + size(scan, home + "/Parallels"))
        #expect(cause(r, "hiddenFolders").bytes == size(scan, home + "/.npm"))
        // The installer is a cause, taken out of apps.
        let installer = size(scan, t.path + "/Applications/Install macOS Example.app")
        #expect(cause(r, "macosUpdates").bytes == installer + size(scan, t.path + "/Library/Updates")
            + size(scan, t.path + "/System/Library/AssetsV2/com_apple_MobileAsset_MacSoftwareUpdate"))
        #expect(r.apps == size(scan, t.path + "/Applications") - installer)
        #expect(cause(r, "sleepImage").bytes == size(scan, t.path + "/private/var/vm"))
        #expect(cause(r, "cachesAndLogs").bytes == size(scan, home + "/Library/Caches"))
        #expect(cause(r, "developer").bytes == size(scan, home + "/Library/Developer"))
        #expect(cause(r, "appSupport").bytes == size(scan, home + "/Library/Application Support"))
        // Your files: the visible folders but Parallels, and the loose files of the home folder.
        let idx = scan.index!
        let homeId = idx.id(of: home, children: idx.childLists())!
        #expect(r.yourFiles == size(scan, home + "/Documents") + idx.ownAllocated[homeId])
        // A cause absent from this Mac is zero, not "not measured".
        #expect(cause(r, "deviceBackups").bytes == 0 && !cause(r, "deviceBackups").isPresent)
        #expect(r.addsUp)
        // Largest measured first.
        let measured = r.causes.compactMap(\.bytes).filter { $0 > 0 }
        #expect(measured == measured.sorted(by: >))
    }

    @Test func aPlaceNotLookedAtIsNotMeasuredAndSaysWhatAccessItNeeds() {
        let (t, home) = sampleMac()
        t.write("Users/me/Library/Mail/V10/m.emlx", bytes: 500_000)
        t.write("Users/me/Library/Containers/com.example/Data/x", bytes: 500_000)
        t.write("Users/me/Library/Caches/skipped/x", bytes: 500_000)
        var opts = ScanOptions()
        let skip = home + "/Library/Caches/skipped"
        opts.avoid = ProtectedPlaces.toAvoid(home: home, fullDiskAccess: false) + [skip]
        let scan = Scanner(options: opts).scan(t.path)
        let used = scan.totals.allocated + 1_100_000
        let r = SystemDataBuilder.build(volume: facts(used: used), scan: scan, home: home,
                                        inputs: SystemDataInputs(snapshots: SnapshotList.parse(""), skipped: [skip]))
        let mail = cause(r, "mail")
        #expect(mail.bytes == nil && mail.needs == [.fullDiskAccess] && mail.isPresent)
        #expect(mail.notLookedAt.map(\.path).contains(home + "/Library/Mail"))
        let containers = cause(r, "appContainers")
        #expect(containers.bytes == nil && containers.needs == [.fullDiskAccess])
        // A folder on the skip list is named as such, and the rest of the caches is measured.
        let caches = cause(r, "cachesAndLogs")
        #expect(caches.partly && caches.needs == [.skipList])
        #expect(caches.bytes == size(scan, home + "/Library/Caches"))
        #expect(r.unexplainedNotLookedAt.contains(SystemDataPlace(path: skip, access: .skipList)))
        #expect((r.notLookedAtCounts["fullDiskAccess"] ?? 0) > 0)
        #expect(r.addsUp && r.unexplained == 1_100_000)
        // Desktop, Documents and Downloads without access: named as the person's, their bytes unexplained.
        t.write("Users/me/Desktop/d.bin", bytes: 500_000)
        let again = Scanner(options: opts).scan(t.path)
        let r2 = SystemDataBuilder.build(volume: facts(used: again.totals.allocated + 500_000), scan: again, home: home,
                                         inputs: SystemDataInputs(snapshots: SnapshotList.parse(""), skipped: [skip]))
        #expect(r2.yourFilesNotLookedAt?.contains(SystemDataPlace(path: home + "/Desktop", access: .fullDiskAccess)) == true)
        #expect(r2.addsUp)
    }

    @Test func snapshotsAreCountedFromBothListsAndNeverSized() {
        let (t, home) = sampleMac()
        let scan = Scanner().scan(t.path)
        let tm = SnapshotList.parse("Snapshots for disk /:\ncom.apple.TimeMachine.2026-12-05-101010.local\n")
        let apfs = ApfsSnapshotList.parse(plist(["com.apple.TimeMachine.2026-12-05-101010.local", "com.apple.os.update-ABC"]))
        let r = SystemDataBuilder.build(volume: facts(used: scan.totals.allocated), scan: scan, home: home,
                                        inputs: SystemDataInputs(snapshots: tm, apfsSnapshots: apfs))
        let s = cause(r, SystemDataCatalog.snapshotsId)
        #expect(s.count == 2 && s.bytes == nil && s.needs == [.noApp] && s.isPresent)
        // Neither list readable: the count is not known, never zero.
        let none = SystemDataBuilder.build(volume: facts(used: scan.totals.allocated), scan: scan, home: home,
                                           inputs: SystemDataInputs(snapshots: SnapshotList(readable: false, names: [], note: ""),
                                                                    apfsSnapshots: ApfsSnapshotList(readable: false, names: [], note: "")))
        #expect(cause(none, SystemDataCatalog.snapshotsId).count == nil)
    }

    /// The owner's choice of 2026-12-05: the "Local snapshots" cause names how much of the person's large files'
    /// blocks a snapshot also holds, at most, from `largeFilesSharedNotCounted`. It stays unsized, so the parts still
    /// add up to the volume's used space and the unexplained part is not changed.
    @Test func snapshotsNameTheBlocksOfYourFilesTheyAlsoHold() {
        let (t, home) = sampleMac()
        var scan = Scanner().scan(t.path)
        scan.totals.sharedLargeBytesCountedOnce = 4_290_000_000
        let used = scan.totals.allocated + 6_000_000_000
        let tm = SnapshotList.parse("Snapshots for disk /:\ncom.apple.TimeMachine.2026-12-05-101010.local\n")
        let r = SystemDataBuilder.build(volume: facts(used: used), scan: scan, home: home, inputs: SystemDataInputs(snapshots: tm))
        let s = cause(r, SystemDataCatalog.snapshotsId)
        #expect(s.yourFilesBlocksUpTo == 4_290_000_000)
        #expect(s.bytes == nil)
        #expect(r.addsUp)
        #expect(r.unexplained == 6_000_000_000)
        // No snapshot listed, or none could be listed: nothing is said under the snapshots.
        let none = SystemDataBuilder.build(volume: facts(used: used), scan: scan, home: home,
                                           inputs: SystemDataInputs(snapshots: SnapshotList.parse("")))
        #expect(cause(none, SystemDataCatalog.snapshotsId).yourFilesBlocksUpTo == nil)
        #expect(none.largeFilesSharedNotCounted == 4_290_000_000)
        let unread = SystemDataBuilder.build(volume: facts(used: used), scan: scan, home: home,
                                             inputs: SystemDataInputs(snapshots: SnapshotList(readable: false, names: [], note: "")))
        #expect(cause(unread, SystemDataCatalog.snapshotsId).yourFilesBlocksUpTo == nil)
        // A report saved before the field existed still reads.
        let old = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as! [String: Any]
        var stripped = old; stripped.removeValue(forKey: "yourFilesBlocksUpTo")
        let back = try! JSONDecoder().decode(SystemDataCause.self, from: JSONSerialization.data(withJSONObject: stripped))
        #expect(back.yourFilesBlocksUpTo == nil && back.count == 1)
    }

    func plist(_ names: [String]) -> String {
        let snaps = names.map { ["SnapshotName": $0, "SnapshotUUID": UUID().uuidString, "SnapshotXID": 7] as [String: Any] }
        let d = try! PropertyListSerialization.data(fromPropertyList: ["Snapshots": snaps], format: .xml, options: 0)
        return String(decoding: d, as: UTF8.self)
    }

    @Test func diskutilOutputIsParsedDefensively() {
        #expect(ApfsSnapshotList.parse(plist(["a", "b"])).names == ["a", "b"])
        #expect(ApfsSnapshotList.parse(plist([])).readable)
        #expect(!ApfsSnapshotList.parse("").readable)
        #expect(!ApfsSnapshotList.parse("not a plist").readable)
        let noName = try! PropertyListSerialization.data(fromPropertyList: ["Snapshots": [["SnapshotXID": 1]]], format: .xml, options: 0)
        #expect(!ApfsSnapshotList.parse(String(decoding: noName, as: UTF8.self)).readable)
        let wrongType = try! PropertyListSerialization.data(fromPropertyList: ["Snapshots": "x"], format: .xml, options: 0)
        #expect(!ApfsSnapshotList.parse(String(decoding: wrongType, as: UTF8.self)).readable)
    }

    /// The tools run read-only, with fixed arguments, through the hardened runner; a failure is "not readable".
    @Test func snapshotToolsRunOnlyTheirListingVerbs() {
        let runner = FakeRunner { exe, _ in
            CommandResult(status: 0, stdout: exe.hasSuffix("tmutil") ? "com.apple.TimeMachine.x.local\n" : "", stderr: "")
        }
        let lists = SnapshotProbe.read(volumeMountPoint: "/System/Volumes/Data", runner: runner, home: "/tmp/none", cached: false)
        #expect(runner.calls.map(\.executable) == ["/usr/bin/tmutil", "/usr/sbin/diskutil"])
        #expect(runner.calls.map(\.arguments) == [["listlocalsnapshots", "/"], ["apfs", "listSnapshots", "-plist", "/System/Volumes/Data"]])
        #expect(runner.calls.allSatisfy { $0.environment["PATH"] != nil && $0.environment["HOME"] == "/tmp/none" })
        #expect(lists.timeMachine.readable && !lists.apfs.readable)
        let failing = FakeRunner { _, _ in CommandResult(status: 1, stdout: "", stderr: "") }
        #expect(!ApfsSnapshotList.read(volume: "/", runner: failing, home: "/tmp/none").readable)
    }

    /// No source file names a verb that deletes or thins snapshots.
    @Test func noCodeDeletesOrThinsSnapshots() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources")
        let e = FileManager.default.enumerator(atPath: sources.path)!
        var checked = 0
        while let f = e.nextObject() as? String {
            guard f.hasSuffix(".swift") else { continue }
            let s = try String(contentsOfFile: sources.path + "/" + f, encoding: .utf8)
            for verb in ["deletelocalsnapshots", "thinlocalsnapshots", "deleteSnapshot", "localsnapshot\"", "deleteVolume"] {
                #expect(!s.contains(verb), "\(f) names \(verb)")
            }
            checked += 1
        }
        #expect(checked > 50)
    }

    @Test func aNamedTotalAboveUsedNeverGivesANegativeFigure() {
        let (t, home) = sampleMac()
        let scan = Scanner().scan(t.path)
        let r = SystemDataBuilder.build(volume: facts(used: 1), scan: scan, home: home,
                                        inputs: SystemDataInputs(snapshots: SnapshotList.parse("")))
        #expect(r.namedExceedsUsed && r.unexplained == 0 && r.total == 0 && r.other >= 0)
    }

    @Test func anOverviewSavedBeforeTheReportStillReads() throws {
        let (t, home) = sampleMac()
        let scan = Scanner().scan(t.path)
        let ov = OverviewBuilder.build(volume: facts(used: scan.totals.allocated), snapshots: SnapshotList.parse(""), scan: scan, home: home)
        #expect(ov.systemData?.addsUp == true)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ov)) as! [String: Any]
        json.removeValue(forKey: "systemData")
        let old = try JSONDecoder().decode(Overview.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.systemData == nil)
    }
}
