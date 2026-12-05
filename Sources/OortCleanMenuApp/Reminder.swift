// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The low-disk reminder (docs/MENU-BAR.md): the one file allowed to name the notification API (scripts/budgets.tsv).
// It exists only while "Remind me when the disk is nearly full" is on: the menu bar part makes it then, so macOS asks
// for notifications only after the person turned the switch on. One notification per fall below the threshold
// (`LowDiskWatch`). Its buttons open the app at Junk, or at Junk ready with the Clean button in focus ("Clean junk",
// `ReminderAction`); nothing is cleaned until the person presses Clean there. The press reaches the app only as a
// link, which any app or web page could open too, so the link can never clean. A notification is never an offer of
// oort.

import AppKit
import OortCleanMenu
import UserNotifications

@MainActor
final class Reminder: NSObject, UNUserNotificationCenterDelegate {
    /// In the menu bar part's own preferences: whether this fall was already told, so a restart does not tell again.
    static let toldKey = "LowDiskTold"
    static let category = "low-disk"

    private let open: (String) -> Void
    /// Reads the free space and checks it again, once macOS has answered whether notifications may be shown.
    private let recheck: () -> Void
    private var watch: LowDiskWatch
    private var asked = false
    /// Nil until macOS answers. Until notifications are allowed nothing is checked, so a fall is never marked as
    /// told by a notification macOS would have dropped.
    private var allowed: Bool?

    init(open: @escaping (String) -> Void, recheck: @escaping () -> Void) {
        self.open = open
        self.recheck = recheck
        watch = LowDiskWatch(told: UserDefaults.standard.bool(forKey: Self.toldKey))
        super.init()
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let open = UNNotificationAction(identifier: ReminderAction.openJunk, title: ReminderText.button, options: [.foreground])
        let clean = UNNotificationAction(identifier: ReminderAction.cleanJunk, title: ReminderText.cleanButton, options: [.foreground])
        center.setNotificationCategories([UNNotificationCategory(identifier: Self.category, actions: [open, clean], intentIdentifiers: [])])
    }

    /// Asks macOS once whether notifications may be shown. Called only while the switch is on.
    func askOnce() {
        guard !asked else { return }
        asked = true
        // macOS shows its question the first time; later (after a log in) it answers with the person's choice.
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            Task { @MainActor in
                self.allowed = granted
                if granted { self.recheck() }
            }
        }
    }

    /// One reading of the free space against the threshold.
    func check(free: Int64, thresholdGB: Int) {
        guard allowed == true else { refreshAllowed(); return }
        let step = watch.check(free: free, threshold: Int64(thresholdGB) * 1_000_000_000)
        switch step {
        case .notify: post(free: free)
        case .recovered, .nothing: break
        }
        if step != .nothing { UserDefaults.standard.set(watch.told, forKey: Self.toldKey) }
    }

    /// The person may allow notifications later, in System Settings: read macOS's answer again, and check once it
    /// says yes. It only reads the setting; it never asks again.
    private func refreshAllowed() {
        guard asked else { return }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let yes = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
            Task { @MainActor in
                guard yes, self.allowed != true else { return }
                self.allowed = true
                self.recheck()
            }
        }
    }

    private func post(free: Int64) {
        let c = UNMutableNotificationContent()
        c.title = ReminderText.title
        c.body = ReminderText.body(free: free)
        c.categoryIdentifier = Self.category
        let r = UNNotificationRequest(identifier: "low-disk", content: c, trigger: nil)
        UNUserNotificationCenter.current().add(r) { _ in }
    }

    // A press opens the app at Junk, or at Junk ready ("Clean junk"). Nothing else happens: no clean, no new
    // notification, and the fall stays told.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let place = ReminderAction.place(for: response.actionIdentifier) else { return }
        await MainActor.run { self.open(place) }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
