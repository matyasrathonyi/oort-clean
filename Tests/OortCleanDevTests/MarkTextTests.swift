// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// Marks beside text, measured on the pixels (docs/DESIGN.md section 11). Every mark of the set at every text face the
// app uses, drawn through `MarkText` beside "Hxg" at 2x: the mark's ink centre is within half a point of the middle
// of the H, and the gap from the mark's ink to the H's ink is the face's token plus the H's own side bearing. Then
// the same measurement on the real rows of the dummy Mac's states, one state for each kind of row.

import AppKit
import CoreText
import Foundation
import OortCleanCore
@testable import OortCleanDev
@testable import OortCleanUI
import SwiftUI
import Testing

@MainActor @Suite struct MarksBesideText {
    /// Every face a mark sits beside in the app.
    nonisolated(unsafe) static let faces: [TextFace] = [
        TextFace(size: 10), TextFace(size: 11), TextFace(size: 12), .body, .medium, .emphasis, .amount,
        .heading, .sentence, .figure, .title,
    ]
    static let markTone = Tone(0xFF0000, 0xFF0000)
    static let textTone = Tone(0x0000FF, 0x0000FF)

    static func isMark(_ c: (Int, Int, Int)) -> Bool { c.0 > c.2 + 40 }
    static func isText(_ c: (Int, Int, Int)) -> Bool { c.2 > c.0 + 40 }

    /// The H's left side bearing in `face`: the text's ink starts this far after the text's origin.
    static func leftBearing(_ face: TextFace) -> CGFloat {
        let font = face.ctFont
        var ch: [UniChar] = Array("H".utf16), g = [CGGlyph](repeating: 0, count: 1)
        CTFontGetGlyphsForCharacters(font, &ch, &g, 1)
        return CTFontGetBoundingRectsForGlyphs(font, .horizontal, g, nil, 1).minX
    }

    /// The H's left side bearing as SwiftUI draws the face: the words alone, 24 pt in, read from the ink.
    static func drawnBearing(_ face: TextFace) -> CGFloat {
        let v = Text("Hxg").font(face.font).foregroundStyle(textTone).padding(24).background(Color.white)
        let r = ImageRenderer(content: v)
        r.scale = 2
        guard let cg = r.cgImage, let b = InkBitmap(cg, scale: 2),
              let ink = b.inkBounds(CGRect(x: 0, y: 0, width: CGFloat(cg.width) / 2, height: CGFloat(cg.height) / 2), ground: (255, 255, 255), match: isText)
        else { return leftBearing(face) }
        return ink.minX - 24
    }

    struct Measured { var off: CGFloat; var gap: CGFloat; var expectedGap: CGFloat }

    static func measure(_ icon: OortIcon, _ face: TextFace) -> Measured? {
        let v = MarkText(icon, face: face, tone: markTone) { Text("Hxg").foregroundStyle(textTone) }
            .padding(24).background(Color.white).environment(\.colorScheme, .light)
        let r = ImageRenderer(content: v)
        r.scale = 2
        guard let cg = r.cgImage, let b = InkBitmap(cg, scale: 2) else { return nil }
        let all = CGRect(x: 0, y: 0, width: CGFloat(cg.width) / 2, height: CGFloat(cg.height) / 2)
        let white = (255, 255, 255)
        guard let mark = b.inkBounds(all, ground: white, threshold: 0.25, match: isMark),
              let text = b.inkBounds(all, ground: white, match: isText) else { return nil }
        // The H alone: the text's first columns, as wide as the H's ink.
        let font = face.ctFont
        var ch: [UniChar] = Array("H".utf16), g = [CGGlyph](repeating: 0, count: 1)
        CTFontGetGlyphsForCharacters(font, &ch, &g, 1)
        let hWidth = CTFontGetBoundingRectsForGlyphs(font, .horizontal, g, nil, 1).width
        guard let h = b.inkBounds(CGRect(x: text.minX, y: 0, width: hWidth, height: all.height), ground: white, match: isText)
        else { return nil }
        return Measured(off: mark.midY - h.midY, gap: text.minX - mark.maxX, expectedGap: face.gap + drawnBearing(face))
    }

    @Test func everyMarkAtEveryFaceSitsOnTheCapitalsMiddle() {
        var worst: (CGFloat, String) = (0, "")
        for face in Self.faces {
            for icon in OortIcon.allCases {
                guard let m = Self.measure(icon, face) else { Issue.record("could not measure \(icon) at \(face.size)"); continue }
                let name = "\(icon.rawValue) at \(face.size) pt \(face.weight)\(face.display ? " display" : "")"
                if abs(m.off) > abs(worst.0) { worst = (m.off, name) }
                #expect(abs(m.off) <= 0.5, "\(name): the mark's ink centre is \(m.off) pt from the capitals' middle")
                // A gap is read between two edges, each to the half point (a pixel at 2x) and each snapped to the
                // pixel grid when drawn: three quarters of a point either way.
                #expect(abs(m.gap - m.expectedGap) <= 0.75, "\(name): gap \(m.gap), want \(m.expectedGap)")
            }
        }
        print("worst mark beside text: \(worst.1), \(worst.0) pt")
    }

    /// The face's numbers come from the font: the cap middle of the system font at 13 pt is half its cap height.
    @Test func theCapMiddleIsHalfTheCapHeight() {
        #expect(abs(TextFace.body.capMiddle - NSFont.systemFont(ofSize: 13).capHeight / 2) < 0.001)
        #expect(abs(TextFace.figure.capMiddle - CTFontGetCapHeight(TextFace.figure.ctFont) / 2) < 0.001)
    }

    /// A line with a mark and the same line without one have the same height and the same baseline.
    @Test func aMarkMovesNothing() {
        for face in Self.faces {
            func shot(_ mark: Bool) -> (CGFloat, CGFloat?) {
                let line = TextLine(face: face) {
                    if mark { MarkGlyph(icon: .attention, face: face, tone: Self.markTone).markBeside(face) }
                    Text("Hxg").foregroundStyle(Self.textTone)
                }
                let r = ImageRenderer(content: line.background(Color.white))
                r.scale = 2
                guard let cg = r.cgImage, let b = InkBitmap(cg, scale: 2) else { return (0, nil) }
                let all = CGRect(x: 0, y: 0, width: CGFloat(cg.width) / 2, height: CGFloat(cg.height) / 2)
                return (all.height, b.baseline(all, ground: (255, 255, 255), match: Self.isText))
            }
            let with = shot(true), without = shot(false)
            #expect(with.0 == without.0, "\(face.size) pt: height \(with.0) with a mark, \(without.0) without")
            #expect(with.1 == without.1, "\(face.size) pt: baseline \(String(describing: with.1)) with a mark, \(String(describing: without.1)) without")
        }
    }

    /// Two text sizes on one line share a baseline: a figure and its caption.
    @Test func aFigureAndItsCaptionShareABaseline() {
        let line = TextLine(face: .figure, spacing: Space.xs) {
            Text("245 GB").foregroundStyle(Self.markTone)
            Text("free of 994 GB").font(TextFace.sentence.font).foregroundStyle(Self.textTone)
        }
        let r = ImageRenderer(content: line.background(Color.white))
        r.scale = 2
        guard let cg = r.cgImage, let b = InkBitmap(cg, scale: 2) else { Issue.record("no render"); return }
        let all = CGRect(x: 0, y: 0, width: CGFloat(cg.width) / 2, height: CGFloat(cg.height) / 2)
        let a = b.baseline(all, ground: (255, 255, 255), match: Self.isMark), c = b.baseline(all, ground: (255, 255, 255), match: Self.isText)
        #expect(a != nil && a == c, "figure baseline \(String(describing: a)), caption baseline \(String(describing: c))")
    }

    /// The real rows: every mark the probe saw beside text in these states, light and dark, measured on the render.
    /// One state for each kind of row: detail line, list rows and group heads, tick rows, tiles, buttons and chips,
    /// the sidebar, the Settings place, a headline with its caption.
    nonisolated static let realStates = ["overview details", "junk review list", "junk rule", "overview largest", "overview duplicates", "app page", "apps details", "apps hovered",
                             "leftovers", "tune up after runs", "settings", "offer", "overview after a clean"]

    @Test(arguments: realStates) func realRows(_ name: String) async {
        let states = (StageStates.all + StageStates.tickLists).filter { $0.name == name }
        guard let st = states.first else { Issue.record("no state \(name)"); return }
        var measured = 0
        for dark in [false, true] {
            let m = await st.model()
            let probe = StageProbe()
            let (w, h) = (Size.window.width, Size.window.height)
            let view = AppRoot(model: m).drawnOffscreen().environment(\.appIcons, SampleAppIcons.source)
                .environment(\.stageProbe, probe).environment(\.colorScheme, dark ? .dark : .light).frame(width: w, height: h)
            let r = ImageRenderer(content: view)
            r.scale = 2
            r.proposedSize = ProposedViewSize(width: w, height: h)
            guard let cg = r.cgImage, let b = InkBitmap(cg, scale: 2) else { Issue.record("could not draw \(name)"); continue }
            let window = CGRect(x: 0, y: 0, width: w, height: h), picture = MarkMeasure.picture(probe)
            for mark in probe.marks where MarkMeasure.readable(mark, window: window, picture: picture) {
                let line = probe.lines.filter { $0.insetBy(dx: -0.5, dy: -0.5).contains(CGPoint(x: mark.frame.midX, y: mark.frame.midY)) }
                    .min { $0.width * $0.height < $1.width * $1.height } ?? mark.frame
                let others = probe.marks.map(\.frame).filter { $0 != mark.frame && line.intersects($0) }
                guard let got = MarkMeasure.measure(mark, line: line, others: others, on: b) else { continue }
                measured += 1
                #expect(abs(got.off) <= 0.5, "\(name)\(dark ? " dark" : ""): the mark at \(mark.frame.origin) is \(got.off) pt from the capitals' middle")
            }
        }
        #expect(measured > 0, "\(name): no mark beside text was measured")
    }
}
