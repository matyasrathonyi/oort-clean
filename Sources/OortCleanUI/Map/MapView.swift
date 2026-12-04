// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The Map on screen: one view whose blocks are Core Animation layers (`MapLayers`), moved by `MapAnimator` on a
// display link that runs only while something moves. Layouts and label images are made off the main thread.
// Pointer, keyboard and VoiceOver reach every block.

import AppKit
import os
import SwiftUI

/// What the hover card shows.
public struct MapHover: Equatable, Sendable {
    public var id: MapID
    public var name: String
    public var size: String
    public var place: String
    public var kind: MapKind
    /// Where the pointer entered the block, in the Map's coordinates.
    public var point: CGPoint

    public init(id: MapID, name: String, size: String, place: String, kind: MapKind, point: CGPoint) {
        self.id = id; self.name = name; self.size = size; self.place = place; self.kind = kind; self.point = point
    }
}

let frameLog = Logger(subsystem: "com.oortclean.app", category: "frames")

@MainActor
public final class MapNSView: NSView {
    var tree: MapNode?
    var treeVersion = -1
    var focus: MapID = MapAdapter.rootID
    var dark = false
    var onZoom: (MapID) -> Void = { _ in }
    var onHover: (MapHover?) -> Void = { _ in }

    let animator = MapAnimator()
    let layers = MapLayers()
    private var labels: [MapID: MapLabelImage] = [:]
    private var syncedCount = 0
    private var order: [MapID: [MapID]] = [:]
    private var generation = 0
    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?
    private var hovered: MapID?
    private var keyFocus: MapID?
    private var keyRing = false
    private var laidOutSize: CGSize = .zero
    private let stats = FrameStats()
    /// For filming the Map's motion: `defaults write com.oortclean.app OortCleanSlowMotion -float 10` plays it ten
    /// times slower. Not shown anywhere in the app.
    static let slowMotion = max(1, UserDefaults.standard.double(forKey: "OortCleanSlowMotion"))

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(layers.root)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Disk map")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }
    public override var canBecomeKeyView: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: input from SwiftUI

    func update(tree: MapNode?, version: Int, focus: MapID, dark: Bool, reduceMotion: Bool) {
        var changed = false
        if dark != self.dark { self.dark = dark; changed = true }
        if reduceMotion != animator.reduceMotion { animator.reduceMotion = reduceMotion }
        if version != treeVersion { self.tree = tree; treeVersion = version; changed = true }
        if focus != self.focus { self.focus = focus; changed = true; if keyRing { keyFocus = nil } }
        if changed { relayout(snap: false) }
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layers.root.frame = bounds
        CATransaction.commit()
        if newSize != laidOutSize { relayout(snap: animator.layout != nil) }
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        relayout(snap: true)
    }

    private var scale: CGFloat { window?.backingScaleFactor ?? 2 }

    private func sync(reorder: Bool, atRest: Bool = false) {
        layers.sync(animator.blocks, labels: labels, dark: dark, scale: scale, hovered: hovered,
                    keyFocus: keyRing ? keyFocus : nil, reorder: reorder, atRest: atRest)
        syncedCount = animator.blocks.count
    }

    private func relayout(snap: Bool) {
        guard let tree, bounds.width > 8, bounds.height > 8 else { return }
        generation += 1
        let g = generation, f = focus, b = bounds, o = order, dark = dark, scale = scale
        laidOutSize = bounds.size
        let t0 = monotonic()
        Task.detached(priority: .userInitiated) {
            let l = MapLayoutEngine.layout(root: tree, focus: f, bounds: b, previousOrder: o)
            let labels = MapLabels.images(for: l, dark: dark, scale: scale)
            let ms = (monotonic() - t0) * 1000
            await MainActor.run { [weak self] in
                guard let self, g == self.generation else { return }
                let a0 = monotonic()
                self.order = l.order
                self.labels = labels
                self.animator.apply(l, snap: snap || self.animator.layout == nil && self.animator.reduceMotion)
                self.sync(reorder: true)
                self.stats.begin(blocks: l.blocks.count, layoutMs: ms, applyMs: (monotonic() - a0) * 1000)
                self.startLink()
                self.refreshAccessibility()
            }
        }
    }

    // MARK: frames

    private func startLink() {
        if link == nil {
            let l = displayLink(target: self, selector: #selector(tick(_:)))
            l.add(to: .main, forMode: .common)
            link = l
        }
        lastTimestamp = nil
        link?.isPaused = false
    }

    @objc private func tick(_ l: CADisplayLink) {
        let now = l.timestamp
        let dt = lastTimestamp.map { now - $0 } ?? (l.targetTimestamp - l.timestamp)
        lastTimestamp = now
        let t0 = monotonic()
        let moving = animator.step(CGFloat(dt / Self.slowMotion))
        // Blocks that finished leaving are gone from the animator; their layers go too.
        sync(reorder: animator.blocks.count != syncedCount, atRest: !moving)
        let t1 = monotonic()
        // Send the frame to the render server now, so its cost is counted in this frame's main-thread time.
        CATransaction.flush()
        let t2 = monotonic()
        stats.frame(interval: dt, mainMs: (t2 - t0) * 1000, flushMs: (t2 - t1) * 1000)
        if !moving {
            l.isPaused = true
            stats.end()
        }
    }

    // MARK: pointer

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    public override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        setHover(animator.hit(p), at: p)
    }

    public override func mouseExited(with event: NSEvent) { setHover(nil, at: .zero) }

    private func setHover(_ b: LiveBlock?, at p: CGPoint) {
        let id = b?.block.id
        guard id != hovered else { return }
        hovered = id
        sync(reorder: false, atRest: !animator.isMoving)
        onHover(b.map { MapHover(id: $0.block.id, name: $0.block.name, size: $0.block.sizeText, place: $0.block.place,
                                 kind: $0.block.kind, point: p) })
    }

    public override func mouseDown(with event: NSEvent) {
        // A click puts the keyboard on the Map, so arrow keys and Return work after it.
        window?.makeFirstResponder(self)
    }

    public override func mouseUp(with event: NSEvent) {
        keyRing = false
        let p = convert(event.locationInWindow, from: nil)
        guard let b = animator.hit(p) else { return }
        press(b.block)
    }

    public override func otherMouseUp(with event: NSEvent) {
        // The mouse's back button.
        if event.buttonNumber == 3 { zoomOut() }
    }

    public override func swipe(with event: NSEvent) {
        if event.deltaX > 0 { zoomOut() }
    }

    private func press(_ b: PlacedBlock) {
        // A press goes into the block one level under the focus that holds the pressed one.
        guard let top = animator.layout?.blocks.first(where: { $0.id == b.top }), top.hasChildren else { return }
        onZoom(top.id)
    }

    func zoomOut() {
        guard let tree, let (_, path) = tree.find(focus), path.count > 1 else { return }
        keyFocus = focus
        onZoom(path[path.count - 2])
    }

    // MARK: keyboard

    private var topBlocks: [PlacedBlock] { animator.layout?.blocks.filter { $0.level == 1 } ?? [] }

    public override func keyDown(with event: NSEvent) {
        let tops = topBlocks
        switch event.keyCode {
        case 123, 126, 124, 125: // left, up, right, down
            guard !tops.isEmpty else { return }
            keyRing = true
            let cur = tops.first { $0.id == keyFocus }
            keyFocus = next(from: cur, in: tops, key: event.keyCode)?.id ?? tops.first?.id
            sync(reorder: false, atRest: !animator.isMoving)
            if let b = tops.first(where: { $0.id == keyFocus }) {
                onHover(MapHover(id: b.id, name: b.name, size: b.sizeText, place: b.place, kind: b.kind,
                                 point: CGPoint(x: b.rect.midX, y: b.rect.midY)))
            }
        case 36, 49, 76: // return, space, enter
            if let b = tops.first(where: { $0.id == keyFocus }) { press(b) }
        case 53, 51: // escape, delete
            zoomOut()
        default:
            super.keyDown(with: event)
        }
    }

    /// The nearest block in the direction of an arrow key.
    private func next(from cur: PlacedBlock?, in tops: [PlacedBlock], key: UInt16) -> PlacedBlock? {
        guard let cur else { return tops.first }
        let c = CGPoint(x: cur.rect.midX, y: cur.rect.midY)
        var best: (PlacedBlock, CGFloat)?
        for b in tops where b.id != cur.id {
            let d = CGPoint(x: b.rect.midX - c.x, y: b.rect.midY - c.y)
            let ok: Bool
            switch key {
            case 123: ok = d.x < -1
            case 124: ok = d.x > 1
            case 126: ok = d.y < -1
            default: ok = d.y > 1
            }
            guard ok else { continue }
            let along = key == 123 || key == 124 ? abs(d.x) : abs(d.y)
            let across = key == 123 || key == 124 ? abs(d.y) : abs(d.x)
            let score = along + 2 * across
            if best == nil || score < best!.1 { best = (b, score) }
        }
        return best?.0 ?? cur
    }

    public override func becomeFirstResponder() -> Bool { true }
    public override func resignFirstResponder() -> Bool {
        keyRing = false
        sync(reorder: false, atRest: !animator.isMoving)
        return true
    }

    // MARK: VoiceOver

    private var elements: [MapElement] = []

    private func refreshAccessibility() {
        guard let l = animator.layout else { return }
        var byID: [MapID: MapElement] = [:]
        var tops: [MapElement] = []
        for b in l.blocks where b.level >= 1 && b.level <= 2 {
            let e = MapElement(block: b, view: self)
            byID[b.id] = e
            if b.level == 1 { tops.append(e) } else if let p = byID[b.parent] { p.kids.append(e); e.setAccessibilityParent(p) }
        }
        elements = tops
        setAccessibilityChildren(tops)
    }

    fileprivate func pressFromAccessibility(_ b: PlacedBlock) { press(b) }
}

/// One block for VoiceOver: its name and size, and a press that goes inside it.
@MainActor
final class MapElement: NSAccessibilityElement {
    let block: PlacedBlock
    weak var view: MapNSView?
    var kids: [MapElement] = [] { didSet { setAccessibilityChildren(kids) } }

    init(block: PlacedBlock, view: MapNSView) {
        self.block = block
        self.view = view
        super.init()
        setAccessibilityParent(view)
        setAccessibilityRole(block.hasChildren ? .button : .staticText)
        setAccessibilityEnabled(true)
        setAccessibilityLabel("\(block.name), \(block.sizeText)")
        setAccessibilityHelp(kindText(block.kind) + ". " + block.place)
    }

    override func accessibilityFrameInParentSpace() -> NSRect {
        // The view is flipped; the parent space of an element is the view's own coordinates, bottom up.
        guard let v = view else { return block.rect }
        return NSRect(x: block.rect.minX, y: v.bounds.height - block.rect.maxY, width: block.rect.width, height: block.rect.height)
    }

    override func accessibilityPerformPress() -> Bool {
        view?.pressFromAccessibility(block)
        return true
    }
}

func kindText(_ k: MapKind) -> String {
    switch k {
    case .canGo: "Can go"
    case .held: "Held for undo"
    case .yourFiles: "Your files"
    case .apps: "Apps"
    case .developer: "Developer and tools"
    case .system: "macOS and system"
    case .notVisible: "Not visible to this scan"
    }
}

/// Frame pacing and draw time while the Map moves. Written to the log when `OortCleanFrameLog` is set
/// (`defaults write com.oortclean.app OortCleanFrameLog -bool YES`), and kept for the debug overlay.
@MainActor
final class FrameStats {
    private var intervals: [Double] = []
    private var mains: [Double] = []
    private var flushes: [Double] = []
    private var blocks = 0
    private var layoutMs = 0.0
    private var applyMs = 0.0
    private var active = false
    static let enabled = UserDefaults.standard.bool(forKey: "OortCleanFrameLog")

    func begin(blocks: Int, layoutMs: Double, applyMs: Double) {
        if active { end() }
        active = true
        self.blocks = blocks; self.layoutMs = layoutMs; self.applyMs = applyMs
        intervals.removeAll(keepingCapacity: true); mains.removeAll(keepingCapacity: true); flushes.removeAll(keepingCapacity: true)
    }

    func frame(interval: Double, mainMs: Double, flushMs: Double) {
        guard active else { return }
        intervals.append(interval * 1000); mains.append(mainMs); flushes.append(flushMs)
    }

    func end() {
        guard active else { return }
        active = false
        guard Self.enabled, intervals.count > 1 else { return }
        let i = Array(intervals.dropFirst())
        let line = String(format: "map transition: blocks %d, layout and labels %.1f ms off main, apply %.2f ms, frames %d, interval median %.2f p99 %.2f max %.2f ms, main per frame median %.3f p99 %.3f max %.3f ms (of which the flush to the render server median %.3f max %.3f ms), frames over 1.5x interval %d",
                          blocks, layoutMs, applyMs, intervals.count, pct(i, 0.5), pct(i, 0.99), i.max() ?? 0,
                          pct(mains, 0.5), pct(mains, 0.99), mains.max() ?? 0, pct(flushes, 0.5), flushes.max() ?? 0, i.filter { $0 > 1.5 * pct(i, 0.5) }.count)
        frameLog.log("\(line, privacy: .public)")
    }
}

func pct(_ a: [Double], _ p: Double) -> Double {
    guard !a.isEmpty else { return 0 }
    let s = a.sorted()
    return s[min(s.count - 1, Int((Double(s.count - 1) * p).rounded()))]
}

func monotonic() -> Double {
    var t = timespec()
    clock_gettime(CLOCK_MONOTONIC_RAW, &t)
    return Double(t.tv_sec) + Double(t.tv_nsec) / 1e9
}

// MARK: SwiftUI

/// The Map in a SwiftUI page. Live it is `MapNSView`; drawn off screen it is a `Canvas` with the same renderer at rest.
struct MapCanvas: View {
    var model: MapModel
    @Environment(\.live) private var live
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if live {
            MapRepresentable(model: model, dark: scheme == .dark, reduceMotion: reduceMotion)
        } else {
            let tree = model.tree, focus = model.focus, dark = scheme == .dark, hover = model.hover?.id
            Canvas { ctx, size in
                guard let tree else { return }
                let l = MapLayoutEngine.layout(root: tree, focus: focus, bounds: CGRect(origin: .zero, size: size))
                let a = MapAnimator()
                a.apply(l, snap: true)
                a.finish()
                ctx.withCGContext { cg in
                    MapRenderer().draw(a.blocks, in: cg, state: MapDrawState(dark: dark, hovered: hover))
                }
            }
        }
    }
}

struct MapRepresentable: NSViewRepresentable {
    var model: MapModel
    var dark: Bool
    var reduceMotion: Bool

    func makeNSView(context: Context) -> MapNSView {
        let v = MapNSView(frame: .zero)
        v.onZoom = { id in model.zoom(to: id) }
        v.onHover = { h in model.hover = h }
        return v
    }

    func updateNSView(_ v: MapNSView, context: Context) {
        v.update(tree: model.tree, version: model.version, focus: model.focus, dark: dark, reduceMotion: reduceMotion)
    }
}
