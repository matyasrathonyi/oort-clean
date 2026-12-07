// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The menu bar part (docs/MENU-BAR.md): its readers give sane values on this Mac, its schedule reads only what the
// state of the menu needs, the bar is redrawn only when its text changes, and its sources stay small: AppKit,
// Foundation and its own module, nothing that cleans, nothing private.

import Darwin
import Foundation
import OortCleanCore
import OortCleanMenu
import Testing

@Suite struct MenuReadersTests {
    @Test func freeSpaceIsOneStatfsAndMatchesWhatTheAppShows() throws {
        let home = NSHomeDirectory()
        let d = try #require(DiskReader.read(home))
        #expect(d.total > 0 && d.free > 0 && d.free <= d.total)
        // The app's Overview shows `volumeAvailableCapacity`: the same figure, give or take what changed meanwhile.
        let v = try URL(fileURLWithPath: home).resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeTotalCapacityKey])
        let avail = Int64(try #require(v.volumeAvailableCapacity))
        #expect(abs(avail - d.free) < 512_000_000, "statfs \(d.free), Foundation \(avail)")
        #expect(Int64(try #require(v.volumeTotalCapacity)) == d.total)
        #expect(DiskReader.read("/no/such/folder") == nil)
    }

    @Test func memoryAndPressureRead() throws {
        let m = try #require(MemoryReader.read())
        #expect(m.total == Int64(ProcessInfo.processInfo.physicalMemory))
        #expect(m.used > 0 && m.used <= m.total)
        #expect(MemoryPressure.read() != nil)
    }

    @Test func cpuShareIsTheBusyTicksBetweenTwoReadings() {
        #expect(CPUReader.share(from: nil, to: .init(busy: 10, all: 100)) == nil)
        #expect(CPUReader.share(from: .init(busy: 10, all: 100), to: .init(busy: 35, all: 200)) == 0.25)
        // No time passed: no figure rather than a division by zero.
        #expect(CPUReader.share(from: .init(busy: 10, all: 100), to: .init(busy: 10, all: 100)) == nil)
        var r = CPUReader()
        let first = r.sample()
        #expect(first == nil, "the first reading has nothing to compare with")
        var spin = 0.0
        let until = MenuClock.seconds() + 0.05
        while MenuClock.seconds() < until { spin += 1 }
        if let s = r.sample() { #expect(s >= 0 && s <= 1) }
        r.reset()
        let afterReset = r.sample()
        #expect(afterReset == nil)
    }

    @Test func networkRateCountsAcrossACounterWrapAndSkipsNewInterfaces() {
        let a = NetworkReader.Counts(byInterface: ["en0": (UInt32.max - 99, 1000)], at: 10)
        let b = NetworkReader.Counts(byInterface: ["en0": (900, 3000), "utun9": (5_000_000, 5_000_000)], at: 12)
        let r = NetworkReader.rate(from: a, to: b)
        #expect(r == .init(inPerSecond: 500, outPerSecond: 1000))
        #expect(NetworkReader.rate(from: nil, to: b) == nil)
        #expect(NetworkReader.counts() != nil)
    }

    @Test func batteryFromAPowerSourceDescription() {
        let d: [String: Any] = ["Current Capacity": 42, "Max Capacity": 100, "Is Charging": true, "Power Source State": "AC Power"]
        #expect(Battery.from(d) == Battery(percent: 42, charging: true, onPower: true, charged: false))
        #expect(Battery.from(["Current Capacity": 1]) == nil)
        // A Mac with no battery (this server, a guest) reads nil, and the line is hidden.
        _ = Battery.read()
    }
}

@Suite struct MenuScheduleTests {
    @Test func theMenuOpenReadsEverythingOnceASecond() {
        let p = Poll.plan(menuOpen: true, figureInBar: false)
        #expect(p.interval == 1 && p.readsAll)
        #expect(Poll.plan(menuOpen: true, figureInBar: true) == p)
    }

    @Test func theMenuClosedReadsOnlyTheFreeSpaceOnceAMinuteOrNothing() {
        let figure = Poll.plan(menuOpen: false, figureInBar: true)
        #expect(figure.interval == 60 && !figure.readsAll && figure.tolerance > 0)
        let icon = Poll.plan(menuOpen: false, figureInBar: false)
        #expect(icon.interval == nil, "an icon alone needs no timer")
        let reminder = Poll.plan(menuOpen: false, figureInBar: false, reminder: true)
        #expect(reminder.interval == 3600 && !reminder.readsAll, "the reminder alone: once an hour")
        #expect(Poll.plan(menuOpen: false, figureInBar: true, reminder: true).interval == 60)
    }

    @Test func theBarIsRedrawnOnlyWhenItsTextChanges() {
        var bar = BarText()
        func set(_ t: String?) -> Bool { bar.change(to: t) }
        #expect(set("118 GB"))
        #expect(!set("118 GB"))
        #expect(!set(MenuFormat.barFigure(118_900_000_000)), "118.9 GB still reads 118 GB")
        #expect(set("117 GB"))
        #expect(set(nil))
        #expect(!set(nil))
    }

    @Test func theBarFigureChangesRarely() {
        #expect(MenuFormat.barFigure(118_400_000_000) == "118 GB")
        #expect(MenuFormat.barFigure(9_870_000_000) == "9.8 GB")
        #expect(MenuFormat.barFigure(1_234_000_000_000) == "1.2 TB")
        #expect(MenuFormat.barFigure(512_000_000) == "512 MB")
        #expect(MenuFormat.barFigure(-1) == "0 MB")
    }

    @Test func theMenuLinesReadPlainly() {
        let l = MenuLines.make(disk: DiskSpace(free: 118_000_000_000, total: 994_000_000_000),
                               memory: MemoryUse(used: 21_000_000_000, total: 32_000_000_000), pressure: .warning, cpu: 0.084,
                               heat: .serious, battery: Battery(percent: 84, charging: false, onPower: false, charged: false),
                               network: .init(inPerSecond: 1_200_000, outPerSecond: 40_000))
        #expect(l.disk == "\(MenuFormat.bytes(118_000_000_000)) free of \(MenuFormat.bytes(994_000_000_000))")
        #expect(l.memory.hasSuffix(", pressure high"))
        #expect(l.cpu == "8%, running hot")
        #expect(l.battery == "84%, on battery")
        #expect(l.network == "In \(MenuFormat.bytes(1_200_000))/s, out \(MenuFormat.bytes(40_000))/s")
        let first = MenuLines.make(disk: nil, memory: nil, pressure: nil, cpu: nil, heat: .nominal, battery: nil, network: nil)
        #expect(first.cpu == MenuLines.reading && first.network == MenuLines.reading && first.battery == nil)
    }

    @Test func aQuietNetworkReadsZeroNotAWord() {
        #expect(MenuFormat.rate(0) == "0 KB/s")
        #expect(MenuFormat.rate(300) == "1 KB/s")
        #expect(MenuFormat.rate(40_000) == "\(MenuFormat.bytes(40_000))/s")
    }

    @Test func theSameBytesAsTheApp() {
        for b: Int64 in [0, 999, 1_500_000, 118_400_000_000] {
            #expect(MenuFormat.bytes(b) == ByteCountFormatter.string(fromByteCount: b, countStyle: .file))
        }
    }
}

@Suite struct LowDiskWatchTests {
    let gb: Int64 = 1_000_000_000

    @Test func oneNotificationPerFallAndNoneUntilItRecovers() {
        var w = LowDiskWatch(told: false)
        #expect(w.check(free: 30 * gb, threshold: 10 * gb) == .nothing)
        #expect(w.check(free: 9 * gb, threshold: 10 * gb) == .notify)
        #expect(w.check(free: 8 * gb, threshold: 10 * gb) == .nothing)
        #expect(w.check(free: 5 * gb, threshold: 10 * gb) == .nothing)
        // Back above the threshold but within the margin: not yet recovered, so hovering does not notify again.
        #expect(w.check(free: 11 * gb, threshold: 10 * gb) == .nothing)
        #expect(w.check(free: 9 * gb, threshold: 10 * gb) == .nothing)
        #expect(w.check(free: 12 * gb, threshold: 10 * gb) == .recovered)
        #expect(w.check(free: 9 * gb, threshold: 10 * gb) == .notify, "a new fall notifies again")
    }

    @Test func aRestartRemembersTheFall() {
        var w = LowDiskWatch(told: true)
        #expect(w.check(free: 9 * gb, threshold: 10 * gb) == .nothing)
    }

    @Test func theNotificationAsksAndOffersNothing() {
        let body = ReminderText.body(free: 8 * gb)
        #expect(body.contains(MenuFormat.bytes(8 * gb)) && body.contains("Junk"))
        for w in ["oort instead", "oortdrive", "Keep these", "backup", "storage", "upgrade", "buy"] {
            #expect(!(ReminderText.title + body).localizedCaseInsensitiveContains(w), "the notification names \(w)")
        }
        #expect(ReminderText.button == "Open Junk")
        #expect(ReminderText.cleanButton == "Clean junk")
    }

    /// The notification's buttons only choose where the app opens. "Clean junk" opens Junk ready;
    /// it never cleans (the person presses Clean in the window). Dismissing does nothing.
    @Test func eachPressOnlyChoosesAPlace() {
        #expect(ReminderAction.place(for: ReminderAction.openJunk) == "junk")
        #expect(ReminderAction.place(for: ReminderAction.cleanJunk) == "junk-ready")
        #expect(ReminderAction.place(for: "com.apple.UNNotificationDefaultActionIdentifier") == "junk")
        #expect(ReminderAction.place(for: "com.apple.UNNotificationDismissActionIdentifier") == nil)
        #expect(ReminderAction.place(for: "clean") == nil)
        #expect(MenuOwner.released.link("junk-ready").absoluteString == "oortclean://junk-ready")
    }

    /// A press on the notification never posts another and never touches the fall it told: one notification per
    /// fall stays true. The response handler only opens a place.
    @Test func aPressDoesNotRepeatTheNotification() throws {
        let code = try String(contentsOf: MenuAgentSourceTests.repo.appendingPathComponent("Sources/OortCleanMenuApp/Reminder.swift"), encoding: .utf8)
        let start = try #require(code.range(of: "didReceive response: UNNotificationResponse"))
        let rest = String(code[start.upperBound...])
        let body = rest.range(of: "\n    }\n").map { String(rest[..<$0.lowerBound]) } ?? rest
        for w in ["post(", "check(", "watch", "told", "UserDefaults", "add("] { #expect(!body.contains(w), "the press names \(w)") }
        #expect(body.contains("ReminderAction.place"))
    }
}

@Suite struct MenuSharedTests {
    @Test func theKeysAreTheAppsOwn() {
        #expect(MenuKeys.menuBar == Prefs.menuBar.key)
        #expect(MenuKeys.freeSpaceInBar == Prefs.menuBarFreeSpace.key)
        #expect(MenuKeys.showOortOffer == Prefs.showOortOffer.key)
        #expect(MenuKeys.lowDiskReminder == Prefs.lowDiskReminder.key && MenuKeys.lowDiskGB == Prefs.lowDiskGB.key)
        #expect(MenuKeys.lowDiskChoices == Prefs.lowDiskChoices && MenuKeys.lowDiskDefaultGB == Prefs.lowDiskGB.defaultValue)
        #expect(MenuOwner.released.bundleId == Prefs.appDomain)
        #expect(MenuOwner.released.supportFolder == "oort clean")
    }

    @Test func theSummaryRoundTripsAndAnOversizedOneIsNotRead() throws {
        let dir = NSTemporaryDirectory() + "oortclean-menu-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let path = dir + "/sub/" + MenuSummary.fileName
        let s = MenuSummary(savedAt: 1, canGo: 3_200_000_000, ownFilesOffer: nil)
        try s.write(path)
        #expect(MenuSummary.read(path) == s)
        #expect(s.sameFigures(MenuSummary(savedAt: 99, canGo: 3_200_000_000, ownFilesOffer: nil)))
        #expect(!s.sameFigures(nil))
        try Data(repeating: 0x20, count: MenuSummary.maxBytes + 1).write(to: URL(fileURLWithPath: path))
        #expect(MenuSummary.read(path) == nil)
        #expect(MenuSummary.read(dir + "/none.json") == nil)
    }

    @Test func theMenuLinesFromTheAppsLastLook() {
        #expect(MenuText.junk(nil) == "Look for junk…")
        #expect(MenuText.junk(0) == "Junk: nothing to clean")
        #expect(MenuText.junk(3_200_000_000) == "Junk: \(MenuFormat.bytes(3_200_000_000)) can go…")
        // The offer: only when the app shows it, and never with its switch off.
        let full = DiskSpace(free: 5_000_000_000, total: 1_000_000_000_000)
        let s = MenuSummary(savedAt: 0, canGo: 1_000_000_000, ownFilesOffer: 400_000_000_000)
        #expect(MenuText.offer(nil, disk: full, nearlyFullGB: 10, offerSwitch: true) == nil)
        #expect(MenuText.offer(s, disk: full, nearlyFullGB: 10, offerSwitch: false) == nil)
        #expect(MenuText.offer(s, disk: full, nearlyFullGB: 10, offerSwitch: true)?.contains(MenuFormat.bytes(400_000_000_000)) == true)
    }

    /// Any process of this user can write the summary. The menu bar part's own reading of the disk bounds what it
    /// shows: a figure above the space in use, a time in the future or long past, and an offer on a disk that is not
    /// nearly full or with much to clean are not shown.
    @Test func aForgedSummaryIsNotShown() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let disk = DiskSpace(free: 5_000_000_000, total: 1_000_000_000_000)
        let ok = MenuSummary(savedAt: now.timeIntervalSince1970 - 60, canGo: 1_000_000_000, ownFilesOffer: 400_000_000_000)
        #expect(ok.checked(now: now, disk: disk) == ok)
        let forged = MenuSummary(savedAt: 0, canGo: 999_000_000_000_000, ownFilesOffer: 1)
        #expect(forged.checked(now: now, disk: disk) == nil)
        var s = ok; s.canGo = 999_000_000_000_000
        #expect(s.checked(now: now, disk: disk) == nil)
        s = ok; s.ownFilesOffer = 2_000_000_000_000
        #expect(s.checked(now: now, disk: disk) == nil)
        s = ok; s.canGo = -1
        #expect(s.checked(now: now, disk: disk) == nil)
        s = ok; s.savedAt = now.timeIntervalSince1970 + 3600
        #expect(s.checked(now: now, disk: disk) == nil)
        s = ok; s.savedAt = now.timeIntervalSince1970 - MenuSummary.maxAge - 1
        #expect(s.checked(now: now, disk: disk) == nil)
        #expect(ok.checked(now: now, disk: nil) == nil)
        // The offer needs the agent's own reading: nearly full, and little to clean of the space in use.
        #expect(MenuText.offer(ok, disk: disk, nearlyFullGB: 10, offerSwitch: true) != nil)
        #expect(MenuText.offer(ok, disk: DiskSpace(free: 200_000_000_000, total: 1_000_000_000_000), nearlyFullGB: 10, offerSwitch: true) == nil)
        s = ok; s.canGo = 60_000_000_000
        #expect(MenuText.offer(s, disk: disk, nearlyFullGB: 10, offerSwitch: true) == nil)
        s = ok; s.canGo = nil
        #expect(MenuText.offer(s, disk: disk, nearlyFullGB: 10, offerSwitch: true) == nil)
        #expect(MenuText.offer(MenuSummary(savedAt: 0, canGo: 0, ownFilesOffer: 1), disk: nil, nearlyFullGB: 10, offerSwitch: true) == nil)
    }

    /// The summary is read from the opened file itself: a link, a FIFO or a big file are not read, and nothing waits.
    @Test func aLinkedFifoOrBigSummaryIsNotRead() throws {
        let dir = NSTemporaryDirectory() + "oortclean-menu-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let summary = dir + "/" + MenuSummary.fileName
        let good = dir + "/good.json"
        try MenuSummary(savedAt: 1, canGo: 1, ownFilesOffer: nil).write(good)
        #expect(MenuSummary.read(good) != nil)
        var st = stat(); stat(good, &st)
        #expect(st.st_mode & 0o777 == 0o600)
        symlink(good, summary)
        #expect(MenuSummary.read(summary) == nil, "a link is not followed")
        try FileManager.default.removeItem(atPath: summary)
        let big = dir + "/big"
        let fd = open(big, O_CREAT | O_WRONLY, 0o600); ftruncate(fd, 256 * 1024 * 1024); close(fd)
        symlink(big, summary)
        var before = rusage(); getrusage(RUSAGE_SELF, &before)
        #expect(MenuSummary.read(summary) == nil)
        var after = rusage(); getrusage(RUSAGE_SELF, &after)
        #expect(after.ru_maxrss - before.ru_maxrss < 32 << 20)
        try FileManager.default.removeItem(atPath: summary)
        #expect(mkfifo(summary, 0o600) == 0)
        let t0 = Date()
        #expect(MenuSummary.read(summary) == nil)
        #expect(Date().timeIntervalSince(t0) < 1)
        #expect(MenuFile.read(big, max: 10) == nil)
    }

    @Test func theOwnerIsTheAppAroundTheAgent() throws {
        let dir = NSTemporaryDirectory() + "oortclean-menu-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let app = URL(fileURLWithPath: dir + "/oort clean Dev.app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/Library/LoginItems"), withIntermediateDirectories: true)
        let info: NSDictionary = ["CFBundleIdentifier": "com.oortdrive.clean.dev", "OortCleanSupportFolder": "oort clean Dev",
                                  "CFBundleURLTypes": [["CFBundleURLSchemes": ["oortclean-dev"]]]]
        try info.write(to: app.appendingPathComponent("Contents/Info.plist"))
        let agent = app.appendingPathComponent("Contents/Library/LoginItems/oort clean Dev Menu.app")
        let o = MenuOwner.from(agentBundle: agent)
        #expect(o.bundleId == "com.oortdrive.clean.dev" && o.scheme == "oortclean-dev" && o.supportFolder == "oort clean Dev")
        #expect(o.appURL?.path == app.path)
        #expect(o.link("junk").absoluteString == "oortclean-dev://junk")
        #expect(o.summaryPath(home: "/h") == "/h/Library/Application Support/oort clean Dev/menu-summary.json")
        #expect(o.notice.rawValue == "com.oortdrive.clean.dev.menu-changed")
        // Run on its own, from a build folder: the released app's names.
        #expect(MenuOwner.from(agentBundle: URL(fileURLWithPath: dir + "/oort clean Menu.app")) == .released)
    }
}

/// The menu bar part's sources: small, public API only, and nothing that removes or registers anything.
@Suite struct MenuAgentSourceTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    static func sources(_ folder: String) throws -> [(String, String)] {
        let dir = repo.appendingPathComponent("Sources/" + folder)
        return try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".swift") }.sorted().map {
            ($0, try String(contentsOf: dir.appendingPathComponent($0), encoding: .utf8))
        }
    }

    @Test func itLinksOnlyAppKitFoundationAndItsOwnModule() throws {
        // CoreGraphics: the icon reader and the menu bar glyph (IconPath.swift, MenuGlyph.swift) build a CGPath. AppKit
        // loads it anyway; it is no view framework. The panel (OortCleanMenuPanel) is AppKit and Core Graphics drawing.
        let allowed: Set<String> = ["AppKit", "Foundation", "Darwin", "IOKit.ps", "OortCleanMenu", "OortCleanMenuPanel", "CoreGraphics"]
        let files = try Self.sources("OortCleanMenuApp") + Self.sources("OortCleanMenu") + Self.sources("OortCleanMenuPanel")
        #expect(files.count >= 5)
        for (name, code) in files {
            for line in code.split(separator: "\n") where line.hasPrefix("import ") {
                let module = String(line.dropFirst(7)).trimmingCharacters(in: .whitespaces)
                // The notification framework, only in the reminder's one file.
                #expect(allowed.contains(module) || (module == "UserNotifications" && name == "Reminder.swift"),
                        "\(name) imports \(module)")
            }
        }
    }

    @Test func itNeverRemovesRegistersOrReadsPrivately() throws {
        let words = ["removeItem", "trashItem", "unlink(", "rmdir(", "RemovalEngine", "Matcher", "SMAppService", "SwiftUI",
                     "IOReport", "AppleSMC", "IOHIDEventSystem", "dlopen", "Process(", "posix_spawn", "CFPreferencesSetAppValue"]
        for (name, code) in try Self.sources("OortCleanMenuApp") + Self.sources("OortCleanMenu") + Self.sources("OortCleanMenuPanel") {
            for w in words { #expect(!code.contains(w), "\(name) names \(w)") }
            // It writes only its own preferences (whether this fall of the free space was told), in one file.
            if name != "Reminder.swift" { #expect(!code.contains("UserDefaults.standard.set"), "\(name) writes preferences") }
            // Notifications: asked for only in Reminder.swift, which exists only while the reminder switch is on.
            if name != "Reminder.swift" { #expect(!code.contains("requestAuthorization"), "\(name) asks for notifications") }
        }
    }
}

/// The menu bar part's own build (OwnBuild.swift): replaced when the file at its executable's path is another file or
/// the same file rewritten, never on a start it could not read. Only in a temporary folder.
@Suite struct OwnBuildTests {
    func folder() throws -> String {
        let d = NSTemporaryDirectory() + "ownbuild-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        return d
    }

    @Test func aReplacedExecutableIsSeenAndAnUnchangedOneIsNot() throws {
        let d = try folder()
        defer { try? FileManager.default.removeItem(atPath: d) }
        let exe = d + "/part"
        try Data("one".utf8).write(to: URL(fileURLWithPath: exe))
        let b = OwnBuild(executable: exe)
        #expect(b.identity != nil && !b.replaced)
        // A new copy put in its place, as an update or a rebuild does: another file at the same path.
        try Data("two".utf8).write(to: URL(fileURLWithPath: exe), options: .atomic)
        #expect(b.replaced)
        // Gone.
        try FileManager.default.removeItem(atPath: exe)
        #expect(b.replaced)
    }

    @Test func theSameFileRewrittenInPlaceIsSeen() throws {
        let d = try folder()
        defer { try? FileManager.default.removeItem(atPath: d) }
        let exe = d + "/part"
        try Data("one".utf8).write(to: URL(fileURLWithPath: exe))
        let b = OwnBuild(executable: exe)
        let h = try #require(FileHandle(forWritingAtPath: exe))
        h.seekToEndOfFile(); h.write(Data("more".utf8)); try h.close()
        #expect(b.replaced)
    }

    @Test func aStartThatCouldNotBeReadNeverQuits() throws {
        let d = try folder()
        defer { try? FileManager.default.removeItem(atPath: d) }
        let b = OwnBuild(executable: d + "/none")
        #expect(b.identity == nil && !b.replaced)
    }

    /// This test process's own executable is not replaced while it runs.
    @Test func theRunningProcessIsItsOwnBuild() {
        #expect(!OwnBuild.current().replaced)
    }
}

/// The app's side of the check (OwnBuild.swift): a process that started before its executable file was created or
/// changed is another build.
@Suite struct ProcessStartTests {
    @Test func thisProcessStartedInThePastAndAFileMadeNowIsNewer() throws {
        let started = try #require(processStart(pid: getpid()))
        #expect(started <= Date() && started > Date(timeIntervalSinceNow: -24 * 3600))
        let d = NSTemporaryDirectory() + "ownbuild-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: d) }
        let exe = d + "/part"
        try Data("one".utf8).write(to: URL(fileURLWithPath: exe))
        #expect(fileChanged(exe, after: started), "a new copy after the start")
        #expect(!fileChanged(exe, after: Date(timeIntervalSinceNow: 60)), "unchanged since a later start")
        // A copy that keeps the old modification time still has a new status change time.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: exe)
        #expect(fileChanged(exe, after: started))
        #expect(fileChanged(d + "/none", after: started), "gone")
        #expect(processStart(pid: -1) == nil)
    }
}
