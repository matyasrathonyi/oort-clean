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

    @Test func replayingTheLastPressAsATapRunsItsAction() {
        let dev = DevSettings(launch: DevLaunch(arguments: ["oortclean-dev", "--dummy"]))
        #expect(dev.mode == .dummy)
        let f = PressFeedback()
        var runs = 0
        PressAction.run(f, { runs += 1 })
        #expect(runs == 1)
        dev.replayLastPress()
        #expect(runs == 2)
        #expect(dev.input.action == "yes (replay)")
    }
}
