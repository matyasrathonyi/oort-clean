// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// Marks beside text (docs/DESIGN.md section 11, AGENTS.md "Marks beside text"): the source keeps every mark that sits
// with text inside the one mechanism (MarkText.swift; MarkBesideText.swift for the AppKit panel and table). A mark
// placed by hand, an offset that nudges one, or a row centred on its line box fails here. The render test that
// measures the ink is in Tests/OortCleanDevTests/MarkTextTests.swift.

import Foundation
import Testing

@Suite struct AlignmentRule {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Every line of every Swift file under `dir`, without `//` comments unless `comments`.
    static func lines(_ dir: String) throws -> [(path: String, line: Int, text: String, raw: String)] {
        let base = root.appendingPathComponent(dir)
        var out: [(String, Int, String, String)] = []
        guard let e = FileManager.default.enumerator(atPath: base.path) else { return [] }
        for case let rel as String in e where rel.hasSuffix(".swift") {
            let text = try String(contentsOf: base.appendingPathComponent(rel), encoding: .utf8)
            for (i, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let code = raw.range(of: "//").map { String(raw[..<$0.lowerBound]) } ?? String(raw)
                out.append((dir + "/" + rel, i + 1, code, String(raw)))
            }
        }
        return out
    }

    /// The files that are the mechanism itself.
    static let mechanism: Set<String> = [
        "Sources/OortCleanUI/Design/MarkText.swift", // the component
        "Sources/OortCleanUI/Design/Icons.swift", // `Icon` centres its own ink in its frame
    ]

    /// A mark of the set is drawn with `Icon(` only where it stands alone, not in a row with text: a glyph in a tick
    /// box, a tile's picture above its words, a block's glyph, a glyph centred on its plate. Each such line says so
    /// with `// alone:` and why. A mark beside text is a `MarkGlyph` placed by `MarkText` or `.markBeside`.
    @Test func everyIconIsAloneOrPlacedByTheComponent() throws {
        var found: [String] = []
        for l in try Self.lines("Sources/OortCleanUI") where !Self.mechanism.contains(l.path) {
            guard l.text.range(of: #"(^|[^A-Za-z])Icon\("#, options: .regularExpression) != nil else { continue }
            if !l.raw.contains("// alone:") { found.append("\(l.path):\(l.line)") }
        }
        #expect(found.isEmpty, "a mark drawn by hand; put it beside its text with MarkText or .markBeside, or say why it stands alone: \(found)")
    }

    /// A `MarkGlyph` is placed by the component: `.markBeside` within its modifier chain, or it is the mark of a
    /// `MarkText`, a `MarkBlock` or a `RowMark` (which `ItemRow` places).
    @Test func everyMarkGlyphIsPlaced() throws {
        let all = try Self.lines("Sources/OortCleanUI")
        var found: [String] = []
        for (i, l) in all.enumerated() where !Self.mechanism.contains(l.path) && l.text.contains("MarkGlyph(") {
            let after = all[i..<min(all.count, i + 5)].filter { $0.path == l.path }.map(\.text).joined(separator: "\n")
            let before = all[max(0, i - 5)..<i].filter { $0.path == l.path }.map(\.text).joined(separator: "\n")
            let placed = after.contains(".markBeside(") || before.contains("MarkText(") || before.contains("MarkBlock(")
                || before.contains("struct RowMark")
                || (l.path.hasSuffix("Controls.swift") && before.contains("Image(nsImage:")) // RowMark's glyph
            if !placed { found.append("\(l.path):\(l.line)") }
        }
        #expect(found.isEmpty, "a MarkGlyph not placed beside its text by the component: \(found)")
    }

    /// No offset down or up and no baseline offset nudges a mark or its text. The few vertical offsets left move
    /// whole pieces for a reason that is not alignment.
    @Test func noVerticalNudges() throws {
        let allowed: [String: String] = [
            "Sources/OortCleanUI/Views/Sidebar.swift": "the selection block glides to its row; a page slides in on a tab change",
            "Sources/OortCleanUI/Views/CleanPane.swift": "a rolling digit's strip moves through its window",
            "Sources/OortCleanUI/Views/DiskPicture.swift": "the label is set under the picture it names",
        ]
        var found: [String] = []
        for top in ["Sources/OortCleanUI", "Sources/OortCleanMenuPanel"] {
            for l in try Self.lines(top) where l.text.contains(".offset(y:") || l.text.contains("baselineOffset(")
                || l.text.contains(".baselineOffset") {
                if allowed[l.path] == nil { found.append("\(l.path):\(l.line)") }
            }
        }
        #expect(found.isEmpty, "a vertical nudge; place marks and text with the component instead: \(found)")
    }

    /// No row is centred on its line boxes or aligned to its top by hand. The stacks that do so hold no text beside a
    /// mark, named here with why.
    @Test func noRowCentredOnItsLineBox() throws {
        let allowed: [String: String] = [
            "Sources/OortCleanUI/Design/Controls.swift": "a page's title and its buttons: no mark",
            "Sources/OortCleanUI/Views/TuneUpView.swift": "a tile's picture and its corner state: no text",
            "Sources/OortCleanUI/Views/AccessView.swift": "two option boxes side by side",
            "Sources/OortCleanUI/Views/BackgroundView.swift": "three tiles side by side, as tall as the tallest",
        ]
        var found: [String] = []
        for l in try Self.lines("Sources/OortCleanUI")
        where l.text.contains("HStack(alignment: .center") || l.text.contains("HStack(alignment: .top") || l.text.contains("HStack(alignment: .bottom") {
            if allowed[l.path] == nil { found.append("\(l.path):\(l.line)") }
        }
        #expect(found.isEmpty, "a row aligned by its boxes; use TextLine, MarkText or MarkBlock: \(found)")
    }

    /// No padding on one side, top or bottom, on a mark: it would move the mark off the capitals.
    @Test func noOneSidedPaddingOnAMark() throws {
        var found: [String] = []
        for l in try Self.lines("Sources/OortCleanUI")
        where (l.text.contains("Icon(") || l.text.contains("MarkGlyph(") || l.text.contains(".markBeside("))
            && (l.text.contains(".padding(.top") || l.text.contains(".padding(.bottom")) {
            found.append("\(l.path):\(l.line)")
        }
        #expect(found.isEmpty, "one-sided vertical padding on a mark: \(found)")
    }

    /// The menu panel draws every mark in a square from `MarkBesideText.markRect`, so its ink is on the words'
    /// capitals, and draws its lines through `PanelDrawing.line` and `lines`, which centre the capitals.
    @Test func thePanelPlacesItsMarksByTheirInk() throws {
        let all = try Self.lines("Sources/OortCleanMenuPanel")
        var found: [String] = []
        for (i, l) in all.enumerated() where l.text.contains("IconPath.draw(") {
            let near = all[max(0, i - 3)...i].filter { $0.path == l.path }.map(\.text).joined(separator: "\n")
            if !near.contains("MarkBesideText.markRect") { found.append("\(l.path):\(l.line)") }
        }
        #expect(found.isEmpty, "a panel mark drawn in a square of its own: \(found)")
        let draws = all.filter { $0.text.contains(".draw(with:") || $0.text.contains(".draw(at:") || $0.text.contains(".draw(in:") }
        #expect(draws.allSatisfy { $0.path.hasSuffix("PanelView.swift") }, "text drawn outside PanelDrawing: \(draws.map { "\($0.path):\($0.line)" })")
    }
}
