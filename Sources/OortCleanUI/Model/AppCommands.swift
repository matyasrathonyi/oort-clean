// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The commands of the menu bar (docs/DESIGN.md section 9, "Interaction rules"): each tab with Command-1 to 3,
// Scan Again with Command-R, Find with Command-F where there is a search, Back with Command-[ and Escape. Each says
// when it applies, so its menu item is turned off when it does not. Nothing here removes anything.

import AppKit
import SwiftUI

extension AppModel {
    // MARK: Scan Again

    /// Whether the shown tab can read again now: not while it reads, nor during a clean.
    public var canRescan: Bool {
        // Settings has its own "Scan again"; Command-R acts on a tab that is shown.
        if settingsOpen { return false }
        // A view of the Details reads again on its own; a layer over the Overview (System Data, Tune up) has no scan.
        if tab == .overview, files.lens != nil { return !files.scanning && files.step == .none && files.offer == nil }
        if tab == .overview, systemData.isOpen || tuneUp.isOpen { return false }
        // Before a scan, or on an earlier run's result, it is the page's Scan: one scan for every tab.
        if needsScan(tab) { return !isScanning && junk.step == .none && apps.step == .none && files.step == .none }
        return switch tab {
        case .overview: canScanAgainOverview
        case .junk: junk.canScanAgain
        case .apps: apps.canLookAgain
        }
    }

    /// Whether the Overview's "Scan again" can read now: not while anything reads, nor while a clean or a removal runs.
    public var canScanAgainOverview: Bool { !isScanning && junk.step == .none && files.step == .none }

    /// True when a tab shows its state before a scan, or the result of an earlier run: its Scan reads every tab.
    public func needsScan(_ t: Tab) -> Bool {
        switch t {
        case .overview: !scanAsked
        case .junk: junk.phase == .idle || junk.savedAt != nil
        case .apps: apps.phase == .idle || apps.savedAt != nil
        }
    }

    /// Reads the shown tab again: the same as its own "Scan again" or "Look again", or its Scan.
    public func rescan() {
        guard canRescan else { return }
        if tab == .overview, files.lens != nil { Task { await files.scan() }; return }
        if needsScan(tab) { Task { await scan() }; return }
        switch tab {
        case .overview: Task { await scanAgain() }
        case .junk: Task { await junk.scan() }
        case .apps: Task { await apps.scan() }
        }
    }

    // MARK: Find

    /// Find applies where there is a search: Apps' list of apps, shown in its Details.
    public var canFind: Bool { !settingsOpen && tab == .apps && apps.open == nil && !apps.leftoversOpen && apps.step == .none }

    /// Command-F: opens Apps' Details if need be and puts the cursor in its search field.
    public func find() {
        guard canFind else { return }
        apps.detail = true
        apps.wantsSearchFocus = true
    }

    // MARK: Back

    /// The Map the Overview shows now: a view's Map with its files lit, the disk with a block in the exact list, or
    /// the Overview's own Map. Its trail is the one Back climbs.
    public var shownMap: MapModel { files.showsMap ? files.map : map }

    /// What Back (Command-[ and Escape) would close, one layer: nil when the tab is at its top layer.
    public var backTarget: String? {
        // Settings is one layer over the tab it was opened from.
        if settingsOpen { return "Settings" }
        func running(_ s: JunkModel.Step) -> Bool { s == .cleaning || s == .freeing }
        switch tab {
        case .overview:
            if running(junk.step) || running(files.step) { return nil }
            if case .confirming = junk.step { return "the list" }
            if case .confirming = files.step { return "the list" }
            if files.offer != nil { return "the offer" }
            if systemData.isOpen { return "System Data" }
            if tuneUp.isOpen { return "Tune up" }
            if shownMap.trail.count > 1 { return "the folder" }
            if files.lens != nil { return "the list" }
            return overview.detail ? "Details" : nil
        case .junk:
            if running(junk.step) { return nil }
            if case .confirming = junk.step { return "the list" }
            if junk.openRule != nil { return "the rule" }
            return junk.detail ? "Review" : nil
        case .apps:
            if running(apps.step) { return nil }
            if case .confirming = apps.step { return "the list" }
            if apps.open != nil { return "the app" }
            if apps.leftoversOpen { return "leftovers" }
            if apps.detail && !apps.search.isEmpty { return "the search" }
            return apps.detail ? "Details" : nil
        }
    }

    /// Goes back one layer in the shown tab: a review to where it came from, System Data or a rule to its stage, a
    /// zoomed Map up one level, an app's page to the grid, Details to the simple page. Nothing during a clean.
    public func back() {
        guard backTarget != nil else { return }
        if settingsOpen { closeSettings(); return }
        switch tab {
        case .overview:
            if case .confirming = junk.step { junk.cancel() }
            else if case .confirming = files.step { files.cancel() }
            else if files.offer != nil { files.closeOffer() }
            else if systemData.isOpen { systemData.close() }
            else if tuneUp.isOpen { tuneUp.close() }
            else if shownMap.trail.count > 1 { shownMap.zoomOut() }
            else if files.lens != nil { closeLens() }
            else { overview.detail = false }
        case .junk:
            if case .confirming = junk.step { junk.cancel() }
            else if junk.openRule != nil { junk.openRule = nil }
            else { junk.detail = false }
        case .apps:
            if case .confirming = apps.step { apps.cancel() }
            else if apps.open != nil { apps.closePage() }
            else if apps.leftoversOpen { apps.leftoversOpen = false }
            else if apps.detail && !apps.search.isEmpty { apps.search = "" }
            else { apps.detail = false }
        }
    }
}

/// The menu bar. Built here so the tests read the same items and key equivalents the app shows.
@MainActor public enum AppMenu {
    /// The receiver of the app's own commands (the app delegate).
    @MainActor @objc public protocol Target: AnyObject {
        func showSettings()
        func showTab(_ sender: NSMenuItem)
        func scanAgain(_ sender: Any?)
        func findInTab(_ sender: Any?)
        func goBack(_ sender: Any?)
        func checkForUpdates(_ sender: Any?)
    }

    /// The whole menu bar: the app, Edit, View, Window and Help menus with their standard items and shortcuts.
    public static func build(target: Target, appName: String = "oort clean") -> NSMenu {
        let main = NSMenu()

        let app = NSMenu(title: appName)
        app.addItem(withTitle: "About \(appName)", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(withTitle: "Check for Updates…", action: #selector(Target.checkForUpdates(_:)), keyEquivalent: "").target = target
        app.addItem(.separator())
        app.addItem(withTitle: "Settings…", action: #selector(Target.showSettings), keyEquivalent: ",").target = target
        app.addItem(.separator())
        let services = NSMenu(title: "Services")
        app.addItem(withTitle: "Services", action: nil, keyEquivalent: "").submenu = services
        NSApp?.servicesMenu = services
        app.addItem(.separator())
        app.addItem(withTitle: "Hide \(appName)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
            .keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(withTitle: appName, action: nil, keyEquivalent: "").submenu = app

        // Edit: the text field in Apps needs the standard editing commands; Select All ticks every row of a list.
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Find", action: #selector(Target.findInTab(_:)), keyEquivalent: "f").target = target
        main.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit

        // View: the tabs, Back, Scan Again, full screen.
        let view = NSMenu(title: "View")
        for (i, t) in Tab.allCases.enumerated() {
            let item = view.addItem(withTitle: t.title, action: #selector(Target.showTab(_:)), keyEquivalent: "\(i + 1)")
            item.tag = i
            item.target = target
        }
        view.addItem(.separator())
        view.addItem(withTitle: "Back", action: #selector(Target.goBack(_:)), keyEquivalent: "[").target = target
        view.addItem(withTitle: "Scan Again", action: #selector(Target.scanAgain(_:)), keyEquivalent: "r").target = target
        view.addItem(.separator())
        view.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
            .keyEquivalentModifierMask = [.command, .control]
        main.addItem(withTitle: "View", action: nil, keyEquivalent: "").submenu = view

        let win = NSMenu(title: "Window")
        win.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        win.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        win.addItem(.separator())
        win.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        win.addItem(.separator())
        win.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        main.addItem(withTitle: "Window", action: nil, keyEquivalent: "").submenu = win
        NSApp?.windowsMenu = win

        let help = NSMenu(title: "Help")
        main.addItem(withTitle: "Help", action: nil, keyEquivalent: "").submenu = help
        NSApp?.helpMenu = help
        return main
    }

    /// Whether one of the app's own items applies now; the delegate's `validateMenuItem` asks.
    public static func validate(_ item: NSMenuItem, model: AppModel?) -> Bool {
        // Off where there is no updater (the Dev build) and while a check or an update runs.
        if item.action == #selector(Target.checkForUpdates(_:)) { return Updates.shared?.canCheck ?? false }
        // Without a model (the rules did not load) none of the app's own commands has anything to act on.
        guard let model else { return ![#selector(Target.showSettings), #selector(Target.showTab(_:)), #selector(Target.scanAgain(_:)),
                                        #selector(Target.findInTab(_:)), #selector(Target.goBack(_:))].contains(item.action) }
        switch item.action {
        case #selector(Target.showTab(_:)):
            item.state = !model.settingsOpen && Tab.allCases.indices.contains(item.tag) && Tab.allCases[item.tag] == model.tab ? .on : .off
            return model.access.screen == .none
        case #selector(Target.scanAgain(_:)): return model.access.screen == .none && model.canRescan
        case #selector(Target.findInTab(_:)): return model.access.screen == .none && model.canFind
        case #selector(Target.goBack(_:)): return model.access.screen == .none && model.backTarget != nil
        case #selector(Target.showSettings): return model.access.screen == .none
        default: return true
        }
    }
}
