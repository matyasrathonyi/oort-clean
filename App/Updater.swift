// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The updater of the released app: Sparkle 2 with its standard window (docs/RELEASE.md, "Updates"). Its settings are
// in Info.plist (project.yml): the signed feed at https://oortclean.com/appcast.xml, checked once a day while the
// person leaves "Check for updates automatically" on, no system profile, and an update installed only when the
// person presses Install. Settings and the menu reach it through `Updates` (OortCleanUI), so the view code needs no
// Sparkle. The Dev build compiles none of this.

#if !OORTCLEAN_DEV
import AppKit
import OortCleanUI
import Sparkle

@MainActor
final class Updater {
    private var controller: SPUStandardUpdaterController?

    /// Starts Sparkle once. Its first scheduled check comes later, by its own clock.
    func start() {
        guard controller == nil else { return }
        let c = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        controller = c
        let u = c.updater
        Updates.shared = Updates(
            automatic: u.automaticallyChecksForUpdates,
            setAutomatic: { u.automaticallyChecksForUpdates = $0 },
            canCheck: { u.canCheckForUpdates },
            lastChecked: { u.lastUpdateCheckDate },
            check: { c.checkForUpdates(nil) })
    }
}
#endif
