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

    @Test func whatFollowsAPressDoesNotDependOnHover() throws {
        // The same press, once after the pointer hovered the block (a trackpad) and once with no hover at all (a
        // tap on a touchscreen: the mouse down and up come together, the hover only around them).
        var results: [(MapID?, MapID?, PressCurve?, CGRect?)] = []
        for hovered in [true, false] {
            let v = map()
            var zoomed: MapID?
            v.onZoom = { zoomed = $0 }
            let (p, top) = try #require(centre(of: v))
            if hovered { v.pointerMoved(to: p) }
            v.pointerDown(at: p, source: .pointer)
            v.pointerUp(at: p)
            #expect(zoomed == top)
            // Mid-press the pressed block is drawn smaller than at rest, around its middle.
            v.pressFeedback.clock = { 100.06 }
            let drawn = v.drawnBlocks().first { $0.block.id == top && !$0.leaving }?.rect
            let rest = v.animator.blocks.first { $0.block.id == top && !$0.leaving }?.rect
            #expect(drawn != nil && rest != nil)
            if let d = drawn, let r = rest {
                #expect(d.width < r.width && d.height < r.height)
                #expect(abs(d.midX - r.midX) < 0.01 && abs(d.midY - r.midY) < 0.01)
            }
            results.append((zoomed, v.pressedTop, v.pressFeedback.curve, drawn))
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
        // A quick tap afterwards zooms as always.
        try await Task.sleep(for: .milliseconds(400))
        v.touchBegan(at: p)
        v.touchEnded(cancelled: false)
        v.pointerDown(at: p, source: .pointer)
        v.pointerUp(at: p)
        #expect(zoomed != nil)
    }
}
