// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The AppKit shell: one window with the SwiftUI content. No helper. The menu bar part is a separate login item in
// Contents/Library/LoginItems, registered only from Settings' switch (docs/MENU-BAR.md).

import AppKit
import OortCleanCore
import OortCleanUI
import SwiftUI
#if OORTCLEAN_DEV
// The Dev build only (docs/DEV.md). The released app neither compiles this nor links the module.
import OortCleanDev
#endif

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, AppMenu.Target {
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
            Self.followLook(model)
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
        Self.followLook(m)
        model = m
        m.begin()
        window?.contentView = makeContent(m)
        m.overview.takeSaved(timeout: 0.05)
        Task { await m.start() }
        return m
    }
    #endif

    /// Settings' "Look" (system, light or dark) on this app's windows only, now and at each change.
    static func followLook(_ m: AppModel) {
        m.settings.applyAppearance = { v in NSApp.appearance = SettingsModel.nsAppearance(v) }
        m.settings.applyAppearance?(m.settings.appearance)
    }

    /// Opens a new copy of this app and quits this one: macOS may give Full Disk Access only to a process started
    /// after it was turned on. Only ever on the person's press ("Open again").
    static func relaunch() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, error in
            if error == nil { Task { @MainActor in NSApp.terminate(nil) } }
        }
    }

    /// Settings is a place in the main window's sidebar (SettingsPlace.swift), not a window of its own.
    @objc func showSettings() {
        // Off in the menu when the rules did not load (AppMenu.validate): there is nothing to set.
        guard let model else { return }
        withAnimation(Motion.curve(Motion.glide)) { model.openSettings() }
        window?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// `oortclean://junk` and the like (AppLink.swift): the window comes forward at that tab, or at Settings. Nothing
    /// else happens.
    func application(_ application: NSApplication, open urls: [URL]) {
        #if OORTCLEAN_DEV
        let scheme = "oortclean-dev"
        #else
        let scheme = "oortclean"
        #endif
        guard let url = urls.last, let place = AppLink.place(url, scheme: scheme) else { return }
        switch place {
        case .tab(let tab): model?.closeSettings(); model?.tab = tab
        case .settings: model?.openSettings()
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func buildMenu() {
        // The menu bar is built in OortCleanUI (AppMenu), so the tests read the same items and shortcuts.
        let main = AppMenu.build(target: self)
        #if OORTCLEAN_DEV
        devWindow.addMenu(to: main)
        #endif
        NSApp.mainMenu = main
    }

    // MARK: the menu bar's commands (AppCommands.swift)

    @objc func showTab(_ sender: NSMenuItem) {
        guard let model, Tab.allCases.indices.contains(sender.tag) else { return }
        model.select(Tab.allCases[sender.tag])
        window?.makeKeyAndOrderFront(nil)
    }

    @objc func scanAgain(_ sender: Any?) { model?.rescan() }
    @objc func findInTab(_ sender: Any?) { model?.find() }
    @objc func goBack(_ sender: Any?) { model?.back() }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool { AppMenu.validate(item, model: model) }
}

#if OORTCLEAN_DEV
MainActor.assumeIsolated { DevLaunch.selfCheckIfAsked() }
#endif
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
