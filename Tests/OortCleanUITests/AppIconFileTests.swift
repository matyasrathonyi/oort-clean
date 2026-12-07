// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The app's icon (docs/DESIGN.md, "Icons"; icons/README.md): both apps and both menu bar parts name it in project.yml
// and copy it, and each .icns holds one image per pixel size in a form macOS draws. scripts/budgets.sh checks the
// built bundle: its Info.plist names the icon and the file is in Contents/Resources.

import AppKit
import Foundation
import Testing

@Suite struct AppIconFileTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// The lines of one target in project.yml, from its name to the next target.
    func target(_ name: String) throws -> String {
        let yml = try String(contentsOf: Self.root.appendingPathComponent("project.yml"), encoding: .utf8)
        let lines = yml.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let targets = try #require(lines.firstIndex(of: "targets:"))
        let start = try #require(lines[targets...].firstIndex(of: "  \(name):"))
        let end = lines[(start + 1)...].firstIndex { $0.hasPrefix("  ") && !$0.hasPrefix("   ") } ?? lines.count
        return lines[start..<end].joined(separator: "\n")
    }

    @Test func everyTargetNamesAndCopiesItsIcon() throws {
        for app in ["OortClean", "OortCleanDevApp"] {
            let t = try target(app)
            #expect(t.contains("- path: icons/app/AppIcon.icns\n        buildPhase: resources"), "\(app) copies no AppIcon.icns")
            #expect(t.contains("CFBundleIconFile: AppIcon"), "\(app)'s Info.plist names no icon")
        }
        let menu = try target("OortCleanMenu")
        #expect(menu.contains("- path: icons/app/MenuIcon.icns\n        buildPhase: resources"))
        #expect(menu.contains("CFBundleIconFile: MenuIcon"))
        // The Dev build's menu bar part takes the same Info.plist keys through the anchor.
        let menuDev = try target("OortCleanMenuDev")
        #expect(menuDev.contains("- path: icons/app/MenuIcon.icns\n        buildPhase: resources"))
        #expect(menuDev.contains("<<: *menuInfo"))
    }

    /// (type, pixel width, is PNG) of each image in an .icns file.
    func entries(_ file: String) throws -> [(String, Int, Bool)] {
        let b = [UInt8](try Data(contentsOf: Self.root.appendingPathComponent(file)))
        #expect(Array(b[0..<4]) == Array("icns".utf8))
        func u32(_ i: Int) -> Int { Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3]) }
        #expect(u32(4) == b.count)
        var out: [(String, Int, Bool)] = [], i = 8
        while i + 8 <= b.count {
            let type = String(decoding: b[i..<(i + 4)], as: UTF8.self), n = u32(i + 4)
            let png = Array(b[(i + 8)..<(i + 16)]) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
            out.append((type, png ? u32(i + 24) : (type == "ic04" ? 16 : 0), png))
            #expect(n >= 8)
            i += max(n, 8)
        }
        return out
    }

    @Test func oneImagePerSizeInAFormMacOSDraws() throws {
        for (file, sizes) in [("icons/app/AppIcon.icns", [16, 32, 64, 128, 256, 1024]), ("icons/app/MenuIcon.icns", [16, 32, 64, 128])] {
            let e = try entries(file)
            #expect(e.map(\.1) == sizes, "\(file): \(e)")
            for (type, px, png) in e {
                // 16 px is the run-length ARGB form (a PNG there draws as noise); every other size is a PNG.
                #expect(type == "ic04" ? !png : png, "\(file): \(type) at \(px) px")
            }
            // AppKit reads it, with the largest image at its full size.
            let image = try #require(NSImage(contentsOf: Self.root.appendingPathComponent(file)))
            #expect(image.representations.map(\.pixelsWide).max() == sizes.max())
        }
    }
}
