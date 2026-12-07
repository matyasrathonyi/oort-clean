// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The menu bar part's panel links nothing of the app, so its colours and marks are copies. These are the app's own.

import CoreGraphics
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

    @Test func thePieKeepsTwoWholePieces() {
        #expect(PieShape.shown(free: 0.02) == PieShape.floor)
        #expect(PieShape.shown(free: 0.98) == PieShape.ceiling)
        #expect(PieShape.shown(free: 0.5) == 0.5)
        #expect(PieShape.shown(free: .nan) == PieShape.floor)
        for free in [PieShape.floor, 0.12, 0.5, 0.88, PieShape.ceiling] {
            let s = PieShape(radius: 28, gap: PanelMetrics.pieSliceGap, round: PanelMetrics.pieRound, free: free, at: .pi / 4)
            for p in [s.used, s.slice] {
                let b = p.boundingBoxOfPath
                #expect(!b.isEmpty && b.minX >= -28.01 && b.maxX <= 28.01 && b.minY >= -28.01 && b.maxY <= 28.01, "\(free)")
            }
            // The gap: no point of the disc lies in both pieces.
            var both = 0
            for y in stride(from: -28.0, through: 28, by: 0.25) {
                for x in stride(from: -28.0, through: 28, by: 0.25) where s.used.contains(CGPoint(x: x, y: y)) {
                    if s.slice.contains(CGPoint(x: x, y: y)) { both += 1 }
                }
            }
            #expect(both == 0, "\(free)")
        }
    }
}
