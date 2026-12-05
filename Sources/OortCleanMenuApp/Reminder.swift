// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The low-disk reminder (docs/MENU-BAR.md): the one file allowed to name the notification API (scripts/budgets.tsv).
// It exists only while "Remind me when the disk is nearly full" is on: the menu bar part makes it then, so macOS asks
// for notifications only after the person turned the switch on. One notification per fall below the threshold
// (`LowDiskWatch`). Its button opens the app at Junk; nothing is cleaned until the person presses Clean there. A
// notification is never an offer of oort.

import AppKit
import OortCleanMenu
import UserNotifications

@MainActor
final class Reminder: NSObject, UNUserNotificationCenterDelegate {
    /// In the menu bar part's own preferences: whether this fall was already told, so a restart does not tell again.
    static let toldKey = "LowDiskTold"
    static let category = "low-disk"
    static let openJunk = "open-junk"

    private let open: (String) -> Void
    private var watch: LowDiskWatch
    private var asked = false

    init(open: @escaping (String) -> Void) {
        self.open = open
        watch = LowDiskWatch(told: UserDefaults.standard.bool(forKey: Self.toldKey))
        super.init()
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let action = UNNotificationAction(identifier: Self.openJunk, title: ReminderText.button, options: [.foreground])
        center.setNotificationCategories([UNNotificationCategory(identifier: Self.category, actions: [action], intentIdentifiers: [])])
    }

    /// Asks macOS once whether notifications may be shown. Called only while the switch is on.
    func askOnce() {
        guard !asked else { return }
        asked = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// One reading of the free space against the threshold.
    func check(free: Int64, thresholdGB: Int) {
        let step = watch.check(free: free, threshold: Int64(thresholdGB) * 1_000_000_000)
        switch step {
        case .notify: post(free: free)
        case .recovered, .nothing: break
        }
        if step != .nothing { UserDefaults.standard.set(watch.told, forKey: Self.toldKey) }
    }

    private func post(free: Int64) {
        let c = UNMutableNotificationContent()
        c.title = ReminderText.title
        c.body = ReminderText.body(free: free)
        c.categoryIdentifier = Self.category
        let r = UNNotificationRequest(identifier: "low-disk", content: c, trigger: nil)
        UNUserNotificationCenter.current().add(r) { _ in }
    }

    // The button and a press on the notification both open the app at Junk. Nothing else happens.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let dismissed = response.actionIdentifier == UNNotificationDismissActionIdentifier
        Task { @MainActor in
            if !dismissed { self.open("junk") }
            completionHandler()
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
