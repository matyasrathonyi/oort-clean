// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Darwin
import Foundation
import Testing
@testable import OortCleanCore

/// A fake home with a person's own files in Documents, Movies and Music, and the places Files must never read.
final class FilesSandbox {
    let tmp = TempDir()
    let home: String
    let holding: String
    let rules: RuleSet
    let deny: DenyList
    static let mb = 1 << 20

    init() {
        home = tmp.mkdirs("home")
        holding = tmp.mkdirs("home/Library/Application Support/oort clean/Held")
        rules = try! RuleLoader.loadBundled()
        deny = try! DenyList.loadBundled()
        tmp.write("home/Documents/Report.pdf", bytes: 2 * Self.mb)
        tmp.write("home/Documents/Old/Archive 2019.zip", bytes: 3 * Self.mb)
        tmp.write("home/Documents/small.txt", bytes: 1000)
        tmp.write("home/Movies/Holiday.mov", bytes: 5 * Self.mb)
        tmp.write("home/Movies/TV/Media/Show.m4v", bytes: 4 * Self.mb)
        tmp.write("home/Music/Music/Media/Song.m4a", bytes: 2 * Self.mb)
        tmp.write("home/Music/Mix.wav", bytes: 2 * Self.mb)
        tmp.write("home/Pictures/Photos Library.photoslibrary/originals/a.heic", bytes: 2 * Self.mb)
        tmp.write("home/Desktop/Note.pdf", bytes: 2 * Self.mb)
        tmp.write("home/Library/Mobile Documents/com~apple~CloudDocs/Cloud.pdf", bytes: 2 * Self.mb)
        tmp.setOld("home/Documents/Old/Archive 2019.zip", days: 900)
    }

    func scan(_ rels: [String]) -> FilesIndex {
        var o = FilesScanOptions.forChosen(rels.map { home + "/" + $0 }, home: home, fullDiskAccess: false)
        o.threads = 2
        return FilesScanner(options: o).scan(rels.map { home + "/" + $0 })
    }

    func env(chosen: [String], live: LiveStateChecking? = FakeLiveState()) -> RemovalEnvironment {
        var e = RemovalEnvironment(allowedRoots: chosen.map { home + "/" + $0 }, holdingRoot: holding, home: home, rules: rules,
                                   denyList: deny, liveState: live, runner: FakeRunner())
        e.scope = .chosenFolders
        return e
    }

    func item(_ rel: String, rule: String = "own-files") -> PlanItem {
        let p = home + "/" + rel
        let st = lstatItem(p)!
        return PlanItem(ruleId: rule, path: p, identity: ItemIdentity(st), allocated: Int64(st.st_blocks) * 512)
    }

    func plan(_ items: [PlanItem]) -> CleanPlan {
        CleanPlan(rulesVersion: rules.rulesVersion, denyListVersion: deny.listVersion, home: home, items: items, commands: [])
    }
}

@Suite struct FilesScanTests {
    @Test func listsLargeFilesOfTheChosenFoldersOnly() {
        let s = FilesSandbox()
        let idx = s.scan(["Documents", "Movies"])
        let paths = Set(idx.files.indices.map { idx.path(file: $0) })
        #expect(paths == [s.home + "/Documents/Report.pdf", s.home + "/Documents/Old/Archive 2019.zip", s.home + "/Movies/Holiday.mov"])
        // The small file is counted in its folder, not listed.
        #expect(idx.folders[0].looseFiles == 1)
        // The TV library inside Movies is protected and was not chosen: it is marked, not read.
        let tv = idx.folders.firstIndex { $0.name == "TV" }!
        #expect(idx.folders[tv].notEntered == .protected)
        let zip = idx.files.first { $0.name == "Archive 2019.zip" }!
        #expect(zip.kind == .archive && zip.modifiedDate < Date().addingTimeInterval(-800 * 86_400))
        #expect(idx.files.first { $0.name == "Holiday.mov" }?.kind == .movie)
        let totals = idx.folderTotals()
        #expect(totals[0] + totals[1] == idx.totalBytes)
    }

    /// SPEC section 8: a Files read opens only folders inside what the person chose, and no protected place inside
    /// them that they did not choose.
    @Test func opensNothingOutsideTheChosenFolders() {
        let s = FilesSandbox()
        let log = OpenLog(prefix: s.tmp.path)
        _ = s.scan(["Movies", "Music", "Pictures"])
        let opened = log.opened
        let chosen = ["Movies", "Music", "Pictures"].map { s.home + "/" + $0 }
        #expect(!opened.isEmpty)
        #expect(opened.allSatisfy { p in chosen.contains { isSameOrUnder(p, $0) } }, "\(opened)")
        #expect(!opened.contains { ProtectedPlaces.isProtected($0, home: s.home) }, "\(opened)")
    }

    @Test func aChosenProtectedFolderIsReadAndCloudIsNot() {
        let s = FilesSandbox()
        let idx = s.scan(["Documents", "Library/Mobile Documents"])
        #expect(idx.folders[0].notEntered == .entered)
        #expect(idx.folders[1].notEntered == .cloud)
        #expect(!idx.files.contains { $0.name == "Cloud.pdf" })
    }

    @Test func streamsTheLargestFirst() {
        let s = FilesSandbox()
        final class Box: @unchecked Sendable { var last: FilesProgress? }
        let box = Box()
        var o = FilesScanOptions.forChosen([s.home + "/Documents", s.home + "/Movies"], home: s.home, fullDiskAccess: false)
        o.onProgress = { box.last = $0 }
        _ = FilesScanner(options: o).scan([s.home + "/Documents", s.home + "/Movies"])
        let l = box.last!
        #expect(l.finished)
        #expect(l.largest.first?.record.name == "Holiday.mov")
        #expect(l.largest.map(\.record.allocated) == l.largest.map(\.record.allocated).sorted(by: >))
    }

    @Test func savedReadComesBackWhole() {
        let s = FilesSandbox()
        let idx = s.scan(["Documents", "Movies"])
        let back = FilesIndex(decoding: idx.encoded())!
        #expect(back.roots == idx.roots && back.files == idx.files && back.folders == idx.folders)
        var cut = idx.encoded(); cut.removeLast()
        #expect(FilesIndex(decoding: cut) == nil)
    }
}

@Suite struct FilesRemovalTests {
    @Test func movesAChosenFileAndPutsItBack() throws {
        let s = FilesSandbox()
        let e = try RemovalEngine(s.env(chosen: ["Documents"]))
        let r = e.run(s.plan([s.item("Documents/Report.pdf")]), mode: .remove)
        #expect(r.items[0].status == .moved)
        #expect(!exists(s.home + "/Documents/Report.pdf"))
        let back = e.putBack(cleanFolder: r.holdingFolder!, mode: .remove)
        #expect(back.items[0].status == .putBack)
        #expect(exists(s.home + "/Documents/Report.pdf"))
    }

    @Test func allowedRootsAreExactlyTheChosenFolders() throws {
        let s = FilesSandbox()
        let e = try RemovalEngine(s.env(chosen: ["Documents"]))
        // A file in a folder the person did not choose is refused, even in another own-files folder.
        let r = e.run(s.plan([s.item("Movies/Holiday.mov")]))
        #expect(reasons(r).contains("outsideAllowedRoots"))
        // The home folder, a folder that holds it, the Library and a cloud folder are never allowed roots.
        for bad in ["", "Library", "Library/Mobile Documents"] {
            #expect(throws: RemovalSetupError.self) { try RemovalEngine(s.env(chosen: [bad])) }
        }
        #expect(throws: RemovalSetupError.self) { try RemovalEngine(s.env(chosen: ["Pictures/Photos Library.photoslibrary"])) }
    }

    @Test func junkRulesAndOwnFilesNeverMix() throws {
        let s = FilesSandbox()
        let files = try RemovalEngine(s.env(chosen: ["Documents"]))
        #expect(reasons(files.run(s.plan([s.item("Documents/Report.pdf", rule: "user-caches")]))).contains("wrongEngine"))
        // A Junk engine refuses the own-files rule, even inside its own roots.
        s.tmp.write("home/Library/Caches/big.bin", bytes: 2 * FilesSandbox.mb)
        let junk = try RemovalEngine(RemovalEnvironment(allowedRoots: [s.home + "/Library/Caches"], holdingRoot: s.holding, home: s.home,
                                                        rules: s.rules, denyList: s.deny, liveState: FakeLiveState(), runner: FakeRunner()))
        #expect(reasons(junk.run(s.plan([s.item("Library/Caches/big.bin")]))).contains("wrongEngine"))
        // And a Junk engine is still denied inside Documents.
        let junkDocs = try RemovalEngine(RemovalEnvironment(allowedRoots: [s.home + "/Documents"], holdingRoot: s.holding, home: s.home,
                                                            rules: s.rules, denyList: s.deny, liveState: FakeLiveState(), runner: FakeRunner()))
        #expect(reasons(junkDocs.run(s.plan([s.item("Documents/Report.pdf", rule: "user-caches")]))).contains("denied"))
    }

    @Test func onlyFilesAndFoldersAndNeverInsideAProtectedPlaceNotChosen() throws {
        let s = FilesSandbox()
        let e = try RemovalEngine(s.env(chosen: ["Documents", "Music"]))
        // A whole folder is one item since 2026-12-07 (a block of the Map); FolderRemovalTests has its rules.
        #expect(e.run(s.plan([s.item("Documents/Old")])).items[0].status == .wouldMove)
        mkfifo(s.home + "/Documents/pipe", 0o600)
        #expect(reasons(e.run(s.plan([s.item("Documents/pipe")]))).contains("notAFile"))
        #expect(reasons(e.run(s.plan([s.item("Music/Music/Media/Song.m4a")]))).contains("protected"))
        #expect(e.run(s.plan([s.item("Music/Mix.wav")])).items[0].status == .wouldMove)
        symlink(s.home + "/Documents/Report.pdf", s.home + "/Documents/link.pdf")
        #expect(reasons(e.run(s.plan([s.item("Documents/link.pdf")]))).contains("notAFile"))
        link(s.home + "/Documents/Report.pdf", s.home + "/Documents/Report copy.pdf")
        #expect(reasons(e.run(s.plan([s.item("Documents/Report.pdf")]))).contains("hardLinked"))
    }

    @Test func aChangedOrOpenFileIsSkipped() throws {
        let s = FilesSandbox()
        let item = s.item("Documents/Report.pdf")
        s.tmp.write("home/Documents/Report.pdf", bytes: 3 * FilesSandbox.mb)
        let e = try RemovalEngine(s.env(chosen: ["Documents"]))
        #expect(reasons(e.run(s.plan([item]), mode: .remove)).contains("changed"))
        #expect(exists(s.home + "/Documents/Report.pdf"))
        let open = try RemovalEngine(s.env(chosen: ["Documents"], live: FakeLiveState(openPaths: [s.home + "/Documents/Report.pdf"])))
        #expect(reasons(open.run(s.plan([s.item("Documents/Report.pdf")]))).contains("open"))
    }

    @Test func denyListOwnFilesMarksAreOnlyForPlainHomeFolders() {
        let bad = #"{"schemaVersion":1,"listVersion":"t","entries":[{"pattern":"Library/Mobile Documents","scope":"home","reason":"x"},{"pattern":"Library/CloudStorage","scope":"home","reason":"x"},{"pattern":"Lib*","scope":"home","reason":"x","ownFiles":true}]}"#
        #expect(throws: DenyLoadError.self) { try DenyList.load(data: Data(bad.utf8)) }
        let d = try! DenyList.loadBundled()
        #expect(d.denial(for: "/Users/x/Documents/a.pdf", home: "/Users/x") != nil)
        #expect(d.denial(for: "/Users/x/Documents/a.pdf", home: "/Users/x", allowingOwnFiles: true) == nil)
        #expect(d.denial(for: "/Users/x/Documents", home: "/Users/x", allowingOwnFiles: true) != nil)
        #expect(d.denial(for: "/Users/x/.ssh/id", home: "/Users/x", allowingOwnFiles: true) != nil)
    }

    @Test func ownFilesRuleIsNeverTickedAndJunkDoesNotListIt() throws {
        let rules = try RuleLoader.loadBundled()
        let r = rules.rule("own-files")!
        #expect(r.target.kind == .chosenFiles && !r.tickedByDefault)
        var bad = rules
        bad.rules = bad.rules.map { var x = $0; if x.id == "own-files" { x.tickedByDefault = true }; return x }
        #expect(throws: RuleLoadError.self) { try RuleLoader.validate(bad) }
        let s = FilesSandbox()
        let m = Matcher(rules: rules, denyList: s.deny, home: s.home, liveState: FakeLiveState(), runner: FakeRunner())
        #expect(!m.report().groups.contains { $0.ruleId == "own-files" })
    }
}
