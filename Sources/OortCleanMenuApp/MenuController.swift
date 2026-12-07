// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The menu bar part (docs/MENU-BAR.md): one status item and its panel, drawn by oort clean in a popover (PanelView).
// It reads and never cleans. Every action hands the person to the app with its link (`AppLink`), which only brings
// the window forward at a place.
//
// Polling only while it matters (`Poll`): the panel open, every reading once a second; the panel closed, one `statfs`
// a minute when the bar shows the free space, and nothing at all when it shows only the icon. Memory pressure arrives
// as a dispatch event. The bar's text is set only when it changes.

import AppKit
import OortCleanMenu
import OortCleanMenuPanel

@MainActor
final class MenuController: NSObject, NSPopoverDelegate {
    let owner: MenuOwner
    /// The executable this process started from (OwnBuild.swift).
    let build: OwnBuild
    let home = NSHomeDirectory()
    /// The measurement flag: the item shows whatever the switches say, with the free space in the bar unless
    /// `--icon-only` is given.
    let measuring: Bool
    let iconOnly: Bool

    private var item: NSStatusItem?
    private var timer: Timer?
    private var plan: PollPlan?
    private var menuOpen = false
    private var bar = BarText()
    private var cpu = CPUReader()
    private var net = NetworkReader()
    private var pressure = MemoryPressure.read()
    private var pressureSource: DispatchSourceMemoryPressure?
    private var noticeToken: NSObjectProtocol?
    /// The low-disk reminder, only while its switch is on (Reminder.swift).
    private var reminder: Reminder?

    /// The panel, made at its first open and kept: every later open draws it from the last readings at once.
    private var popover: NSPopover?
    private var panel: PanelView?
    /// The popover closes on the mouse-down that lands on the status item; the click that follows must not open it
    /// again (the same guard as oort's popover).
    private var closedAt = Date.distantPast
    /// The last CPU and network figures, for the first frame of the next open: CPU and network need two readings a
    /// second apart, and an open never shows an empty row that fills in.
    private var lastCPU: Double?
    private var lastNetwork: NetworkReader.Rate?
    /// The app's last look, read at each open.
    private var canGo: Int64?
    /// When the app's read behind `canGo` was made (`MenuSummary.readAt`), so the panel says its age.
    private var canGoReadAt: Double?
    private var offer: String?

    init(owner: MenuOwner, build: OwnBuild, measuring: Bool, iconOnly: Bool) {
        self.owner = owner
        self.build = build
        self.measuring = measuring
        self.iconOnly = iconOnly
        super.init()
    }

    func start() {
        // The app posts this when a menu bar switch changes and at its launch; it carries nothing, so the switches
        // are read again. A process whose executable was replaced since it started quits first: the app then
        // registers it afresh, which starts the new build (docs/MENU-BAR.md, "After an update").
        noticeToken = DistributedNotificationCenter.default().addObserver(forName: owner.notice, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !self.measuring && self.build.replaced { NSApp.terminate(nil); return }
                self.apply()
            }
        }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pressure = MemoryPressure.read() ?? self.pressure
                if self.menuOpen { self.readAll() }
            }
        }
        source.resume()
        pressureSource = source
        apply()
    }

    private var showsItem: Bool { measuring || owner.flag(MenuKeys.menuBar, default: false) }
    private var figureInBar: Bool {
        showsItem && (measuring ? !iconOnly : owner.flag(MenuKeys.freeSpaceInBar, default: false))
    }
    private var reminds: Bool { !measuring && owner.flag(MenuKeys.lowDiskReminder, default: false) }
    private var thresholdGB: Int {
        let v = (owner.pref(MenuKeys.lowDiskGB) as? NSNumber)?.intValue ?? MenuKeys.lowDiskDefaultGB
        return MenuKeys.lowDiskChoices.contains(v) ? v : MenuKeys.lowDiskDefaultGB
    }

    /// Follows the switches in the app's Settings. With "Show in the menu bar" and the reminder both off there is
    /// nothing to do: quit. The reminder alone shows nothing in the bar.
    func apply() {
        guard showsItem || reminds else { NSApp.terminate(nil); return }
        if showsItem {
            if item == nil { makeItem() }
        } else if let i = item {
            popover?.performClose(nil)
            NSStatusBar.system.removeStatusItem(i)
            item = nil
            bar = BarText()
        }
        if reminds {
            if reminder == nil {
                reminder = Reminder(open: { [weak self] in self?.open($0) },
                                    recheck: { [weak self] in self.map { $0.remind(DiskReader.read($0.home)) } })
            }
            // macOS asks for notifications here, after the person turned the reminder on, and only once.
            reminder?.askOnce()
        } else {
            reminder = nil
        }
        reschedule()
        let disk = DiskReader.read(home)
        updateBar(disk)
        remind(disk)
    }

    private func remind(_ disk: DiskSpace?) {
        guard let disk, let reminder else { return }
        reminder.check(free: disk.free, thresholdGB: thresholdGB)
    }

    /// oort clean's mark for the bar (MenuGlyph, icons/svg/menubar/), 16 pt, as a template image so the bar colours it.
    static func glyph() -> NSImage {
        let side: CGFloat = 16
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            IconPath.draw(MenuGlyph.clean, in: ctx, rect: rect, color: CGColor(gray: 0, alpha: 1))
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "oort clean"
        return image
    }

    private func makeItem() {
        let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        i.autosaveName = "oort clean"
        if let b = i.button {
            b.image = Self.glyph()
            b.imagePosition = .imageLeading
            b.toolTip = "oort clean"
            b.target = self
            b.action = #selector(toggle)
        }
        item = i
    }

    // MARK: the schedule

    private func reschedule() {
        let p = Poll.plan(menuOpen: menuOpen, figureInBar: figureInBar, reminder: reminds)
        guard p != plan else { return }
        plan = p
        timer?.invalidate()
        timer = nil
        guard let interval = p.interval else { return }
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        t.tolerance = p.tolerance
        // Common modes: the readings go on while the pointer presses or drags in the panel.
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        if plan?.readsAll == true {
            readAll()
        } else {
            let disk = DiskReader.read(home)
            updateBar(disk)
            remind(disk)
        }
    }

    private func readAll() {
        let disk = DiskReader.read(home)
        updateBar(disk)
        remind(disk)
        // The first reading after an open has nothing to compare with: the last figures stand until the next second.
        if let c = cpu.sample() { lastCPU = c }
        if let n = net.sample() { lastNetwork = n }
        fill(PanelReadings(disk: disk, memory: MemoryReader.read(), pressure: pressure, cpu: lastCPU,
                           heat: ProcessInfo.processInfo.thermalState, battery: Battery.read(), network: lastNetwork))
    }

    private func updateBar(_ disk: DiskSpace?) {
        let text = figureInBar ? disk.map { MenuFormat.barFigure($0.free) } : nil
        guard bar.change(to: text), let b = item?.button else { return }
        b.title = text.map { " " + $0 } ?? ""
        b.setAccessibilityValue(text.map { "\($0) free" })
    }

    // MARK: the panel

    @objc private func toggle() {
        if let popover, popover.isShown {
            popover.performClose(nil)
            return
        }
        guard Date().timeIntervalSince(closedAt) > 0.3, let button = item?.button else { return }
        let (popover, panel) = madePanel()
        menuOpen = true
        // A reading after a pause would be an average over the pause: CPU and network start again from now.
        cpu.reset()
        net.reset()
        fillFromApp()
        readAll()
        panel.resetFocus()
        reschedule()
        popover.contentSize = panel.layout.size
        // Reduce motion: the popover appears in place, without its movement.
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // An accessory app takes the keyboard only when it is active: arrows, Tab, Return and Escape reach the panel.
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        button.highlight(true)
        panel.window?.makeKey()
        panel.window?.makeFirstResponder(panel)
    }

    private func madePanel() -> (NSPopover, PanelView) {
        if let popover, let panel { return (popover, panel) }
        PanelType.registerDisplay(appURL: owner.appURL)
        let content = PanelContent.make(PanelReadings(disk: DiskReader.read(home)), canGo: canGo, scannedAgo: scannedAgo, offer: offer)
        let v = PanelView(content: content)
        v.onAction = { [weak self] a in self?.perform(a) }
        v.onClose = { [weak self] in self?.popover?.performClose(nil) }
        v.onResize = { [weak self] size in self?.popover?.contentSize = size }
        let c = NSViewController()
        c.view = v
        let p = NSPopover()
        p.behavior = .transient
        p.contentViewController = c
        p.contentSize = v.layout.size
        p.delegate = self
        popover = p
        panel = v
        return (p, v)
    }

    func popoverDidClose(_ notification: Notification) {
        closedAt = Date()
        menuOpen = false
        item?.button?.highlight(false)
        reschedule()
        // Give the keyboard back to the app the person was in, unless an action brought oort clean forward.
        if NSApp.isActive { NSApp.deactivate() }
    }

    private func fill(_ r: PanelReadings) {
        panel?.update(PanelContent.make(r, canGo: canGo, scannedAgo: scannedAgo, offer: offer))
    }

    /// Seconds since the app's read behind the Junk line, now.
    private var scannedAgo: TimeInterval? { canGoReadAt.map { Date().timeIntervalSince1970 - $0 } }

    /// The app's last look: what Junk would free, and whether the offer of oort shows (SPEC section 7).
    private func fillFromApp() {
        let disk = DiskReader.read(home)
        let s = MenuSummary.read(owner.summaryPath(home: home))?.checked(now: Date(), disk: disk)
        canGo = s?.canGo
        canGoReadAt = s?.readAt
        offer = MenuText.offer(s, disk: disk, nearlyFullGB: thresholdGB, offerSwitch: owner.flag(MenuKeys.showOortOffer, default: true))
    }

    /// An action: the app comes forward at its place, or the menu bar part quits. The panel closes first.
    private func perform(_ a: PanelAction) {
        popover?.performClose(nil)
        if let place = a.place { open(place) } else { NSApp.terminate(nil) }
    }

    // MARK: actions: each brings the app forward at a place, nothing more

    func open(_ place: String) {
        let url = owner.link(place)
        if let app = owner.appURL {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
    }
}
