// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// SPEC section 3, rule 8 (2026-12-07): the own-files engine removes a whole folder as one item, for a block of the Map,
// and refuses one that holds a keep entry, a deny entry, another folder of the person's own files, a place macOS guards, a library of
// Photos, Music or TV, a cloud-only item, a mount point or a part it cannot read. Held, it comes back whole.

import Darwin
import Foundation
import Testing
@testable import OortCleanCore

@Suite struct FolderRemovalTests {
    func project(_ s: FilesSandbox) {
        s.tmp.write("home/Documents/Code/site/node_modules/a/index.js", bytes: 4000)
        s.tmp.write("home/Documents/Code/site/node_modules/b/big.bin", bytes: 2 * FilesSandbox.mb)
        s.tmp.write("home/Documents/Code/site/README.md", bytes: 300)
    }

    @Test func aWholeFolderMovesAndComesBackWhole() throws {
        let s = FilesSandbox()
        project(s)
        var env = s.env(chosen: ["Documents"])
        env.personal = .memory()
        let e = try RemovalEngine(env)
        let r = e.run(s.plan([s.item("Documents/Code/site")]), mode: .remove)
        #expect(r.items[0].status == .moved, "\(reasons(r))")
        #expect(!exists(s.home + "/Documents/Code/site"))
        let back = e.putBack(cleanFolder: try #require(r.holdingFolder), mode: .remove)
        #expect(back.items[0].status == .putBack)
        #expect(exists(s.home + "/Documents/Code/site/node_modules/a/index.js"))
        #expect(exists(s.home + "/Documents/Code/site/node_modules/b/big.bin"))
        #expect(exists(s.home + "/Documents/Code/site/README.md"))
    }

    @Test func aWholeFolderIsFreedAtOnce() throws {
        let s = FilesSandbox()
        project(s)
        var env = s.env(chosen: ["Documents"])
        env.personal = .memory()
        let r = try RemovalEngine(env).runAndFree(s.plan([s.item("Documents/Code/site")]))
        #expect(r.items[0].status == .freed, "\(reasons(r))")
        #expect(!exists(s.home + "/Documents/Code/site"))
        #expect(exists(s.home + "/Documents/Code"))
    }

    @Test func aFolderHoldingAKeepEntryIsRefused() throws {
        let s = FilesSandbox()
        project(s)
        var env = s.env(chosen: ["Documents"])
        env.personal = .memory(try PersonalLists(keep: [s.home + "/Documents/Code/site/README.md"]))
        let r = try RemovalEngine(env).run(s.plan([s.item("Documents/Code/site")]), mode: .remove)
        #expect(r.items[0].status != .moved && reasons(r).contains("keptByYou"))
        #expect(exists(s.home + "/Documents/Code/site/README.md"))
    }

    @Test func aFolderHoldingAnotherChosenFolderIsRefused() throws {
        let s = FilesSandbox()
        project(s)
        var env = s.env(chosen: ["Documents", "Documents/Code/site/node_modules"])
        env.personal = .memory()
        let r = try RemovalEngine(env).run(s.plan([s.item("Documents/Code")]))
        #expect(reasons(r).contains("holdsChosen"))
    }

    @Test func aFolderHoldingALibraryOrAGuardedPlaceIsRefused() throws {
        let s = FilesSandbox()
        s.tmp.write("home/Pictures/Trips/Photos Library.photoslibrary/originals/b.heic", bytes: 2 * FilesSandbox.mb)
        var env = s.env(chosen: ["Pictures"])
        env.personal = .memory()
        let e = try RemovalEngine(env)
        let r = e.run(s.plan([s.item("Pictures/Trips")]), mode: .remove)
        #expect(r.items[0].status != .moved && reasons(r).contains("protected"))
        #expect(exists(s.home + "/Pictures/Trips/Photos Library.photoslibrary/originals/b.heic"))
        // Music inside Music is a place macOS guards: a folder of Music that is not chosen.
        var env2 = s.env(chosen: ["Music"])
        env2.personal = .memory()
        #expect(reasons(try RemovalEngine(env2).run(s.plan([s.item("Music/Music")]))).contains("protected"))
    }

    @Test func aChosenFolderItselfAndTheOwnFilesFoldersAreNeverAnItem() throws {
        let s = FilesSandbox()
        var env = s.env(chosen: ["Documents"])
        env.personal = .memory()
        let e = try RemovalEngine(env)
        #expect(reasons(e.run(s.plan([s.item("Documents")]))).contains("outsideAllowedRoots"))
    }

    @Test func aFolderWithAnOpenFileOrAChangeIsSkipped() throws {
        let s = FilesSandbox()
        project(s)
        var env = s.env(chosen: ["Documents"], live: FakeLiveState(openPaths: [s.home + "/Documents/Code/site/README.md"]))
        env.personal = .memory()
        #expect(reasons(try RemovalEngine(env).run(s.plan([s.item("Documents/Code/site")]))).contains("open"))
        var env2 = s.env(chosen: ["Documents"])
        env2.personal = .memory()
        let item = s.item("Documents/Code/site")
        s.tmp.write("home/Documents/Code/site/new.txt", bytes: 10)
        let r = try RemovalEngine(env2).run(s.plan([item]), mode: .remove)
        #expect(reasons(r).contains("changed") && exists(s.home + "/Documents/Code/site"))
    }

    @Test func aFolderWithAnUnreadablePartIsRefused() throws {
        let s = FilesSandbox()
        project(s)
        let locked = s.home + "/Documents/Code/site/locked"
        mkdir(locked, 0o700)
        s.tmp.write("home/Documents/Code/site/locked/x.bin", bytes: 10)
        chmod(locked, 0o000)
        defer { chmod(locked, 0o700) }
        var env = s.env(chosen: ["Documents"])
        env.personal = .memory()
        let r = try RemovalEngine(env).run(s.plan([s.item("Documents/Code/site")]))
        #expect(reasons(r).contains("refused"))
    }
}
