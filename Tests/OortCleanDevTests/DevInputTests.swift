// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The Dev window's input switches: the touch experiment is off unless turned on, and "Replay last press as a tap"
// runs the press's action, not only its animation.

@testable import OortCleanDev
@testable import OortCleanUI
import Testing

@MainActor @Suite struct DevInputTests {
    @Test func theTouchExperimentIsOffByDefault() {
        let dev = DevSettings(launch: DevLaunch(arguments: ["oortclean-dev", "--dummy"]))
        #expect(dev.touchGestures == false)
        #expect(TouchInput.gestures == false)
    }

    @Test func replayingTheLastPressAsATapRunsItsAction() async throws {
        let dev = DevSettings(launch: DevLaunch(arguments: ["oortclean-dev", "--dummy"]))
        #expect(dev.mode == .dummy)
        let f = PressFeedback()
        final class Clock: @unchecked Sendable { var t = 0.0 }
        let c = Clock()
        f.clock = { c.t }
        var runs = 0
        func frames(until done: () -> Bool) {
            var n = 0
            while !done() && n < 240 { c.t += 1.0 / 120; f.countFrame(); f.runIfDue(); n += 1 }
        }
        PressAction.run(f, { runs += 1 })
        frames { runs == 1 }
        #expect(runs == 1)
        c.t += 1
        dev.replayLastPress()
        // The replayed tap shows its press-in first, frames drawn as the control's timeline would, then the action.
        #expect(runs == 1)
        frames { runs == 2 }
        #expect(runs == 2)
        #expect(dev.input.action.hasPrefix("yes (replay, after"))
        #expect(f.framesBeforeAction >= 10)
        // The "Press" line is written when the press is at rest: its frames and length.
        c.t += 1
        try await Task.sleep(for: .milliseconds(400))
        #expect(dev.input.press.contains("frames"))
    }
}
