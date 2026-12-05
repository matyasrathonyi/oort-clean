// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The main window's size belongs to the person (docs/DESIGN.md section 8). Content never sizes the window: not a tab,
// not a step of a clean, not a list that grows. The hosting view takes no size from its SwiftUI content; the window
// has a default size, a least size at which every stage still shows its headline, its picture and its buttons, and
// remembers the size and place the person set. It never reaches past the screen's visible frame by itself.

import AppKit
import SwiftUI

@MainActor public enum WindowShell {
    /// The name the window's frame is saved under.
    public static let autosaveName = "main"

    /// The SwiftUI content in a hosting view that passes no size to the window. With the default options the
    /// content's least size became the window's least size, and a long list made the window taller than the screen.
    public static func host<V: View>(_ root: V) -> NSHostingView<V> {
        let h = NSHostingView(rootView: root)
        h.sizingOptions = []
        return h
    }

    /// The main window, sized and placed: the saved frame when there is one, else the default size, centred; either
    /// way inside the screen's visible frame.
    public static func makeWindow(content: NSView, screen: NSScreen? = NSScreen.main, restore: Bool = true) -> NSWindow {
        let visible = screen?.visibleFrame
        let size = visible.map { defaultSize(in: $0) } ?? Size.window
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.contentMinSize = Size.windowMin
        w.contentView = content
        w.setFrameAutosaveName(autosaveName)
        if !(restore && w.setFrameUsingName(autosaveName)) { w.center() }
        clampToScreen(w)
        return w
    }

    /// The default size, made smaller only when the screen is.
    public static func defaultSize(in visible: NSRect) -> CGSize {
        CGSize(width: max(Size.windowMin.width, min(Size.window.width, visible.width)),
               height: max(Size.windowMin.height, min(Size.window.height, visible.height)))
    }

    /// `frame` moved, and if need be made smaller, so it lies inside `visible`; never smaller than `least`.
    public static func clamp(_ frame: NSRect, to visible: NSRect, least: CGSize) -> NSRect {
        var f = frame
        f.size.width = max(least.width, min(f.width, visible.width))
        f.size.height = max(least.height, min(f.height, visible.height))
        f.origin.x = min(max(f.minX, visible.minX), max(visible.minX, visible.maxX - f.width))
        f.origin.y = min(max(f.minY, visible.minY), max(visible.minY, visible.maxY - f.height))
        return f
    }

    /// Puts the window back inside its screen's visible frame: at launch, and when the screen or its Dock changes.
    public static func clampToScreen(_ w: NSWindow) {
        guard let visible = (w.screen ?? NSScreen.main)?.visibleFrame, !w.styleMask.contains(.fullScreen) else { return }
        let least = w.frameRect(forContentRect: NSRect(origin: .zero, size: w.contentMinSize)).size
        let f = clamp(w.frame, to: visible, least: least)
        if f != w.frame { w.setFrame(f, display: true) }
    }

    /// Keeps `w` inside the visible frame when the screens change (a display unplugged, the Dock moved or resized)
    /// or the window moves to another screen. The returned tokens live as long as the window.
    public static func followScreens(_ w: NSWindow) -> [NSObjectProtocol] {
        let nc = NotificationCenter.default
        let again: @Sendable (Notification) -> Void = { [weak w] _ in
            MainActor.assumeIsolated { if let w { clampToScreen(w) } }
        }
        return [nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main, using: again),
                nc.addObserver(forName: NSWindow.didChangeScreenNotification, object: w, queue: .main, using: again)]
    }
}
