// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The context menu of one block of a Map: a right click, a Control-click, a two-finger click, or VoiceOver's "show
// menu" on a block. Every block gets it, at any depth, on every page with a Map, so a right click never does nothing.
// "Remove" comes first and opens the page's one removal flow; the rest are the items every row with a path offers for
// a row, with the same names. A block that must not go keeps "Remove", disabled.

import AppKit
import Foundation

public struct MapMenu {
    /// The item names, in the menu's order. "Remove" is the word the lists of the person's own files use for removing.
    public static let remove = "Remove"
    public static let quickLook = "Quick Look"
    public static let showInFinder = "Show in Finder"
    public static let copyPath = "Copy Path"
    public static let neverTouch = "Never Touch This"
    public static let titles = [remove, quickLook, showInFinder, copyPath, neverTouch]

    /// The file or folder the block stands for. Nil for a block that is not one place on disk ("Smaller files", a
    /// group, System Data): then only the menu's items show, all disabled.
    public var path: String?
    /// True when "Remove" may open the removal flow for this block.
    public var canRemove: Bool
    /// Opens the page's removal flow with exactly this block's path.
    public var remove: @MainActor () -> Void
    /// True when the block may join the keep list (it is not on it already).
    public var canNeverTouch: Bool
    public var neverTouch: @MainActor () -> Void

    public init(path: String?, canRemove: Bool, remove: @escaping @MainActor () -> Void = {}, canNeverTouch: Bool = false,
                neverTouch: @escaping @MainActor () -> Void = {}) {
        self.path = path; self.canRemove = canRemove && path != nil; self.remove = remove
        self.canNeverTouch = canNeverTouch && path != nil; self.neverTouch = neverTouch
    }

    /// A block that is not one place on disk.
    @MainActor public static var none: MapMenu { MapMenu(path: nil, canRemove: false) }

    /// Each item with whether it can be chosen now, in the menu's order.
    public var states: [(title: String, enabled: Bool)] {
        [(Self.remove, canRemove), (Self.quickLook, path != nil), (Self.showInFinder, path != nil), (Self.copyPath, path != nil),
         (Self.neverTouch, canNeverTouch)]
    }

    /// Puts the path on the pasteboard, as a row's "Copy Path" does.
    @MainActor public func copy() {
        guard let path else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
    }

    /// Shows the place in the Finder, as a row's "Show in Finder" does.
    @MainActor public func reveal() {
        guard let path else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}
