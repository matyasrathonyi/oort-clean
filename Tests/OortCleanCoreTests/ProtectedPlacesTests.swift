// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation
import Testing
@testable import OortCleanCore

/// Records the folders opened inside one test's temporary folder.
final class OpenLog: @unchecked Sendable {
    private let lock = NSLock()
    private var paths: [String] = []
    private let prefix: String
    private var token = 0
    init(prefix: String) {
        self.prefix = prefix
        token = FolderOpens.listen { [weak self] p in self?.add(p) }
    }
    deinit { FolderOpens.stopListening(token) }
    private func add(_ p: String) {
        guard p == prefix || p.hasPrefix(prefix + "/") else { return }
        lock.lock(); paths.append(p); lock.unlock()
    }
    var opened: [String] { lock.lock(); defer { lock.unlock() }; return paths }
}

/// A home folder with something inside every place macOS guards, inside a library package elsewhere, and in the
/// places the rules look in, including the caches of Music and TV that once made Junk wait for a prompt.
func protectedHome(_ t: TempDir) -> String {
    for rel in ProtectedPlaces.underHome { t.write("home/\(rel)/inside.bin", bytes: 5000) }
    t.write("home/Pictures/Elsewhere.photoslibrary/database/Photos.sqlite", bytes: 5000)
    t.write("home/Music/Old.musiclibrary/Library.musicdb", bytes: 5000)
    t.write("home/Library/Caches/com.example.app/cache.db", bytes: 5000)
    t.write("home/Developer/site/package.json", bytes: 10)
    t.write("home/Developer/site/node_modules/x/index.js", bytes: 5000)
    t.write("home/Pictures/holiday.jpg", bytes: 5000)
    return t.path + "/home"
}

@Suite struct ProtectedPlacesTests {
    /// SPEC section 8: no scan and no rule opens a protected place without Full Disk Access.
    @Test func noScanOrRuleOpensAProtectedPlace() throws {
        let t = TempDir()
        let home = protectedHome(t)
        let log = OpenLog(prefix: t.path)

        var m = Matcher(rules: try RuleLoader.loadBundled(), denyList: try DenyList.loadBundled(), home: home,
                        liveState: FakeLiveState(), runner: FakeRunner())
        m.avoid = ProtectedPlaces.toAvoid(home: home, fullDiskAccess: false)
        let report = m.report()

        // The Overview's scan, set up the way the app sets it up without Full Disk Access.
        let v = VolumeFacts(mountPoint: t.path, fileSystem: "apfs", device: 1, totalCapacity: 1 << 30, available: 1 << 29,
                            availableForImportantUsage: nil, availableForOpportunisticUsage: nil, volumeUsed: 1 << 20)
        let (root, opts) = OverviewReader.scanSetup(home: home, volume: v, fullDiskAccess: false)
        let scan = Scanner(options: opts).scan(root)

        let opened = log.opened
        let bad = opened.filter { ProtectedPlaces.isProtected($0, home: home) }
        #expect(bad.isEmpty, "opened protected places: \(bad)")
        // The audit saw the reads it should see, so an empty list above means something.
        #expect(opened.contains(home + "/Library/Caches"))
        #expect(opened.contains(home + "/Pictures"))
        // The caches of Music and TV are named as needing access, never read.
        let caches = report.groups.first { $0.ruleId == "user-caches" }!
        #expect(caches.items.contains { $0.path.hasSuffix("/com.example.app") })
        for name in ["com.apple.Music", "com.apple.TV"] {
            let item = caches.items.first { $0.path == home + "/Library/Caches/" + name }
            #expect(item?.blockers.contains { $0.code == "protected" } == true)
        }
        #expect(scan.totals.avoidedFolders >= ProtectedPlaces.underHome.count)
    }

    /// The audit catches the old bug: without the avoid list, the user-caches rule reads the caches of Music.
    @Test func auditCatchesARuleThatEntersAProtectedPlace() throws {
        let t = TempDir()
        let home = protectedHome(t)
        let log = OpenLog(prefix: t.path)
        let m = Matcher(rules: try RuleLoader.loadBundled(), denyList: try DenyList.loadBundled(), home: home,
                        liveState: FakeLiveState(), runner: FakeRunner(), only: ["user-caches"])
        _ = m.report()
        #expect(log.opened.contains(home + "/Library/Caches/com.apple.Music"))
    }

    @Test func librariesAreSkippedWithoutFullDiskAccessAndEnteredWithIt() {
        let t = TempDir()
        t.write("p/Moved.photoslibrary/originals/a.heic", bytes: 9000)
        t.write("p/Other.PhotosLibrary/b.heic", bytes: 9000)
        t.write("p/notalibrary.photos/c.bin", bytes: 9000)
        var o = ScanOptions()
        let skipped = Scanner(options: o).scan(t.path + "/p")
        #expect(skipped.totals.avoidedFolders == 2)
        #expect(skipped.totals.files == 1)
        o.enterLibraries = true
        let entered = Scanner(options: o).scan(t.path + "/p")
        #expect(entered.totals.files == 3)
        // A scan rooted inside a library, or inside an avoided place, does not even look it up.
        let inside = Scanner().scan(t.path + "/p/Moved.photoslibrary/originals")
        #expect(inside.totals.avoidedFolders == 1 && inside.totals.files == 0)
        #expect(ProtectedPlaces.isLibrary(name: "Photos Library.photoslibrary"))
        #expect(!ProtectedPlaces.isLibrary(name: ".photoslibrary"))
        #expect(!ProtectedPlaces.isLibrary(name: "photoslibrary"))
    }

    @Test func theMeasuredPromptingFoldersAreProtected() {
        // From the walk in a macOS 27.2 guest on 2026-12-04 (ProtectedPlaces.underHome).
        for rel in ["Desktop", "Documents", "Downloads", "Music/Music", "Movies/TV", "Pictures/Photos Library.photoslibrary",
                    "Library/Photos", "Library/Caches/com.apple.Music", "Library/Caches/com.apple.TV"] {
            #expect(ProtectedPlaces.isProtected("/Users/x/" + rel, home: "/Users/x"), "\(rel)")
        }
        // Another spelling of the same folder is the same folder: case, and the Data volume's own name.
        #expect(ProtectedPlaces.isProtected("/Users/x/desktop/a", home: "/Users/x"))
        #expect(ProtectedPlaces.isProtected("/users/X/DOCUMENTS", home: "/Users/x"))
        #expect(ProtectedPlaces.isProtected("/System/Volumes/Data/Users/x/Desktop/a", home: "/Users/x"))
        #expect(ProtectedPlaces.isProtected("/Users/x/Downloads/a", home: "/System/Volumes/Data/Users/x"))
        #expect(!ProtectedPlaces.isProtected("/System/Volumes/Data/Users/x/Library/Caches/com.example.app", home: "/Users/x"))
        #expect(CloudPlaces.containsCloudComponent("/Users/x/library/mobile documents/a"))
        #expect(CloudPlaces.containsCloudComponent("/Users/x/Library/cloudstorage/a"))
        #expect(!ProtectedPlaces.isProtected("/Users/x/Library/Caches/com.example.app", home: "/Users/x"))
    }

    /// SPEC section 8: a folder macOS allowed one by one is entered; the other guarded places stay out.
    @Test func anAllowedFolderIsEnteredAndTheRestAreNot() {
        let t = TempDir()
        let home = protectedHome(t)
        let log = OpenLog(prefix: t.path)
        let v = VolumeFacts(mountPoint: t.path, fileSystem: "apfs", device: 1, totalCapacity: 1 << 30, available: 1 << 29,
                            availableForImportantUsage: nil, availableForOpportunisticUsage: nil, volumeUsed: 1 << 20)
        let (root, opts) = OverviewReader.scanSetup(home: home, volume: v, fullDiskAccess: false, allowed: ["Documents", "Library/Mail"])
        _ = Scanner(options: opts).scan(root)
        let opened = log.opened
        #expect(opened.contains(home + "/Documents"))
        // Only Desktop, Documents and Downloads can be allowed one by one.
        #expect(!opened.contains { isSameOrUnder($0, home + "/Library/Mail") })
        let bad = opened.filter { ProtectedPlaces.isProtected($0, home: home) && !isSameOrUnder($0, home + "/Documents") }
        #expect(bad.isEmpty, "opened protected places: \(bad)")
        #expect(ProtectedPlaces.toAvoid(home: home, fullDiskAccess: true, allowed: []).isEmpty)
        #expect(ProtectedPlaces.toAvoid(home: home, fullDiskAccess: false, allowed: ["Desktop"]).contains(home + "/Documents"))
    }

    /// SPEC section 8: a rule scan never reads the places of Photos, Music and TV, even with Full Disk Access.
    @Test func ruleScansNeverReadMediaPlacesEvenWithFullDiskAccess() throws {
        let t = TempDir()
        let home = protectedHome(t)
        let log = OpenLog(prefix: t.path)
        var m = Matcher(rules: try RuleLoader.loadBundled(), denyList: try DenyList.loadBundled(), home: home,
                        liveState: FakeLiveState(), runner: FakeRunner())
        m.avoid = ProtectedPlaces.toAvoidForRules(home: home, fullDiskAccess: true)
        m.enterLibraries = false
        let report = m.report()
        let opened = log.opened
        let media = opened.filter { p in
            ProtectedPlaces.media.contains { isSameOrUnder(p, home + "/" + $0) } || p.split(separator: "/").contains { ProtectedPlaces.isLibrary(name: $0) }
        }
        #expect(media.isEmpty, "rules opened: \(media)")
        // With Full Disk Access the rest is read: the Trash's rule sees inside the Trash.
        #expect(opened.contains { isSameOrUnder($0, home + "/.Trash") })
        let caches = report.groups.first { $0.ruleId == "user-caches" }!
        let music = caches.items.first { $0.path == home + "/Library/Caches/com.apple.Music" }
        #expect(music?.blockers.contains { $0.code == "protected" } == true)
        #expect(ProtectedPlaces.askable == ["Desktop", "Documents", "Downloads"])
    }
}
