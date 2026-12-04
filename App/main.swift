// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The AppKit shell: one window with the SwiftUI content. No menu bar item, no login item, no helper.

import AppKit
import OortCleanCore
import OortCleanUI
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow?
    var model: AppModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        LaunchMarks.mark("did finish launching")
        // Never download a cloud-only file while reading the disk.
        try? forbidCloudDownloads()
        raiseOpenFileLimit()
        Fonts.register()
        buildMenu()

        let content: NSView
        do {
            let services = try Services.live(openSettings: { url in
                Task { @MainActor in NSWorkspace.shared.open(url) }
            })
            let model = AppModel(services: services)
            self.model = model
            // "Choose a folder" in Files: the system's own open panel, only when the person presses it.
            model.files.openPanel = { @MainActor at in
                let p = NSOpenPanel()
                p.canChooseDirectories = true
                p.canChooseFiles = false
                p.allowsMultipleSelection = false
                p.canCreateDirectories = false
                if let at { p.directoryURL = URL(fileURLWithPath: at, isDirectory: true) }
                p.prompt = "Look at this folder"
                p.message = "oort clean reads only the folder you choose."
                let url: URL? = await withCheckedContinuation { c in p.begin { r in c.resume(returning: r == .OK ? p.url : nil) } }
                guard let url else { return nil }
                // Made from the panel's own URL, so the next launch re-opens the folder without asking again.
                let b = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
                return ChosenFolder(path: url.path, bookmark: b, scoped: b != nil)
            }
            // The saved Map is read while the window is built.
            model.overview.begin()
            content = NSHostingView(rootView: RootView(model: model))
            Task { await model.start() }
        } catch {
            // The rules or the deny list did not load: nothing can be removed, and the window says so.
            content = NSHostingView(rootView: Text(verbatim: "The rules could not be loaded. Nothing will be removed. \(error)")
                .padding(Space.xxl))
        }

        let w = NSWindow(contentRect: NSRect(origin: .zero, size: Size.window),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "oort clean"
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.minSize = Size.windowMin
        w.contentView = content
        w.setFrameAutosaveName("main")
        if !w.setFrameUsingName("main") { w.center() }
        // SwiftUI draws the page when the window first shows; by then the saved Map has usually been read.
        model?.overview.takeSaved(timeout: 0.05)
        w.makeKeyAndOrderFront(nil)
        window = w
        LaunchMarks.mark("window ordered front")
    }

    private var settingsWindow: NSWindow?

    /// The Settings window: the offer's switch and what the app counts.
    @objc func showSettings() {
        guard let model else { return }
        if settingsWindow == nil {
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = "Settings"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView(app: model))
            w.center()
            settingsWindow = w
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let app = NSMenu()
        app.addItem(withTitle: "About oort clean", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Hide oort clean", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit oort clean", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = app

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit

        let windowItem = NSMenuItem()
        main.addItem(windowItem)
        let win = NSMenu(title: "Window")
        win.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        win.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = win
        NSApp.windowsMenu = win
        NSApp.mainMenu = main
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
