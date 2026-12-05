// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The press of a control for every input (docs/DESIGN.md section 4, "Touch"): a tap on a touchscreen arrives as a
// mouse down and up at once, so the press must show for its minimum time, and what follows a press must not depend
// on hover, which a touch does not have.

import AppKit
import CoreGraphics
import Foundation
@testable import OortCleanUI
import Testing

/// A clock a test moves by hand, read by a press through its `clock` closure.
final class TestClock: @unchecked Sendable {
    var t: Double
    init(_ t: Double) { self.t = t }
}

@MainActor @Suite struct PressTests {

    // MARK: the curve

    @Test func aZeroLengthPressIsDrawnWholeAndHeldTheMinimum() {
        let release = PressCurve.releaseTime(down: 0, up: 0)
        #expect(release == PressTiming.minimumVisible)
        let c = PressCurve(downAt: 0, releaseAt: release)
        #expect(c.amount(at: 0) == 0)
        // Visibly in by half the press-in, fully in at its end, still in until the minimum.
        #expect(c.amount(at: 0.05) > 0.6)
        #expect(abs(c.amount(at: Motion.pressSeconds) - 1) < 1e-9)
        #expect(abs(c.amount(at: PressTiming.minimumVisible) - 1) < 1e-9)
        // Then out on the same curve, at rest after one more step.
        #expect(c.amount(at: PressTiming.minimumVisible + 0.05) < 0.4)
        #expect(c.endsAt == PressTiming.minimumVisible + Motion.pressSeconds)
        #expect(c.amount(at: c.endsAt!) < 1e-9)
        #expect(PressCurve.scale(1) == Motion.pressScale)
        #expect(PressCurve.scale(0) == 1)
    }

    @Test func aLongContactReleasesAtTheLift() {
        #expect(PressCurve.releaseTime(down: 0, up: 0.5) == 0.5)
        let c = PressCurve(downAt: 0, releaseAt: 0.5)
        #expect(abs(c.amount(at: 0.3) - 1) < 1e-9)
        #expect(c.amount(at: 0.55) < 1)
    }

    @Test func theMinimumFollowsTheDevAnimationSpeed() {
        #expect(abs(PressCurve.releaseTime(down: 1, up: 1, slowdown: 4) - (1 + 4 * PressTiming.minimumVisible)) < 1e-9)
        #expect(PressCurve(downAt: 0, slowdown: 4).step == 4 * Motion.pressSeconds)
        #expect(PressTiming.minimumVisible > Motion.pressSeconds) // the press-in always completes before it comes back
    }

    @Test func aNewContactDuringTheReleaseContinuesFromWhereThePressIs() {
        let f = PressFeedback()
        f.zeroLength(at: 0, source: .pointer)
        let before = f.amount(at: 0.15)
        #expect(before > 0.05 && before < 0.95)
        f.down(at: 0.15, source: .touch)
        #expect(abs(f.amount(at: 0.15) - before) < 1e-9) // no jump
        #expect(f.amount(at: 0.2) > before)
    }

    // MARK: the feedback

    @Test func anActionWithNoPressSeenDrawsAZeroLengthPress() {
        // A tap: SwiftUI saw the button go down and up in one frame, so only the action reports it.
        let f = PressFeedback()
        #expect(f.fire(at: 10))
        #expect(f.curve?.downAt == 10)
        #expect(f.curve?.releaseAt == 10 + PressTiming.minimumVisible)
        #expect(f.source == .unseen)
    }

    @Test func aPressSeenBeforeItsActionIsDrawnOnce() {
        // The button's pressed state, then its action at the lift: one press, held the minimum.
        let f = PressFeedback()
        f.down(at: 0, source: .pointer)
        #expect(f.fire(at: 0.02))
        f.up(at: 0.02)
        #expect(f.curve?.downAt == 0)
        #expect(f.curve?.releaseAt == PressTiming.minimumVisible)
        // The other order: the lift, then the action a moment later.
        let g = PressFeedback()
        g.down(at: 0, source: .pointer)
        g.up(at: 0.2)
        #expect(g.fire(at: 0.21))
        #expect(g.curve?.downAt == 0)
        #expect(g.curve?.releaseAt == 0.2)
    }

    @Test func theSameContactReportedTwiceIsOnePress() {
        // A touch gesture at contact, then AppKit's emulated mouse down at the lift.
        let f = PressFeedback()
        f.down(at: 0, source: .touch)
        f.down(at: 0.3, source: .pointer)
        #expect(f.curve?.downAt == 0)
        #expect(f.source == .touch)
    }

    @Test func aFingerThatRestedDoesNotPress() {
        let f = PressFeedback()
        f.down(at: 0, source: .touch)
        f.peek()
        #expect(f.peeking)
        f.up(at: 0.8)
        #expect(!f.fire(at: 0.81))
        #expect(!f.peeking)
    }

    @Test func aStillOfAZeroLengthPressIsTheAppsPress() {
        let s = PressStill.zeroLength(t: 0.06)
        #expect(s.curve.releaseAt == PressTiming.minimumVisible)
        #expect(s.curve.amount(at: s.t) > 0.6)
    }

    // MARK: larger areas for a finger

    @Test func smallControlsGrowForAFingerWithoutCoveringNeighbours() {
        #expect(TouchTarget.standard.outset(for: CGSize(width: 80, height: Size.control)) == CGSize(width: 0, height: 8))
        #expect(TouchTarget.standard.outset(for: CGSize(width: 18, height: 18)) == CGSize(width: 8, height: 8))
        #expect(TouchTarget.rows(gap: Space.xxs).outset(for: CGSize(width: 190, height: Size.sidebarRow)) == CGSize(width: 0, height: 2))
        #expect(TouchTarget.none.outset(for: CGSize(width: 20, height: 20)) == .zero)
        #expect(TouchTarget.standard.outset(for: CGSize(width: 120, height: 60)) == .zero)
    }

    // MARK: the Map

    private func map() -> MapNSView {
        let v = MapNSView(frame: CGRect(x: 0, y: 0, width: 640, height: 400))
        v.pressFeedback.clock = { 100 }
        v.update(tree: MapSamples.mac(), version: 1, arrival: .instant, focus: MapAdapter.rootID, dark: false, reduceMotion: false)
        return v
    }

    private func centre(of v: MapNSView) -> (CGPoint, MapID)? {
        guard let b = v.animator.layout?.blocks.first(where: { $0.level == 1 && $0.hasChildren }) else { return nil }
        return (CGPoint(x: b.rect.midX, y: b.rect.midY), b.top)
    }

    @Test func whatFollowsAPressDoesNotDependOnHover() async throws {
        // The same press, once after the pointer hovered the block (a trackpad) and once with no hover at all (a
        // tap on a touchscreen: the mouse down and up come together, the hover only around them).
        var results: [(MapID?, MapID?, PressCurve?, CGRect?)] = []
        for hovered in [true, false] {
            let v = map()
            var zoomed: MapID?
            v.onZoom = { zoomed = $0 }
            let (p, _) = try #require(centre(of: v))
            let top = try #require(v.target(at: p)).block.id
            if hovered { v.pointerMoved(to: p) }
            v.pointerDown(at: p, source: .pointer)
            v.pointerUp(at: p)
            // Mid-press the pressed block is drawn smaller than at rest, around its middle, before anything zooms.
            v.pressFeedback.clock = { 100.06 }
            let drawn = v.drawnBlocks().first { $0.block.id == top && !$0.leaving }?.rect
            let rest = v.animator.blocks.first { $0.block.id == top && !$0.leaving }?.rect
            #expect(zoomed == nil)
            let curve = v.pressFeedback.curve
            v.runPendingPress()
            #expect(zoomed != nil)
            #expect(drawn != nil && rest != nil)
            if let d = drawn, let r = rest {
                #expect(d.width < r.width && d.height < r.height)
                #expect(abs(d.midX - r.midX) < 0.01 && abs(d.midY - r.midY) < 0.01)
            }
            results.append((zoomed, v.pressedBlock, curve, drawn))
        }
        #expect(results[0].0 == results[1].0)
        #expect(results[0].1 == results[1].1)
        #expect(results[0].2 == results[1].2)
        #expect(results[0].3 == results[1].3)
        #expect(results[1].2?.releaseAt == 100 + PressTiming.minimumVisible)
    }

    @Test func aFingerThatRestsOnABlockShowsItsCardAndDoesNotZoom() async throws {
        let v = map()
        v.pressFeedback.clock = { CACurrentMediaTime() }
        var zoomed: MapID?
        var card: MapHover?
        v.onZoom = { zoomed = $0 }
        v.onHover = { card = $0 }
        let (p, _) = try #require(centre(of: v))
        v.touchBegan(at: p)
        // The rest: the Map's own wait of `PressTiming.peek`, awaited rather than raced.
        await v.peekTask?.value
        #expect(v.peeked)
        #expect(card != nil)
        // The lift, and the click AppKit emulates for it, in either order: no zoom, the card goes.
        v.pointerUp(at: p)
        v.touchEnded(cancelled: false)
        v.pointerUp(at: p)
        #expect(zoomed == nil)
        #expect(card == nil)
        // A quick tap afterwards zooms as always, once its press-in has shown.
        try await Task.sleep(for: .milliseconds(400))
        v.touchBegan(at: p)
        v.touchEnded(cancelled: false)
        v.pointerDown(at: p, source: .pointer)
        v.pointerUp(at: p)
        await v.pendingPress?.value
        #expect(zoomed != nil)
    }

    // MARK: a tap runs the action (the regression after PR 31)

    @Test func byDefaultNothingOfOursSitsInATouchsPath() {
        // The released app and the Dev build's default: no touch gesture on a control, no recognizer on the Map.
        #expect(TouchInput.gestures == false)
        #expect(!TouchContact.active)
        let v = map()
        #expect(v.gestureRecognizers.isEmpty)
    }

    /// Every kind of pressable control, as `PressButton` is configured for it: its own press or a shared one (a
    /// tile or block that also peeks), and its touch target.
    private static let kinds: [(name: String, shared: Bool, target: TouchTarget)] = [
        ("quiet or filled button", false, .standard), ("chip", false, .standard), ("segment", false, .standard),
        ("trail button", false, .standard), ("proposal line", false, .standard), ("folder tile", false, .standard),
        ("sidebar row", false, .rows(gap: Space.xxs)), ("app tile", true, .none), ("pile block", true, .none),
        ("pile chip", false, .standard), ("System Data block", true, .none), ("System Data chip", false, .standard),
    ]

    @Test func aZeroLengthClickRunsEveryControlsActionOnceAndDrawsAPress() async {
        for k in Self.kinds {
            // A tap as AppKit emulates it: mouse down and up in the same run loop turn. SwiftUI may report the
            // button's pressed state on and off, or coalesce it away; either way the action runs once, after the
            // press-in has shown.
            for statesSeen in [true, false] {
                let f = PressFeedback()
                f.clock = { 50 }
                var runs = 0
                if statesSeen { f.down(source: .pointer); f.up() }
                let ran = PressAction.run(f, { runs += 1 }, from: .click)
                #expect(ran, "\(k.name)")
                #expect(runs == 0, "\(k.name): waits for the press-in")
                #expect((f.curve?.amount(at: 50.06) ?? 0) > 0.6, "\(k.name): the press is drawn")
                #expect(f.curve?.releaseAt == 50 + PressTiming.minimumVisible, "\(k.name)")
                await f.pendingTask?.value
                #expect(runs == 1, "\(k.name)")
            }
        }
    }

    @Test func aMouseDoubleClickStillRunsTwice() async {
        let f = PressFeedback()
        var runs = 0
        #expect(PressAction.run(f, { runs += 1 }, from: .click))
        #expect(PressAction.run(f, { runs += 1 }, from: .click))
        // The second click runs the first one's waiting action at once, so none is lost and none runs twice.
        #expect(runs == 1)
        await f.pendingTask?.value
        #expect(runs == 2)
    }

    @Test func withTheExperimentOnATapRunsOnceWhicheverPathArrives() async {
        for order in [[FireSource.touchLift, .click], [.click, .touchLift], [.touchLift], [.click]] {
            let f = PressFeedback()
            var t = 10.0
            f.clock = { t }
            var runs = 0
            f.down(source: .touch)
            t = 10.05
            f.up()
            for s in order { PressAction.run(f, { runs += 1 }, from: s); t += 0.001 }
            await f.pendingTask?.value
            #expect(runs == 1, "\(order)")
        }
        // Two taps in a row: each runs once, though each arrives by both paths.
        let f = PressFeedback()
        var t = 0.0
        f.clock = { t }
        var runs = 0
        for _ in 0..<2 {
            f.down(source: .touch); t += 0.04; f.up()
            PressAction.run(f, { runs += 1 }, from: .touchLift)
            PressAction.run(f, { runs += 1 }, from: .click)
            t += 0.15
        }
        await f.pendingTask?.value
        #expect(runs == 2)
    }

    @Test func withTheExperimentOnAHoldThatPeekedDoesNotPressByEitherPath() async {
        for order in [[FireSource.touchLift, .click], [.click, .touchLift]] {
            let f = PressFeedback()
            var t = 0.0
            f.clock = { t }
            var runs = 0
            f.down(source: .touch)
            f.peek()
            t = 0.8
            f.up()
            for s in order { PressAction.run(f, { runs += 1 }, from: s); t += 0.01 }
            #expect(runs == 0, "\(order)")
            // A tap after it presses as always.
            t += 0.5
            f.down(source: .touch); t += 0.04; f.up()
            PressAction.run(f, { runs += 1 }, from: .click)
            await f.pendingTask?.value
            #expect(runs == 1, "\(order)")
        }
    }

    @Test func theMapZoomsOnceOnAZeroLengthClick() async throws {
        let v = map()
        var zooms = 0
        v.onZoom = { _ in zooms += 1 }
        let (p, _) = try #require(centre(of: v))
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let e = try #require(NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 1, windowNumber: 0,
                                                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            if type == .leftMouseDown { v.mouseDown(with: e) } else { v.mouseUp(with: e) }
        }
        #expect(zooms == 0)
        #expect(v.pressFeedback.isActive)
        await v.pendingPress?.value
        #expect(zooms == 1)
    }

    @Test func withTheExperimentOnTheMapZoomsOnceForATouchThenItsClick() async throws {
        for clickFirst in [false, true] {
            let v = map()
            var t = 100.0
            v.pressFeedback.clock = { t }
            var zooms = 0
            v.onZoom = { _ in zooms += 1 }
            let (p, _) = try #require(centre(of: v))
            v.touchBegan(at: p)
            t += 0.05
            if clickFirst { v.pointerDown(at: p, source: .pointer); v.pointerUp(at: p) }
            v.touchEnded(cancelled: false, at: p)
            if !clickFirst { v.pointerDown(at: p, source: .pointer); v.pointerUp(at: p) }
            v.peekTask?.cancel()
            await v.pendingPress?.value
            #expect(zooms == 1, "click first: \(clickFirst)")
        }
    }

    @Test func replayingTheLastPressRunsItsAction() {
        // All on one turn of the main actor with the press's own clock, so no other test's press reaches the log.
        let log = InputLog.shared
        let was = log.recording
        log.recording = true
        defer { log.recording = was }
        let f = PressFeedback()
        let c = TestClock(0)
        f.clock = { c.t }
        var runs = 0
        PressAction.run(f, { runs += 1 })
        #expect(log.action.hasPrefix("not yet"))
        Self.drawFrames(f, clock: c) { runs > 0 }
        #expect(log.action.hasPrefix("yes (the control, after"))
        let replay = log.replay
        #expect(replay != nil)
        c.t += 1
        replay?()
        #expect(f.isActive)
        #expect(runs == 1)
        Self.drawFrames(f, clock: c) { runs > 1 }
        #expect(runs == 2)
        #expect(log.action.hasPrefix("yes (replay, after"))
        f.cancelPending()
    }

    // MARK: the press-in shows before the action (the missing press on a touchscreen)

    /// Draws frames of a press the way the control's timeline does at 120 Hz, on the press's own clock, until
    /// `done`: each frame counts and asks whether the action is due, as `PressedLabel` does.
    static func drawFrames(_ f: PressFeedback, clock c: TestClock, until done: () -> Bool) {
        var n = 0
        while !done() && n < 240 {
            c.t += 1.0 / 120
            f.countFrame()
            f.runIfDue()
            n += 1
        }
    }

    @Test func aTapShowsItsPressInBeforeItsActionRunsOnEveryControl() async throws {
        for k in Self.kinds {
            let f = PressFeedback()
            let c = TestClock(5)
            f.clock = { c.t }
            var runs = 0
            var frameAtAction = -1
            var amountAtAction = 0.0
            PressAction.run(f, {
                runs += 1
                frameAtAction = f.frames
                amountAtAction = f.amount(at: f.clock())
            }, from: .click)
            // The state change is not observable yet: the press-in shows first.
            #expect(runs == 0, "\(k.name)")
            #expect(f.isActive, "\(k.name)")
            Self.drawFrames(f, clock: c) { runs > 0 }
            #expect(runs == 1, "\(k.name)")
            // At 120 Hz, 90 ms is about 11 frames.
            #expect(frameAtAction >= 10, "\(k.name): \(frameAtAction) frames of press-in before the action")
            #expect(f.framesBeforeAction == frameAtAction, "\(k.name)")
            #expect(amountAtAction > 0.8, "\(k.name): pressed \(amountAtAction) when the action ran")
            // Never twice: nothing waits any more, and the timer that was there for it finds nothing.
            #expect(!f.hasPending)
            await f.pendingTask?.value
            #expect(runs == 1, "\(k.name)")
        }
    }

    @Test func aPressHeldLongEnoughRunsAtTheLiftWithNoWait() {
        let f = PressFeedback()
        var t = 0.0
        f.clock = { t }
        var runs = 0
        f.down(source: .pointer)
        t = 0.2
        f.up()
        PressAction.run(f, { runs += 1 })
        #expect(runs == 1)
        #expect(!f.hasPending)
        // A trackpad click of 60 ms waits only for the rest of the press-in.
        #expect(abs(PressTiming.actionWait(downAt: 0, at: 0.06) - (PressTiming.actionDelay - 0.06)) < 1e-9)
    }

    @Test func theWaitIsOneConstantNeverLongerThanTheMinimum() {
        #expect(PressTiming.actionDelay >= 0.08 && PressTiming.actionDelay <= 0.1)
        #expect(PressTiming.actionDelay <= PressTiming.minimumVisible)
        for t in stride(from: -1.0, through: 1.0, by: 0.01) {
            let w = PressTiming.actionWait(downAt: 0, at: t)
            #expect(w >= 0 && w <= PressTiming.actionDelay)
        }
    }

    @Test func aControlThatGoesAwayNeverRunsItsWaitingAction() async {
        let f = PressFeedback()
        var runs = 0
        PressAction.run(f, { runs += 1 })
        let task = f.pendingTask
        f.cancelPending()
        await task?.value
        #expect(runs == 0)
    }

    @Test func nothingWrapsAnActionInATransactionWithoutAnimation() throws {
        // A tap's action and what follows it animate like a click's: no code turns animations off around an action.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sources = root.appendingPathComponent("Sources/OortCleanUI")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        for case let u as URL in files where u.pathExtension == "swift" {
            let text = try String(contentsOf: u, encoding: .utf8)
            #expect(!text.contains("disablesAnimations"), "\(u.lastPathComponent)")
            #expect(!text.contains(".animation(nil"), "\(u.lastPathComponent)")
        }
        // The Dev build's overrides are off by default: no slowdown, so every transition runs at its own length.
        #expect(Motion.slowdown == 1)
        #expect(Motion.glide > 0 && Motion.fade > 0)
    }

    @Test func aTapOnTheMapShowsThePressInThenZoomsWithMotion() async throws {
        let v = MapNSView(frame: CGRect(x: 0, y: 0, width: 640, height: 400))
        var t = 100.0
        v.pressFeedback.clock = { t }
        v.update(tree: MapSamples.mac(), version: 1, arrival: .instant, focus: MapAdapter.rootID, dark: false, reduceMotion: false)
        var zoomed: MapID?
        v.onZoom = { zoomed = $0 }
        let (p, _) = try #require(centre(of: v))
        let pressed = try #require(v.target(at: p)).block
        v.pointerDown(at: p, source: .pointer)
        v.pointerUp(at: p)
        var frames = 0
        var smallest = CGFloat.infinity
        let rest = try #require(v.animator.blocks.first { $0.block.id == pressed.id }).rect.width
        // Frames of the display link at 120 Hz, on the press's clock: each draws the press and asks for the zoom.
        while zoomed == nil && frames < 240 {
            t += 1.0 / 120
            v.pressFeedback.countFrame()
            if let w = v.drawnBlocks().first(where: { $0.block.id == pressed.id })?.rect.width { smallest = min(smallest, w) }
            v.runPressIfDue()
            frames += 1
        }
        #expect(zoomed != nil)
        #expect(frames >= 10, "\(frames) frames of press-in before the zoom")
        #expect(smallest < rest * 0.985, "the pressed block was drawn pressed in")
        // What follows: the zoom, on its springs, with a real length.
        guard let z = zoomed else { return }
        v.update(tree: MapSamples.mac(), version: 1, arrival: .reflow, focus: z, dark: false, reduceMotion: false)
        var waited = 0
        while v.animator.layout?.focus != z && waited < 100 { try await Task.sleep(for: .milliseconds(5)); waited += 1 }
        #expect(v.animator.layout?.focus == z)
        var steps = 0
        while v.animator.step(1.0 / 120) && steps < 240 { steps += 1 }
        let seconds = Double(steps) / 120
        #expect(seconds > 0.1 && seconds < 0.45, "the zoom took \(seconds) s")
    }
}
