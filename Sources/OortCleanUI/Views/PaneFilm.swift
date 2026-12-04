// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Frames of a clean's pane for the offscreen renders: the page at a fixed moment of its motion, with the Map's
// blocks where the animator has them at that moment. Draws only; it runs nothing.

import CoreGraphics
import SwiftUI

@MainActor public enum PaneFilm {
    /// The Map's size in the pane for a step, in the 1000 by 660 window.
    public static func mapSize(step: JunkModel.Step) -> CGSize {
        CGSize(width: 672, height: MapSection.mapHeight(CleanPaneState(step))) // off-scale: the page column in the window
    }

    /// The whole window at one moment.
    public static func view(_ app: AppModel, progress: Double?, dark: Bool) -> AnyView {
        AnyView(RootView(model: app)
            .environment(\.stillProgress, progress)
            .environment(\.colorScheme, dark ? .dark : .light)
            .drawnOffscreen())
    }
}
