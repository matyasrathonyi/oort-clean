// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The icon library's contact sheet (`oortclean-shots <folder> --icons-only`): every mark at 16 and 24 pt and its
// 16 pt pixels at four times, light and dark, drawn at 1x by the library itself; the menu bar glyph on light and
// dark bars. Marks drawn for oort clean are labelled "new".

import AppKit
import OortCleanMenu
import OortCleanUI
import SwiftUI

/// The mark drawn into a `side` by `side` pixel bitmap at 1x, in one colour.
func iconPixels(_ layers: [IconLayer], side: Int, color: CGColor) -> CGImage? {
    guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    ctx.translateBy(x: 0, y: CGFloat(side))
    ctx.scaleBy(x: 1, y: -1)
    IconPath.draw(layers, in: ctx, rect: CGRect(x: 0, y: 0, width: side, height: side), color: color)
    return ctx.makeImage()
}

func cgColor(_ hex: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

struct IconSheetCell: View {
    var name: String
    var isNew: Bool
    var layers: [IconLayer]
    var ink: UInt32
    var big: AnyView
    var small: AnyView

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 12) {
                small
                big
                if let px = iconPixels(layers, side: 16, color: cgColor(ink)) {
                    Image(decorative: px, scale: 1).interpolation(.none).resizable().frame(width: 64, height: 64)
                }
            }
            .frame(height: 64)
            HStack(spacing: 4) {
                Text(name).font(.system(size: 11))
                if isNew { Text("new").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.orange) }
            }
        }
        .frame(width: 150, alignment: .leading)
    }
}

@MainActor func iconSheets() -> [(name: String, dark: Bool, view: AnyView)] {
    [false, true].map { dark in
        let ink = dark ? Palette.text.dark : Palette.text.light
        let cols = 6
        let all = OortIcon.allCases
        let rows = stride(from: 0, to: all.count, by: cols).map { Array(all[$0 ..< min($0 + cols, all.count)]) }
        let sheet: some View = VStack(alignment: .leading, spacing: 14) {
            Text("oort clean icon library: each mark at 16 pt, 24 pt, and its 16 pt pixels at 4x (drawn at 1x)")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.secondaryText)
            ForEach(rows.indices, id: \.self) { r in
                HStack(alignment: .top, spacing: 10) {
                    ForEach(rows[r], id: \.self) { icon in
                        IconSheetCell(name: icon.rawValue, isNew: OortIcon.newInClean.contains(icon), layers: icon.layers, ink: ink,
                                      big: AnyView(Icon(icon, size: 24 / 1.4)), small: AnyView(Icon(icon, size: 16 / 1.4)))
                    }
                }
            }
            Text("Menu bar: menubar-clean (new), 16 pt, on a light and a dark bar, and its pixels at 4x")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.secondaryText).padding(.top, 8)
            HStack(spacing: 16) {
                ForEach([(0xECECEC, 0x1D1D1F), (0x3A3A3C, 0xF2F2F3), (0x6E9CD8, 0x000000)] as [(UInt32, UInt32)], id: \.0) { bar, glyph in
                    HStack(spacing: 12) {
                        if let px = iconPixels(MenuGlyph.clean, side: 16, color: cgColor(glyph)) {
                            Image(decorative: px, scale: 1).interpolation(.none)
                            Image(decorative: px, scale: 1).interpolation(.none).resizable().frame(width: 64, height: 64)
                        }
                    }
                    .padding(8)
                    .background(Color(cgColor: cgColor(bar)))
                }
            }
        }
        .foregroundStyle(Palette.text)
        .padding(16)
        .frame(width: 1000, alignment: .leading)
        .background(Palette.windowGround)
        return (name: "icons-contact-sheet-\(dark ? "dark" : "light")", dark: dark, view: AnyView(sheet))
    }
}
