// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import CoreText
import Foundation
@testable import OortCleanUI
import Testing

/// The Map names the places of the disk in words a person knows, keeps a person's own folders under their real names,
/// and never draws a name that ends in a stump (docs/DESIGN.md section 8).
@Suite struct MapPlaceNamesTests {
    let home = "/Users/sam"

    @Test func placesAppsAndMacOSKeepHavePlainNames() {
        let cases: [(String, String)] = [
            ("/Users/sam/Library/Application Support", "App data"),
            ("/Users/sam/Library/Containers", "App sandboxes"),
            ("/Users/sam/Library/Group Containers", "Shared app data"),
            ("/Users/sam/Library/Developer", "Xcode and simulators"),
            ("/Users/sam/Library/Mobile Documents", "iCloud Drive"),
            ("/Users/sam/.Trash", "Trash"),
            ("/private", "macOS working files"),
            ("/System", "macOS"),
            ("/Library", "App data, all users"),
            ("/Library/Developer", "Simulators and tools"),
            ("/opt", "Add-on tools"),
            // The data volume's mount point is set aside, as the Finder hides it.
            ("/System/Volumes/Data/private", "macOS working files"),
            ("/System/Volumes/Data/Users/sam/Library/Caches", "Caches"),
        ]
        for (path, name) in cases { #expect(MapPlaceNames.name(path, home: home) == name, "\(path)") }
    }

    @Test func aPersonsOwnFoldersAndUnknownPlacesKeepTheirRealNames() {
        #expect(MapPlaceNames.name("/Users/sam/Pictures", home: home) == "Pictures")
        #expect(MapPlaceNames.name("/Users/sam/Client Work", home: home) == "Client Work")
        #expect(MapPlaceNames.name("/Users/sam/.cargo", home: home) == ".cargo")
        #expect(MapPlaceNames.name("/Users/sam/Library/Some App Folder", home: home) == "Some App Folder")
        #expect(MapPlaceNames.name("/Users/other", home: home) == "other")
        #expect(MapPlaceNames.name("/Applications", home: home) == "Applications")
    }

    /// No name in the table carries a path, a tilde or a raw identifier.
    @Test func theTableHasNoPaths() {
        let all = Array(MapPlaceNames.library.values) + Array(MapPlaceNames.root.values) + Array(MapPlaceNames.rootNested.values)
            + Array(MapPlaceNames.home.values) + [MapPlaceNames.otherVolumes]
        // A name starts with a letter ("macOS" and "iCloud" keep their own case).
        for n in all { #expect(!n.contains("/") && !n.contains("~") && n.first?.isLetter == true, "\(n)") }
    }

    @Test func aNameIsWholeCutInTheMiddleOrNone() throws {
        let font = CTFontCreateWithName("Helvetica" as CFString, 11.5, nil)
        func line(_ s: String) -> CTLine {
            CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
        }
        let ell = line("\u{2026}")
        let full = line("Xcode and simulators")
        let fullW = CGFloat(CTLineGetTypographicBounds(full, nil, nil, nil))
        // Fits: whole.
        #expect(MapLabels.fitted(full, available: fullW + 1, ellipsis: ell).map(CTLineGetGlyphCount) == CTLineGetGlyphCount(full))
        // A little short: cut in the middle, both ends kept.
        let cut = try #require(MapLabels.fitted(full, available: fullW * 0.75, ellipsis: ell))
        let runs = CTLineGetGlyphRuns(cut) as! [CTRun]
        #expect(CTLineGetGlyphCount(cut) - 1 >= MapLabels.leastKept)
        #expect(!runs.isEmpty)
        // Far too short: no name at all rather than a stump.
        #expect(MapLabels.fitted(full, available: 30, ellipsis: ell) == nil)
    }
}
