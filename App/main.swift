// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The AppKit shell: one window with the SwiftUI content. No menu bar item, no login item, no helper.

import AppKit
import OortCleanCore
import OortCleanUI
import SwiftUI
#if OORTCLEAN_DEV
// The Dev build only (docs/DEV.md). The released app neither compiles this nor links the module.
import OortCleanDev
#endif

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow?
    var model: AppModel?
    private var screenTokens: [NSObjectProtocol] = []
    #if OORTCLEAN_DEV
    let dev = DevSettings(launch: DevLaunch())
    lazy var devWindow = DevWindowController(dev: dev)
    private var folderPanel: (@MainActor (String?) async -> ChosenFolder?)?
    #endif

    /// The one place the app chooses its services. The Dev build may choose dummy ones (docs/DEV.md).
    func makeServices() throws -> Services {
        #if OORTCLEAN_DEV
        if let s = dev.services() { return s }
        #endif
        var s = try Services.live(openSettings: { url in
            Task { @MainActor in NSWorkspace.shared.open(url) }
        })
        s.relaunch = { Task { @MainActor in AppDelegate.relaunch() } }
        return s
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // How this process was started, so a launch that does not come back (a system "Quit & Reopen") can be told
        // apart from one started by hand or by the dev script. Read with: log show --predicate 'category == "launch"'.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let kind = event.map { e -> String in
            let id = e.eventID
            return id == kAEOpenApplication ? "open application" : id == kAEReopenApplication ? "reopen" : "event \(id)"
        } ?? "no Apple Event"
        let args = CommandLine.arguments.dropFirst().filter { $0.hasPrefix("--") }.joined(separator: " ")
        LaunchMarks.note("started by \(LaunchMarks.processName(getppid())), \(kind), flags: \(args.isEmpty ? "none" : args)")
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Why this process is quitting: the Quit menu, a window closed, or another process's quit event (System
        // Settings' "Quit & Reopen", a logout).
        var why = "quit from inside the app"
        if let e = NSAppleEventManager.shared().currentAppleEvent, e.eventID == kAEQuitApplication {
            let pid = e.attributeDescriptor(forKeyword: keySenderPIDAttr)?.int32Value ?? 0
            why = "quit event from \(pid > 0 ? LaunchMarks.processName(pid) : "an unknown process")"
        }
        LaunchMarks.note("quitting: \(why)")
        return .terminateNow
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        LaunchMarks.mark("did finish launching")
        // Never download a cloud-only file while reading the disk.
        try? forbidCloudDownloads()
        raiseOpenFileLimit()
        Fonts.register()
        buildMenu()

        let content: NSView
        do {
            let model = AppModel(services: try makeServices())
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
            #if OORTCLEAN_DEV
            folderPanel = model.files.openPanel
            #endif
            // The saved Map is read while the window is built, unless the first-launch choice comes first.
            model.begin()
            content = makeContent(model)
            Task { await model.start() }
        } catch {
            // The rules or the deny list did not load: nothing can be removed, and the window says so.
            content = WindowShell.host(Text(verbatim: "The rules could not be loaded. Nothing will be removed. \(error)")
                .padding(Space.xxl))
        }

        // The window's size is the person's: content never changes it (WindowShell.swift).
        let w = WindowShell.makeWindow(content: content)
        w.title = "oort clean"
        screenTokens = WindowShell.followScreens(w)
        // SwiftUI draws the page when the window first shows; by then the saved Map has usually been read.
        model?.overview.takeSaved(timeout: 0.05)
        w.makeKeyAndOrderFront(nil)
        window = w
        LaunchMarks.mark("window ordered front")
        #if OORTCLEAN_DEV
        w.title = "oort clean Dev"
        NSApp.dockTile.badgeLabel = "DEV"
        dev.install = { [weak self] s in self?.reinstall(s) }
        dev.relaunch = { Task { @MainActor in AppDelegate.relaunch() } }
        LaunchMarks.note("Dev mode \(dev.mode.rawValue)")
        devWindow.show()
        #endif
    }

    private func makeContent(_ model: AppModel) -> NSView {
        #if OORTCLEAN_DEV
        dev.attach(model)
        return WindowShell.host(DevRootView(model: model, dev: dev))
        #else
        return WindowShell.host(AppRoot(model: model))
        #endif
    }

    #if OORTCLEAN_DEV
    /// The Dev build's switch of mode or scenario: a new model on new services, in the same window.
    private func reinstall(_ services: Services) -> AppModel? {
        model?.overview.stop()
        let m = AppModel(services: services)
        m.files.openPanel = folderPanel
        model = m
        settingsWindow?.close()
        settingsWindow = nil
        m.begin()
        window?.contentView = makeContent(m)
        m.overview.takeSaved(timeout: 0.05)
        Task { await m.start() }
        return m
    }
    #endif

    private var settingsWindow: NSWindow?

    /// Opens a new copy of this app and quits this one: macOS may give Full Disk Access only to a process started
    /// after it was turned on. Only ever on the person's press ("Open again").
    static func relaunch() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, error in
            if error == nil { Task { @MainActor in NSApp.terminate(nil) } }
        }
    }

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

    /// `oortclean://junk` and the like (AppLink.swift): the window comes forward at that tab. Nothing else happens.
    func application(_ application: NSApplication, open urls: [URL]) {
        #if OORTCLEAN_DEV
        let scheme = "oortclean-dev"
        #else
        let scheme = "oortclean"
        #endif
        guard let url = urls.last, let tab = AppLink.tab(url, scheme: scheme) else { return }
        model?.tab = tab
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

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
        #if OORTCLEAN_DEV
        devWindow.addMenu(to: main)
        #endif
        NSApp.mainMenu = main
    }
}

#if OORTCLEAN_DEV
MainActor.assumeIsolated { DevLaunch.selfCheckIfAsked() }
#endif
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
