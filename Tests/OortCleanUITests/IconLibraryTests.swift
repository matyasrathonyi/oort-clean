// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The icon library (docs/DESIGN.md, "Icons"; icons/README.md): every mark has its vector and draws, and no system
// symbol comes back into the interface unnoticed.

import CoreGraphics
import Foundation
import OortCleanMenu
@testable import OortCleanUI
import Testing

@Suite struct IconLibraryTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Every case has its SVG in icons/svg, named as the case's raw value, and every SVG there is a case.
    @Test func everyMarkHasItsVector() throws {
        let dir = Self.root.appendingPathComponent("icons/svg")
        let files = Set(try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".svg") }
            .map { String($0.dropLast(4)) })
        let cases = Set(OortIcon.allCases.map(\.rawValue))
        #expect(files == cases, "only in icons/svg: \(files.subtracting(cases).sorted()); only in OortIcon: \(cases.subtracting(files).sorted())")
        #expect(FileManager.default.fileExists(atPath: Self.root.appendingPathComponent("icons/svg/menubar/menubar-clean.svg").path))
    }

    /// Every mark reads into one or two layers whose ink sits on the 24 grid's square (round shapes may overshoot by
    /// half a unit), the front layer whole and a back layer at the set's one second tone.
    @Test func everyMarkDraws() {
        for icon in OortIcon.allCases {
            let layers = icon.layers
            #expect((1 ... 3).contains(layers.count), "\(icon) has \(layers.count) layers")
            #expect(layers.last?.opacity == 1, "\(icon)'s front layer is not whole")
            for l in layers {
                #expect(l.opacity == 1 || abs(l.opacity - 0.45) < 0.001, "\(icon) has a layer at \(l.opacity)")
                let b = l.path.boundingBoxOfPath
                #expect(!b.isEmpty, "\(icon) has an empty layer")
                let slack = 0.5 / 24
                #expect(b.minX >= -slack && b.minY >= -slack && b.maxX <= 1 + slack && b.maxY <= 1 + slack, "\(icon) leaves its box: \(b)")
            }
        }
        let menu = MenuGlyph.clean
        #expect(menu.count == 1 && menu[0].opacity == 1, "the menu bar glyph is one tone")
        let b = menu[0].path.boundingBoxOfPath
        #expect(!b.isEmpty && b.minX >= 0 && b.minY >= 0 && b.maxX <= 1 && b.maxY <= 1)
    }

    /// The reader takes moves, lines, arcs and closes, and stops at anything else.
    @Test func pathDataReads() {
        let square = IconPath.path("M0 0 L24 0 L24 24 L0 24 Z", scale: 1.0 / 24)
        #expect(square.boundingBoxOfPath == CGRect(x: 0, y: 0, width: 1, height: 1))
        let disc = IconPath.path("M22 12 A12 12 10 0 360 Z")
        #expect(abs(disc.boundingBoxOfPath.width - 20) < 0.01 && abs(disc.boundingBoxOfPath.midX - 12) < 0.01)
        #expect(IconPath.path("M0 0 Lx 1").isEmpty == false, "a bad number ends the path where it stands")
    }

    /// No system symbol in oort clean's own interface. The only uses left are the sample icons of the dummy Macs and the
    /// renders, which stand in for other apps' own icons (SampleAppIcons.swift, the renderer's sampleIcon), and they
    /// stay pictures of another app, not oort clean's.
    @Test func noSystemSymbolsInTheInterface() throws {
        let allowed: Set<String> = ["Sources/OortCleanUI/Views/SampleAppIcons.swift", "Sources/oortclean-shots/main.swift"]
        let patterns = ["systemName:", "systemImage:", "systemSymbolName:", "symbolName:"]
        var found: [String] = []
        for top in ["Sources", "App"] {
            let base = Self.root.appendingPathComponent(top)
            guard let e = FileManager.default.enumerator(atPath: base.path) else { continue }
            for case let rel as String in e where rel.hasSuffix(".swift") {
                let path = top + "/" + rel
                let text = try String(contentsOf: base.appendingPathComponent(rel), encoding: .utf8)
                for (i, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
                where patterns.contains(where: { line.contains($0) }) {
                    if allowed.contains(path) { continue }
                    found.append("\(path):\(i + 1)")
                }
            }
        }
        #expect(found.isEmpty, "system symbols in the interface; draw an OortIcon instead (icons/README.md): \(found)")
        // The allowed files use them only for sample app icons.
        for path in allowed {
            let text = try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
            let n = text.components(separatedBy: "systemSymbolName:").count - 1
            #expect(n <= 1, "\(path) uses system symbols \(n) times; only its sample icon may")
            #expect(!text.contains("systemName:") && !text.contains("systemImage:"), "\(path) draws a system symbol in a view")
        }
    }
}
