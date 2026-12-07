// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The icon library (docs/DESIGN.md, "Icons"; icons/README.md): oort clean draws its own interface with the marks of
// the oort icon set, never with system symbols. `Icon` is the view; `OortIcon.image(size:)` is the same mark as an
// AppKit template image. Both draw through `IconPath`, from path data compiled into the binary.

import AppKit
import OortCleanMenu
import SwiftUI

extension OortIcon {
    /// The mark's layers on a unit square, back to front: read from its path data on first use and kept.
    public var layers: [IconLayer] { IconStore.shared.layers(self) }

    /// The bounds of the mark's ink on the unit square.
    public var ink: CGRect { IconStore.shared.ink(self) }

    /// The mark as a template image, `size` points square: AppKit colours it like a symbol, and the back layer keeps
    /// the set's second tone as alpha.
    @MainActor public func image(size: CGFloat, accessibilityDescription: String? = nil) -> NSImage {
        let layers = layers, ink = ink
        let img = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            // The ink centred in the image, as `Icon` centres it in its frame, so an image view centres the ink.
            let r = rect.offsetBy(dx: (0.5 - ink.midX) * rect.width, dy: (0.5 - ink.midY) * rect.height)
            IconPath.draw(layers, in: ctx, rect: r, color: CGColor(gray: 0, alpha: 1))
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = accessibilityDescription
        return img
    }
}

/// The parsed marks. Every mark is read at most once, when it is first drawn; nothing is read at launch.
final class IconStore: @unchecked Sendable {
    static let shared = IconStore()
    private let lock = NSLock()
    private var cache: [OortIcon: [IconLayer]] = [:]
    private var inks: [OortIcon: CGRect] = [:]

    func layers(_ icon: OortIcon) -> [IconLayer] {
        lock.lock()
        defer { lock.unlock() }
        if let l = cache[icon] { return l }
        let l = IconPath.layers(icon.data, grid: 24)
        cache[icon] = l
        return l
    }

    func ink(_ icon: OortIcon) -> CGRect {
        lock.lock()
        if let r = inks[icon] { lock.unlock(); return r }
        lock.unlock()
        let r = layers(icon).reduce(CGRect.null) { $0.union($1.path.boundingBoxOfPath) }
        lock.lock(); inks[icon] = r; lock.unlock()
        return r
    }
}

/// A mark of the set as a view. It takes the foreground style like text; the back layer of a two-layer mark is that
/// style at the set's second tone. `size` is the size of the text it stands with, the size a system symbol took. The mark
/// is drawn `size * 1.4` square, as oort draws an 18 pt mark beside 13 pt text, so its ink matches the symbol's. In the
/// layout it takes what a symbol takes: its ink's width, and `size` in height, centred on the mark, so a mark set
/// against an edge sits with its ink on that edge as the symbol did, and nothing around it moves.
public struct Icon: View {
    var icon: OortIcon
    var size: CGFloat

    public init(_ icon: OortIcon, size: CGFloat) {
        self.icon = icon
        self.size = size
    }

    /// The side of the view for a text size.
    public static func box(_ size: CGFloat) -> CGFloat { MarkBesideText.box(size) }

    public var body: some View {
        let layers = icon.layers
        let box = Self.box(size), ink = icon.ink
        ZStack {
            ForEach(layers.indices, id: \.self) { i in
                IconShape(layer: layers[i]).opacity(layers[i].opacity)
            }
        }
        .frame(width: box, height: box)
        // The ink's centre on the frame's centre, across and down: a mark whose ink is not centred on its grid is
        // still centred by its frame, so it sits on the capitals' middle beside text (MarkText.swift).
        .offset(x: (0.5 - ink.midX) * box, y: (0.5 - ink.midY) * box)
        .frame(width: ink.width * box, height: size)
    }
}

/// One layer of a mark, scaled to the rectangle it is given.
struct IconShape: Shape {
    var layer: IconLayer

    func path(in rect: CGRect) -> Path {
        Path(layer.path).applying(CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: rect.width, y: rect.height))
    }
}

/// Template images of the marks for AppKit views, made once per mark and size.
@MainActor public enum IconImages {
    private static var cache: [String: NSImage] = [:]

    /// The mark for the text size `size` beside it, in a box of `Icon.box(size)`.
    public static func image(_ icon: OortIcon, size: CGFloat) -> NSImage {
        let key = "\(icon.rawValue)@\(size)"
        if let i = cache[key] { return i }
        let i = icon.image(size: Icon.box(size))
        cache[key] = i
        return i
    }
}
