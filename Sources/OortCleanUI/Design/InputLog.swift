// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// What the app last saw of an input and what it drew for it, for the Dev build's "Last input" line (docs/DEV.md):
// the event as the system delivered it, the touch if one was seen, the press drawn, and the motion that followed.
// Records nothing unless the Dev build turns it on.

import AppKit
import SwiftUI

@MainActor @Observable
public final class InputLog {
    public static let shared = InputLog()
    /// Off in the released app: nothing is recorded and nothing is kept.
    @ObservationIgnored public var recording = false

    /// The event as the system delivered it: its kind, subtype and the time between down and up.
    public private(set) var event = "None yet"
    /// A direct touch, if a touch gesture or observer saw one.
    public private(set) var touch = "None seen"
    /// The press the app drew for it.
    public private(set) var press = "None yet"
    /// The motion that followed the press.
    public private(set) var then = "None yet"
    /// Whether the last contact (a click or a touch) ran a control's action: "yes", or "no" until one runs. A tap
    /// that shows its press but leaves this at "no" is the failure of PR 31, visible at once.
    public private(set) var action = "None yet"
    /// Plays the last press again as a press of zero length, as a tap on a touchscreen gives. Nil until a press.
    @ObservationIgnored public private(set) var replay: (@MainActor () -> Void)?

    @ObservationIgnored private var downAt: (time: Double, subtype: String)?
    @ObservationIgnored private var touchAt: Double?

    public init() {}

    /// A mouse event, as a view or an observer received it.
    public func mouse(_ e: NSEvent, at place: String) {
        guard recording else { return }
        let sub = Self.subtype(e)
        switch e.type {
        case .leftMouseDown:
            downAt = (e.timestamp, sub)
            action = "no (none ran since this mouse down)"
            event = "Left mouse down, subtype \(sub), at \(place); waiting for up"
        case .leftMouseUp:
            if let d = downAt {
                let ms = (e.timestamp - d.time) * 1000
                event = String(format: "Left mouse down and up %.1f ms apart, subtype %@, at %@", ms, sub, place)
            } else {
                event = "Left mouse up with no down seen, subtype \(sub), at \(place)"
            }
            downAt = nil
        case .rightMouseDown: event = "Right mouse down, subtype \(sub), at \(place)"
        case .magnify: event = String(format: "Magnify %.3f, at %@", e.magnification, place)
        case .rotate: event = "Rotate, at \(place)"
        case .scrollWheel: event = "Scroll, phase \(e.phase.rawValue), momentum \(e.momentumPhase.rawValue), at \(place)"
        default: event = "Event type \(e.type.rawValue), at \(place)"
        }
    }

    /// A direct touch began or ended, as a touch gesture or observer saw it.
    public func touch(_ phase: String, type: String = "direct", place: String) {
        guard recording else { return }
        let now = CACurrentMediaTime()
        if phase == "down" {
            touchAt = now
            action = "no (none ran since this touch)"
            touch = "\(type.capitalized) touch down at \(place); waiting for the lift"
        } else if let t = touchAt {
            touch = String(format: "%@ touch, %.0f ms from contact to lift (%@), at %@", type.capitalized, (now - t) * 1000, phase, place)
            touchAt = nil
        } else {
            touch = "\(type.capitalized) touch \(phase) at \(place), no contact seen"
        }
    }

    /// A press's action ran (or was skipped after a peek or as the second path of one tap). Keeps the replay and
    /// watches the press to its end.
    public func pressed(_ f: PressFeedback, ran: Bool, replay: @escaping @MainActor () -> Void) {
        guard recording else { return }
        self.replay = replay
        if !ran {
            // A tap the other path already ran leaves "yes" as it is.
            if !action.hasPrefix("yes") { action = "no (a peek, or the same tap ran it already)" }
            return
        }
        // The action runs when the press-in has shown (`PressTiming.actionDelay`); `actionRan` says so then.
        action = "not yet (waiting for the press-in)"
        watch(f)
    }

    /// A control's action ran, or was refused: with how many frames of its press were drawn before it.
    public func actionRan(_ ran: Bool, via: String, frames: Int? = nil) {
        guard recording else { return }
        let drawn = frames.map { ", after \($0) frames of press-in" } ?? ""
        action = ran ? "yes (\(via)\(drawn))" : "no (\(via))"
    }

    /// Watches a press until it is at rest, then writes what was drawn.
    public func watch(_ f: PressFeedback) {
        guard recording else { return }
        f.onRest = { [weak self] c, source, frames in
            guard let self, self.recording else { return }
            let held = ((c.releaseAt ?? c.downAt) - c.downAt) * 1000
            let step = c.step * 1000
            let kind = source == .unseen ? "zero length (no press seen before the action), " : "from \(source.rawValue), "
            self.press = String(format: "Drawn %@in %.0f ms, held %.0f ms from contact, out %.0f ms, %d frames", kind, step, held, step, frames)
        }
    }

    /// Sets what a replay does for a press that is not a `PressButton` (the Map).
    public func setReplay(_ r: @escaping @MainActor () -> Void) {
        guard recording else { return }
        replay = r
    }

    /// Records the clicks the app receives through a local event monitor: it sees every mouse event AppKit sends,
    /// including the click it emulates for a touch, and hands each on unchanged, so it can never take a click from
    /// a control. Returns the monitor, to remove later.
    public func monitorClicks() -> Any? {
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .rightMouseDown]) { e in
            MainActor.assumeIsolated { InputLog.shared.mouse(e, at: e.window?.title.isEmpty == false ? "window \"\(e.window!.title)\"" : "the window") }
            return e
        }
    }

    /// The motion a press started.
    public func followed(_ what: String) {
        guard recording else { return }
        then = what
    }

    static func subtype(_ e: NSEvent) -> String {
        switch e.type {
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .mouseMoved, .leftMouseDragged, .otherMouseDown, .otherMouseUp:
            switch e.subtype {
            case .mouseEvent: return "mouse"
            case .touch: return "touch"
            case .tabletPoint: return "tablet point"
            case .tabletProximity: return "tablet proximity"
            default: return "\(e.subtype.rawValue)"
            }
        default: return "none"
        }
    }

    /// The Dev line, one string.
    public var line: String { "\(event). Touch: \(touch). Press: \(press). Then: \(then). Action ran: \(action)." }
}

/// Watches direct touches, and the mouse events, that reach a view and the views inside it, without ever
/// recognising a gesture: AppKit's own handling (its mouse emulation of a touch, scrolling) goes on as before.
@MainActor
public final class TouchObserver: NSGestureRecognizer, NSGestureRecognizerDelegate {
    public var onBegan: ((CGPoint) -> Void)?
    public var onMoved: ((CGPoint) -> Void)?
    public var onEnded: ((CGPoint, _ cancelled: Bool) -> Void)?
    public var onMouse: ((NSEvent) -> Void)?
    private var active = Set<AnyHashable>()

    public init() {
        super.init(target: nil, action: nil)
        delegate = self
        allowedTouchTypes = [.direct]
        delaysPrimaryMouseButtonEvents = false
        delaysSecondaryMouseButtonEvents = false
        delaysOtherMouseButtonEvents = false
        delaysMagnificationEvents = false
        delaysRotationEvents = false
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func point(_ t: NSTouch) -> CGPoint { view.map { t.location(in: $0) } ?? .zero }

    /// A touch's identity: equal, not identical, across the events of one touch.
    private func key(_ t: NSTouch) -> AnyHashable {
        (t.identity as? NSObject).map { AnyHashable($0) } ?? AnyHashable(ObjectIdentifier(t.identity as AnyObject))
    }

    public override func touchesBegan(with event: NSEvent) {
        super.touchesBegan(with: event)
        guard let v = view else { return }
        for t in event.touches(matching: .began, in: v) where t.type == .direct {
            if active.isEmpty { onBegan?(point(t)) }
            active.insert(key(t))
        }
    }

    public override func touchesMoved(with event: NSEvent) {
        super.touchesMoved(with: event)
        guard let v = view, let t = event.touches(matching: .moved, in: v).first(where: { $0.type == .direct }) else { return }
        onMoved?(point(t))
    }

    public override func touchesEnded(with event: NSEvent) {
        super.touchesEnded(with: event)
        finish(event, phase: .ended, cancelled: false)
    }

    public override func touchesCancelled(with event: NSEvent) {
        super.touchesCancelled(with: event)
        finish(event, phase: .cancelled, cancelled: true)
    }

    private func finish(_ event: NSEvent, phase: NSTouch.Phase, cancelled: Bool) {
        guard let v = view else { return }
        let ended = event.touches(matching: phase, in: v).filter { $0.type == .direct }
        for t in ended { active.remove(key(t)) }
        if active.isEmpty, let t = ended.first {
            onEnded?(point(t), cancelled)
            // Never recognised: failing lets the observer start fresh with the next touch.
            state = .failed
        }
    }

    public override func mouseDown(with event: NSEvent) { super.mouseDown(with: event); onMouse?(event) }
    public override func mouseUp(with event: NSEvent) { super.mouseUp(with: event); onMouse?(event) }
    public override func rightMouseDown(with event: NSEvent) { super.rightMouseDown(with: event); onMouse?(event) }
    public override func magnify(with event: NSEvent) { super.magnify(with: event); onMouse?(event) }
    public override func rotate(with event: NSEvent) { super.rotate(with: event); onMouse?(event) }

    public override func reset() {
        super.reset()
        active.removeAll()
    }

    public override func canPrevent(_ preventedGestureRecognizer: NSGestureRecognizer) -> Bool { false }
    public override func canBePrevented(by preventingGestureRecognizer: NSGestureRecognizer) -> Bool { false }

    public func gestureRecognizer(_ gestureRecognizer: NSGestureRecognizer,
                                  shouldRecognizeSimultaneouslyWith otherGestureRecognizer: NSGestureRecognizer) -> Bool { true }
}

/// The Dev build's watch on the whole window, with the touch experiment on only: puts a `TouchObserver` on the
/// window's content view, which records every touch the window receives in `InputLog`. Draws nothing and takes no
/// input. Clicks are recorded by `InputLog.monitorClicks`, which is not a gesture recognizer.
public struct TouchProbe: NSViewRepresentable {
    public init() {}

    public func makeNSView(context: Context) -> ProbeView { ProbeView() }
    public func updateNSView(_ v: ProbeView, context: Context) {}

    @MainActor public final class ProbeView: NSView {
        private let observer = TouchObserver()

        public override func hitTest(_ point: NSPoint) -> NSView? { nil }

        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observer.view?.removeGestureRecognizer(observer)
            guard let content = window?.contentView else { return }
            observer.onBegan = { _ in InputLog.shared.touch("down", place: "the window") }
            observer.onEnded = { _, cancelled in InputLog.shared.touch(cancelled ? "cancelled" : "lift", place: "the window") }
            content.addGestureRecognizer(observer)
        }
    }
}
