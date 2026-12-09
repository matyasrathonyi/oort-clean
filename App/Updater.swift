// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The updater of the released app: Sparkle 2 with its standard window (docs/RELEASE.md, "Updates"). Its settings are
// in Info.plist (project.yml): checked once a day while the person leaves "Check for updates automatically" on, no
// system profile, and an update installed only when the person presses Install. Settings and the menu reach it
// through `Updates` (OortCleanUI), so the view code needs no Sparkle. The Dev build compiles none of this.
//
// Sparkle lets the app's preferences override Info.plist: a feed address written there (SUFeedURL) wins over the
// Info.plist one, and so does a system profile switched on. So the feed comes from this file through the delegate,
// any address in the preferences is removed at start, and the system profile is switched off at start with no key
// allowed in it.

#if !OORTCLEAN_DEV
import AppKit
import OortCleanUI
import Sparkle

@MainActor
final class Updater: NSObject, SPUUpdaterDelegate {
    /// The one feed. The same address as SUFeedURL in project.yml (BudgetsTests checks they agree).
    nonisolated static let feed = "https://oortclean.com/appcast.xml"

    private var controller: SPUStandardUpdaterController?
    private var observations: [NSKeyValueObservation] = []

    /// At launch, before the window shows: Settings shows the updater from its first frame, with nothing to press
    /// until Sparkle has started. Reads the preferences only; no Sparkle code runs.
    func prepare() {
        guard Updates.shared == nil else { return }
        let d = UserDefaults.standard
        Updates.shared = Updates(automatic: d.object(forKey: "SUEnableAutomaticChecks") as? Bool ?? true,
                                 lastChecked: d.object(forKey: "SULastCheckTime") as? Date)
    }

    /// Starts Sparkle once. Its first scheduled check comes later, by its own clock.
    func start() {
        guard controller == nil else { return }
        prepare()
        let c = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        controller = c
        let u = c.updater
        u.clearFeedURLFromUserDefaults()
        u.sendsSystemProfile = false
        u.automaticallyDownloadsUpdates = false
        c.startUpdater()
        guard let updates = Updates.shared else { return }
        updates.connect(setAutomatic: { u.automaticallyChecksForUpdates = $0 }, check: { c.checkForUpdates(nil) })
        refresh()
        // Sparkle says these change on the main thread.
        observations = [
            u.observe(\.canCheckForUpdates) { [weak self] _, _ in MainActor.assumeIsolated { self?.refresh() } },
            u.observe(\.automaticallyChecksForUpdates) { [weak self] _, _ in MainActor.assumeIsolated { self?.refresh() } },
            u.observe(\.sessionInProgress) { [weak self] _, _ in MainActor.assumeIsolated { self?.refresh() } },
        ]
    }

    private func refresh() {
        guard let u = controller?.updater else { return }
        Updates.shared?.refresh(automatic: u.automaticallyChecksForUpdates, canCheck: u.canCheckForUpdates,
                                lastChecked: u.lastUpdateCheckDate)
    }

    // MARK: SPUUpdaterDelegate

    func feedURLString(for updater: SPUUpdater) -> String? {
        #if OORTCLEAN_TEST_FEED
        // A test build only (scripts/release-local.sh --test-feed): the address release-local.sh wrote into this
        // copy's Info.plist before signing. A released binary is built without this condition, and
        // scripts/check-release.sh and scripts/budgets.sh fail one that has it.
        if let test = Bundle.main.object(forInfoDictionaryKey: "OortCleanTestFeed") as? String { return test }
        #endif
        return Self.feed
    }

    func allowedSystemProfileKeys(for updater: SPUUpdater) -> [String]? { [] }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        refresh()
    }
}
#endif
