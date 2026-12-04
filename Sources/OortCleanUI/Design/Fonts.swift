// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import CoreText
import Foundation
import SwiftUI

/// Funnel Display, bundled unmodified with its SIL Open Font License 1.1 next to it (Resources/OFL-FunnelDisplay.txt).
/// The licence allows bundling the font with software; it stays under the OFL.
public enum Fonts {
    public static let displayFamily = "Funnel Display"

    /// Registers the bundled font for this process. Call once, before any view draws. Safe to call again.
    public static func register() {
        guard let url = Bundle.module.url(forResource: "FunnelDisplay", withExtension: "woff2") else { return }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }

    /// True when Funnel Display is registered and found.
    public static var displayAvailable: Bool { displayCTFont(size: 13) != nil }

    /// Funnel Display Bold, or the system font in bold when it is not registered.
    public static func display(size: CGFloat) -> Font {
        if let ct = displayCTFont(size: size) { return Font(ct) }
        return .system(size: size, weight: .bold)
    }

    static func displayCTFont(size: CGFloat) -> CTFont? {
        let d = CTFontDescriptorCreateWithAttributes([
            kCTFontFamilyNameAttribute: displayFamily,
            kCTFontStyleNameAttribute: "Bold",
        ] as CFDictionary)
        let font = CTFontCreateWithFontDescriptor(d, size, nil)
        // Core Text silently substitutes another face when the family is missing.
        return CTFontCopyFamilyName(font) as String == displayFamily ? font : nil
    }
}
