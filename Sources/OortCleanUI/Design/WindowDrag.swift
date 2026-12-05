// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The stage's header is the window's title bar (docs/DESIGN.md section 9): a drag there moves the window, and a
// double click does what the person chose in System Settings (zoom, minimise or nothing), as on a title bar. The
// title bar itself is only the sidebar panel's top strip (TrafficLights), so the stage's header takes its part.

import AppKit
import SwiftUI

/// A view behind a header that moves the window and answers a double click as a title bar does.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragAreaView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

final class DragAreaView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let w = window else { return }
        if event.clickCount == 2 {
            WindowDrag.doubleClick(w)
        } else {
            w.performDrag(with: event)
        }
    }
}

@MainActor enum WindowDrag {
    /// What a double click on a title bar does, as System Settings sets it: "Maximize" (zoom, the default),
    /// "Minimize" or "None".
    static var action: String {
        UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize"
    }

    static func doubleClick(_ w: NSWindow) {
        switch action {
        case "Minimize": w.performMiniaturize(nil)
        case "None": break
        default: w.performZoom(nil)
        }
    }
}
