// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The menu bar part (docs/MENU-BAR.md): one status item with a plain menu. It reads and never cleans. Every action
// hands the person to the app with its link (`AppLink`), which only brings the window forward at a place.
//
// Polling only while it matters (`Poll`): the menu open, every reading once a second; the menu closed, one `statfs` a
// minute when the bar shows the free space, and nothing at all when it shows only the icon. Memory pressure arrives
// as a dispatch event. The bar's text is set only when it changes.

import AppKit
import OortCleanMenu

@MainActor
final class MenuController: NSObject, NSMenuDelegate {
    let owner: MenuOwner
    let home = NSHomeDirectory()
    /// The measurement flag: the item shows whatever the switches say, with the free space in the bar unless
    /// `--icon-only` is given.
    let measuring: Bool
    let iconOnly: Bool

    private var item: NSStatusItem?
    private let menu = NSMenu()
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

    private let diskItem = ReadingRow.item("Free space")
    private let memoryItem = ReadingRow.item("Memory")
    private let cpuItem = ReadingRow.item("CPU")
    private let batteryItem = ReadingRow.item("Battery")
    private let networkItem = ReadingRow.item("Network")
    private let junkItem = NSMenuItem()
    private let offerSeparator = NSMenuItem.separator()
    private let offerItem = NSMenuItem()

    init(owner: MenuOwner, measuring: Bool, iconOnly: Bool) {
        self.owner = owner
        self.measuring = measuring
        self.iconOnly = iconOnly
        super.init()
    }

    func start() {
        // The app posts this when a menu bar switch changes; it carries nothing, so the switches are read again.
        noticeToken = DistributedNotificationCenter.default().addObserver(forName: owner.notice, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply() }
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
        }
        buildMenu()
        i.menu = menu
        item = i
    }

    private func buildMenu() {
        menu.delegate = self
        menu.autoenablesItems = false
        for i in [diskItem, memoryItem, cpuItem, batteryItem, networkItem] { menu.addItem(i) }
        menu.addItem(.separator())
        junkItem.target = self
        junkItem.action = #selector(openJunk)
        menu.addItem(junkItem)
        menu.addItem(action("Open oort clean", #selector(openOverview)))
        menu.addItem(offerSeparator)
        offerItem.target = self
        offerItem.action = #selector(openFiles)
        menu.addItem(offerItem)
        menu.addItem(.separator())
        menu.addItem(action("Settings…", #selector(openSettings), key: ","))
        menu.addItem(action("Quit", #selector(quit), key: "q"))
        fill(MenuLines.make(disk: DiskReader.read(home), memory: nil, pressure: nil, cpu: nil, heat: .nominal, battery: nil, network: nil))
    }

    private func action(_ title: String, _ sel: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        i.target = self
        return i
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
        // Common modes: a menu tracks in its own run loop mode, and the readings go on while it is open.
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
        fill(MenuLines.make(disk: disk, memory: MemoryReader.read(), pressure: pressure, cpu: cpu.sample(),
                            heat: ProcessInfo.processInfo.thermalState, battery: Battery.read(), network: net.sample()))
    }

    private func updateBar(_ disk: DiskSpace?) {
        let text = figureInBar ? disk.map { MenuFormat.barFigure($0.free) } : nil
        guard bar.change(to: text), let b = item?.button else { return }
        b.title = text.map { " " + $0 } ?? ""
        b.setAccessibilityValue(text.map { "\($0) free" })
    }

    // MARK: the menu

    func menuWillOpen(_ menu: NSMenu) {
        menuOpen = true
        // A reading after a pause would be an average over the pause: CPU and network start again from now.
        cpu.reset()
        net.reset()
        fillFromApp()
        readAll()
        reschedule()
    }

    func menuDidClose(_ menu: NSMenu) {
        menuOpen = false
        reschedule()
    }

    private func fill(_ l: MenuLines) {
        ReadingRow.set(diskItem, l.disk)
        ReadingRow.set(memoryItem, l.memory)
        ReadingRow.set(cpuItem, l.cpu)
        batteryItem.isHidden = l.battery == nil
        if let b = l.battery { ReadingRow.set(batteryItem, b) }
        ReadingRow.set(networkItem, l.network)
    }

    /// The app's last look: what Junk would free, and whether the offer of oort shows (SPEC section 7).
    private func fillFromApp() {
        let disk = DiskReader.read(home)
        let s = MenuSummary.read(owner.summaryPath(home: home))?.checked(now: Date(), disk: disk)
        let text = MenuText.junk(s?.canGo)
        junkItem.title = text
        let offer = MenuText.offer(s, disk: disk, nearlyFullGB: thresholdGB, offerSwitch: owner.flag(MenuKeys.showOortOffer, default: true))
        offerItem.isHidden = offer == nil
        offerSeparator.isHidden = offer == nil
        if let offer {
            offerItem.attributedTitle = NSAttributedString(string: offer, attributes: [
                .font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.secondaryLabelColor])
        }
    }

    // MARK: actions: each brings the app forward at a place, nothing more

    @objc private func openOverview() { open("overview") }
    @objc private func openJunk() { open("junk") }
    @objc private func openFiles() { open("files") }
    @objc private func openSettings() { open("settings") }
    @objc private func quit() { NSApp.terminate(nil) }

    func open(_ place: String) {
        let url = owner.link(place)
        if let app = owner.appURL {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
    }
}

/// A reading in the menu: its name, and its value at the right, in the menu's own font and colours. A row of its
/// own view, not a disabled item, so it reads as information and not as an item that is off.
@MainActor
enum ReadingRow {
    static let width: CGFloat = 320
    static let height: CGFloat = 24
    static let inset: CGFloat = 16

    static func item(_ name: String) -> NSMenuItem {
        let i = NSMenuItem()
        let v = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        let font = NSFont.menuFont(ofSize: 0)
        let n = NSTextField(labelWithString: name)
        n.font = font
        n.textColor = .labelColor
        let value = NSTextField(labelWithString: "")
        value.font = NSFont.monospacedDigitSystemFont(ofSize: font.pointSize, weight: .regular)
        value.textColor = .secondaryLabelColor
        value.alignment = .right
        value.lineBreakMode = .byTruncatingHead
        for f in [n, value] {
            f.translatesAutoresizingMaskIntoConstraints = false
            v.addSubview(f)
        }
        NSLayoutConstraint.activate([
            n.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: inset),
            n.centerYAnchor.constraint(equalTo: v.centerYAnchor),
            value.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -inset),
            value.centerYAnchor.constraint(equalTo: v.centerYAnchor),
            value.leadingAnchor.constraint(greaterThanOrEqualTo: n.trailingAnchor, constant: 12),
        ])
        n.setContentCompressionResistancePriority(.required, for: .horizontal)
        v.setAccessibilityElement(true)
        v.setAccessibilityRole(.staticText)
        v.setAccessibilityLabel(name)
        i.view = v
        return i
    }

    /// Sets the value, only when it changed.
    static func set(_ item: NSMenuItem, _ text: String) {
        guard let v = item.view, let value = v.subviews.last as? NSTextField, value.stringValue != text else { return }
        value.stringValue = text
        v.setAccessibilityValue(text)
    }
}
