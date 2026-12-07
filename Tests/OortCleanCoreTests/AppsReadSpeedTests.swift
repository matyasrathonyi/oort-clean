// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The Apps tab's read sizes every path side by side and lists folders with a byte check first. These tests hold it
// to what the read one path at a time gave: fake app bundles with hard links, clones, symlinks and nested helper apps
// in a temporary folder, and a bundle that changes while the read runs. Nothing is removed.

import CoreServices
import Darwin
import Foundation
@testable import OortCleanCore
import Testing

@Suite struct AppsReadSpeedTests {
    /// A sandbox with apps of every shape the read meets, and leftovers of removed apps.
    func sandbox() -> AppSandbox {
        let s = AppSandbox()
        let apps = s.home + "/Applications"
        for i in 0..<24 {
            let id = "org.example.app\(i)"
            let p = s.app("App\(i)", id: id, bytes: 10_000 + i * 3_000, nested: i % 3 == 0 ? [id + ".helper"] : [])
            let c = p + "/Contents"
            for k in 0..<(20 + i * 7) { s.tmp.write(String(c.dropFirst(s.tmp.path.count + 1)) + "/Resources/r\(k % 5)/f\(k).dat", bytes: 100 + k * 37) }
            if i % 4 == 0 {
                // A framework's symlinks: counted as links, never followed.
                s.tmp.write(String(c.dropFirst(s.tmp.path.count + 1)) + "/Frameworks/Kit.framework/Versions/A/Kit", bytes: 30_000)
                symlink("A", c + "/Frameworks/Kit.framework/Versions/Current")
                symlink("Versions/Current/Kit", c + "/Frameworks/Kit.framework/Kit")
                symlink(apps, c + "/Resources/to-apps")
            }
            if i % 5 == 0 {
                // Hard links inside the bundle: counted once.
                s.tmp.write(String(c.dropFirst(s.tmp.path.count + 1)) + "/Resources/shared.bin", bytes: 50_000)
                link(c + "/Resources/shared.bin", c + "/Resources/shared-link.bin")
            }
            if i % 6 == 0 {
                // A clone inside the bundle: counted once.
                s.tmp.write(String(c.dropFirst(s.tmp.path.count + 1)) + "/Resources/big.bin", bytes: 300_000)
                #expect(clonefile(c + "/Resources/big.bin", c + "/Resources/big-clone.bin", 0) == 0)
            }
            if i % 2 == 0 { s.put("Library/Application Support/\(id)/data.db", bytes: 5_000 + i * 1_000) }
            if i % 3 == 0 { s.put("Library/Caches/\(id)/c.db", bytes: 8_000) }
            s.plist("Library/Preferences/\(id).plist", ["k": i])
        }
        // A hard link from a bundle to the home folder, and an app inside a plain folder of apps.
        link(apps + "/App1.app/Contents/MacOS/App1", s.home + "/Library/Application Support/org.example.app1-link")
        try! FileManager.default.createDirectory(atPath: apps + "/Tools", withIntermediateDirectories: true)
        s.app("Tool", id: "org.example.tool", in: apps + "/Tools", bytes: 70_000)
        // Removed apps: their settings hold window positions; one also saved its windows.
        for j in 0..<6 {
            let id = "net.gone\(j).editor"
            s.plist("Library/Preferences/\(id).plist", ["NSWindow Frame Main": "0 0 10 10"])
            if j % 2 == 0 {
                s.put("Library/Application Support/\(id)/a.db", bytes: 20_000 + j * 5_000)
                s.put("Library/Saved Application State/\(id).savedState/w.plist", bytes: 2_000)
            }
        }
        // Stray names a save leaves in Preferences, which no rule takes.
        for k in 0..<300 { s.put("Library/Preferences/com.stray.settings.plist.\(k)", bytes: 1) }
        return s
    }

    /// The figure the read gave one path at a time before: the scanner on that path alone, two threads.
    func alone(_ path: String) -> Int64 { Sizer(avoid: []).size(path) }

    @Test func everySizeEqualsTheSizeOfThatPathAlone() {
        let s = sandbox()
        let rep = s.reader().read()
        #expect(rep.apps.count == 25)
        #expect(rep.leftovers.count == 6)
        var checked = 0
        for p in rep.apps.flatMap(\.parts) + rep.leftovers.flatMap(\.parts) {
            #expect(p.allocated == alone(p.path), "\(p.path)")
            #expect(p.allocated > 0, "\(p.path)")
            checked += 1
        }
        #expect(checked > 60)
        // The orders the read always gave: apps and leftovers by size, each leftover's parts by size.
        #expect(rep.apps.map(\.trueSize) == rep.apps.map(\.trueSize).sorted(by: >))
        #expect(rep.leftovers.map(\.allocated) == rep.leftovers.map(\.allocated).sorted(by: >))
        for l in rep.leftovers { #expect(l.parts.map(\.allocated) == l.parts.map(\.allocated).sorted(by: >)) }
        // Nested helpers and their identifiers are still found.
        #expect(rep.apps.first { $0.bundle.bundleId == "org.example.app0" }?.bundle.nestedIds == ["org.example.app0.helper"])
    }

    @Test func aReadSideBySideGivesTheSameReportAsOneAtATime() {
        let s = sandbox()
        let r = s.reader()
        let a = canonical(r.read())
        let b = canonical(r.read())
        #expect(a == b)
        // Bundles read side by side keep the folders' order and drop the same unreadable ones.
        let listed = AppBundleReader.list(folders: [s.home + "/Applications"])
        FileManager.default.createFile(atPath: s.home + "/Applications/Broken.app", contents: nil)
        try? FileManager.default.createDirectory(atPath: s.home + "/Applications/NoPlist.app", withIntermediateDirectories: true)
        let more = AppBundleReader.list(folders: [s.home + "/Applications"])
        #expect(more.count == listed.count + 1)
        let one = more.compactMap { AppBundleReader.read($0, signer: { _ in (nil, []) }) }
        let all = AppBundleReader.readAll(more, signer: { _ in (nil, []) })
        #expect(one == all)
    }

    /// A read that tells its progress (the Apps page fills from it) gives the same report, lists every app before any
    /// size, and tells each app's true size once, the very figure the report gives it: with every folder walked, and
    /// with folder sizes kept from the last read.
    @Test func progressTellsEachAppsFinalSizeOnce() {
        final class Heard: @unchecked Sendable {
            let lock = NSLock()
            var listed: [AppBundle]?
            var sized: [(String, Int64)] = []
            var sizedBeforeListed = false
        }
        let s = sandbox()
        var r = s.reader()
        let plain = canonical(r.read())
        r.sizeCache = AppSizeCache()
        for round in 0..<3 {
            let h = Heard()
            let rep = r.read { p in
                h.lock.lock(); defer { h.lock.unlock() }
                switch p {
                case .listed(let b): h.listed = b
                case .sized(let path, let bytes): if h.listed == nil { h.sizedBeforeListed = true }; h.sized.append((path, bytes))
                }
            }
            #expect(canonical(rep) == plain, "round \(round)")
            #expect(!h.sizedBeforeListed)
            #expect(Set(h.listed?.map(\.path) ?? []) == Set(rep.apps.map(\.bundle.path)))
            #expect(h.sized.count == rep.apps.count, "round \(round): every app told once")
            let told = Dictionary(h.sized, uniquingKeysWith: { a, _ in a })
            for a in rep.apps { #expect(told[a.bundle.path] == a.trueSize, "\(a.bundle.name), round \(round)") }
        }
    }

    /// A report with its order and timing taken out, so two reads compare by content.
    func canonical(_ r: AppsReport) -> AppsReport {
        var r = r
        r.seconds = 0
        r.apps.sort { $0.bundle.path < $1.bundle.path }
        r.leftovers.sort { $0.bundleId < $1.bundleId }
        for i in r.leftovers.indices { r.leftovers[i].parts.sort { $0.path < $1.path } }
        return r
    }

    @Test func aBundleThatChangesDuringTheReadIsSizedAsItIsWhenSized() {
        let s = sandbox()
        let grows = s.home + "/Applications/App2.app"
        let goes = s.home + "/Applications/App7.app"
        var r = s.reader()
        // The signature is read before any size: a file added then is counted, a bundle removed then counts 0.
        r.signer = { p in
            if p == grows { FileManager.default.createFile(atPath: grows + "/Contents/Resources/late.bin", contents: Data(repeating: 1, count: 400_000)) }
            if p == goes { try? FileManager.default.removeItem(atPath: goes) }
            return (nil, [])
        }
        let rep = r.read()
        let g = rep.apps.first { $0.bundle.path == grows }
        #expect(g?.parts.first?.allocated == alone(grows))
        #expect((g?.parts.first?.allocated ?? 0) >= 400_000)
        // App7 was read (its plist came first) and is gone when sized: 0, as a size of a missing path always was.
        if let gone = rep.apps.first(where: { $0.bundle.path == goes }) { #expect(gone.parts.first?.allocated == 0) }
    }

    @Test func listingNamesGivesWhatFileManagerGives() throws {
        let t = TempDir()
        let d = t.mkdirs("Preferences")
        let names = ["com.a.b.plist", "com.a.b.plist.x1y2", "com.a.b", ".DS_Store", ".localized", ".hidden.plist", "Café.plist",
                     "e\u{301}.plist", "x.PLIST", "plist", ".plist", "a.savedState", "a b.plist", "com.c.d.binarycookies"]
        for n in names { FileManager.default.createFile(atPath: d + "/" + n, contents: Data([1])) }
        mkdir(d + "/folder.plist", 0o755)
        let fm = (try FileManager.default.contentsOfDirectory(atPath: d)).filter { $0 != ".DS_Store" && $0 != ".localized" }
        for suffixes in [[""], [".plist"], ["", ".binarycookies"], [".savedState"], [".binarycookies"], []] {
            let want = fm.filter { n in suffixes.contains { n.hasSuffix($0) } }.sorted()
            #expect(AppsReader.children(d, endingWith: suffixes).sorted() == want, "\(suffixes)")
        }
        #expect(AppsReader.children(d + "/missing", endingWith: [""]).isEmpty)
    }

    @Test func theCompiledIdentifierCheckMatchesTheOldOne() {
        let old: (String) -> Bool = { s in
            s.range(of: Matcher.bundleIdPattern, options: .regularExpression) != nil && s.split(separator: ".").count >= 3
        }
        for s in ["com.a.b", "com.a", "com.a.b\n", "com.a.b.", ".com.a.b", "com..a.b", "com.a-b.c_d", "com.a.b c", "Com.A.B9",
                  "é.a.b", "com.a.b.plist.x", "", "a.b.c\nd", "a.b.c\r\n", "a.b.c\u{2028}", "a.b.c\r", "\na.b.c"] {
            #expect(AppsReader.looksLikeId(s) == old(s), "\(s.debugDescription)")
        }
    }

    @Test func parallelMapKeepsOrder() {
        let xs = Array(0..<500)
        #expect(ParallelMap.map(xs, width: 7) { $0 * 2 } == xs.map { $0 * 2 })
        #expect(ParallelMap.map([Int](), width: 4) { $0 }.isEmpty)
        #expect(ParallelMap.map([3], width: 4) { $0 + 1 } == [4])
    }

    // MARK: sizes kept between reads

    /// A cache with a fixed history: `events` is what the next replay reports.
    final class FakeHistory: @unchecked Sendable {
        var id: String? = "history-1"
        var now: UInt64 = 100
        var events = EventReplay()
        var replays = 0
        func cache(file: String? = nil) -> AppSizeCache {
            let c = AppSizeCache(file: file)
            c.historyIdOf = { [unowned self] _ in self.id }
            c.currentEventId = { [unowned self] in self.now += 10; return self.now }
            c.replay = { [unowned self] _, since, _, _ in self.replays += 1; #expect(since > 0); return self.events }
            return c
        }
    }

    /// Every part's size against a size of its path alone.
    func allSizesTrue(_ rep: AppsReport) {
        for p in rep.apps.flatMap(\.parts) + rep.leftovers.flatMap(\.parts) { #expect(p.allocated == alone(p.path), "\(p.path)") }
    }

    @Test func keptSizesAreUsedOnlyForFoldersTheHistoryShowsUnchanged() {
        let s = sandbox()
        let h = FakeHistory()
        var r = s.reader()
        r.sizeCache = h.cache()
        let first = r.read()
        allSizesTrue(first)
        #expect(r.sizeCache!.lastKept == 0)
        let walkedFirst = r.sizeCache!.lastWalked
        // Nothing changed: every folder without hard links or shared large files is kept.
        let second = r.read()
        #expect(canonical(second) == canonical(first))
        #expect(r.sizeCache!.lastKept > 20)
        // App1's executable has a name in the home folder: always walked. App0, App5, ... hold hard links whose
        // names are all inside: kept.
        #expect(r.sizeCache!.lastWalked >= 1)
        #expect(r.sizeCache!.lastWalked < 5)
        #expect(r.sizeCache!.lastKept + r.sizeCache!.lastWalked == walkedFirst)

        // A file added deep in App4: the history names its folder, so App4 is walked again and is right.
        let app4 = s.home + "/Applications/App4.app"
        FileManager.default.createFile(atPath: app4 + "/Contents/Resources/r1/new.bin", contents: Data(repeating: 2, count: 500_000))
        h.events = EventReplay(changed: [app4 + "/Contents/Resources/r1"])
        let third = r.read()
        allSizesTrue(third)
        #expect(third.apps.first { $0.bundle.path == app4 }!.parts[0].allocated > first.apps.first { $0.bundle.path == app4 }!.parts[0].allocated)

        // A change the history does not name is not seen: that is what the history is trusted for. A folder that
        // changed is walked again on the read after, as nothing kept it from that read's moment.
        h.events = EventReplay()
        #expect(r.read().apps.first { $0.bundle.path == app4 }!.parts[0].allocated == alone(app4))
    }

    @Test func aReplacedBundleOrALostHistoryIsWalkedAgain() throws {
        let s = sandbox()
        let h = FakeHistory()
        var r = s.reader()
        r.sizeCache = h.cache()
        _ = r.read()
        // App8 replaced by a bigger bundle at the same path: only its parent folder changed, its inode is new.
        let app8 = s.home + "/Applications/App8.app"
        try FileManager.default.removeItem(atPath: app8)
        s.app("App8", id: "org.example.app8", bytes: 900_000)
        h.events = EventReplay(changed: [s.home + "/Applications"])
        let a = r.read()
        allSizesTrue(a)
        #expect(a.apps.first { $0.bundle.path == app8 }!.parts[0].allocated >= 900_000)

        // A folder above lost track of: every app under it is walked, the home folder's parts are still kept.
        h.events = EventReplay()
        _ = r.read()
        let keptAll = r.sizeCache!.lastKept
        h.events = EventReplay(recursive: [s.home + "/Applications"])
        allSizesTrue(r.read())
        #expect(r.sizeCache!.lastKept <= keptAll - 15)
        #expect(r.sizeCache!.lastKept > 0)
        // The history says it cannot be trusted: nothing is kept.
        h.events = EventReplay(mustRescan: true, reason: "lost events")
        _ = r.read()
        #expect(r.sizeCache!.lastKept == 0)
        // Another history (the volume's was reset): nothing is kept.
        h.events = EventReplay()
        _ = r.read()
        #expect(r.sizeCache!.lastKept > 0)
        h.id = "history-2"
        _ = r.read()
        #expect(r.sizeCache!.lastKept == 0)
        // No history at all: nothing is kept, everything is walked.
        h.id = nil
        allSizesTrue(r.read())
        #expect(r.sizeCache!.lastKept == 0)
    }

    @Test func otherPlacesNotEnteredMeanNothingIsKept() throws {
        let s = sandbox()
        let h = FakeHistory()
        var r = s.reader()
        r.sizeCache = h.cache()
        _ = r.read()
        _ = r.read()
        #expect(r.sizeCache!.lastKept > 0)
        try r.personal.addSkip(s.home + "/Library/Caches")
        allSizesTrue(r.read())
        #expect(r.sizeCache!.lastKept == 0)
    }

    @Test func aFolderWithAHardLinkNamedOutsideIsNeverKept() {
        let s = sandbox()
        let h = FakeHistory()
        var r = s.reader()
        r.sizeCache = h.cache()
        _ = r.read()
        // App1's executable has a second name in the home folder. A write through that name changes App1's figure
        // and the history names only the home folder's folder, never App1: so App1 is walked every time.
        let outside = s.home + "/Library/Application Support/org.example.app1-link"
        let fh = FileHandle(forWritingAtPath: outside)!
        fh.seekToEndOfFile(); fh.write(Data(repeating: 3, count: 800_000)); try? fh.close()
        h.events = EventReplay(changed: [s.home + "/Library/Application Support"])
        let rep = r.read()
        allSizesTrue(rep)
        let app1 = s.home + "/Applications/App1.app"
        #expect(rep.apps.first { $0.bundle.path == app1 }!.parts[0].allocated >= 800_000)
        // A hard link with both names inside App5: a write through either is a change inside App5.
        let app5 = s.home + "/Applications/App5.app"
        let before = rep.apps.first { $0.bundle.path == app5 }!.parts[0].allocated
        let g = FileHandle(forWritingAtPath: app5 + "/Contents/Resources/shared-link.bin")!
        g.seekToEndOfFile(); g.write(Data(repeating: 4, count: 600_000)); try? g.close()
        h.events = EventReplay(changed: [app5 + "/Contents/Resources"])
        let after = r.read()
        allSizesTrue(after)
        // 600,000 bytes more, in whole blocks.
        #expect(after.apps.first { $0.bundle.path == app5 }!.parts[0].allocated >= before + 590_000)
    }

    @Test func theScannerCountsHardLinksNamedOutside() {
        let t = TempDir()
        t.write("in/a", bytes: 5_000)
        link(t.path + "/in/a", t.path + "/in/b")
        t.write("in/c", bytes: 5_000)
        link(t.path + "/in/c", t.path + "/out-c")
        var o = ScanOptions(); o.keepIndex = false
        let r = Scanner(options: o).scan(t.path + "/in").totals
        #expect(r.hardLinkInodes == 2)
        #expect(r.hardLinkInodesNamedOutside == 1)
        #expect(Scanner(options: o).scan(t.path).totals.hardLinkInodesNamedOutside == 0)
    }

    @Test func keptSizesSurviveInTheirFileAndOnlyThere() {
        let s = sandbox()
        let h = FakeHistory()
        let file = s.tmp.path + "/support/" + AppSizeCache.fileName
        var r = s.reader()
        r.sizeCache = h.cache(file: file)
        let first = r.read()
        #expect(FileManager.default.fileExists(atPath: file))
        // A new launch: a new cache reads the file.
        r.sizeCache = h.cache(file: file)
        let again = r.read()
        #expect(canonical(again) == canonical(first))
        #expect(r.sizeCache!.lastKept > 20)
        r.sizeCache!.clear()
        #expect(!FileManager.default.fileExists(atPath: file))
        r.sizeCache = h.cache(file: file)
        _ = r.read()
        #expect(r.sizeCache!.lastKept == 0)
    }

    /// The real history, on a temporary folder: a change made just before a read is in the replay.
    @Test func theRealHistoryNamesAChangeMadeJustBefore() throws {
        let t = TempDir()
        let d = t.mkdirs("A.app/Contents/Resources")
        let st = try #require(lstatItem(t.path))
        guard let hid = FileEvents.historyId(device: st.st_dev) else { return }  // a volume without a history
        let since = UInt64(FSEventsGetCurrentEventId())
        for i in 0..<20 {
            FileManager.default.createFile(atPath: d + "/f\(i)", contents: Data([1]))
            let r = FileEvents.replay(roots: [t.path], since: since, historyId: hid, device: st.st_dev, timeout: 3)
            #expect(!r.mustRescan, "\(r.reason)")
            #expect(r.changed.contains { isSameOrUnder($0, t.path + "/A.app") }, "try \(i)")
        }
    }
}
