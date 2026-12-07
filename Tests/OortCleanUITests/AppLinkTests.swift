// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The app's URL only chooses a tab (AppLink.swift): anything more in the link and it does nothing.

import Foundation
@testable import OortCleanUI
import Testing

@Suite struct AppLinkTests {
    func tab(_ s: String, _ scheme: String = "oortclean") -> Tab? { AppLink.tab(URL(string: s)!, scheme: scheme) }

    @Test func aTabAndNothingElse() {
        #expect(tab("oortclean://junk") == .junk)
        #expect(tab("oortclean://apps/") == .apps)
        #expect(tab("oortclean://overview") == .overview)
        #expect(tab("oortclean-dev://junk", "oortclean-dev") == .junk)
    }

    /// The Files tab's link, kept since the tab merged into the Overview (2026-12-07): the Overview's Details at the
    /// list of the person's own files, Old when nothing was read yet, and nothing more.
    @MainActor @Test func theFilesLinkOpensTheOverviewsList() async throws {
        #expect(AppLink.target(URL(string: "oortclean://Files")!, scheme: "oortclean") == .files)
        #expect(AppLink.target(URL(string: "oortclean://files?x=1")!, scheme: "oortclean") == nil)
        #expect(tab("oortclean://files") == nil)
    }

    @Test func anythingMoreDoesNothing() {
        #expect(tab("oortclean://clean") == nil)
        #expect(tab("oortclean://junk?clean=1") == nil)
        #expect(tab("oortclean://junk#now") == nil)
        #expect(tab("oortclean://junk/Users/x") == nil)
        #expect(tab("oortclean://me@junk") == nil)
        #expect(tab("oortclean://junk:80") == nil)
        #expect(tab("oortclean-dev://junk") == nil)
        #expect(tab("https://junk") == nil)
    }

    @Test func settingsIsAPlaceAndNothingMore() {
        func place(_ s: String) -> Place? { AppLink.place(URL(string: s)!, scheme: "oortclean") }
        #expect(place("oortclean://settings") == .settings)
        #expect(place("oortclean://junk") == .tab(.junk))
        #expect(place("oortclean://settings?menu=1") == nil)
        #expect(place("oortclean://settings/x") == nil)
        #expect(place("oortclean-dev://settings") == nil)
        // A tab link stays a tab link: "settings" is not a tab an agent's hand_to_person can name.
        #expect(tab("oortclean://settings") == nil)
    }
}
