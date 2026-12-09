// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The scan's progress indicator (docs/DESIGN.md section 4, "A scan"; the owner, 2026-12-08: "the scan should have a
// progress bar or a progress visualiser"). A slim track under the headline whose fill is how far the scan is: a count
// of what is done out of what there is (`ScanReading`), never a time and never a number. It lives in the header's own
// gap, under its last line, so it takes no room: nothing moves when it comes or goes.
//
// Motion: the fill moves on the Map's critically damped spring (`SceneMotion.spring`), retargeted at each hand-over
// of the scan's feed; it never moves back, and a total that grows holds it where it is. At the end it fills and fades
// in one step with "so far"; a failed scan fades where it is. The timeline runs only while it moves. Reduce Motion:
// the fill steps and the indicator fades.

import SwiftUI

/// The indicator's sizes.
enum ScanBarMetrics {
    /// The track's length: the same on every page.
    static let width: CGFloat = 240 // off-scale: the indicator's length
    static let height: CGFloat = 4 // off-scale: a slim track
    /// From the header's last line to the track.
    static let gap: CGFloat = Space.xs
    /// How long one retarget plays: the spring within half a point of rest, and the fade.
    static let duration = 0.30
}

/// Where the fill is and how visible the indicator is, from one change to the next: a closed form, so the app and the
/// offscreen films draw the same motion.
struct ScanBarTrack: Equatable {
    var from = 0.0
    var velocity = 0.0
    var to = 0.0
    var fromOpacity = 0.0
    var toOpacity = 0.0

    struct Frame: Equatable { var fill: Double; var velocity: Double; var opacity: Double }

    /// The moment `t` seconds after this track began. The fill never passes its target, so it never comes back.
    func at(_ t: Double, reduceMotion: Bool) -> Frame {
        let k = min(1, max(0, t / SceneMotion.fade))
        let opacity = fromOpacity + (toOpacity - fromOpacity) * (reduceMotion ? k : ScanFilm.ease(k))
        if reduceMotion { return Frame(fill: to, velocity: 0, opacity: opacity) }
        let (x, v) = SceneMotion.spring(from, velocity, to, t)
        return Frame(fill: min(to, max(from, x)), velocity: x >= to ? 0 : v, opacity: opacity)
    }

    /// The track from `t` on, toward what `state` asks: a fraction that never goes below the target before it, the
    /// whole at the end, or a fade where it is. A scan that starts again after an end starts from nothing.
    func toward(_ state: ScanReading, at t: Double, reduceMotion: Bool) -> ScanBarTrack {
        let now = at(t, reduceMotion: reduceMotion)
        switch state {
        case .reading(let f):
            if toOpacity == 0 {
                // A new scan: from nothing, fading in.
                return ScanBarTrack(from: 0, velocity: 0, to: max(0, min(1, f)), fromOpacity: now.opacity, toOpacity: 1)
            }
            return ScanBarTrack(from: now.fill, velocity: now.velocity, to: max(to, min(1, f)), fromOpacity: now.opacity, toOpacity: 1)
        case .done:
            guard toOpacity > 0 else { return self }
            return ScanBarTrack(from: now.fill, velocity: now.velocity, to: 1, fromOpacity: now.opacity, toOpacity: 0)
        case .failed, .idle:
            guard toOpacity > 0 else { return self }
            return ScanBarTrack(from: now.fill, velocity: 0, to: now.fill, fromOpacity: now.opacity, toOpacity: 0)
        }
    }

    /// A page shown while its scan runs: at rest where the scan is, already in view (the tab change fades the page in).
    static func shown(_ state: ScanReading) -> ScanBarTrack {
        guard case .reading(let f) = state else { return ScanBarTrack() }
        return ScanBarTrack(from: f, velocity: 0, to: f, fromOpacity: 1, toOpacity: 1)
    }
}

/// A fixed moment of the indicator, for the offscreen films (`ScanFilm`). Nil in the app.
struct ScanBarStill: Equatable {
    var track: ScanBarTrack
    var t: Double
}

extension EnvironmentValues {
    @Entry var scanBarStill: ScanBarStill? = nil
}

/// The indicator, under a stage's header. `state` is read inside this view, so a scan's hand-overs redraw only it.
struct ScanBar: View {
    var state: @MainActor () -> ScanReading
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.live) private var live
    @Environment(\.scanBarStill) private var still
    @State private var track = ScanBarTrack()
    @State private var start = Date.distantPast
    @State private var clock = SceneClock()

    var body: some View {
        let s = state()
        if let still {
            drawn(still.track.at(still.t, reduceMotion: reduceMotion), state: s)
        } else if !live {
            // Drawn off screen with no moment: at rest.
            drawn(ScanBarTrack.shown(s).at(1, reduceMotion: true), state: s)
        } else {
            TimelineView(.animation(paused: !clock.running)) { ctx in
                drawn(track.at(ctx.date.timeIntervalSince(start) / Motion.slowdown, reduceMotion: reduceMotion), state: s)
            }
            .onAppear { track = ScanBarTrack.shown(s); start = Date() }
            .onChange(of: s) { _, new in
                let now = Date()
                track = track.toward(new, at: now.timeIntervalSince(start) / Motion.slowdown, reduceMotion: reduceMotion)
                start = now
                clock.run(for: ScanBarMetrics.duration * Motion.slowdown)
            }
        }
    }

    @ViewBuilder private func drawn(_ f: ScanBarTrack.Frame, state: ScanReading) -> some View {
        let w = ScanBarMetrics.width, h = ScanBarMetrics.height
        if f.opacity > 0.001 {
            // Pill exception (AGENTS.md, "Design"): the track and its fill are capsules, as every bar of the app.
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.box)
                Capsule().fill(Palette.press)
                    .frame(width: w)
                    .offset(x: -w * (1 - CGFloat(f.fill)))
            }
            .frame(width: w, height: h)
            .clipShape(Capsule()) // pill exception, as above: the fill's left end follows the track's
            .opacity(f.opacity)
            .accessibilityElement()
            .accessibilityLabel("Scan")
            .accessibilityValue(Self.spoken(state))
            .accessibilityAddTraits(.updatesFrequently)
        } else {
            Color.clear.frame(width: w, height: h).accessibilityHidden(true)
        }
    }

    /// What VoiceOver says of the indicator: how far, in tens, so its value changes rarely; it is not announced on
    /// change (`updatesFrequently`).
    static func spoken(_ s: ScanReading) -> String {
        switch s {
        case .reading(let f): return "\(Int((f * 10).rounded(.down)) * 10) percent"
        case .done: return "Done"
        case .failed: return "Stopped"
        case .idle: return ""
        }
    }
}
