// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The safety review of 2026-12-05, finding 9: tests and the renderer never write this Mac's ~/Library. The guard is
// on in every test process, and the renderer's and the tests' store setup leaves the real folders as they were.
// Reads this Mac's ~/Library only to note modification times; writes nothing there.

import Darwin
import Foundation
import OortCleanCore
@testable import OortCleanUI
import Testing

@MainActor @Suite struct RealHomeTests {
    /// The places a run of the app writes in a home, and the preference files of the processes that run the code.
    static var watched: [String] {
        let lib = RealHomeGuard.realHome + "/Library"
        let support = lib + "/" + "Application Support"
        // Only oort clean's own places: other apps change the shared folders above them at any time.
        var out = [support + "/oort clean", support + "/oort clean/Agents", support + "/oort clean/Agents/chosen-folders.json",
                   support + "/oort clean/Proposals", support + "/oort clean/Index", support + "/oort clean/Held",
                   support + "/oort clean Dev"]
        out += ["oortclean-shots", "com.oortdrive.clean", "xctest", "swiftpm-testing-helper"].map { lib + "/Preferences/" + $0 + ".plist" }
        return out
    }

    /// Modification time in nanoseconds, or -1 when it is not there.
    static func stamps() -> [String: Int64] {
        var out: [String: Int64] = [:]
        for p in watched {
            var st = stat()
            out[p] = lstat(p, &st) == 0 ? Int64(st.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(st.st_mtimespec.tv_nsec) : -1
        }
        return out
    }

    @Test func theGuardIsOnInTests() {
        #expect(RealHomeGuard.isTestProcess)
        #expect(RealHomeGuard.mode == .fatal)
        #expect(RealHomeGuard.isUnderRealLibrary(RealHomeGuard.realHome + "/Library/Application Support/oort clean/x"))
        #expect(RealHomeGuard.isUnderRealLibrary(RealHomeGuard.realHome + "/Library"))
        #expect(!RealHomeGuard.isUnderRealLibrary(NSTemporaryDirectory() + "x/Library/Application Support"))
        #expect(!RealHomeGuard.isUnderRealLibrary(RealHomeGuard.realHome + "/LibraryX"))
    }

    /// The renderer's setup (a real home read, its own files in a temporary folder, choices in memory) and the
    /// tests' setup (a temporary home): choosing folders, the Files read, the proposals folder, flags, the access
    /// choice, the keep list and the offer's counts. The real folders' modification times do not change.
    @Test func storeSetupLeavesTheRealLibraryAlone() async throws {
        let before = Self.stamps()
        let t = TempHome()
        t.write("Movies/clip.mov", bytes: 2 << 20)
        let support = t.root + "/support"
        try FileManager.default.createDirectory(atPath: support, withIntermediateDirectories: true)
        for s in [try Services.live(home: RealHomeGuard.realHome, support: support, preferences: .memory, openSettings: { _ in }),
                  try Services.live(home: t.home, preferences: .memory, openSettings: { _ in })] {
            let m = AppModel(services: s)
            await m.proposals.start()
            m.files.detail = true
            s.access.save(AccessRecord(choice: .folders, answers: [:]))
            try s.personalLists.save(try PersonalLists(keep: [t.home + "/Movies/keep"]))
            s.offerCounter.record(.shown)
            if s.home == t.home {
                await m.files.appear()
                await m.files.choose(t.home + "/Movies")
                #expect(m.files.index?.files.isEmpty == false)
            } else {
                // The renderer never chooses a folder of this Mac; it only keeps the choice in memory.
                s.chosenFolders.save([ChosenFolder(path: "/nonexistent-sample")])
            }
        }
        // The temporary support folder got what the real one would have.
        #expect(FileManager.default.fileExists(atPath: support + "/" + AppSupport.relative + "/Agents/chosen-folders.json"))
        #expect(Self.stamps() == before)
    }
}
