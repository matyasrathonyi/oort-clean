// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The menu bar part's panel, drawn off screen (`oortclean-shots <folder> --menu-panel-only`): the same view the menu
// bar part shows, in light and dark, with a battery and without, with the Junk line and without, with long values,
// with Increase contrast, and in its hover and keyboard states, at 1x and 2x. Reads nothing from this Mac.

import AppKit
import OortCleanMenu
import OortCleanMenuPanel

/// The panel on a plain ground a little wider than it, so its corners show.
@MainActor
private final class Backdrop: NSView {
    let ground: NSColor
    init(_ panel: NSView, ground: NSColor, margin: CGFloat) {
        self.ground = ground
        super.init(frame: CGRect(x: 0, y: 0, width: panel.frame.width + 2 * margin, height: panel.frame.height + 2 * margin))
        panel.setFrameOrigin(CGPoint(x: margin, y: margin))
        addSubview(panel)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        ground.setFill()
        bounds.fill()
    }
}

@MainActor
func renderMenuPanel(_ outDir: String) {
    let gb: Int64 = 1_000_000_000
    let mac = PanelReadings(disk: DiskSpace(free: 118_420_000_000, total: 994_660_000_000),
                            memory: MemoryUse(used: 21_340_000_000, total: 34_359_738_368), pressure: .normal, cpu: 0.084,
                            heat: .nominal, battery: nil, network: .init(inPerSecond: 1_243_000, outPerSecond: 41_700))
    var laptop = mac
    laptop.battery = Battery(percent: 84, charging: false, onPower: false, charged: false)
    // The longest figures: a disk half full of 2 TB, CPU and battery at 100 %, the network at 999.9 MB/s, pressure
    // critical and heat at its worst.
    let long = PanelReadings(disk: DiskSpace(free: 1_020_000_000_000, total: 2_000_000_000_000),
                             memory: MemoryUse(used: 127_900_000_000, total: 137_438_953_472), pressure: .critical, cpu: 1,
                             heat: .critical, battery: Battery(percent: 100, charging: false, onPower: true, charged: true),
                             network: .init(inPerSecond: 999_900_000, outPerSecond: 999_900_000))
    // The first open after a login: CPU and network have no figure yet; every later open shows the last ones.
    var first = mac
    first.cpu = nil
    first.network = nil
    let offer = MenuText.offer(MenuSummary(savedAt: 0, canGo: 1_200_000_000, ownFilesOffer: 412_000_000_000),
                               disk: DiskSpace(free: 6 * gb, total: 994 * gb), nearlyFullGB: 10, offerSwitch: true)

    struct Case { let name: String; let readings: PanelReadings; let canGo: Int64?; var scannedAgo: TimeInterval? = nil
                  var offer: String? = nil; var contrast = false; var hover: PanelAction? = nil; var focus = 0 }
    let cases: [Case] = [
        Case(name: "mac-junk", readings: mac, canGo: 3_214_000_000),
        // The app's read from an earlier run: the Junk line says how long ago it was.
        Case(name: "mac-junk-old", readings: mac, canGo: 3_214_000_000, scannedAgo: 2 * 3600 + 300),
        // The longest figure the disk allows: under its 876 GB in use.
        Case(name: "laptop-junk-old", readings: laptop, canGo: 812_500_000_000, scannedAgo: 3 * 86_400),
        Case(name: "mac-nothing-old", readings: mac, canGo: 0, scannedAgo: 26 * 3600),
        Case(name: "laptop-junk", readings: laptop, canGo: 3_214_000_000),
        Case(name: "mac-nothing", readings: mac, canGo: 0),
        Case(name: "laptop-unread", readings: laptop, canGo: nil),
        // Under the 980 GB the 2 TB disk has in use.
        Case(name: "long", readings: long, canGo: 978_400_000_000),
        Case(name: "first-open", readings: first, canGo: 3_214_000_000),
        Case(name: "offer", readings: mac, canGo: 1_200_000_000, offer: offer),
        Case(name: "contrast", readings: laptop, canGo: 3_214_000_000, contrast: true),
        Case(name: "hover-junk", readings: mac, canGo: 3_214_000_000, hover: .junk),
        Case(name: "hover-open", readings: mac, canGo: 3_214_000_000, hover: .open),
        Case(name: "focus-settings", readings: mac, canGo: 3_214_000_000, focus: 3),
    ] + [0.02, 0.12, 0.5, 0.88, 0.98].map { share in
        // The pie at five free shares of a 1 TB disk: its floor and ceiling hold the two ends.
        var r = mac
        r.disk = DiskSpace(free: Int64(share * 1_000_000_000_000), total: 1_000_000_000_000)
        return Case(name: "pie-\(Int(share * 100))", readings: r, canGo: 3_214_000_000)
    }
    for c in cases {
        for dark in [false, true] {
            let v = PanelView(content: PanelContent.make(c.readings, canGo: c.canGo, scannedAgo: c.scannedAgo, offer: c.offer))
            v.standInGround = true
            v.forcedLook = PanelLook(dark: dark, increaseContrast: c.contrast)
            v.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            v.hover(c.hover)
            for _ in 0..<c.focus { v.moveFocus(1) }
            let ground = dark ? NSColor(srgbRed: 0.06, green: 0.06, blue: 0.07, alpha: 1)
                : NSColor(srgbRed: 0.80, green: 0.82, blue: 0.86, alpha: 1)
            let host = Backdrop(v, ground: ground, margin: 16)
            host.appearance = v.appearance
            for scale in [1, 2] {
                let size = host.bounds.size
                guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale,
                                                 pixelsHigh: Int(size.height) * scale, bitsPerSample: 8, samplesPerPixel: 4,
                                                 hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                                 bytesPerRow: 0, bitsPerPixel: 0) else { continue }
                rep.size = size
                host.cacheDisplay(in: host.bounds, to: rep)
                let name = "menu-panel-\(c.name)-\(dark ? "dark" : "light")@\(scale)x"
                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: outDir + "/" + name + ".png"))
                    print("\(name): \(rep.pixelsWide)x\(rep.pixelsHigh)")
                }
            }
        }
    }
}
