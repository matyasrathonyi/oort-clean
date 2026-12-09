// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The motion of a stage's blocks (docs/DESIGN.md sections 4 and 8): the same critically damped spring as the Map
// (38 rad/s, no overshoot, within half a point by 300 ms), written as a closed form so a frame at any moment can be
// computed. The app plays it on a display-linked timeline; the offscreen renders ask for a moment. One code path,
// so the filmstrips show the motion the app plays.
//
// Interruptible: a new target never restarts a block. Each block keeps where it is and how fast it moves, and turns
// toward the new target. Only position, size and opacity move. With Reduce Motion nothing moves or resizes: blocks
// fade in or out in 200 ms and the rest snap.

import SwiftUI

/// One block on a stage: where it rests, what it draws, and where it goes when it leaves.
struct SceneBlock<Content: Equatable>: Identifiable, Equatable {
    var id: String
    var rect: CGRect
    var content: Content
    /// The order it arrives or leaves in. Each rank starts `SceneMotion.stagger` after the one before.
    var rank: Int = 0
    /// Where it heads and shrinks to when it leaves. Nil: it shrinks to its own centre.
    var leaveTo: CGPoint? = nil
    /// Where it grows from when it arrives. Nil: from its own centre.
    var arriveFrom: CGPoint? = nil
    /// When true it only fades in place when it leaves: it is not going anywhere, it is set aside.
    var fadeOnly = false
}

enum SceneMotion {
    /// The Map's spring (`MapAnimator.omega`).
    static let omega = 38.0
    /// Arrivals and leavings start one after another, at most `maxStagger` after the first.
    static let stagger = 0.018
    static let maxStagger = 0.140
    /// A leaving block ends this small, where it goes.
    static let leaveScale: CGFloat = 0.2
    /// Long enough for the last staggered block to come within half a point of rest.
    static let duration = 0.30 + maxStagger
    /// Reduce Motion's crossfade.
    static let fade = 0.200
    /// A block set aside leaves in half a glide, eased out, as the old stage of a tab change and a page's step
    /// (`SwapTiming`): it is gone before what takes its place is read.
    static let setAside = 0.120

    /// A critically damped spring from `x0` with speed `v0` toward `to`, after `t` seconds: position and speed.
    static func spring(_ x0: Double, _ v0: Double, _ to: Double, _ t: Double) -> (Double, Double) {
        guard t > 0 else { return (x0, v0) }
        let w = omega
        let c1 = x0 - to, c2 = v0 + w * c1
        let e = exp(-w * t)
        return (to + (c1 + c2 * t) * e, (c2 - w * (c1 + c2 * t)) * e)
    }

    static func delay(rank: Int) -> Double { min(maxStagger, stagger * Double(max(0, rank))) }
}

/// A block in motion: where it started, its speed then, and where it is going.
struct SceneTrack<Content: Equatable>: Identifiable, Equatable {
    var block: SceneBlock<Content>
    var from: CGRect
    /// Speed at the start, per component (x, y, width, height), in points per second.
    var velocity: [Double] = [0, 0, 0, 0]
    var to: CGRect
    var fromOpacity: Double
    var toOpacity: Double
    var opacityVelocity: Double = 0
    var delay: Double
    var leaving: Bool
    var fadeOnly: Bool
    var id: String { block.id }

    struct Frame { var rect: CGRect; var opacity: Double; var velocity: [Double]; var opacityVelocity: Double }

    func frame(at t: Double, reduceMotion: Bool) -> Frame {
        if reduceMotion || fadeOnly {
            // Nothing moves or resizes; the opacity crossfades. A block set aside leaves quickly, eased out.
            let quick = leaving && fadeOnly && !reduceMotion
            let k = min(1, max(0, t / (quick ? SceneMotion.setAside : SceneMotion.fade)))
            let o = fromOpacity + (toOpacity - fromOpacity) * (quick ? 1 - (1 - k) * (1 - k) : k)
            return Frame(rect: leaving ? from : to, opacity: o, velocity: [0, 0, 0, 0], opacityVelocity: 0)
        }
        let lt = t - delay
        let a = [from.minX, from.minY, from.width, from.height], b = [to.minX, to.minY, to.width, to.height]
        var out = [Double](repeating: 0, count: 4), v = [Double](repeating: 0, count: 4)
        for i in 0..<4 { (out[i], v[i]) = SceneMotion.spring(a[i], velocity[i], b[i], lt) }
        let (o, ov) = SceneMotion.spring(fromOpacity, opacityVelocity, toOpacity, lt)
        return Frame(rect: CGRect(x: out[0], y: out[1], width: max(0, out[2]), height: max(0, out[3])),
                     opacity: min(1, max(0, o)), velocity: v, opacityVelocity: ov)
    }

    /// How far from its resting size it is, as a share: labels show only near rest (docs/DESIGN.md section 4).
    func labelAlpha(_ r: CGRect) -> Double {
        let rest = leaving ? from : to
        guard rest.width > 0, rest.height > 0 else { return 0 }
        let dev = max(abs(r.width - rest.width) / rest.width, abs(r.height - rest.height) / rest.height)
        if leaving { return dev <= 0.1 ? 1 : dev >= 0.3 ? 0 : Double((0.3 - dev) / 0.2) }
        return dev <= 0.1 ? 1 : dev >= 0.3 ? 0 : Double((0.3 - dev) / 0.2)
    }
}

/// Plans the tracks from what is on the stage now to a new target.
enum ScenePlan {
    static func tracks<C: Equatable>(from current: [SceneTrack<C>], at t: Double, to target: [SceneBlock<C>],
                                     reduceMotion: Bool, stagger: Bool = true) -> [SceneTrack<C>] {
        var now: [String: (SceneTrack<C>, SceneTrack<C>.Frame)] = [:]
        for tr in current { now[tr.id] = (tr, tr.frame(at: t, reduceMotion: reduceMotion)) }
        var out: [SceneTrack<C>] = []
        var arriving = 0
        let targetIds = Set(target.map(\.id))
        for b in target.sorted(by: { $0.rank < $1.rank }) {
            if let (old, f) = now[b.id], !(old.leaving && f.opacity < 0.05) {
                // Already there, or leaving and still visible: it turns toward its new place from where it is.
                out.append(SceneTrack(block: b, from: f.rect, velocity: f.velocity, to: b.rect, fromOpacity: f.opacity, toOpacity: 1,
                                      opacityVelocity: f.opacityVelocity, delay: 0, leaving: false, fadeOnly: false))
            } else {
                // New: it grows out of its centre, or out of where it comes from.
                let c = b.arriveFrom ?? CGPoint(x: b.rect.midX, y: b.rect.midY)
                let start = b.arriveFrom == nil ? CGRect(origin: c, size: .zero)
                    : CGRect(x: c.x - b.rect.width * SceneMotion.leaveScale / 2, y: c.y - b.rect.height * SceneMotion.leaveScale / 2,
                             width: b.rect.width * SceneMotion.leaveScale, height: b.rect.height * SceneMotion.leaveScale)
                out.append(SceneTrack(block: b, from: start, to: b.rect, fromOpacity: 0, toOpacity: 1,
                                      delay: stagger ? SceneMotion.delay(rank: arriving) : 0, leaving: false, fadeOnly: false))
                arriving += 1
            }
        }
        // What is no longer in the target leaves, one after another, toward where it goes.
        var leavingRank = 0
        for tr in current.sorted(by: { $0.block.rank < $1.block.rank }) where !targetIds.contains(tr.id) {
            guard let (_, f) = now[tr.id], f.opacity > 0.01 else { continue }
            let leaveTo = tr.block.leaveTo
            let end: CGRect
            if let p = leaveTo {
                end = CGRect(x: p.x - f.rect.width * SceneMotion.leaveScale / 2, y: p.y - f.rect.height * SceneMotion.leaveScale / 2,
                             width: f.rect.width * SceneMotion.leaveScale, height: f.rect.height * SceneMotion.leaveScale)
            } else {
                end = CGRect(origin: CGPoint(x: f.rect.midX, y: f.rect.midY), size: .zero)
            }
            var t2 = SceneTrack(block: tr.block, from: f.rect, velocity: f.velocity, to: tr.block.fadeOnly ? f.rect : end,
                                fromOpacity: f.opacity, toOpacity: 0, opacityVelocity: f.opacityVelocity,
                                delay: stagger && !tr.leaving ? SceneMotion.delay(rank: leavingRank) : 0, leaving: true,
                                fadeOnly: tr.block.fadeOnly)
            if tr.leaving { t2.delay = 0 }
            out.append(t2)
            leavingRank += 1
        }
        return out
    }
}

/// What a still frame starts from: the target of the stage's picture before the change, as ids and rects, and the
/// moment. `from` empty means a first appearance.
struct SceneStill: Equatable {
    var from: [String: CGRect]
    var t: Double
    /// Ids leaving and where they go, for blocks that are in `from` but not in the new target.
    var leaving: [String: CGPoint] = [:]
    /// Ids that were set aside in place: they only fade when they leave.
    var fading: Set<String> = []
}

/// Plays a stage's blocks toward their target. `draw` draws one block at its current rect with its label alpha.
struct ScenePlayer<C: Equatable, Block: View>: View {
    var target: [SceneBlock<C>]
    /// What a block that only exists in a still's `from` draws while it leaves.
    var stillContent: ((String) -> C?)? = nil
    /// A fixed moment for the offscreen renders. Nil in the app, where it plays.
    var still: SceneStill? = nil
    /// Tracks planned elsewhere and the time since they began, for an offscreen film of many changes in a row (a scan's
    /// findings arriving): the film plans each change from where the blocks are, as `retarget` does. Nil in the app.
    var fixed: (tracks: [SceneTrack<C>], t: Double)? = nil
    @ViewBuilder var draw: (SceneBlock<C>, CGSize, Double) -> Block
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.live) private var live
    @State private var tracks: [SceneTrack<C>] = []
    @State private var start = Date.distantPast
    @State private var clock = SceneClock()

    var body: some View {
        if let fixed {
            frame(fixed.tracks, t: fixed.t)
        } else if let still {
            frame(stillTracks(still), t: still.t)
        } else if !live {
            // Drawn off screen with no moment: the stage at rest.
            frame(ScenePlan.tracks(from: [], at: 0, to: target, reduceMotion: true, stagger: false), t: 1)
        } else {
            TimelineView(.animation(paused: !clock.running)) { ctx in
                frame(tracks, t: ctx.date.timeIntervalSince(start) / Motion.slowdown)
            }
            .onAppear { retarget(stagger: true) }
            .onChange(of: target) { retarget(stagger: true) }
        }
    }

    private func stillTracks(_ s: SceneStill) -> [SceneTrack<C>] {
        // The blocks as they rested before the change, as a track at rest.
        var before: [SceneTrack<C>] = []
        for (id, r) in s.from {
            let content = target.first { $0.id == id }?.content ?? stillContent?(id)
            guard let content else { continue }
            var b = SceneBlock(id: id, rect: r, content: content)
            b.leaveTo = s.leaving[id]
            b.fadeOnly = s.fading.contains(id)
            b.rank = target.first { $0.id == id }?.rank ?? Int(r.minY / 10)
            before.append(SceneTrack(block: b, from: r, to: r, fromOpacity: 1, toOpacity: 1, delay: 0, leaving: false, fadeOnly: false))
        }
        return ScenePlan.tracks(from: before, at: 1, to: target, reduceMotion: reduceMotion)
    }

    private func retarget(stagger: Bool) {
        let now = Date()
        let t = now.timeIntervalSince(start) / Motion.slowdown
        tracks = ScenePlan.tracks(from: tracks, at: t, to: target, reduceMotion: reduceMotion, stagger: stagger)
        start = now
        clock.run(for: (reduceMotion ? SceneMotion.fade : SceneMotion.duration) * Motion.slowdown)
    }

    private func frame(_ tracks: [SceneTrack<C>], t: Double) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(tracks) { tr in
                let f = tr.frame(at: t, reduceMotion: reduceMotion)
                if f.opacity > 0.001 && f.rect.width > 0.5 && f.rect.height > 0.5 {
                    draw(tr.block, f.rect.size, tr.labelAlpha(f.rect))
                        .frame(width: f.rect.width, height: f.rect.height)
                        .opacity(f.opacity)
                        .offset(x: f.rect.minX, y: f.rect.minY)
                        .allowsHitTesting(!tr.leaving)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Runs the timeline only while something moves, then stops it, so a still stage costs nothing per frame.
@MainActor @Observable
final class SceneClock {
    private(set) var running = false
    @ObservationIgnored private var generation = 0

    func run(for seconds: Double) {
        generation += 1
        let g = generation
        running = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int((seconds + 0.05) * 1000)))
            guard let self, self.generation == g else { return }
            self.running = false
        }
    }
}
