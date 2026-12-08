// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The menu bar part's panel (docs/MENU-BAR.md): drawn by oort clean, never a system menu. The disk leads as the pie,
// each reading has its mark and, where its figure is a share of a whole, a ring; the actions are buttons. AppKit and
// Core Graphics only. One view draws it all; small views over the pieces take the pointer, the keyboard and VoiceOver.

import AppKit
import OortCleanMenu

/// The pieces of the panel and where each sits, from the content's shape alone. A figure never moves a piece.
public struct PanelLayout: Equatable, Sendable {
    public var disk: CGRect
    public var rows: CGRect
    public var junk: CGRect
    public var offer: CGRect?
    public var open: CGRect
    public var settings: CGRect
    public var quit: CGRect
    public var size: CGSize

    public init(rows: Int, offer: Bool) {
        let m = PanelMetrics.self
        let w = m.pieceWidth
        var y = m.inset
        disk = CGRect(x: m.inset, y: y, width: w, height: m.diskHeight)
        y += m.diskHeight + m.inset
        self.rows = CGRect(x: m.inset, y: y, width: w, height: m.rowsHeight(rows))
        y += self.rows.height + m.inset
        junk = CGRect(x: m.inset, y: y, width: w, height: m.band)
        y += m.band + m.inset
        if offer {
            self.offer = CGRect(x: m.inset, y: y, width: w, height: m.band)
            y += m.band + m.inset
        } else {
            self.offer = nil
        }
        var x = m.inset
        var foot: [CGRect] = []
        for fw in m.footWidths {
            foot.append(CGRect(x: x, y: y, width: fw, height: m.foot))
            x += fw + m.inset
        }
        open = foot[0]; settings = foot[1]; quit = foot[2]
        size = CGSize(width: m.width, height: y + m.foot + m.inset)
    }

    /// The frame of an action's button, or nil when it is not shown.
    public func frame(_ a: PanelAction) -> CGRect? {
        switch a {
        case .junk: junk
        case .offer: offer
        case .open: open
        case .settings: settings
        case .quit: quit
        }
    }

    /// The row of the reading at `index` in the rows box.
    public func row(_ index: Int) -> CGRect {
        CGRect(x: rows.minX, y: rows.minY + PanelMetrics.rowsPadding + CGFloat(index) * PanelMetrics.row,
               width: rows.width, height: PanelMetrics.row)
    }
}

@MainActor
public final class PanelView: NSView {
    /// An action was pressed: the owner opens the app at its place, or quits, and closes the panel.
    public var onAction: ((PanelAction) -> Void)?
    /// Escape: the owner closes the panel.
    public var onClose: (() -> Void)?
    /// The panel's size changed with its content's shape (a battery came or went).
    public var onResize: ((CGSize) -> Void)?
    /// The offscreen renders only: draw a stand-in for the popover's own ground, which only the window server draws.
    public var standInGround = false
    /// Forces a look (the renders); nil reads it from the view and the person's display settings.
    public var forcedLook: PanelLook?

    public private(set) var content: PanelContent
    public private(set) var layout: PanelLayout
    /// The pointer is over this action, or it is pressed. Drawn only; nothing moves.
    public private(set) var hovered: PanelAction?
    public private(set) var pressed: PanelAction?
    /// The action the keyboard moved to; the ring shows only for it.
    public private(set) var focused: PanelAction?

    private var targets: [PanelAction: PanelTarget] = [:]
    private let diskReading = PanelReading()
    private var rowReadings: [PanelReading] = []

    public init(content: PanelContent) {
        self.content = content
        layout = PanelLayout(rows: content.rows.count, offer: content.offer != nil)
        super.init(frame: CGRect(origin: .zero, size: layout.size))
        setAccessibilityElement(false)
        for a in PanelAction.allCases { targets[a] = PanelTarget(action: a, panel: self) }
        place()
        // Increase contrast and Reduce motion change the drawing at once, only while the panel exists.
        _ = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.needsDisplay = true }
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }
    public override var intrinsicContentSize: NSSize { layout.size }
    public override func viewDidChangeEffectiveAppearance() { needsDisplay = true }

    public var look: PanelLook { forcedLook ?? PanelLook.current(for: self) }

    /// New readings. Only what changed is drawn again; the layout changes only with the content's shape.
    public func update(_ c: PanelContent) {
        guard c != content else { return }
        let old = content
        content = c
        let shape = PanelLayout(rows: c.rows.count, offer: c.offer != nil)
        if shape != layout {
            layout = shape
            setFrameSize(shape.size)
            place()
            needsDisplay = true
            onResize?(shape.size)
            return
        }
        if c.disk != old.disk { setNeedsDisplay(layout.disk) }
        for i in c.rows.indices where i >= old.rows.count || c.rows[i] != old.rows[i] { setNeedsDisplay(layout.row(i)) }
        if c.junk != old.junk || c.junkFilled != old.junkFilled { setNeedsDisplay(layout.junk.insetBy(dx: -4, dy: -4)) }
        if c.offer != old.offer, let o = layout.offer { setNeedsDisplay(o) }
        speak()
    }

    /// Lays the pointer and VoiceOver targets over the pieces, in reading order: the disk, the readings, the actions.
    private func place() {
        diskReading.frame = layout.disk
        while rowReadings.count < content.rows.count { rowReadings.append(PanelReading()) }
        while rowReadings.count > content.rows.count { rowReadings.removeLast() }
        subviews = [diskReading] + rowReadings + PanelAction.allCases.compactMap { targets[$0] }
        for (i, r) in rowReadings.enumerated() { r.frame = layout.row(i) }
        for (a, t) in targets {
            if let f = layout.frame(a) {
                t.frame = f
                t.isHidden = false
            } else {
                t.isHidden = true
            }
        }
        speak()
    }

    /// VoiceOver's names and values: the menu's own lines.
    private func speak() {
        diskReading.set(name: "Free space", value: content.disk.spoken)
        for (i, r) in rowReadings.enumerated() where i < content.rows.count {
            r.set(name: content.rows[i].kind.name, value: content.rows[i].spoken)
        }
        for (a, t) in targets { t.setAccessibilityLabel(title(a)) }
    }

    public func title(_ a: PanelAction) -> String {
        switch a {
        case .junk: content.junk
        case .offer: content.offer ?? ""
        case .open, .settings, .quit: a.title
        }
    }

    /// The actions the keyboard walks, in order, as shown.
    public var actions: [PanelAction] { PanelAction.allCases.filter { layout.frame($0) != nil } }

    // MARK: pointer and keyboard

    /// The pointer over an action, or nil. Public for the offscreen renders of the hover state.
    public func hover(_ a: PanelAction?) {
        guard hovered != a else { return }
        for x in [hovered, a].compactMap({ $0 }) { redraw(x) }
        hovered = a
    }

    func press(_ a: PanelAction?) {
        guard pressed != a else { return }
        for x in [pressed, a].compactMap({ $0 }) { redraw(x) }
        pressed = a
    }

    func perform(_ a: PanelAction) {
        guard layout.frame(a) != nil else { return }
        onAction?(a)
    }

    private func redraw(_ a: PanelAction) {
        if let f = layout.frame(a) { setNeedsDisplay(f.insetBy(dx: -6, dy: -6)) }
    }

    /// Moves the keyboard's focus by `step` actions, from none to the first or the last.
    public func moveFocus(_ step: Int) {
        let list = actions
        guard !list.isEmpty else { return }
        let next: Int
        if let f = focused, let i = list.firstIndex(of: f) {
            next = (i + step + list.count) % list.count
        } else {
            next = step > 0 ? 0 : list.count - 1
        }
        if let f = focused { redraw(f) }
        focused = list[next]
        redraw(list[next])
        if let t = targets[list[next]] { NSAccessibility.post(element: t, notification: .focusedUIElementChanged) }
    }

    /// Clears the keyboard's focus, as when the panel opens again.
    public func resetFocus() {
        if let f = focused { redraw(f) }
        focused = nil
        hover(nil)
        press(nil)
    }

    public override func keyDown(with e: NSEvent) {
        let shift = e.modifierFlags.contains(.shift)
        switch e.keyCode {
        case 48: moveFocus(shift ? -1 : 1)          // Tab, Shift-Tab
        case 124, 125: moveFocus(1)                  // Right, Down
        case 123, 126: moveFocus(-1)                 // Left, Up
        case 36, 76, 49:                             // Return, Enter, Space
            // With no focus, Return presses the filled button, as on the app's stage.
            if let f = focused { perform(f) } else if e.keyCode != 49, content.junkFilled { perform(.junk) }
        case 53: onClose?()                          // Escape
        default: super.keyDown(with: e)
        }
    }

    public override func cancelOperation(_ sender: Any?) { onClose?() }

    /// The menu's own keys: Command-comma opens Settings, Command-Q quits.
    public override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else { return super.performKeyEquivalent(with: e) }
        switch e.charactersIgnoringModifiers {
        case ",": perform(.settings); return true
        case "q": perform(.quit); return true
        default: return super.performKeyEquivalent(with: e)
        }
    }

    // MARK: drawing

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let look = look
        if standInGround {
            ctx.addPath(PanelShape.rounded(bounds, radius: PanelMetrics.popoverRadius))
            ctx.setFillColor(look.c(PanelPalette.windowGround))
            ctx.fillPath()
        }
        if layout.disk.intersects(dirtyRect) { drawDisk(ctx, look) }
        if layout.rows.intersects(dirtyRect) {
            box(ctx, layout.rows, look)
            for (i, row) in content.rows.enumerated() where layout.row(i).intersects(dirtyRect) {
                drawRow(row, in: layout.row(i), ctx, look)
            }
        }
        for a in actions {
            guard let f = layout.frame(a), f.insetBy(dx: -6, dy: -6).intersects(dirtyRect) else { continue }
            drawAction(a, in: f, ctx, look)
        }
    }

    private func box(_ ctx: CGContext, _ r: CGRect, _ look: PanelLook, fill: CGColor? = nil) {
        let path = PanelShape.rounded(r, radius: PanelMetrics.radius)
        ctx.addPath(path)
        ctx.setFillColor(fill ?? look.c(PanelPalette.box))
        ctx.fillPath()
        if let edge = look.edge {
            ctx.addPath(PanelShape.rounded(r.insetBy(dx: 0.5, dy: 0.5), radius: PanelMetrics.radius - 0.5))
            ctx.setStrokeColor(edge)
            ctx.setLineWidth(1)
            ctx.strokePath()
        }
    }

    private func drawDisk(_ ctx: CGContext, _ look: PanelLook) {
        let r = layout.disk
        let m = PanelMetrics.self
        box(ctx, r, look)
        let pie = CGRect(x: r.minX + m.padding, y: r.midY - m.pie / 2, width: m.pie, height: m.pie)
        PanelDrawing.pie(ctx, in: pie, used: content.disk.used, look: look)
        let x = pie.maxX + m.pieGap
        let width = r.maxX - m.padding - x
        let figure = PanelType.display(PanelType.diskFigureSize)
        let total = PanelType.body
        let lines: [(String, NSFont, NSColor)] = [(content.disk.figure, figure, look.ns(PanelPalette.text))]
            + (content.disk.total.map { [($0, total, look.ns(look.secondary))] } ?? [])
        PanelDrawing.stack(lines, x: x, width: width, centerY: r.midY, gap: 2)
    }

    private func drawRow(_ row: PanelContent.Row, in r: CGRect, _ ctx: CGContext, _ look: PanelLook) {
        let m = PanelMetrics.self
        let ring = CGRect(x: r.minX + m.padding, y: r.midY - m.ring / 2, width: m.ring, height: m.ring)
        if row.hasRing { PanelDrawing.ring(ctx, in: ring, share: row.share, look: look) }
        // The mark's ink centred in the ring; the ring centred on the figure's capitals.
        let layers = row.kind.mark.layers, ink = MarkBesideText.ink(layers)
        let mark = MarkBesideText.markRect(ink: ink, side: m.ringMark, inkLeft: ring.midX - ink.width * m.ringMark / 2, centerY: ring.midY)
        IconPath.draw(layers, in: ctx, rect: mark, color: look.c(PanelPalette.text))
        let x = ring.maxX + m.padding
        let end = r.maxX - m.padding
        var detailStart = end
        if let d = row.detail {
            let font = row.detailIsFigure ? PanelType.medium : PanelType.body
            let color = row.detailIsFigure ? look.ns(PanelPalette.text) : look.ns(look.secondary)
            let w = PanelDrawing.width(d, font)
            detailStart = max(x + 40, end - w)
            PanelDrawing.line(d, font: font, color: color, x: detailStart, width: end - detailStart, centerY: r.midY)
        }
        PanelDrawing.line(row.figure, font: PanelType.medium, color: look.ns(PanelPalette.text), x: x,
                          width: max(0, detailStart - 12 - x), centerY: r.midY)
    }

    private func drawAction(_ a: PanelAction, in r: CGRect, _ ctx: CGContext, _ look: PanelLook) {
        let m = PanelMetrics.self
        let hot = hovered == a, down = pressed == a
        switch a {
        case .junk, .offer:
            let filled = a == .junk && content.junkFilled
            var ground = filled ? PanelPalette.press : PanelPalette.box
            // Hover goes brighter; pressed a little darker (pers-design 11).
            if down { ground = ground.toward(0x000000, 0.08) } else if hot { ground = ground.toward(0xFFFFFF, filled ? 0.12 : (look.dark ? 0.06 : 0.6)) }
            box(ctx, r, look, fill: look.c(ground))
            let ink = filled ? look.c(PanelPalette.pressLabel) : look.c(a == .offer ? look.secondary : PanelPalette.text)
            let inkNS = NSColor(cgColor: ink) ?? .labelColor
            var x = r.minX + m.padding
            // Marks by their ink: the broom's on the padding, the arrow's on the far padding, both centred on the
            // band's middle, where the words' capitals are; the words a mark's gap from each.
            let gap = MarkBesideText.gap(PanelType.bodySize)
            if a == .junk {
                let layers = MenuMark.clean.layers, inkBox = MarkBesideText.ink(layers)
                let mark = MarkBesideText.markRect(ink: inkBox, side: m.bandMark, inkLeft: x, centerY: r.midY)
                IconPath.draw(layers, in: ctx, rect: mark, color: ink)
                x += inkBox.width * m.bandMark + gap
            }
            let arrowLayers = MenuMark.arrowRight.layers, arrowInk = MarkBesideText.ink(arrowLayers)
            let arrowLeft = r.maxX - m.padding - arrowInk.width * m.bandMark
            IconPath.draw(arrowLayers, in: ctx, rect: MarkBesideText.markRect(ink: arrowInk, side: m.bandMark, inkLeft: arrowLeft, centerY: r.midY), color: ink)
            let font = filled ? PanelType.emphasis : PanelType.body
            PanelDrawing.lines(title(a), font: font, color: inkNS, x: x, width: arrowLeft - gap - x, centerY: r.midY, maxLines: 2)
        case .open, .settings, .quit:
            var fill = PanelPalette.quietFill
            if down { fill = fill.toward(0x000000, 0.05) } else if hot && look.dark { fill = fill.toward(0xFFFFFF, 0.08) }
            if hot && !look.dark && !down {
                // A white button has nothing brighter: it lifts with a soft shadow instead.
                ctx.saveGState()
                ctx.setShadow(offset: CGSize(width: 0, height: 1), blur: 4, color: look.c(PanelPalette.quietShadow))
                ctx.addPath(PanelShape.rounded(r, radius: m.radius))
                ctx.setFillColor(look.c(fill))
                ctx.fillPath()
                ctx.restoreGState()
            }
            ctx.addPath(PanelShape.rounded(r, radius: m.radius))
            ctx.setFillColor(look.c(fill))
            ctx.fillPath()
            ctx.addPath(PanelShape.rounded(r.insetBy(dx: 0.5, dy: 0.5), radius: m.radius - 0.5))
            ctx.setStrokeColor(look.quietEdge)
            ctx.setLineWidth(1)
            ctx.strokePath()
            PanelDrawing.line(a.title, font: PanelType.body, color: look.ns(PanelPalette.text), x: r.minX + 4,
                              width: r.width - 8, centerY: r.midY, align: .center)
        }
        if focused == a {
            let out = m.focusOut + m.focusLine / 2
            ctx.addPath(PanelShape.rounded(r.insetBy(dx: -out, dy: -out), radius: m.radius + out))
            ctx.setStrokeColor(look.c(PanelPalette.press))
            ctx.setLineWidth(m.focusLine)
            ctx.strokePath()
        }
    }
}

/// A reading under the drawing: no pointer target, read by VoiceOver as text with its name and value.
@MainActor
final class PanelReading: NSView {
    init() {
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func set(name: String, value: String) {
        if accessibilityLabel() != name { setAccessibilityLabel(name) }
        if (accessibilityValue() as? String) != value { setAccessibilityValue(value) }
    }
}

/// An action's target over its drawing: the pointer's hover and press, and VoiceOver's button. It draws nothing.
@MainActor
final class PanelTarget: NSView {
    let action: PanelAction
    weak var panel: PanelView?
    private var area: NSTrackingArea?

    init(action: PanelAction, panel: PanelView) {
        self.action = action
        self.panel = panel
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(a)
        area = a
    }

    override func mouseEntered(with event: NSEvent) { panel?.hover(action) }
    override func mouseExited(with event: NSEvent) {
        if panel?.hovered == action { panel?.hover(nil) }
        if panel?.pressed == action { panel?.press(nil) }
    }

    override func mouseDown(with event: NSEvent) { panel?.press(action) }

    override func mouseDragged(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        panel?.press(inside ? action : nil)
    }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        panel?.press(nil)
        if inside { panel?.perform(action) }
    }

    override func accessibilityPerformPress() -> Bool {
        panel?.perform(action)
        return true
    }
}

/// The drawings: the pie, the rings and the text.
@MainActor
public enum PanelDrawing {
    /// The disk as the pie of the app's icon: the part in use in the accent, the free slice at the lower right in the
    /// icon's light tone, kept in place a constant gap from the rest. Every tip and the slice's corner are rounded at
    /// one radius; the notch's corner is concentric with it, so the gap keeps its width round the corner too. The
    /// slice is the real free share, held between a floor and a ceiling so both pieces stay whole. Nil: the disk was
    /// not read, a whole disc in the light tone.
    public static func pie(_ ctx: CGContext, in r: CGRect, used: Double?, look: PanelLook) {
        let c = CGPoint(x: r.midX, y: r.midY)
        let radius = r.width / 2
        let at = CGFloat.pi / 4   // the slice's middle: the lower right, y down
        var parts: [(CGPath, CGColor)] = []
        if let used {
            let free = PieShape.shown(free: 1 - used)
            let shape = PieShape(radius: radius, gap: PanelMetrics.pieSliceGap, round: PanelMetrics.pieRound,
                                 free: free, at: at)
            var place = CGAffineTransform(translationX: c.x, y: c.y)
            parts.append((shape.used.copy(using: &place) ?? shape.used, look.c(PanelPalette.press)))
            parts.append((shape.slice.copy(using: &place) ?? shape.slice, look.c(PanelPalette.pieSlice)))
        } else {
            parts.append((CGPath(ellipseIn: CGRect(x: c.x - radius, y: c.y - radius, width: 2 * radius, height: 2 * radius),
                                 transform: nil), look.c(PanelPalette.pieSlice)))
        }
        for (p, color) in parts {
            ctx.addPath(p)
            ctx.setFillColor(color)
            ctx.fillPath()
            if let edge = look.edge {
                ctx.addPath(p)
                ctx.setStrokeColor(edge)
                ctx.setLineWidth(1)
                ctx.strokePath()
            }
        }
    }

    /// A ring: the track, and the share from the top, clockwise, with round ends. Nil: the track alone.
    public static func ring(_ ctx: CGContext, in r: CGRect, share: Double?, look: PanelLook) {
        let line = PanelMetrics.ringLine
        let c = CGPoint(x: r.midX, y: r.midY)
        let radius = r.width / 2 - line / 2
        ctx.setLineWidth(line)
        ctx.addEllipse(in: CGRect(x: c.x - radius, y: c.y - radius, width: 2 * radius, height: 2 * radius))
        ctx.setStrokeColor(look.edge ?? look.c(PanelPalette.track))
        ctx.strokePath()
        guard let share, share > 0 else { return }
        let top = -CGFloat.pi / 2
        ctx.setLineCap(.round)
        if share >= 1 {
            ctx.addEllipse(in: CGRect(x: c.x - radius, y: c.y - radius, width: 2 * radius, height: 2 * radius))
        } else {
            ctx.addArc(center: c, radius: radius, startAngle: top, endAngle: top + 2 * .pi * CGFloat(share), clockwise: false)
        }
        ctx.setStrokeColor(look.c(PanelPalette.blue))
        ctx.strokePath()
        ctx.setLineCap(.butt)
    }

    static func attributes(_ font: NSFont, _ color: NSColor, align: NSTextAlignment = .left,
                           wrap: Bool = false) -> [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.alignment = align
        p.lineBreakMode = wrap ? .byWordWrapping : .byTruncatingTail
        return [.font: font, .foregroundColor: color, .paragraphStyle: p]
    }

    public static func width(_ s: String, _ font: NSFont) -> CGFloat {
        ceil((s as NSString).size(withAttributes: [.font: font]).width)
    }

    /// Where a line's box starts so its capitals are centred on `centerY` (docs/DESIGN.md section 11): the
    /// baseline goes half the cap height under the centre, and the box starts the typesetter's baseline offset above
    /// it. A mark beside it is centred on `centerY` by its ink.
    public static func lineTop(capsCenteredOn centerY: CGFloat, font: NSFont) -> CGFloat {
        // On the half point, where text drawing would snap it anyway on a 2x screen: rounded here, it lands on the
        // nearest one instead of the next one down.
        (MarkBesideText.baseline(capsCenteredOn: centerY, font: font) * 2).rounded() / 2 - drawnBaselineDepth(font)
    }

    /// How far under the top of its box string drawing puts a line's baseline: read from a line laid out the way
    /// `draw(with:options:)` lays it out, once per font.
    static func drawnBaselineDepth(_ font: NSFont) -> CGFloat {
        let key = "\(font.fontName)@\(font.pointSize)"
        if let v = drawnBaselineDepths[key] { return v }
        let storage = NSTextStorage(string: "H", attributes: [.font: font])
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 1000, height: 1000))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        let v = manager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil).minY + manager.location(forGlyphAt: 0).y
        drawnBaselineDepths[key] = v
        return v
    }
    nonisolated(unsafe) static var drawnBaselineDepths: [String: CGFloat] = [:]

    /// One line with its capitals centred on `centerY`, cut short with an ellipsis when wider than `width`.
    public static func line(_ s: String, font: NSFont, color: NSColor, x: CGFloat, width: CGFloat, centerY: CGFloat,
                            align: NSTextAlignment = .left) {
        guard width > 0 else { return }
        let h = ceil(font.ascender - font.descender)
        let rect = CGRect(x: x, y: lineTop(capsCenteredOn: centerY, font: font), width: width, height: h + 1)
        (s as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                             attributes: attributes(font, color, align: align))
    }

    /// Up to `maxLines` lines that wrap at words, centred on `centerY` as a block.
    public static func lines(_ s: String, font: NSFont, color: NSColor, x: CGFloat, width: CGFloat, centerY: CGFloat,
                             maxLines: Int) {
        guard width > 0 else { return }
        // Text that wraps never leaves one word alone on its last line: the last two words keep together.
        var s = s
        if maxLines > 1, let i = s.lastIndex(of: " ") { s.replaceSubrange(i...i, with: "\u{00A0}") }
        let attrs = attributes(font, color, wrap: true)
        let lineH = ceil(font.ascender - font.descender + font.leading)
        let fit = (s as NSString).boundingRect(with: CGSize(width: width, height: lineH * CGFloat(maxLines)),
                                               options: [.usesLineFragmentOrigin], attributes: attrs)
        let h = min(ceil(fit.height), lineH * CGFloat(maxLines))
        // One line: its capitals on `centerY`. More: the block's ink (first capitals to last baseline) centred there.
        let lines = max(1, Int((h / lineH).rounded()))
        let first = centerY - (CGFloat(lines - 1) * lineH) / 2
        let rect = CGRect(x: x, y: lineTop(capsCenteredOn: first, font: font), width: width, height: h + 1)
        (s as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
    }

    /// Lines of different fonts one under the other, the block centred on `centerY`. Each line keeps the place of
    /// its box; the box's middle is where its capitals go.
    public static func stack(_ lines: [(String, NSFont, NSColor)], x: CGFloat, width: CGFloat, centerY: CGFloat, gap: CGFloat) {
        let heights = lines.map { ceil($0.1.ascender - $0.1.descender) }
        var y = centerY - (heights.reduce(0, +) + gap * CGFloat(max(0, lines.count - 1))) / 2
        for (i, l) in lines.enumerated() {
            line(l.0, font: l.1, color: l.2, x: x, width: width, centerY: y + heights[i] / 2)
            y += heights[i] + gap
        }
    }
}

extension MenuMark {
    /// The mark's layers, read once and kept.
    @MainActor public var layers: [IconLayer] {
        if let l = MenuMarkCache.layers[self] { return l }
        let l = IconPath.layers(data, grid: 24)
        MenuMarkCache.layers[self] = l
        return l
    }
}

@MainActor enum MenuMarkCache {
    static var layers: [MenuMark: [IconLayer]] = [:]
}
