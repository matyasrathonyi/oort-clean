// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The Map on screen: one view whose blocks are Core Animation layers (`MapLayers`), moved by `MapAnimator` on a
// display link that runs only while something moves. Layouts and label images are made off the main thread.
// Pointer, touch, keyboard and VoiceOver reach every block. A press acts on the block the person can read and aim at:
// the deepest block under the point that carries its own label (`MapHit`). It gives that block by 3 % for at least
// `PressTiming.minimumVisible`, whatever the input, and the zoom into it starts when the press-in has shown
// (`PressTiming.actionDelay`). The pointer highlights the same block and the detail line under the Map tells about it;
// a finger that rests on a block does the same (docs/DESIGN.md sections 1, 4 and 9). Pointer moves are gathered to one
// per display frame, and the block under the point is found through an index kept while the Map rests.

import AppKit
import os
import Quartz
import SwiftUI

/// The block under the pointer (or focused, or rested on), for the detail line under the Map.
public struct MapHover: Equatable, Sendable {
    public var id: MapID
    public var detail: DetailInfo

    public init(_ b: PlacedBlock) {
        id = b.id
        detail = b.detail
    }
}

extension PlacedBlock {
    /// What the detail line and VoiceOver say about the block: its name, its kind, its sentence and its size, with
    /// its own colour as the chip.
    public var detail: DetailInfo {
        DetailInfo(id: String(id), name: name, kind: label.isEmpty ? kindText(kind) : label, sentence: place, size: sizeText,
                   chip: Tone(MapTones.fill(kind, shade: depth, dark: false, tint: tint), MapTones.fill(kind, shade: depth, dark: true, tint: tint)),
                   hatched: kind == .notVisible)
    }
}

let frameLog = Logger(subsystem: "com.oortdrive.clean", category: "frames")
let launchLog = Logger(subsystem: "com.oortdrive.clean", category: "launch")

/// Marks of the way from launch to the first drawn Map, in the log (category `launch`), each once.
@MainActor public enum LaunchMarks {
    private static var seen = Set<String>()
    public static func mark(_ what: String) {
        guard seen.insert(what).inserted, seen.count < 16 else { return }
        let ms = msSinceProcessStart() ?? -1
        launchLog.log("\(what, privacy: .public): \(ms, format: .fixed(precision: 1), privacy: .public) ms after process start")
    }

    /// One line in the launch log: how this process was started, or why it is quitting.
    public static func note(_ what: String) {
        launchLog.log("\(what, privacy: .public)")
    }

    /// The name of the process that started this one, or that sent an Apple Event: "launchd" for a launch by
    /// LaunchServices (the Dock, Finder, `open`, a system relaunch).
    public static func processName(_ pid: pid_t) -> String {
        if let a = NSRunningApplication(processIdentifier: pid), let n = a.localizedName { return "\(n) (\(pid))" }
        var buf = [CChar](repeating: 0, count: 256)
        return proc_name(pid, &buf, UInt32(buf.count)) > 0 ? "\(String(cString: buf)) (\(pid))" : "pid \(pid)"
    }
}

/// Milliseconds since this process started, from the kernel's record of its start time.
func msSinceProcessStart() -> Double? {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
    guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return nil }
    let start = info.kp_proc.p_un.__p_starttime
    var now = timeval()
    gettimeofday(&now, nil)
    return Double(now.tv_sec - start.tv_sec) * 1000 + Double(now.tv_usec - start.tv_usec) / 1000
}

@MainActor
public final class MapNSView: NSView {
    var tree: MapNode?
    var treeVersion = -1
    var arrival: MapArrival = .reflow
    private var firstFrameLogged = false
    var focus: MapID = MapAdapter.rootID
    var dark = false
    var onZoom: (MapID) -> Void = { _ in }
    var onHover: (MapHover?) -> Void = { _ in }
    /// A block with nothing inside was pressed. Returns whether the page did something with it (Files picks the
    /// file; the Overview opens System Data for the remainder).
    var onPick: (MapID) -> Bool = { _ in false }
    /// The context menu of a block (`MapMenu`), from the page that owns the Map. Nil: no menu.
    var menuFor: (MapID) -> MapMenu? = { _ in nil }
    /// The menu open now and its block. The block keeps the pointer's highlight while the menu is open, so the
    /// person sees which block it is for.
    private(set) var openMenu: (block: MapID, menu: MapMenu)?
    private var controlClicked = false
    private let quickLook = MapQuickLook()
    /// The layout's measures. The app keeps the standard ones; the hover bench packs more blocks with `.dense`.
    var metrics: MapMetrics = .standard

    let animator = MapAnimator()
    let layers = MapLayers()
    private var labels: [MapID: MapLabelImage] = [:]
    private var syncedCount = 0
    private var order: [MapID: [MapID]] = [:]
    private var generation = 0
    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?
    private(set) var hovered: MapID?
    /// The pointer's last place over the Map, nil once it left. The block under it is found again when the Map comes
    /// to rest after a zoom.
    private var lastPointer: CGPoint?
    /// The newest pointer place not handled yet: moves are gathered and handled once per display frame.
    private var pendingPointer: CGPoint?
    private var pointerLink: CADisplayLink?
    /// The blocks a point can mean, kept while the Map rests; nil while it moves or after a new layout.
    private var hitIndex: MapHitIndex?
    private var keyFocus: MapID?
    private var keyRing = false
    private var laidOutSize: CGSize = .zero
    private let stats = FrameStats()
    /// The press: the pressed block gives while it lasts. Drawn from the clock on the display link.
    let pressFeedback = PressFeedback()
    /// The block the press acts on and is drawn on (`MapHit.target`), with everything inside it.
    private(set) var pressedBlock: MapID?
    /// The zoom or pick of a short press, waiting for its press-in to show. Runs once; a newer press runs it first.
    private(set) var pendingPress: Task<Void, Never>?
    private var pendingAct: PlacedBlock?
    private var pendingDue = 0.0
    private var pendingID = 0
    private var touchObserver: TouchObserver?
    private var touchStart: CGPoint?
    private(set) var peekTask: Task<Void, Never>?
    /// A finger rested on a block and the detail line tells about it; the lift does not press.
    private(set) var peeked = false
    private var peekTakesClick = false
    /// With the touch experiment on, a tap may reach the Map both as our touch lift and as AppKit's emulated click:
    /// it zooms once, whichever comes first.
    private var dedup = PressDedup()
    /// For filming the Map's motion: `defaults write com.oortdrive.clean OortCleanSlowMotion -float 10` plays it ten
    /// times slower. Not shown anywhere in the app.
    static let slowMotion = max(1, UserDefaults.standard.double(forKey: "OortCleanSlowMotion"))
    /// For measuring frame pacing where nobody can press: `defaults write com.oortdrive.clean OortCleanZoomBench -int 6`
    /// zooms into the largest top blocks and back, that many times, 1.2 s apart, once the Map is fresh. Each
    /// transition logs its frames when `OortCleanFrameLog` is set. Never set in the app.
    static let zoomBench = UserDefaults.standard.integer(forKey: "OortCleanZoomBench")
    private var benchStarted = false

    private func runZoomBench() {
        guard Self.zoomBench > 0, !benchStarted, arrival == .reflow, let tree else { return }
        benchStarted = true
        let tops = tree.children.filter { !$0.children.isEmpty }.sorted { $0.bytes > $1.bytes }.prefix(3).map(\.id)
        guard !tops.isEmpty else { return }
        Task { @MainActor [weak self] in
            for i in 0..<Self.zoomBench {
                try? await Task.sleep(for: .milliseconds(1200))
                self?.onZoom(tops[i % tops.count])
                try? await Task.sleep(for: .milliseconds(1200))
                self?.onZoom(MapAdapter.rootID)
            }
        }
    }

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(layers.root)
        // Blocks a zoom pushes off the Map, or a resize leaves outside it for a moment, are not drawn over the page.
        clipsToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Disk map")
        Self.prewarm()
        installTouchObserver()
    }

    /// The Dev build's touch experiment only (`TouchInput.gestures`, off by default): direct touches on macOS 27
    /// and later start the press at contact, a finger that rests lights up its block and fills the detail line, and the lift zooms, deduplicated
    /// against AppKit's emulated click. Off, the Map has no recognizer and a tap arrives only as a click.
    private func installTouchObserver() {
        guard #available(macOS 27.0, *), TouchInput.gestures else { return }
        let o = TouchObserver()
        o.onBegan = { [weak self] p in self?.touchBegan(at: p) }
        o.onMoved = { [weak self] p in self?.touchMoved(to: p) }
        o.onEnded = { [weak self] p, cancelled in self?.touchEnded(cancelled: cancelled, at: p) }
        addGestureRecognizer(o)
        touchObserver = o
    }

    /// The first transition after launch dropped frames in the guest while fonts, the text engine and the display
    /// link were set up for the first time. This does that work once, off the main thread where it can, before any
    /// block moves.
    private static var warmed = false
    private static func prewarm() {
        guard !warmed else { return }
        warmed = true
        Task.detached(priority: .utility) {
            let b = PlacedBlock(id: 0, parent: 0, top: 0, rect: CGRect(x: 0, y: 0, width: 160, height: 80), radius: 6, level: 1,
                                depth: 1, kind: .system, name: "Warm", sizeText: "1.0 GB", place: "", bytes: 1, hasChildren: false, nested: false)
            for dark in [false, true] { _ = MapLabels.image(for: b, dark: dark, scale: 2) }
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }
    public override var canBecomeKeyView: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: input from SwiftUI

    func update(tree: MapNode?, version: Int, arrival: MapArrival = .reflow, focus: MapID, dark: Bool, reduceMotion: Bool) {
        var changed = false
        if dark != self.dark { self.dark = dark; changed = true }
        if reduceMotion != animator.reduceMotion { animator.reduceMotion = reduceMotion }
        if version != treeVersion {
            self.tree = tree; treeVersion = version; changed = true
            // A first scan's blocks arrive biggest first even when a second tree comes before the first layout.
            self.arrival = animator.layout == nil && self.arrival == .biggestFirst ? .biggestFirst : arrival
        }
        if focus != self.focus {
            self.focus = focus; changed = true
            if keyRing { keyFocus = nil }
            // The model cleared its hover with the zoom; the highlight goes too (the model is not told again, inside
            // SwiftUI's update), and comes back on the block under the pointer when the Map rests.
            setHover(nil, tell: false)
        }
        if changed { relayout(snap: false) }
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layers.root.frame = bounds
        CATransaction.commit()
        // A window resize follows the pointer, so blocks jump with it. A change of the page's state (the Map
        // making room for a result) is one step, so blocks move there on their springs.
        let jump = abs(newSize.height - laidOutSize.height) > 40 || abs(newSize.width - laidOutSize.width) > 40
        if newSize != laidOutSize { relayout(snap: animator.layout != nil && (inLiveResize || !jump)) }
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        relayout(snap: true)
    }

    private var scale: CGFloat { window?.backingScaleFactor ?? 2 }

    /// The blocks as drawn: the animator's, with the pressed block given by its press. Nothing resizes with Reduce
    /// Motion, so there the press is not drawn; what follows it (the zoom's fade) is.
    func drawnBlocks() -> [LiveBlock] {
        guard let id = pressedBlock, pressFeedback.isActive, !animator.reduceMotion else { return animator.blocks }
        return MapPress.apply(animator.blocks, pressed: id, amount: pressFeedback.amount(at: pressFeedback.clock()))
    }

    /// The block a press or the pointer at `p` means (`MapHit.target`): the deepest one drawn with its own label.
    /// At rest the index is built once and kept; while blocks move it is built for the question.
    func target(at p: CGPoint) -> LiveBlock? {
        if animator.isMoving { return MapHit.target(animator.blocks, at: p, labelled: { [labels] in labels[$0] != nil }) }
        if hitIndex == nil { hitIndex = MapHitIndex(animator.blocks, labelled: { [labels] in labels[$0] != nil }) }
        return hitIndex?.target(at: p)
    }

    private var pressMoving: Bool {
        guard let c = pressFeedback.curve else { return false }
        return c.moving(at: pressFeedback.clock())
    }

    private func sync(reorder: Bool, atRest: Bool = false) {
        layers.sync(drawnBlocks(), labels: labels, dark: dark, scale: scale, hovered: hovered,
                    keyFocus: keyRing ? keyFocus : nil, reorder: reorder, atRest: atRest)
        syncedCount = animator.blocks.count
    }

    private func relayout(snap: Bool) {
        guard let tree, bounds.width > 8, bounds.height > 8 else { return }
        LaunchMarks.mark("map view laid out")
        generation += 1
        let g = generation, f = focus, b = bounds, o = order, dark = dark, scale = scale, arrival = arrival, m = metrics
        laidOutSize = bounds.size
        let t0 = monotonic()
        // The very first picture is laid out here and now: a hop to another thread and back cost more than the
        // layout itself at launch. Every later one is made off the main thread.
        if animator.layout == nil && arrival == .instant {
            let l = MapLayoutEngine.layout(root: tree, focus: f, bounds: b, metrics: m, previousOrder: o)
            install(l, labels: MapLabels.images(for: l, dark: dark, scale: scale), snap: true, arrival: arrival,
                    layoutMs: (monotonic() - t0) * 1000)
            return
        }
        Task.detached(priority: .userInitiated) {
            let l = MapLayoutEngine.layout(root: tree, focus: f, bounds: b, metrics: m, previousOrder: o)
            let labels = MapLabels.images(for: l, dark: dark, scale: scale)
            let ms = (monotonic() - t0) * 1000
            await MainActor.run { [weak self] in
                guard let self, g == self.generation else { return }
                self.install(l, labels: labels, snap: snap, arrival: arrival, layoutMs: ms)
            }
        }
    }

    private func install(_ l: MapLayout, labels: [MapID: MapLabelImage], snap: Bool, arrival: MapArrival, layoutMs: Double) {
        let a0 = monotonic()
        order = l.order
        self.labels = labels
        hitIndex = nil
        // The first picture comes at once, unless it is a first-ever scan, whose blocks arrive biggest first.
        let first = animator.layout == nil
        let instant = snap || first && (arrival != .biggestFirst || animator.reduceMotion)
        animator.apply(l, snap: instant, arrival: arrival == .biggestFirst ? .biggestFirst : .together)
        sync(reorder: true, atRest: instant)
        if !firstFrameLogged, !l.blocks.isEmpty {
            firstFrameLogged = true
            CATransaction.flush()
            let since = msSinceProcessStart() ?? -1
            launchLog.log("first map frame: \(since, format: .fixed(precision: 1), privacy: .public) ms after process start, \(l.blocks.count, privacy: .public) blocks, arrival \(String(describing: arrival), privacy: .public)")
        }
        stats.begin(blocks: l.blocks.count, layoutMs: layoutMs, applyMs: (monotonic() - a0) * 1000)
        startLink()
        refreshAccessibility()
        runZoomBench()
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
        let moving = animator.step(CGFloat(dt / Self.slowMotion / Motion.slowdown))
        if moving { hitIndex = nil }
        let pressing = pressMoving
        if pressing { pressFeedback.countFrame() }
        runPressIfDue()
        // Blocks that finished leaving are gone from the animator; their layers go too.
        sync(reorder: animator.blocks.count != syncedCount, atRest: !moving && !pressing)
        let t1 = monotonic()
        // Send the frame to the render server now, so its cost is counted in this frame's main-thread time.
        CATransaction.flush()
        let t2 = monotonic()
        stats.frame(interval: dt, mainMs: (t2 - t0) * 1000, flushMs: (t2 - t1) * 1000)
        if !moving { stats.end() }
        if !moving && !pressing {
            l.isPaused = true
            // At rest after a zoom or a new layout: the block now under a pointer that stayed on the Map lights up.
            if hovered == nil, !peeked, let p = lastPointer { pointerMoved(to: p) }
        }
    }

    // MARK: pointer

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    /// A pointer move is only noted here. The block under it is found on the next display frame, once for all the
    /// moves of that frame: a trackpad sends more moves than the screen draws frames.
    public override func mouseMoved(with event: NSEvent) {
        pendingPointer = convert(event.locationInWindow, from: nil)
        if pointerLink == nil {
            let l = displayLink(target: self, selector: #selector(pointerTick(_:)))
            l.add(to: .main, forMode: .common)
            pointerLink = l
        }
        pointerLink?.isPaused = false
    }

    @objc private func pointerTick(_ l: CADisplayLink) {
        l.isPaused = true
        guard let p = pendingPointer else { return }
        pendingPointer = nil
        pointerMoved(to: p)
    }

    public override func mouseExited(with event: NSEvent) {
        pendingPointer = nil
        lastPointer = nil
        if !peeked && openMenu == nil { setHover(nil) }
    }

    /// The pointer is at `p`: the block a press there would act on lights up, and the detail line tells about it.
    func pointerMoved(to p: CGPoint) {
        lastPointer = p
        // While a finger rests on a block the line keeps it, whatever the emulated pointer does; while a block's menu
        // is open the block keeps it.
        guard !peeked, openMenu == nil else { return }
        setHover(target(at: p))
    }

    /// After a block's menu closed: the block under the pointer now, or none.
    fileprivate func setHoverAfterMenu() { setHover(lastPointer.flatMap { target(at: $0) }) }

    /// Lights up `b` and tells the page, only when the block changed. Sets the two highlight layers, nothing else.
    private func setHover(_ b: LiveBlock?, tell: Bool = true) {
        let id = b?.block.id
        guard id != hovered else { return }
        hovered = id
        layers.moveHover(to: id, drawnBlocks(), dark: dark, animated: !animator.reduceMotion && window != nil)
        if tell { onHover(b.map { MapHover($0.block) }) }
    }

    public override func mouseDown(with event: NSEvent) {
        // A Control-click is a right click: the block's menu, never a press.
        if event.modifierFlags.contains(.control), let m = menu(for: event) {
            controlClicked = true
            NSMenu.popUpContextMenu(m, with: event, for: self)
            return
        }
        InputLog.shared.mouse(event, at: "the Map")
        // A click puts the keyboard on the Map, so arrow keys and Return work after it.
        window?.makeFirstResponder(self)
        pointerDown(at: convert(event.locationInWindow, from: nil), source: .pointer)
    }

    public override func mouseUp(with event: NSEvent) {
        if controlClicked { controlClicked = false; return }
        InputLog.shared.mouse(event, at: "the Map")
        keyRing = false
        pointerUp(at: convert(event.locationInWindow, from: nil))
    }

    /// Contact: the block under the point that a press acts on gives. A tap on a touchscreen arrives as a mouse
    /// down and up in one go at the lift; the press still shows, for at least `PressTiming.minimumVisible`.
    func pointerDown(at p: CGPoint, source: PressSource) {
        guard !pressFeedback.holding, let b = target(at: p) else { return }
        runPendingPress()
        pressedBlock = b.block.id
        pressFeedback.down(source: source)
        startLink()
    }

    /// The lift: the press comes back and the block is pressed, when its press-in has shown (at once for a press
    /// held that long), unless a finger rested on it to see what it is.
    func pointerUp(at p: CGPoint) {
        pressFeedback.up()
        InputLog.shared.watch(pressFeedback)
        startLink()
        if peeked || peekTakesClick {
            peekTakesClick = false
            InputLog.shared.followed("Nothing: the finger rested on the block to see what it is")
            return
        }
        guard let b = target(at: p) else { return }
        guard dedup.allow(.click, at: pressFeedback.clock()) else {
            InputLog.shared.followed("Nothing more: the touch lift of this tap already zoomed")
            return
        }
        InputLog.shared.setReplay { [weak self] in self?.replayPress(b.block.id) }
        pressAfterPressIn(b.block)
    }

    // MARK: touch

    func touchBegan(at p: CGPoint) {
        InputLog.shared.touch("down", place: "the Map")
        touchStart = p
        pointerDown(at: p, source: .touch)
        peekTask?.cancel()
        peekTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(PressTiming.peek * 1000)))
            guard !Task.isCancelled, let self, let s = self.touchStart, let b = self.target(at: s) else { return }
            self.peeked = true
            self.setHover(b)
        }
    }

    func touchMoved(to p: CGPoint) {
        guard let s = touchStart, hypot(p.x - s.x, p.y - s.y) > PressTiming.slop else { return }
        // A scroll, not a press: the press comes back and the line does not change.
        touchStart = nil
        peekTask?.cancel()
        pressFeedback.up()
        startLink()
    }

    func touchEnded(cancelled: Bool, at p: CGPoint? = nil) {
        InputLog.shared.touch(cancelled ? "cancelled" : "lift", place: "the Map")
        let tapped = !cancelled && !peeked && touchStart != nil
        touchStart = nil
        peekTask?.cancel()
        pressFeedback.up()
        startLink()
        // A lift that was neither a scroll nor a rest zooms, unless the emulated click of this tap already did.
        if tapped, let p, let b = target(at: p), dedup.allow(.touchLift, at: pressFeedback.clock()) {
            InputLog.shared.setReplay { [weak self] in self?.replayPress(b.block.id) }
            pressAfterPressIn(b.block)
        }
        guard peeked else { return }
        peeked = false
        setHover(nil)
        // The click AppKit emulates for this lift may come just after it.
        peekTakesClick = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(PressTiming.sameClick * 4 * 1000)))
            self?.peekTakesClick = false
        }
    }

    /// A press with no contact before it (the keyboard, VoiceOver, the Dev build's replay): drawn whole, and what it
    /// does follows when the press-in has shown, as for a tap.
    private func pressWhole(_ b: PlacedBlock, source: PressSource) {
        runPendingPress()
        pressedBlock = b.id
        pressFeedback.zeroLength(source: source)
        InputLog.shared.watch(pressFeedback)
        startLink()
        pressAfterPressIn(b)
    }

    func replayPress(_ id: MapID) {
        guard let b = animator.layout?.blocks.first(where: { $0.id == id }) else { return }
        pressWhole(b, source: .replay)
    }

    /// Acts on a pressed block once its press-in has shown (`PressTiming.actionDelay` after contact): at once for a
    /// press held that long, a moment later for a tap. Runs once; skipped if the block left the Map meanwhile.
    private func pressAfterPressIn(_ b: PlacedBlock) {
        runPendingPress()
        let wait = pressFeedback.curve.map { PressTiming.actionWait(downAt: $0.downAt, at: pressFeedback.clock()) } ?? 0
        guard wait > 0.001 else { press(b); return }
        pendingID += 1
        let id = pendingID
        pendingAct = b
        pendingDue = pressFeedback.clock() + wait
        pendingPress = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int((wait * 1000).rounded(.up))))
            guard let self, self.pendingID == id else { return }
            self.runPendingPress()
        }
    }

    /// Runs the waiting press if its time has come by the press's clock: each frame of the display link asks, so
    /// the zoom starts on the first frame after the press-in.
    func runPressIfDue() {
        guard pendingAct != nil, pressFeedback.clock() >= pendingDue - 0.0005 else { return }
        runPendingPress()
    }

    /// Runs the waiting press now, if there is one. Once only.
    func runPendingPress() {
        guard let b = pendingAct else { return }
        pendingAct = nil
        pendingID += 1
        // The block left the Map while the press-in showed (a new scan, a clean): nothing to go into.
        guard animator.blocks.contains(where: { $0.block.id == b.id && !$0.leaving }) else { return }
        press(b)
    }

    public override func otherMouseUp(with event: NSEvent) {
        // The mouse's back button.
        if event.buttonNumber == 3 { zoomOut() }
    }

    public override func swipe(with event: NSEvent) {
        if event.deltaX > 0 { zoomOut() }
    }

    private func press(_ b: PlacedBlock) {
        InputLog.shared.actionRan(true, via: "the Map", frames: pressFeedback.frames)
        InputLog.shared.followed(animator.reduceMotion ? "The Map fades to the new picture (Reduce Motion); counting its frames"
                                                       : "The Map zooms on its springs; counting its frames")
        switch MapHit.action(for: b, focus: focus, pick: onPick) {
        case .zoom(let id): onZoom(id)
        case .picked, .nothing: break
        }
    }

    func zoomOut() {
        guard let tree, let (_, path) = tree.find(focus), path.count > 1 else { return }
        keyFocus = focus
        onZoom(path[path.count - 2])
    }

    // MARK: the block's menu

    /// A right click or a two-finger click (and a Control-click, `mouseDown`): the menu of the block under the
    /// pointer, the block a press there would act on.
    public override func menu(for event: NSEvent) -> NSMenu? {
        guard let b = target(at: convert(event.locationInWindow, from: nil)) else { return nil }
        return contextMenu(for: b)
    }

    /// The menu of a block, in `MapMenu`'s order: "Remove", then Quick Look, Show in Finder, Copy Path and Never Touch This. The block lights up as the
    /// pointer's would and keeps it until the menu closes.
    func contextMenu(for b: LiveBlock) -> NSMenu? {
        guard let m = menuFor(b.block.id) else { return nil }
        openMenu = (b.block.id, m)
        setHover(b)
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        for (i, s) in m.states.enumerated() {
            if s.title == MapMenu.quickLook || s.title == MapMenu.neverTouch { menu.addItem(.separator()) }
            let item = NSMenuItem(title: s.title, action: #selector(chooseMenuItem(_:)), keyEquivalent: "")
            item.target = self
            item.tag = i
            item.isEnabled = s.enabled
            menu.addItem(item)
        }
        return menu
    }

    @objc private func chooseMenuItem(_ item: NSMenuItem) {
        guard let m = openMenu?.menu ?? lastMenu, item.tag < MapMenu.titles.count else { return }
        switch MapMenu.titles[item.tag] {
        case MapMenu.remove: m.remove()
        case MapMenu.quickLook: showQuickLook(m.path)
        case MapMenu.showInFinder: m.reveal()
        case MapMenu.copyPath: m.copy()
        default: m.neverTouch()
        }
    }

    /// The menu just closed, kept for its chosen item: AppKit sends the item's action after `menuDidClose`.
    private var lastMenu: MapMenu?

    /// Opens the menu of a block where it is drawn: VoiceOver's and Full Keyboard Access's "show menu".
    func showMenu(for b: PlacedBlock) -> Bool {
        guard let live = animator.blocks.first(where: { $0.block.id == b.id }), let m = contextMenu(for: live) else { return false }
        m.popUp(positioning: nil, at: CGPoint(x: live.rect.midX, y: live.rect.midY), in: self)
        return true
    }

    /// "Show menu" on the Map itself acts on the block the arrow keys chose.
    public override func accessibilityPerformShowMenu() -> Bool {
        guard let b = topBlocks.first(where: { $0.id == keyFocus }) else { return false }
        return showMenu(for: b)
    }

    private func showQuickLook(_ path: String?) {
        guard let path, let panel = QLPreviewPanel.shared() else { return }
        quickLook.url = URL(fileURLWithPath: path)
        window?.makeFirstResponder(self)
        if panel.isVisible { panel.reloadData() } else { panel.makeKeyAndOrderFront(nil) }
    }

    public override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { quickLook.url != nil }
    public override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = quickLook }
    public override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = nil }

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
            // The detail line tells about the focused block, as for the pointer; the ring is its highlight.
            if let b = tops.first(where: { $0.id == keyFocus }) { onHover(MapHover(b)) }
        case 36, 49, 76: // return, space, enter
            if let b = tops.first(where: { $0.id == keyFocus }) { pressWhole(b, source: .unseen) }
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

    fileprivate func pressFromAccessibility(_ b: PlacedBlock) { pressWhole(b, source: .unseen) }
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
        // The same words as the detail line.
        let d = block.detail
        setAccessibilityLabel(d.accessibilityLabel)
        setAccessibilityHelp(d.accessibilityHelp)
    }

    override func accessibilityFrameInParentSpace() -> NSRect {
        // The view is flipped; the parent space of an element is the view's own coordinates, bottom up.
        guard let v = view else { return block.rect }
        return NSRect(x: block.rect.minX, y: v.bounds.height - block.rect.maxY, width: block.rect.width, height: block.rect.height)
    }

    override func accessibilityPerformShowMenu() -> Bool {
        view?.showMenu(for: block) ?? false
    }

    /// Both actions are listed, so VoiceOver (VO-Shift-M) and Full Keyboard Access offer the block's menu: an element
    /// that does not list "show menu" never gets it, though it implements it (seen in a guest, 2026-12-07).
    override func accessibilityActionNames() -> [NSAccessibility.Action] { [.press, .showMenu] }

    override func accessibilityPerformAction(_ action: NSAccessibility.Action) {
        switch action {
        case .showMenu: _ = accessibilityPerformShowMenu()
        case .press: _ = accessibilityPerformPress()
        default: break
        }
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
    case .notVisible: MapFolders.groupName(.notVisible)
    }
}

/// Frame pacing and draw time while the Map moves. Written to the log when `OortCleanFrameLog` is set
/// (`defaults write com.oortdrive.clean OortCleanFrameLog -bool YES`), and kept for the debug overlay.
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
        guard intervals.count > 1 else { return }
        let i = Array(intervals.dropFirst())
        InputLog.shared.followed(String(format: "The Map moved: %d frames over %.0f ms, %d blocks", intervals.count, intervals.reduce(0, +), blocks))
        if let report = MapFrameReport.onTransition {
            report(MapFrameReport(blocks: blocks, frames: intervals.count, intervalMedian: pct(i, 0.5), intervalP99: pct(i, 0.99),
                                  intervalMax: i.max() ?? 0, mainMedian: pct(mains, 0.5), mainP99: pct(mains, 0.99),
                                  mainMax: mains.max() ?? 0, late: i.filter { $0 > 1.5 * pct(i, 0.5) }.count))
        }
        guard Self.enabled else { return }
        let line = String(format: "map transition: blocks %d, layout and labels %.1f ms off main, apply %.2f ms, frames %d, interval median %.2f p99 %.2f max %.2f ms, main per frame median %.3f p99 %.3f max %.3f ms (of which the flush to the render server median %.3f max %.3f ms), frames over 1.5x interval %d",
                          blocks, layoutMs, applyMs, intervals.count, pct(i, 0.5), pct(i, 0.99), i.max() ?? 0,
                          pct(mains, 0.5), pct(mains, 0.99), mains.max() ?? 0, pct(flushes, 0.5), flushes.max() ?? 0, i.filter { $0 > 1.5 * pct(i, 0.5) }.count)
        frameLog.log("\(line, privacy: .public)")
    }
}

/// One transition of the Map, as the frame counter saw it. Times in ms.
public struct MapFrameReport: Sendable, Equatable {
    public var blocks: Int
    public var frames: Int
    public var intervalMedian: Double
    public var intervalP99: Double
    public var intervalMax: Double
    public var mainMedian: Double
    public var mainP99: Double
    public var mainMax: Double
    /// Frames that took more than 1.5 intervals.
    public var late: Int
    /// Called on the main thread after every transition. Nil in the released app; the Dev build's frame overlay sets it.
    @MainActor public static var onTransition: ((MapFrameReport) -> Void)?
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

/// The press on the Map: the pressed block and every block inside it give together, around its middle.
public enum MapPress {
    public static func apply(_ blocks: [LiveBlock], pressed: MapID, amount: Double) -> [LiveBlock] {
        guard amount > 0.0005, let t = blocks.first(where: { $0.block.id == pressed && !$0.leaving }) else { return blocks }
        let s = PressCurve.scale(amount)
        let c = CGPoint(x: t.rect.midX, y: t.rect.midY)
        // Blocks are drawn level by level, so a parent comes before its children: one pass finds everything inside.
        var inside: Set<MapID> = [pressed]
        for b in blocks where !b.leaving && b.block.id != pressed && inside.contains(b.block.parent) && b.block.level > t.block.level {
            inside.insert(b.block.id)
        }
        return blocks.map { b in
            guard !b.leaving, inside.contains(b.block.id) else { return b }
            var b = b
            let r = b.rect
            b.x.value = c.x + (r.minX - c.x) * s
            b.y.value = c.y + (r.minY - c.y) * s
            b.w.value = r.width * s
            b.h.value = r.height * s
            return b
        }
    }
}

// MARK: SwiftUI

/// The Map in a SwiftUI page. Live it is `MapNSView`; drawn off screen it is a `Canvas` with the same renderer at rest.
struct MapCanvas: View {
    var model: MapModel
    @Environment(\.live) private var live
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.sceneSizeProbe) private var sizeProbe

    var body: some View {
        if live {
            MapRepresentable(model: model, dark: scheme == .dark, reduceMotion: reduceMotion)
        } else {
            let tree = model.tree, focus = model.focus, dark = scheme == .dark, hover = model.hover?.id, still = model.still
            let probe = sizeProbe
            Canvas { ctx, size in
                probe?(size)
                if let still {
                    ctx.withCGContext { cg in MapRenderer().draw(still, in: cg, state: MapDrawState(dark: dark, hovered: hover)) }
                    return
                }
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
        v.onPick = { id in model.onPick?(id) ?? false }
        v.menuFor = { id in model.menu?(id) }
        return v
    }

    func updateNSView(_ v: MapNSView, context: Context) {
        v.update(tree: model.tree, version: model.version, arrival: model.arrival, focus: model.focus, dark: dark, reduceMotion: reduceMotion)
    }
}

// MARK: the block's menu, closing

extension MapNSView: NSMenuDelegate {
    public func menuDidClose(_ menu: NSMenu) {
        lastMenu = openMenu?.menu
        openMenu = nil
        // The highlight goes back to the block under the pointer, if any.
        setHoverAfterMenu()
    }
}

/// What Quick Look shows for a block chosen from its menu: the one file or folder.
final class MapQuickLook: NSObject, QLPreviewPanelDataSource {
    var url: URL?
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { url == nil ? 0 : 1 }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { url as NSURL? }
}
