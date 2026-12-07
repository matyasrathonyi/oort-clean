// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The menu bar part's panel links nothing of the app, so its colours and marks are copies. These are the app's own.

import OortCleanMenu
import OortCleanMenuPanel
@testable import OortCleanUI
import Testing

@Suite struct MenuPanelLookTests {
    @Test func thePanelsColoursAreTheAppsTokens() {
        func same(_ p: PanelTone, _ t: Tone) -> Bool {
            p.light == t.light && p.dark == t.dark && Double(p.lightAlpha) == t.lightAlpha && Double(p.darkAlpha) == t.darkAlpha
        }
        #expect(same(PanelPalette.text, Palette.text))
        #expect(same(PanelPalette.secondaryText, Palette.secondaryText))
        #expect(same(PanelPalette.box, Palette.box))
        #expect(same(PanelPalette.press, Palette.press))
        #expect(same(PanelPalette.pressLabel, Palette.pressLabel))
        #expect(same(PanelPalette.blue, Palette.blue))
        #expect(same(PanelPalette.track, Palette.track))
        #expect(same(PanelPalette.quietFill, Palette.quietFillWindow))
        #expect(same(PanelPalette.quietEdge, Palette.quietEdgeWindow))
        #expect(same(PanelPalette.quietShadow, Palette.quietShadow))
        #expect(same(PanelPalette.windowGround, Palette.windowGround))
        #expect(PanelPalette.categorySystem.light == Category.system.0 && PanelPalette.categorySystem.dark == Category.system.1)
    }

    @Test func thePanelsMarksAreTheSetsOwn() throws {
        for m in MenuMark.allCases {
            let icon = try #require(OortIcon(rawValue: m.rawValue), "\(m.rawValue) is not in the set")
            let a = icon.data, b = m.data
            #expect(a.count == b.count && zip(a, b).allSatisfy { $0.opacity == $1.opacity && $0.path == $1.path }, "\(m.rawValue)")
        }
    }

    @Test func thePanelsSpacesAreOnTheAppsScale() {
        for v in [PanelMetrics.inset, PanelMetrics.padding, PanelMetrics.pieGap, PanelMetrics.rowsPadding] {
            #expect(Space.all.contains(v), "\(v) is off the scale")
        }
        #expect(PanelMetrics.row == Size.row)
    }
}
