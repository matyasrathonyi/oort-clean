// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The press of a control, for every input (docs/DESIGN.md section 4, "Touch").
//
// On macOS 27 a tap on a touchscreen reaches a view as a mouse down and a mouse up a fraction of a millisecond
// apart, both at the lift (AppKit's mouse emulation; a trackpad's tap to click is as short). A press drawn from the
// button's pressed state turned on and off inside one frame, so it was never drawn. Here a press is a timeline: it
// starts at contact, shows for at least `PressTiming.minimumVisible`, and is drawn from the clock, so a press of
// zero length still draws in full, the same way in the app and in the offscreen films.
//
// A tap's action used to run in the same turn as its press began. The action changes the page at once (a tab change,
// a review opening, the Map zooming, a tile replaced by its page), so the first frame of the press was drawn on a view
// that was already gone, or behind a page being built. Now a press shorter than `PressTiming.actionDelay` shows its
// press-in first and its action runs when the press-in has shown, as touch interfaces do; the release plays into what
// follows. A press held longer (a mouse, a trackpad click) runs its action at the lift, with no added wait.

import AppKit
import QuartzCore
import SwiftUI

/// The times of a press.
public enum PressTiming {
    /// The least time a press shows, from contact to the start of its release, even when the contact was shorter.
    /// Longer than the press-in (`Motion.pressSeconds`), so the press is always drawn whole before it comes back.
    public static let minimumVisible: Double = 0.120
    /// How long a finger rests on a control before it shows what hover shows (the Map's card, an app's card, a
    /// block's lift) instead of pressing. Lifting after that does not press. Under AppKit's right click (0.725 s).
    public static let peek: Double = 0.5
    /// A click that comes this soon after a press ended belongs to that press: it is not a second, zero-length one.
    public static let sameClick: Double = 0.06
    /// How far a finger may move, in points, before a contact is a scroll and not a press.
    public static let slop: CGFloat = 10
    /// With the Dev build's touch experiment on, one tap may run a control's action from two paths: the click AppKit
    /// emulates and the app's own touch lift. The second of the two within this time is the same tap and is dropped.
    public static let samePress: Double = 0.35
    /// How long after contact a press's action runs at the earliest: a tap (a mouse down and up at once) shows this
    /// much of its press-in before the page changes under it. A press already this long runs at the lift. Never more
    /// than `minimumVisible`, and not scaled by the Dev build's animation speed, so the wait never grows past it.
    public static let actionDelay: Double = 0.09

    /// How long an action that is asked to run at `t` waits, for a press that began at `downAt`.
    public static func actionWait(downAt: Double, at t: Double) -> Double {
        max(0, min(actionDelay, downAt + actionDelay - t))
    }
}

/// Which path asked a control's action to run.
public enum FireSource: Sendable {
    /// The control's own action: a mouse or trackpad click, AppKit's emulated click for a touch, the keyboard,
    /// VoiceOver. The only path in the released app.
    case click
    /// The lift of a touch inside the control, seen by the Dev build's touch experiment.
    case touchLift
}

/// Lets one tap run an action once when it arrives by both paths (`FireSource`), in either order. A run from one
/// path leaves a mark; a run from the other path within `PressTiming.samePress` takes the mark and is dropped. Runs
/// from the same path never drop each other, so a double click still runs twice and the released app, which only
/// has `.click`, is never dropped.
public struct PressDedup: Sendable {
    private var mark: (source: FireSource, at: Double)?
    public init() {}

    public mutating func allow(_ source: FireSource, at t: Double) -> Bool {
        if let m = mark, m.source != source, t - m.at < PressTiming.samePress {
            mark = nil
            return false
        }
        mark = (source, t)
        return true
    }
}

/// How far a control is pressed in (0 at rest, 1 fully given) over time: in on the press curve from contact, held
/// at least `PressTiming.minimumVisible`, out on the same curve from the release. Pure, so a test, the app and the
/// films draw the same press.
public struct PressCurve: Equatable, Sendable {
    /// When the contact began (seconds, any monotonic clock).
    public var downAt: Double
    /// Where the press started from: above 0 when a new contact came while the last one was coming back.
    public var startAmount: Double
    /// When the release begins. Nil while the contact lasts.
    public var releaseAt: Double?
    /// The Dev build's animation speed (`Motion.slowdown`), fixed for this press.
    public var slowdown: Double

    public init(downAt: Double, startAmount: Double = 0, releaseAt: Double? = nil, slowdown: Double = 1) {
        self.downAt = downAt; self.startAmount = startAmount; self.releaseAt = releaseAt; self.slowdown = slowdown
    }

    /// The press-in and the release each take this long.
    public var step: Double { Motion.pressSeconds * slowdown }

    /// When the release of a contact from `down` to `up` begins: at the lift, but never before the minimum.
    public static func releaseTime(down: Double, up: Double, slowdown: Double = 1) -> Double {
        max(up, down + PressTiming.minimumVisible * slowdown)
    }

    private func pressedIn(at t: Double) -> Double {
        startAmount + (1 - startAmount) * Motion.ease((t - downAt) / step)
    }

    public func amount(at t: Double) -> Double {
        if t <= downAt { return startAmount }
        guard let r = releaseAt, t > r else { return pressedIn(at: t) }
        return pressedIn(at: r) * (1 - Motion.ease((t - r) / step))
    }

    /// When the press is over and the control at rest. Nil while the contact lasts.
    public var endsAt: Double? { releaseAt.map { $0 + step } }

    /// True while the amount changes: the press-in, and the release.
    public func moving(at t: Double) -> Bool {
        if let e = endsAt { return t < e }
        return t < downAt + step
    }

    /// The scale a control is drawn at for an amount.
    public static func scale(_ amount: Double) -> CGFloat { 1 - (1 - Motion.pressScale) * CGFloat(min(1, max(0, amount))) }
}

/// Where a press came from, as the app saw it.
public enum PressSource: String, Sendable {
    /// A mouse or trackpad button, or AppKit's mouse emulation of a touch.
    case pointer
    /// A finger on the screen, seen by a touch gesture at contact.
    case touch
    /// The action ran with no press seen: a zero-length press, drawn whole.
    case unseen = "no press seen"
    /// The Dev build's replay of the last press as a zero-length one.
    case replay
}

/// One control's press. Fed by the button's pressed state, by touch gestures at contact and by the action itself;
/// every source may report the same press, and it is drawn once.
@MainActor @Observable
public final class PressFeedback {
    public private(set) var curve: PressCurve?
    /// A finger rests on the control: it shows what hover shows, and the lift does not press.
    public private(set) var peeking = false
    @ObservationIgnored public private(set) var holding = false
    @ObservationIgnored private var lastUp = -Double.infinity
    /// When a contact that showed the peek ended: a click or lift that belongs to it does not press.
    @ObservationIgnored private var peekEnded = -Double.infinity
    @ObservationIgnored private var dedup = PressDedup()
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private(set) var source: PressSource = .pointer
    @ObservationIgnored var frames = 0
    /// The clock every time here is read from. Tests set their own.
    @ObservationIgnored public var clock: () -> Double = { CACurrentMediaTime() }
    /// Called when a press has come back to rest: for the Dev build's "Last input" line.
    @ObservationIgnored public var onRest: ((PressCurve, PressSource, Int) -> Void)?
    /// Called when a press ends, to keep a display link running until `endsAt`. The SwiftUI controls use a timeline.
    @ObservationIgnored public var onChange: (() -> Void)?
    /// The action waiting for its press-in to show (`PressTiming.actionDelay`), and the wait. Runs once: when it is
    /// due, when a newer press of the same control comes first, or never if the control went away.
    @ObservationIgnored private var pending: (@MainActor () -> Void)?
    @ObservationIgnored private var pendingDue = 0.0
    @ObservationIgnored private var pendingID = 0
    @ObservationIgnored public private(set) var pendingTask: Task<Void, Never>?
    /// Frames of this press drawn when its action ran: for the Dev build's "Last input" and the tests.
    @ObservationIgnored public private(set) var framesBeforeAction = 0
    /// Called when a deferred action has run.
    @ObservationIgnored public var onAction: ((_ framesBefore: Int, _ waited: Double) -> Void)?

    public init() {}

    public var isActive: Bool { curve != nil }
    public func amount(at t: Double) -> Double { curve?.amount(at: t) ?? 0 }

    /// Contact began. A second report of the same contact changes nothing: one while it lasts, or a mouse down
    /// AppKit emulates just after a finger's lift that a touch gesture already reported.
    public func down(at time: Double? = nil, source: PressSource) {
        let t = time ?? clock()
        guard !holding, t - lastUp >= PressTiming.sameClick else { return }
        start(at: t, source: source)
    }

    private func start(at t: Double, source: PressSource) {
        // A new press of the same control: the last one's action, if it still waits, runs first, so none is lost.
        runPending()
        holding = true
        self.source = source
        frames = 0
        let from = curve?.amount(at: t) ?? 0
        curve = PressCurve(downAt: t, startAmount: from < 0.001 ? 0 : from, slowdown: Motion.slowdown)
        generation += 1
        onChange?()
    }

    /// Contact ended. The release begins at the minimum time after contact at the earliest.
    public func up(at time: Double? = nil) {
        let t = time ?? clock()
        guard holding, var c = curve else { return }
        holding = false
        lastUp = t
        c.releaseAt = PressCurve.releaseTime(down: c.downAt, up: t, slowdown: c.slowdown)
        curve = c
        if peeking { peekEnded = t; endPeek(after: PressTiming.sameClick) }
        scheduleRest()
        onChange?()
    }

    /// The finger has rested long enough: show what hover shows.
    public func peek() {
        guard holding else { return }
        peeking = true
    }

    /// The control's action is about to run. Returns false when it must not: the contact was a peek, or the same tap
    /// already ran it by the other path (`PressDedup`; only with the Dev build's touch experiment). When no press was
    /// seen for it (a tap that arrived as a mouse down and up in one go), a whole press is drawn now.
    public func fire(at time: Double? = nil, from source: FireSource = .click) -> Bool {
        let t = time ?? clock()
        if peeking { peeking = false; peekEnded = t; return false }
        if t - peekEnded < PressTiming.samePress { return false }
        guard dedup.allow(source, at: t) else { return false }
        if holding || t - lastUp < PressTiming.sameClick { return true }
        zeroLength(at: t, source: .unseen)
        return true
    }

    /// A press of zero length: contact and lift at once, drawn whole. The Dev build replays a press with it.
    public func zeroLength(at time: Double? = nil, source: PressSource = .replay) {
        let t = time ?? clock()
        if holding { up(at: t) }
        start(at: t, source: source)
        up(at: t)
    }

    /// Runs `action` when the press-in has shown: at once for a press already `PressTiming.actionDelay` long, else
    /// when it is. Returns the wait in seconds (0 when it ran now).
    @discardableResult
    public func perform(at time: Double? = nil, _ action: @escaping @MainActor () -> Void) -> Double {
        let t = time ?? clock()
        runPending()
        let wait = curve.map { PressTiming.actionWait(downAt: $0.downAt, at: t) } ?? 0
        guard wait > 0.001 else {
            framesBeforeAction = frames
            action()
            onAction?(frames, 0)
            return 0
        }
        pendingID += 1
        let id = pendingID
        pending = action
        pendingDue = t + wait
        pendingTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int((wait * 1000).rounded(.up))))
            guard let self, self.pendingID == id, !Task.isCancelled else { return }
            self.runPending(waited: wait)
        }
        return wait
    }

    /// True while an action waits for its press-in.
    public var hasPending: Bool { pending != nil }

    /// Runs the waiting action if its time has come by this press's clock. Each drawn frame of the press asks, so
    /// the action runs on the first frame after its press-in; the timer is there for a control that is not drawing.
    public func runIfDue() {
        guard pending != nil, clock() >= pendingDue - 0.0005 else { return }
        runPending(waited: PressTiming.actionDelay)
    }

    /// Runs the waiting action now, if there is one. Once only.
    public func runPending(waited: Double = 0) {
        guard let a = pending else { return }
        pending = nil
        pendingID += 1
        framesBeforeAction = frames
        a()
        onAction?(frames, waited)
    }

    /// The control went away: its waiting action never runs.
    public func cancelPending() {
        pending = nil
        pendingID += 1
        pendingTask?.cancel()
        pendingTask = nil
    }

    /// Ends the press at once, with no motion: the control went away.
    public func reset() {
        cancelPending()
        generation += 1
        holding = false
        peeking = false
        curve = nil
    }

    private func endPeek(after delay: Double) {
        let g = generation
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(delay * 1000)))
            guard let self, self.generation == g, !self.holding else { return }
            self.peeking = false
        }
    }

    private func scheduleRest() {
        guard let end = curve?.endsAt else { return }
        let g = generation
        let wait = max(0, end - clock()) + 0.02
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(wait * 1000)))
            guard let self, self.generation == g, !self.holding, let c = self.curve else { return }
            self.onRest?(c, self.source, self.frames)
            self.curve = nil
        }
    }

    func countFrame() { frames += 1 }
}

/// How a control shows its press: it gives (a button, a block), or its plate darkens (a row, whose text must not
/// move).
enum PressLook: Sendable { case scale, fill }

extension EnvironmentValues {
    /// How the controls inside show their press.
    @Entry var pressLook: PressLook = .scale
    /// How far the control around this view is pressed in, 0 at rest to 1, for a look that draws its own press.
    @Entry var pressAmount: Double = 0
    /// A fixed moment of a press, for the offscreen films: the press, and the time to draw it at. Nil in the app.
    @Entry public var pressStill: PressStill? = nil
    /// The name a control answers to in a film whose press is meant for one control only (`PressStill.target`).
    @Entry public var pressFilmID: String? = nil
}

public struct PressStill: Equatable, Sendable {
    public var curve: PressCurve
    public var t: Double
    /// The one control the still presses (its `pressFilmID`); nil presses every control in the view.
    public var target: String?
    public init(curve: PressCurve, t: Double, target: String? = nil) { self.curve = curve; self.t = t; self.target = target }

    /// A zero-length press as the app draws it: the press a tap on a touchscreen gives, through `PressFeedback`.
    @MainActor public static func zeroLength(t: Double, target: String? = nil) -> PressStill {
        let f = PressFeedback()
        f.clock = { 0 }
        _ = f.fire(at: 0)
        return PressStill(curve: f.curve ?? PressCurve(downAt: 0), t: t, target: target)
    }
}

/// Every control gives a little while pressed, and comes back on release, drawn from its press's timeline.
struct PressStyle: ButtonStyle {
    var feedback: PressFeedback

    func makeBody(configuration: Configuration) -> some View {
        PressedLabel(label: configuration.label, isPressed: configuration.isPressed, feedback: feedback)
    }
}

private struct PressedLabel<Label: View>: View {
    var label: Label
    var isPressed: Bool
    var feedback: PressFeedback
    @Environment(\.pressStill) private var still
    @Environment(\.pressFilmID) private var filmID
    @Environment(\.pressLook) private var look

    var body: some View {
        Group {
            if let still {
                let mine = still.target == nil || still.target == filmID
                drawn(mine ? still.curve.amount(at: still.t) : 0)
            } else {
                TimelineView(.animation(paused: !feedback.isActive)) { _ in
                    drawn(drawnAmount())
                }
            }
        }
        .onChange(of: isPressed) { _, pressed in
            if pressed { feedback.down(source: .pointer) } else { feedback.up() }
        }
    }

    /// A control gives by `Motion.pressScale`; a row (`PressLook.fill`) keeps its size and darkens its plate, which
    /// reads `pressAmount`.
    private func drawn(_ amount: Double) -> some View {
        label.scaleEffect(look == .scale ? PressCurve.scale(amount) : 1)
            .environment(\.pressAmount, amount)
    }

    private func drawnAmount() -> Double {
        guard feedback.isActive else { return 0 }
        feedback.countFrame()
        let a = feedback.amount(at: feedback.clock())
        if feedback.hasPending {
            // Not inside the view update: the action changes state the view reads.
            let f = feedback
            DispatchQueue.main.async { MainActor.assumeIsolated { f.runIfDue() } }
        }
        return a
    }
}

/// How much larger than it draws a control is to a finger. Only direct touches use the larger area; a pointer hits
/// exactly what is drawn, as before.
public struct TouchTarget: Equatable, Sendable {
    /// The least width and height a finger can press.
    public var least: CGSize
    /// How far the area may reach past each edge, so it never covers a neighbour.
    public var reach: CGSize

    public init(least: CGSize, reach: CGSize) { self.least = least; self.reach = reach }

    /// 44 by 44 points, reaching at most 8 points past an edge (a 28-point control grows to 44).
    public static let standard = TouchTarget(least: CGSize(width: Size.touchTarget, height: Size.touchTarget),
                                             reach: CGSize(width: Space.xs, height: Space.xs))
    /// Rows stacked `gap` apart: the area grows into half the gap on each side, never into the next row.
    public static func rows(gap: CGFloat) -> TouchTarget {
        TouchTarget(least: CGSize(width: 0, height: Size.touchTarget), reach: CGSize(width: 0, height: gap / 2))
    }
    /// Large enough already: a block, a tile.
    public static let none = TouchTarget(least: .zero, reach: .zero)

    /// How far the area reaches past each edge of a control of `size`.
    public func outset(for size: CGSize) -> CGSize {
        CGSize(width: min(reach.width, max(0, (least.width - size.width) / 2)),
               height: min(reach.height, max(0, (least.height - size.height) / 2)))
    }
}

/// Switches for touch, read when a control is drawn.
public enum TouchInput {
    /// The touch experiment (macOS 27 and later): touch gestures that start a press at contact, show a peek and
    /// widen small controls, and the Map's touch observer. Off by default and never on in the released app: with
    /// it off a finger reaches every control exactly as a click does, through AppKit's emulated click, and nothing
    /// of ours sits in its path. Only the Dev window's "Touch gestures" switch turns it on. Unconfirmed on hardware.
    @MainActor public static var gestures = false
}

/// A button with the app's press: drawn from a timeline, at least `PressTiming.minimumVisible` long, started at
/// contact by a finger, and pressed by a finger over at least 44 points.
struct PressButton<Label: View>: View {
    var feedback: PressFeedback?
    var target: TouchTarget = .standard
    var action: () -> Void
    @ViewBuilder var label: Label
    @State private var own = PressFeedback()

    init(feedback: PressFeedback? = nil, target: TouchTarget = .standard, action: @escaping () -> Void,
         @ViewBuilder label: () -> Label) {
        self.feedback = feedback; self.target = target; self.action = action; self.label = label()
    }

    var body: some View {
        let f = feedback ?? own
        Button { PressAction.run(f, action, from: .click) } label: { label }
            .buttonStyle(PressStyle(feedback: f))
            .modifier(TouchContact(feedback: f, target: target, action: action))
            // A control that goes away while its action waits for the press-in never runs it.
            .onDisappear { f.cancelPending() }
    }
}

enum PressAction {
    /// Runs a press's action through its feedback: drawn whole when no press was seen, skipped after a peek or when
    /// the same tap already ran it by the other path. A press shorter than `PressTiming.actionDelay` (a tap, the
    /// keyboard, VoiceOver) shows its press-in first and the action runs when it has; a longer one runs it now.
    /// Returns whether the action runs.
    @discardableResult
    @MainActor static func run(_ f: PressFeedback, _ action: @escaping () -> Void, from source: FireSource = .click) -> Bool {
        let ran = f.fire(from: source)
        InputLog.shared.pressed(f, ran: ran, replay: {
            f.zeroLength()
            InputLog.shared.watch(f)
            f.perform { action(); InputLog.shared.actionRan(true, via: "replay", frames: f.framesBeforeAction) }
        })
        if ran {
            f.perform { action(); InputLog.shared.actionRan(true, via: "the control", frames: f.framesBeforeAction) }
        }
        return ran
    }
}

/// The Dev build's touch experiment, on macOS 27 and later: the press starts at contact, a finger that rests shows a
/// peek, the lift of a touch inside the control runs its action (deduplicated against the emulated click, so a tap
/// runs it once whichever path arrives), and a small control is pressed over a larger area. Off by default
/// (`TouchInput.gestures`): then this adds nothing to the control.
struct TouchContact: ViewModifier {
    var feedback: PressFeedback
    var target: TouchTarget
    var action: () -> Void

    /// True only with the Dev build's touch experiment on. Off, the control is exactly the button.
    @MainActor static var active: Bool {
        if #available(macOS 27.0, *) { return TouchInput.gestures }
        return false
    }

    func body(content: Content) -> some View {
        if #available(macOS 27.0, *), TouchInput.gestures {
            content.modifier(DirectTouchContact(feedback: feedback, target: target, action: action))
        } else {
            content
        }
    }
}

@available(macOS 27.0, *)
private struct DirectTouchContact: ViewModifier {
    var feedback: PressFeedback
    var target: TouchTarget
    var action: () -> Void
    // One state per area: a gesture state belongs to one gesture.
    @GestureState private var onControl = Contact.none
    @GestureState private var onMargin = Contact.none

    enum Contact: Int, Comparable {
        case none, down, resting
        static func < (a: Contact, b: Contact) -> Bool { a.rawValue < b.rawValue }
    }

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(rest($onControl))
            // The lift inside the control runs the action too, in case the system's emulated click never reaches the
            // button while these gestures take the touch. `PressDedup` drops whichever path comes second.
            .simultaneousGesture(TapGesture(count: 1, inputKinds: .directTouch).onEnded {
                PressAction.run(feedback, action, from: .touchLift)
            })
            .background {
                if target != .none {
                    // The larger area, behind the control: only a finger can press it, the pointer never does.
                    GeometryReader { geo in
                        let o = target.outset(for: geo.size)
                        Color.clear
                            .frame(width: geo.size.width + 2 * o.width, height: geo.size.height + 2 * o.height)
                            .contentShape(Rectangle())
                            .gesture(TapGesture(count: 1, inputKinds: .directTouch).onEnded { PressAction.run(feedback, action, from: .touchLift) })
                            .simultaneousGesture(rest($onMargin))
                            .offset(x: -o.width, y: -o.height)
                    }
                    .accessibilityHidden(true)
                }
            }
            .onChange(of: max(onControl, onMargin)) { old, new in
                switch new {
                case .down where old == .none:
                    feedback.down(source: .touch)
                    InputLog.shared.touch("down", place: "a control")
                case .resting:
                    feedback.peek()
                case .none:
                    feedback.up()
                    InputLog.shared.touch("up", place: "a control")
                default: break
                }
            }
    }

    /// Contact, then a rest: a long press that, once it has rested, follows the finger until it lifts. Moving more
    /// than the slop before then lets the scroll view have it.
    private func rest(_ contact: GestureState<Contact>) -> some Gesture {
        LongPressGesture(minimumDuration: PressTiming.peek, maximumDistance: PressTiming.slop, inputKinds: .directTouch)
            .sequenced(before: DragGesture(minimumDistance: 0, inputKinds: .directTouch))
            .updating(contact) { value, state, _ in
                switch value {
                case .first(true): state = .down
                case .second(true, _): state = .resting
                default: break
                }
            }
    }
}
