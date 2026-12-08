// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The main window's size belongs to the person (docs/DESIGN.md section 8). Content never sizes the window: not a tab,
// not a step of a clean, not a list that grows. The hosting view takes no size from its SwiftUI content; the window
// has a default size, a least size at which every stage still shows its headline, its picture and its buttons, and
// remembers the size and place the person set. It never reaches past the screen's visible frame by itself.

import AppKit
import SwiftUI

@MainActor public enum WindowShell {
    /// The name the window's frame is saved under. Builds before PR 30 saved under "main" a frame their content
    /// could have grown to most of the screen; a new name leaves those frames unread, so the window opens at the
    /// default once.
    public static let autosaveName = "main-2"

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
        let restored = restore && w.setFrameUsingName(autosaveName)
        // A saved frame larger than the screen it opens on is not the person's choice for this screen: the default.
        if !restored || visible.map({ !keepsSaved(w.frame, visible: $0) }) == true {
            w.setContentSize(size)
            w.center()
        }
        clampToScreen(w, screen: screen)
        TrafficLights.follow(w)
        return w
    }

    /// Whether a saved frame is used: only when it fits the screen it opens on. A larger one came from another screen
    /// or an older build, and the window opens at the default, centred, instead.
    public static func keepsSaved(_ frame: NSRect, visible: NSRect) -> Bool {
        frame.width <= visible.width + 1 && frame.height <= visible.height + 1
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

    /// Puts the window back inside its screen's visible frame, `margin` in from its edges: at launch, and when the
    /// screen or its Dock changes.
    public static func clampToScreen(_ w: NSWindow, screen: NSScreen? = nil, margin: CGFloat = 0) {
        guard let full = (w.screen ?? screen ?? NSScreen.main)?.visibleFrame, !w.styleMask.contains(.fullScreen) else { return }
        let visible = full.insetBy(dx: min(margin, full.width / 4), dy: min(margin, full.height / 4))
        let least = w.frameRect(forContentRect: NSRect(origin: .zero, size: w.contentMinSize)).size
        let f = clamp(w.frame, to: visible, least: least)
        if f != w.frame { w.setFrame(f, display: true) }
    }

    /// Keeps `w` inside the visible frame when the screens change (a display unplugged, the Dock moved or resized)
    /// or the window moves to another screen. The returned tokens live as long as the window.
    public static func followScreens(_ w: NSWindow, margin: CGFloat = 0) -> [NSObjectProtocol] {
        let nc = NotificationCenter.default
        let again: @Sendable (Notification) -> Void = { [weak w] _ in
            MainActor.assumeIsolated { if let w { clampToScreen(w, margin: margin) } }
        }
        return [nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main, using: again),
                nc.addObserver(forName: NSWindow.didChangeScreenNotification, object: w, queue: .main, using: again)]
    }
}

/// The close, minimise and zoom buttons sit inside the sidebar's panel, at its top left, the same distance from its
/// top and left edges (the owner, 2026-12-05: "the traffic lights should be inside the inner thing"). They stay the
/// system's own buttons, only moved: hover shows their symbols, they dim when the window is not key, full screen
/// takes them away as usual, and they mirror in a right-to-left layout. AppKit lays them out again on a resize, a key
/// change, full screen, an appearance change and a change of the window's title; each time they are put back, before
/// the frame is drawn.
///
/// A title change runs AppKit's own placing of the three buttons twice, one button after the other, and a button
/// moved back from inside that pass can be moved again by it: on macOS 27.2 the zoom button, the last one AppKit
/// places, kept AppKit's place (11 pt higher, 5 pt left) until the next key change. So a move made by AppKit is
/// answered twice: at once, and once more when AppKit's pass has returned.
@MainActor public enum TrafficLights {
    /// The sidebar panel's inset from the window's edges (RootView's padding around the sidebar).
    public static let panelInset: CGFloat = Space.xs
    /// The buttons' inset from the panel's top and left edges.
    public static let inset: CGFloat = Space.s
    /// The distance from one button's left edge to the next one's, as macOS draws them.
    public static let pitch: CGFloat = 20
    /// A button's side, as macOS draws them (read from the buttons when there are any).
    public static let side: CGFloat = 14
    static let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]

    /// The middle of the buttons' row, from the window's top: where a sidebar header's line would be.
    public static var rowMiddle: CGFloat { panelInset + inset + side / 2 }
    /// Where the controls of the panel's top strip may start, from the window's leading edge: after the third button.
    public static var afterButtons: CGFloat { panelInset + inset + 2 * pitch + side + Space.xs }

    /// Moves the buttons into the panel. Nothing in full screen, where the system shows them in the menu bar's strip.
    public static func place(_ w: NSWindow) {
        // Moving a button posts its frame change, which calls this again: one placing at a time.
        let id = ObjectIdentifier(w)
        guard !w.styleMask.contains(.fullScreen), !placing.contains(id) else { return }
        placing.insert(id)
        defer { placing.remove(id) }
        let buttons = kinds.compactMap { w.standardWindowButton($0) }
        guard let first = buttons.first, let bar = first.superview, let container = bar.superview else { return }
        let size = first.frame.size
        let top = panelInset + inset
        // The title bar is only the panel's top strip, as low as the buttons and their inset need: the stage's top is
        // the page's, so a click there reaches the page's controls.
        let height = top + size.height + inset
        let width = min(w.frame.width, panelInset + Size.pane)
        let wFrame = w.frame
        let rtl = w.windowTitlebarLayoutDirection == .rightToLeft
        let want = NSRect(x: rtl ? wFrame.width - width : 0, y: wFrame.height - height, width: width, height: height)
        if container.frame != want { container.frame = want }
        if bar.frame != container.bounds { bar.frame = container.bounds }
        for (i, b) in buttons.enumerated() {
            let x = rtl ? width - top - size.width - CGFloat(i) * pitch : top + CGFloat(i) * pitch
            let origin = NSPoint(x: x, y: bar.isFlipped ? top : bar.bounds.height - top - size.height)
            if b.frame.origin != origin { b.setFrameOrigin(origin) }
        }
    }

    private static var placing: Set<ObjectIdentifier> = []
    private static var soon: Set<ObjectIdentifier> = []

    /// Places the buttons once more when the code that runs now has returned: after AppKit's own pass, before the run
    /// loop draws the window. One such placing at a time per window.
    static func placeSoon(_ w: NSWindow) {
        let id = ObjectIdentifier(w)
        guard soon.insert(id).inserted else { return }
        // A run loop block, not the main queue: it runs in this turn of the run loop, before the window is drawn.
        let main = CFRunLoopGetMain()
        CFRunLoopPerformBlock(main, CFRunLoopMode.commonModes.rawValue) { [weak w] in
            MainActor.assumeIsolated {
                soon.remove(id)
                if let w { place(w) }
            }
        }
        CFRunLoopWakeUp(main)
    }

    /// Keeps the buttons in the panel for the window's life.
    public static func follow(_ w: NSWindow) {
        place(w)
        let keeper = Keeper(window: w)
        objc_setAssociatedObject(w, &Keeper.key, keeper, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    private final class Keeper: NSObject {
        nonisolated(unsafe) static var key: UInt8 = 0
        weak var window: NSWindow?
        private var tokens: [NSObjectProtocol] = []
        private var appearance: NSKeyValueObservation?

        @MainActor init(window: NSWindow) {
            self.window = window
            super.init()
            let nc = NotificationCenter.default
            let again: @Sendable (Notification) -> Void = { [weak window] _ in
                MainActor.assumeIsolated { if let window { TrafficLights.place(window) } }
            }
            let names: [Notification.Name] = [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification,
                                              NSWindow.didExitFullScreenNotification, NSWindow.didBecomeKeyNotification,
                                              NSWindow.didResignKeyNotification, NSWindow.didBecomeMainNotification,
                                              NSWindow.didResignMainNotification, NSWindow.didChangeScreenNotification,
                                              NSWindow.didChangeOcclusionStateNotification]
            tokens = names.map { nc.addObserver(forName: $0, object: window, queue: nil, using: again) }
            // AppKit lays the buttons out again by itself (a title change, a title bar layout pass): put them back as
            // soon as one moves, and once more when AppKit's pass is over, which may move them after the first answer.
            let moved: @Sendable (Notification) -> Void = { [weak window] _ in
                MainActor.assumeIsolated {
                    guard let window else { return }
                    TrafficLights.place(window)
                    TrafficLights.placeSoon(window)
                }
            }
            for k in TrafficLights.kinds {
                guard let b = window.standardWindowButton(k) else { continue }
                b.postsFrameChangedNotifications = true
                tokens.append(nc.addObserver(forName: NSView.frameDidChangeNotification, object: b, queue: nil, using: moved))
            }
            appearance = window.observe(\.effectiveAppearance) { w, _ in
                MainActor.assumeIsolated { TrafficLights.place(w) }
            }
        }

        deinit {
            for t in tokens { NotificationCenter.default.removeObserver(t) }
        }
    }
}
