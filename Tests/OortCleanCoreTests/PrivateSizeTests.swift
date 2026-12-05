// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation
import Testing
@testable import OortCleanCore

/// The "frees" figure for files whose storage the APFS private size leaves out: a resource fork, and transparent
/// compression (decmpfs, data kept in an extended attribute or the resource fork). Only inside a temporary folder.
@Suite struct PrivateSizeTests {
    static let mib = 1 << 20

    /// Allocated bytes as a folder walk reads them (ATTR_FILE_ALLOCSIZE), for a folder that holds one file.
    func allocated(_ folder: String) -> Int64 { Scanner().scan(folder).totals.allocated }

    /// Data and a resource fork, both random so nothing compresses.
    func writeWithFork(_ t: TempDir, _ rel: String, data: Int, fork: Int) -> String {
        let p = t.path + "/" + rel
        try! FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: p, contents: Self.random(data))
        // Written in place: an atomic write would go through a temporary file, which a fork cannot be.
        let fd = open(p + "/..namedfork/rsrc", O_WRONLY | O_CREAT, 0o644)
        precondition(fd >= 0)
        let d = Self.random(fork)
        let n = d.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, d.count) }
        close(fd)
        precondition(n == fork)
        return p
    }

    static func random(_ n: Int) -> Data {
        var d = Data(count: n)
        d.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, n) }
        return d
    }

    /// A copy of `source` stored with transparent compression. Nil where the volume does not compress.
    func compressedCopy(_ source: String, to dest: String) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["--noclone", "--hfsCompression", source, dest]
        try? p.run(); p.waitUntilExit()
        guard p.terminationStatus == 0, let st = lstatItem(dest), st.st_flags & UInt32(UF_COMPRESSED) != 0 else { return nil }
        return dest
    }

    /// True when no snapshot of the volume can hold blocks of a file made now; the figure is then exact.
    func noSnapshotHolds(_ path: String) -> Bool {
        switch VolumeSnapshots.state(forPath: path) {
        case .none: return true
        case .listed(let times):
            guard let st = lstatItem(path), let t = times.newest else { return false }
            return Double(st.st_birthtimespec.tv_sec) > t + 1
        case .unknown: return false
        }
    }

    @Test func resourceForkIsCounted() throws {
        let t = TempDir()
        let f = writeWithFork(t, "r/fork.bin", data: 10 * Self.mib, fork: 5 * Self.mib)
        let alloc = allocated(t.path + "/r")
        #expect(alloc == Int64(15 * Self.mib))
        let frees = try #require(PrivateSize.read(f))
        #expect(frees <= alloc)
        #expect(frees >= Int64(10 * Self.mib))
        var o = ScanOptions(); o.privateSizes = true
        let walked = try #require(Scanner(options: o).scan(t.path + "/r").totals.privateBytes)
        #expect(walked == frees)
        #expect(PrivateSize.read(paths: [t.path + "/r"])[t.path + "/r"]! == frees)
        if noSnapshotHolds(f) {
            // Measured on an APFS disk image: deleting such a file gave back the data and the fork.
            #expect(frees == alloc)
        }
    }

    @Test func compressedFileIsCounted() throws {
        let t = TempDir()
        let src = t.write("src/text.txt", bytes: 4 * Self.mib, byte: 0x61)
        t.mkdirs("c")
        guard let c = compressedCopy(src, to: t.path + "/c/text.txt") else { return }
        let alloc = allocated(t.path + "/c")
        #expect(alloc > 0 && alloc < Int64(4 * Self.mib))
        let frees = try #require(PrivateSize.read(c))
        #expect(frees <= alloc)
        var o = ScanOptions(); o.privateSizes = true
        #expect(Scanner(options: o).scan(t.path + "/c").totals.privateBytes == frees)
        if noSnapshotHolds(c) { #expect(frees == alloc) }
    }

    @Test func clonesAndLinksStayLowerBounds() throws {
        let t = TempDir()
        let src = t.write("src/text.txt", bytes: 4 * Self.mib, byte: 0x62)
        t.mkdirs("c")
        let f = writeWithFork(t, "c/fork.bin", data: Self.mib, fork: Self.mib)
        let compressed = compressedCopy(src, to: t.path + "/c/text.txt")
        // A clone shares its blocks: removing one copy gives back nothing that can be shown.
        #expect(clonefile(f, t.path + "/c/fork-clone.bin", 0) == 0)
        #expect(PrivateSize.read(f) == 0)
        #expect(PrivateSize.read(t.path + "/c/fork-clone.bin") == 0)
        if let compressed {
            #expect(clonefile(compressed, t.path + "/c/text-clone.txt", 0) == 0)
            #expect(PrivateSize.read(compressed) == 0)
        }
        var o = ScanOptions(); o.privateSizes = true
        #expect(Scanner(options: o).scan(t.path + "/c").totals.privateBytes == 0)
        // A hard link: the resource fork is not added, so the two links never count it twice.
        let l = writeWithFork(t, "l/a.bin", data: Self.mib, fork: Self.mib)
        #expect(link(l, t.path + "/l/b.bin") == 0)
        #expect(try #require(PrivateSize.read(l)) <= Int64(Self.mib))
        #expect(try #require(Scanner(options: o).scan(t.path + "/l").totals.privateBytes) <= Int64(Self.mib))
    }

    @Test func snapshotNewerThanTheFileKeepsTheLowerBound() {
        let f = { (s: SnapshotState, born: Double?) in
            PrivateSize.frees(privateBytes: 100, allocated: 300, links: 1, mayShare: false, born: born, snapshots: s)
        }
        #expect(f(.none, nil) == 300)
        #expect(f(.timeMachine(1_000), 2_000) == 300)
        #expect(f(.timeMachine(2_000), 1_000) == 100)
        #expect(f(.timeMachine(1_000), nil) == 100)
        #expect(f(.unknown, 2_000) == 100)
        #expect(PrivateSize.frees(privateBytes: 100, allocated: 300, links: 2, mayShare: false, born: 2, snapshots: .none) == 100)
        #expect(PrivateSize.frees(privateBytes: 100, allocated: 300, links: 1, mayShare: true, born: 2, snapshots: .none) == 100)
        // Never above the allocated size.
        #expect(PrivateSize.frees(privateBytes: 400, allocated: 300, links: 1, mayShare: false, born: 2, snapshots: .none) == 300)
    }

    /// Held by a snapshot only on evidence (SPEC section 4): a snapshot taken after the file was made, the file frees
    /// less than it takes, one name, and not flagged as able to share blocks with another file. Otherwise 0.
    @Test func heldBySnapshotsOnlyOnEvidence() {
        let h = { (s: SnapshotState, born: Double?, frees: Int64) in
            PrivateSize.held(frees: frees, allocated: 300, links: 1, mayShare: false, born: born, snapshots: s).later
        }
        #expect(h(.timeMachine(2_000), 1_000, 0) == 300)
        #expect(h(.timeMachine(2_000), 1_000, 100) == 200)
        // The same second of margin as `frees`: made in the second of the snapshot counts as held.
        #expect(h(.timeMachine(2_000), 2_000.5, 0) == 300)
        // Made after the newest snapshot, no snapshot, or snapshots that cannot be listed: nothing is said.
        #expect(h(.timeMachine(1_000), 2_000, 0) == 0)
        #expect(h(.none, 1_000, 0) == 0)
        #expect(h(.unknown, 1_000, 0) == 0)
        #expect(h(.timeMachine(2_000), nil, 0) == 0)
        // Frees what it takes: nothing held.
        #expect(h(.timeMachine(2_000), 1_000, 300) == 0)
        // Another name stays, or a clone shares the blocks: those have their own sentences.
        #expect(PrivateSize.held(frees: 0, allocated: 300, links: 2, mayShare: false, born: 1, snapshots: .timeMachine(2)) == (0, 0))
        #expect(PrivateSize.held(frees: 0, allocated: 300, links: 1, mayShare: true, born: 1, snapshots: .timeMachine(2)) == (0, 0))
        // frees and held never add up to more than the file takes.
        for s in [SnapshotState.none, .unknown, .timeMachine(1_500)] {
            for born in [1_000.0, 2_000.0] {
                let f = PrivateSize.frees(privateBytes: 100, allocated: 300, links: 1, mayShare: false, born: born, snapshots: s)
                #expect(f + h(s, born, f) <= 300)
            }
        }
    }

    /// The scan's own walk sums the held bytes with the frees; on a temporary folder with no newer snapshot, none.
    @Test func aFolderNoSnapshotHoldsHasNoHeldBytes() throws {
        let t = TempDir()
        t.write("c/a.bin", bytes: 200_000)
        let r = try #require(PrivateSize.readings(paths: [t.path + "/c"])[t.path + "/c"] ?? nil)
        if noSnapshotHolds(t.path + "/c/a.bin") { #expect(r.heldBySnapshots == 0 && r.upTo == r.frees) }
        let f = try #require(PrivateSize.reading(t.path + "/c/a.bin"))
        #expect(f.frees + f.heldBySnapshots <= Int64(Scanner().scan(t.path + "/c/a.bin").totals.allocated))
    }

    @Test func snapshotsAreListedWithoutPrivilege() {
        // The sealed system volume is mounted from a snapshot on every supported macOS, so "/" always has one.
        guard case .listed(let times) = VolumeSnapshots.read(mount: "/"), let t = times.newest else { Issue.record("no snapshot listed for /"); return }
        #expect(t > 1_577_836_800 && t < Date().timeIntervalSince1970 + 86_400)
        // Its name is read: the sealed system snapshot is one of macOS's own, not Time Machine's nor another app's.
        #expect(times.macOSOther != nil)
    }

    /// Who removes a snapshot decides what is said (re-check problem 1): only Time Machine's local snapshots, which
    /// macOS removes by itself, make a "later" figure. An update snapshot is macOS's, but when it goes is not known.
    /// Any other name is another app's (a backup app's), which may stay for weeks.
    @Test func snapshotKindsByName() {
        #expect(SnapshotTimes.kind(name: "com.apple.TimeMachine.2026-12-05-184500.local") == .timeMachine)
        #expect(SnapshotTimes.kind(name: "com.apple.os.update-0A1B2C3D") == .macOSOther)
        #expect(SnapshotTimes.kind(name: "com.apple.os.update-MSUPrepareUpdate") == .macOSOther)
        #expect(SnapshotTimes.kind(name: "com.bombich.ccc.ab12cd34.2026-12-05") == .otherApp)
        #expect(SnapshotTimes.kind(name: "TimeMachine.copy") == .otherApp)
        #expect(SnapshotTimes.kind(name: "com.apple.TimeMachine") == .macOSOther)
    }

    /// What "a snapshot newer than the file" means when kinds mix: every snapshot taken at or after the file was made
    /// (a second of margin) holds it. The file comes back later only when every snapshot that holds it is Time
    /// Machine's. When another app's holds it, its held bytes are that app's, whatever Time Machine's do; when an
    /// update snapshot holds it, nothing is said beyond what frees now.
    @Test func mixedSnapshotKindsDecideWhoHoldsAFile() {
        let h = { (t: SnapshotTimes, born: Double) in
            PrivateSize.held(frees: 100, allocated: 300, links: 1, mayShare: false, born: born, snapshots: .listed(t))
        }
        // Only Time Machine's: later.
        #expect(h(SnapshotTimes(timeMachine: 2_000), 1_000) == (200, 0))
        // Another app's alone, or with a newer or an older Time Machine snapshot: another app's.
        #expect(h(SnapshotTimes(otherApp: 2_000), 1_000) == (0, 200))
        #expect(h(SnapshotTimes(timeMachine: 3_000, otherApp: 2_000), 1_000) == (0, 200))
        #expect(h(SnapshotTimes(timeMachine: 2_000, otherApp: 3_000), 1_000) == (0, 200))
        // Another app's snapshot older than the file does not hold it: Time Machine's newer one does.
        #expect(h(SnapshotTimes(timeMachine: 3_000, otherApp: 500), 1_000) == (200, 0))
        // An update snapshot that holds it: no later figure and no other-app sentence.
        #expect(h(SnapshotTimes(timeMachine: 3_000, macOSOther: 2_000), 1_000) == (0, 0))
        #expect(h(SnapshotTimes(timeMachine: 3_000, macOSOther: 500), 1_000) == (200, 0))
        // Made after every snapshot: nothing held, and it frees all it takes.
        #expect(h(SnapshotTimes(timeMachine: 500, otherApp: 600), 1_000) == (0, 0))
        #expect(PrivateSize.frees(privateBytes: 100, allocated: 300, links: 1, mayShare: false, born: 1_000,
                                  snapshots: .listed(SnapshotTimes(timeMachine: 500, otherApp: 600))) == 300)
        // Any kind newer than the file keeps the lower bound for what frees now.
        #expect(PrivateSize.frees(privateBytes: 100, allocated: 300, links: 1, mayShare: false, born: 1_000,
                                  snapshots: .listed(SnapshotTimes(otherApp: 2_000))) == 100)
    }

    /// An item another app's snapshot holds any of gets no later figure at all (re-check problem 1).
    @Test func anOtherAppsSnapshotCancelsTheLaterFigure() {
        let r = PrivateSize.Reading(frees: 10, heldBySnapshots: 200, heldByOtherSnapshots: 50)
        #expect(r.heldBySnapshots == 0 && r.upTo == 10 && r.heldByOtherSnapshots == 50)
        #expect(PrivateSize.Reading(frees: 10, heldBySnapshots: 200).upTo == 210)
    }

    /// At clean time the snapshots are read again (re-check problem 2): what was counted as later stays later only
    /// while Time Machine's newest snapshot of then, or a newer one, is listed and no other snapshot was taken since.
    @Test func laterIsCheckedAgainAtCleanTime() {
        let seen = SnapshotState.timeMachine(2_000)
        #expect(SnapshotState.timeMachine(2_000).keepsLater(seen: seen))
        #expect(SnapshotState.timeMachine(5_600).keepsLater(seen: seen))
        // The snapshot went (deleted by hand, or thinned for space): its space is in the measured gain.
        #expect(!SnapshotState.none.keepsLater(seen: seen))
        #expect(!SnapshotState.timeMachine(1_000).keepsLater(seen: seen))
        #expect(!SnapshotState.unknown.keepsLater(seen: seen))
        // Another app took a snapshot since: it now holds the files too.
        #expect(!SnapshotState.listed(SnapshotTimes(timeMachine: 2_000, otherApp: 2_500)).keepsLater(seen: seen))
        #expect(!SnapshotState.listed(SnapshotTimes(timeMachine: 2_000, macOSOther: 2_500)).keepsLater(seen: seen))
        // An app snapshot that was there at the reading (and older than the held files) changes nothing.
        let mixed = SnapshotState.listed(SnapshotTimes(timeMachine: 2_000, otherApp: 100))
        #expect(SnapshotState.listed(SnapshotTimes(timeMachine: 2_000, otherApp: 100)).keepsLater(seen: mixed))
        #expect(SnapshotState.timeMachine(2_000).keepsLater(seen: mixed))

        let item = { (p: String, held: Int64?, seen: SnapshotState?) in
            PlanItem(ruleId: "r", path: p, identity: ItemIdentity(device: 1, inode: 1, type: .directory, size: 0, mtimeNanos: 0), allocated: 300, privateBytes: 0,
                     heldBySnapshots: held, snapshotsSeen: seen)
        }
        let plan = CleanPlan(rulesVersion: "", denyListVersion: "", home: "/h",
                             items: [item("/h/a", 300, seen), item("/h/b", 300, .timeMachine(9_000)), item("/h/c", nil, seen)], commands: [])
        #expect(plan.laterStill(now: { _ in .timeMachine(2_000) }) == ["/h/a": 300])
        #expect(plan.laterStill(now: { _ in .none }).isEmpty)
    }

    /// Re-check problem 7: `oortclean plan --private` says the plan's own "up to" figure, the one the app shows, also
    /// when one item's size could not be read (it then counts by its allocated size, as in the app).
    @Test func thePlanLineSaysThePlansOwnUpTo() {
        let id = ItemIdentity(device: 1, inode: 1, type: .directory, size: 0, mtimeNanos: 0)
        let plan = CleanPlan(rulesVersion: "", denyListVersion: "", home: "/h", items: [
            PlanItem(ruleId: "r", path: "/h/a", identity: id, allocated: 1_000, privateBytes: 100, heldBySnapshots: 900),
            PlanItem(ruleId: "r", path: "/h/b", identity: id, allocated: 5_000, privateBytes: nil),
        ], commands: [])
        #expect(plan.privateBytes == nil && plan.upTo == 6_000)
        let line = plan.figuresLine { $0.map { "\($0) B" } ?? "unknown" }
        #expect(line == "frees about unknown, up to 6000 B once macOS removes its snapshots")
    }
}
