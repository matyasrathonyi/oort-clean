// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The Apps detail line shows the hovered app's own icon at 16 pt where the apps square was (the owner, 2026-12-09).
// Measured on the render at 2x, light and dark: the icon's plate starts on the grid's left edge, its ink centre is on
// the middle of the name's capitals, the words keep the line's one gap after it and move only by the plate's extra
// width, and the row keeps its height and baseline.

import AppKit
import OortCleanCore
@testable import OortCleanDev
@testable import OortCleanUI
import SwiftUI
import Testing

@MainActor @Suite struct DetailLineIcon {
    struct Drawn {
        var ink: CGRect
        var measure: MarkMeasure
        var mark: MarkSample
        var line: CGRect
        var gridLeft: CGFloat
    }

    /// The mixed grid with `name` hovered, drawn at 2x with `icons`; the detail line's mark measured.
    func draw(_ name: String, icons: AppIconSource, dark: Bool) async throws -> Drawn {
        let still = await AppsStillStates.mixed()
        defer { still.release() }
        let app = try #require(still.model.apps.apps.first { $0.bundle.name == name })
        still.model.apps.hovered = app.bundle.path
        let probe = StageProbe()
        let size = Size.window
        let view = AppRoot(model: still.model).drawnOffscreen().environment(\.appIcons, icons)
            .environment(\.stillHover, app.bundle.path).environment(\.stageProbe, probe)
            .environment(\.colorScheme, dark ? .dark : .light).frame(width: size.width, height: size.height)
        let r = ImageRenderer(content: view)
        r.scale = 2
        r.proposedSize = ProposedViewSize(size)
        let cg = try #require(r.cgImage)
        let b = try #require(InkBitmap(cg, scale: 2))
        let detail = try #require(probe.frames[.detail])
        let mark = try #require(probe.marks.first { detail.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }, "no mark in the detail line")
        let line = probe.lines.filter { $0.insetBy(dx: -0.5, dy: -0.5).contains(CGPoint(x: mark.frame.midX, y: mark.frame.midY)) }
            .min { $0.width * $0.height < $1.width * $1.height } ?? mark.frame
        let m = try #require(MarkMeasure.measure(mark, line: line, others: [], on: b), "the detail line's mark could not be measured")
        let gridLeft = try #require(probe.appTiles.values.map(\.frame.minX).min())
        return Drawn(ink: m.ink, measure: m, mark: mark, line: line, gridLeft: gridLeft)
    }

    static let none = AppIconSource { _ in nil }

    @Test(arguments: [false, true]) func theIconTakesTheSquaresPlace(_ dark: Bool) async throws {
        let name = "Paper Browser"
        let icon = try await draw(name, icons: SampleAppIcons.source, dark: dark)
        let chip = try await draw(name, icons: Self.none, dark: dark)
        let at = dark ? "dark" : "light"
        // The icon at 16 pt: its plate (macOS insets it 12 of 128 on each side) is 13 pt square.
        let plate = DetailAppIcon.plate
        #expect(DetailAppIcon.side == 16)
        #expect(abs(icon.ink.width - plate) <= 0.5 && abs(icon.ink.height - plate) <= 0.5, "\(at): the plate is \(icon.ink.size)")
        #expect(abs(chip.ink.width - Size.swatch) <= 0.5, "\(at): the square is \(chip.ink.size)")
        // Its left edge on the grid's, where the square's was.
        #expect(abs(icon.ink.minX - icon.gridLeft) <= 0.5, "\(at): the plate starts at \(icon.ink.minX), the grid at \(icon.gridLeft)")
        #expect(abs(icon.ink.minX - chip.ink.minX) <= 0.5, "\(at): the plate starts at \(icon.ink.minX), the square at \(chip.ink.minX)")
        // Its centre on the capitals' middle.
        #expect(abs(icon.measure.off) <= 0.5, "\(at): the icon is \(icon.measure.off) pt off the capitals' middle")
        // The words keep the gap and move only by the plate's extra width.
        let g1 = try #require(icon.measure.gap), g0 = try #require(chip.measure.gap)
        #expect(abs(g1 - g0) <= 0.5, "\(at): the gap is \(g1) after the icon, \(g0) after the square")
        let moved = (icon.ink.maxX + g1) - (chip.ink.maxX + g0)
        #expect(abs(moved - (plate - Size.swatch)) <= 0.5, "\(at): the name moved \(moved) pt")
        // The line keeps its height and baseline: the icon moves nothing up or down.
        #expect(abs(icon.measure.baseline - chip.measure.baseline) <= 0.25, "\(at): baseline \(icon.measure.baseline) vs \(chip.measure.baseline)")
        #expect(abs(icon.line.height - chip.line.height) <= 0.25, "\(at): line \(icon.line.height) vs \(chip.line.height)")
    }

    /// Only an app's block carries an app: the Map's, the pile's and System Data's lines keep their squares, and a
    /// background item with no app on this Mac keeps its chip.
    @Test func onlyAppsCarryAnIcon() async throws {
        let still = await AppsStillStates.mixed()
        defer { still.release() }
        let a = try #require(still.model.apps.apps.first)
        #expect(AppTile.detail(a, lastUsed: nil).app == a.bundle)
        let plain = DetailInfo(id: "x", name: "Caches", kind: "Folder", sentence: nil, size: "1 MB", chip: Tone(0, 0))
        #expect(plain.app == nil)
    }
}
