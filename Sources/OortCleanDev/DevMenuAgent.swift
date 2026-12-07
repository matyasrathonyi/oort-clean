// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The Dev build's menu bar part after a rebuild (docs/DEV.md, docs/MENU-BAR.md "After an update"). In Real mode the
// app's own launch step does it (`SettingsModel.menuAgentAtLaunch`). Dummy mode keeps its switches in memory, so that
// step sees them off; but the Dev build's menu bar part is a real process that reads the Dev build's own preferences.
// So in dummy mode, when those preferences have a menu bar switch on, the same step runs once on them. It reads the
// preferences and never writes them; it registers only what the person already turned on in Real mode.

import Foundation
import OortCleanCore
import OortCleanUI

public enum DevMenuAgent {
    /// Once, at the Dev app's launch in dummy mode.
    @MainActor
    public static func atLaunch(bundleId: String) async {
        let prefs = PreferenceStore.app
        guard prefs.get(Prefs.menuBar) || prefs.get(Prefs.lowDiskReminder) else { return }
        let out = await MenuAgentControl.live(appBundleId: bundleId).atLaunch { try? await Task.sleep(for: .seconds($0)) }
        devLog.log("menu bar part at launch: \(String(describing: out), privacy: .public)")
    }
}
