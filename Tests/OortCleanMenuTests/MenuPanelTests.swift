// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.
//
// The menu bar part's panel (docs/MENU-BAR.md): which rows show for which readings, what each action opens, and that
// a figure never moves a piece.

import AppKit
import Foundation
import OortCleanMenu
import OortCleanMenuPanel
import Testing

@Suite struct MenuPanelContentTests {
    static let disk = DiskSpace(free: 118_000_000_000, total: 994_000_000_000)
    static let mac = PanelReadings(disk: disk, memory: MemoryUse(used: 21_000_000_000, total: 32_000_000_000), pressure: .warning,
                                   cpu: 0.084, heat: .serious, battery: nil, network: .init(inPerSecond: 1_200_000, outPerSecond: 40_000))

    @Test func aMacWithNoBatteryShowsNoBatteryRow() {
        let c = PanelContent.make(Self.mac, canGo: nil, offer: nil)
        #expect(c.rows.map(\.kind) == [.memory, .cpu, .network])
        var laptop = Self.mac
        laptop.battery = Battery(percent: 84, charging: false, onPower: false, charged: false)
        let l = PanelContent.make(laptop, canGo: nil, offer: nil)
        #expect(l.rows.map(\.kind) == [.memory, .cpu, .battery, .network])
        let b = l.rows[2]
        #expect(b.figure == "84%" && b.detail == "on battery" && b.share == 0.84 && b.hasRing)
    }

    @Test func theDiskLeadsAsThePie() {
        let c = PanelContent.make(Self.mac, canGo: nil, offer: nil)
        #expect(c.disk.figure == "\(MenuFormat.bytes(118_000_000_000)) free")
        #expect(c.disk.total == "of \(MenuFormat.bytes(994_000_000_000))")
        #expect(abs((c.disk.used ?? 0) - 876.0 / 994.0) < 1e-9)
        let none = PanelContent.make(PanelReadings(disk: nil), canGo: nil, offer: nil)
        #expect(none.disk.figure == PanelContent.notReadable && none.disk.total == nil && none.disk.used == nil)
    }

    @Test func eachReadingHasItsFigureItsWordsAndItsShare() {
        let c = PanelContent.make(Self.mac, canGo: nil, offer: nil)
        let memory = c.rows[0], cpu = c.rows[1], net = c.rows[2]
        #expect(memory.figure == MenuFormat.of(21_000_000_000, 32_000_000_000) && memory.detail == "pressure high")
        #expect(memory.share == 21.0 / 32.0)
        #expect(cpu.figure == "8%" && cpu.detail == "running hot" && cpu.share == 0.084)
        #expect(net.figure == "In \(MenuFormat.bytes(1_200_000))/s" && net.detail == "Out \(MenuFormat.bytes(40_000))/s")
        #expect(net.detailIsFigure && !net.hasRing && net.share == nil, "the network is not a share of a whole")
        #expect(c.rows.map(\.kind.mark) == [.memory, .chip, .network])
    }

    @Test func voiceOverReadsTheMenusOwnLines() {
        var laptop = Self.mac
        laptop.battery = Battery(percent: 100, charging: false, onPower: true, charged: true)
        let c = PanelContent.make(laptop, canGo: nil, offer: nil)
        let lines = laptop.lines
        #expect(c.disk.spoken == lines.disk)
        #expect(c.rows.map(\.spoken) == [lines.memory, lines.cpu, lines.battery!, lines.network])
        #expect(c.rows[2].detail == "charged")
    }

    @Test func beforeTwoReadingsCPUAndNetworkSayReadingAndKeepTheirShape() {
        var r = Self.mac
        r.cpu = nil
        r.network = nil
        let c = PanelContent.make(r, canGo: nil, offer: nil)
        #expect(c.rows[1].figure == PanelContent.reading && c.rows[1].share == nil && c.rows[1].hasRing)
        #expect(c.rows[2].figure == PanelContent.reading && c.rows[2].detail == nil)
        #expect(PanelContent.make(Self.mac, canGo: nil, offer: nil).rows.count == c.rows.count)
    }

    @Test func sharesStayBetweenZeroAndOne() {
        var r = Self.mac
        r.memory = MemoryUse(used: 40_000_000_000, total: 32_000_000_000)
        r.cpu = 1.5
        r.disk = DiskSpace(free: 0, total: 0)
        let c = PanelContent.make(r, canGo: nil, offer: nil)
        #expect(c.rows[0].share == 1 && c.rows[1].share == 1)
        #expect(c.disk.used == nil && c.disk.figure == PanelContent.notReadable)
    }

    @Test func theJunkLineIsTheFilledButtonOnlyWhenSomethingCanGo() {
        let some = PanelContent.make(Self.mac, canGo: 3_200_000_000, offer: nil)
        #expect(some.junk == "Junk: \(MenuFormat.bytes(3_200_000_000)) can go" && some.junkFilled)
        let nothing = PanelContent.make(Self.mac, canGo: 0, offer: nil)
        #expect(nothing.junk == "Junk: nothing to clean" && !nothing.junkFilled)
        let unread = PanelContent.make(Self.mac, canGo: nil, offer: nil)
        #expect(unread.junk == "Look for junk" && !unread.junkFilled)
        let offer = PanelContent.make(Self.mac, canGo: 1, offer: "Your own files take 412 GB. Keep them in oort…")
        #expect(offer.offer == "Your own files take 412 GB. Keep them in oort")
    }

    /// Every action only brings the app forward at a place, or quits the menu bar part. None cleans, none opens Junk
    /// ready to clean.
    @Test func eachActionOnlyOpensAPlace() {
        #expect(PanelAction.allCases.map(\.place) == ["junk", "files", "overview", "settings", nil])
        for a in PanelAction.allCases {
            #expect(a.place != "junk-ready")
            #expect(!(a.title + (a.place ?? "")).localizedCaseInsensitiveContains("clean junk"))
        }
        #expect(PanelAction.open.title == "Open oort clean" && PanelAction.settings.title == "Settings" && PanelAction.quit.title == "Quit")
    }
}

@Suite @MainActor struct MenuPanelViewTests {
    static func content(battery: Bool, offer: Bool, cpu: Double? = 0.084) -> PanelContent {
        var r = MenuPanelContentTests.mac
        r.cpu = cpu
        if battery { r.battery = Battery(percent: 84, charging: false, onPower: false, charged: false) }
        return PanelContent.make(r, canGo: 3_200_000_000, offer: offer ? "Your own files take 412 GB." : nil)
    }

    @Test func theSizeFollowsTheShapeNeverAFigure() {
        let v = PanelView(content: Self.content(battery: false, offer: false))
        let size = v.frame.size
        #expect(size.width == PanelMetrics.width)
        #expect(size.height == PanelMetrics.height(rows: 3, offer: false))
        var resized = 0
        v.onResize = { _ in resized += 1 }
        // Long figures, a first reading, nothing to clean: the same frame and the same pieces.
        var long = MenuPanelContentTests.mac
        long.disk = DiskSpace(free: 1_020_000_000_000, total: 2_000_000_000_000)
        long.cpu = 1
        long.network = .init(inPerSecond: 999_900_000, outPerSecond: 999_900_000)
        let before = v.layout
        v.update(PanelContent.make(long, canGo: 998_700_000_000, offer: nil))
        v.update(Self.content(battery: false, offer: false, cpu: nil))
        v.update(PanelContent.make(MenuPanelContentTests.mac, canGo: 0, offer: nil))
        #expect(v.frame.size == size && v.layout == before && resized == 0)
        // A battery or the offer changes the shape, and says so once each.
        v.update(Self.content(battery: true, offer: false))
        #expect(resized == 1 && v.frame.height == PanelMetrics.height(rows: 4, offer: false))
        v.update(Self.content(battery: true, offer: true))
        #expect(resized == 2 && v.frame.height == PanelMetrics.height(rows: 4, offer: true))
    }

    @Test func thePiecesSitOnOneInsetAndNeverOverlap() {
        let l = PanelLayout(rows: 4, offer: true)
        let pieces = [l.disk, l.rows, l.junk, l.offer!, l.open, l.settings, l.quit]
        for (i, a) in pieces.enumerated() {
            #expect(a.minX >= PanelMetrics.inset && a.maxX <= l.size.width - PanelMetrics.inset)
            #expect(a.minY >= PanelMetrics.inset && a.maxY <= l.size.height - PanelMetrics.inset)
            for b in pieces[(i + 1)...] { #expect(!a.insetBy(dx: -PanelMetrics.inset / 2 + 0.01, dy: -PanelMetrics.inset / 2 + 0.01).intersects(b)) }
        }
        #expect(l.quit.maxX == l.size.width - PanelMetrics.inset, "the foot ends on the panel's inset")
        // The pieces' corners are concentric with the popover's.
        #expect(PanelMetrics.radius == PanelMetrics.popoverRadius - PanelMetrics.inset)
    }

    @Test func theKeyboardWalksTheShownActionsAndReturnPresses() {
        let v = PanelView(content: Self.content(battery: false, offer: false))
        var pressed: [PanelAction] = []
        var closed = 0
        v.onAction = { pressed.append($0) }
        v.onClose = { closed += 1 }
        #expect(v.actions == [.junk, .open, .settings, .quit], "the offer is not walked when it is not shown")
        #expect(v.focused == nil, "no ring until the keyboard moves")
        v.moveFocus(1)
        #expect(v.focused == .junk)
        v.moveFocus(1); v.moveFocus(1)
        #expect(v.focused == .settings)
        v.moveFocus(-1)
        #expect(v.focused == .open)
        v.moveFocus(-1); v.moveFocus(-1)
        #expect(v.focused == .quit, "it wraps round")
        func key(_ code: UInt16, _ chars: String) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                             characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
        }
        v.keyDown(with: key(36, "\r"))
        #expect(pressed == [.quit])
        v.keyDown(with: key(53, "\u{1b}"))
        #expect(closed == 1)
        // With no focus, Return presses the filled button.
        v.resetFocus()
        v.keyDown(with: key(36, "\r"))
        #expect(pressed == [.quit, .junk])
        v.keyDown(with: key(48, "\t"))
        #expect(v.focused == .junk)
    }

    @Test func everyReadingAndActionHasAVoiceOverName() {
        let v = PanelView(content: Self.content(battery: true, offer: true))
        let elements = v.subviews.filter { $0.isAccessibilityElement() && !$0.isHidden }
        let names = elements.map { $0.accessibilityLabel() ?? "" }
        #expect(names == ["Free space", "Memory", "CPU", "Battery", "Network",
                          "Junk: \(MenuFormat.bytes(3_200_000_000)) can go", "Your own files take 412 GB.",
                          "Open oort clean", "Settings", "Quit"])
        let roles = elements.map { $0.accessibilityRole() }
        #expect(roles.prefix(5).allSatisfy { $0 == .staticText } && roles.dropFirst(5).allSatisfy { $0 == .button })
        #expect(elements.prefix(5).allSatisfy { ($0.accessibilityValue() as? String)?.isEmpty == false })
        // The readings take no pointer: only the actions are pressable.
        let reading = elements[1]
        #expect(v.hitTest(NSPoint(x: reading.frame.midX, y: reading.frame.midY)) !== reading)
    }

    @Test func theCornerIsContinuousAndStaysInsideItsBox() {
        let r = CGRect(x: 10, y: 20, width: 100, height: 44)
        let p = PanelShape.rounded(r, radius: 12)
        #expect(p.boundingBoxOfPath.insetBy(dx: -0.01, dy: -0.01).contains(r) && r.insetBy(dx: -0.01, dy: -0.01).contains(p.boundingBoxOfPath))
        var quads = 0, curves = 0
        var lineEnds: [CGPoint] = []
        p.applyWithBlock { e in
            switch e.pointee.type {
            case .addQuadCurveToPoint: quads += 1
            case .addCurveToPoint: curves += 1
            case .addLineToPoint: lineEnds.append(e.pointee.points[0])
            default: break
            }
        }
        // Three cubic curves a corner, the system's shape; no circular arc.
        #expect(curves == 12 && quads == 0)
        // The curve leaves the straight edge 1.53 radii from the corner, where a circular corner would leave at 1.
        let reach = 12 * 1.52866483
        #expect(lineEnds.contains { abs($0.x - (r.maxX - reach)) < 0.001 && abs($0.y - r.minY) < 0.001 })
    }
}
