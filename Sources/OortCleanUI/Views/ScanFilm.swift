// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// A scan as an offscreen film (docs/DESIGN.md section 4, "A scan"): the page from the Scan press to the result, frame by
// frame at fixed moments. The renderer tells it when each finding arrives; it hands them to the same model code the
// app's read calls (`JunkModel.beginRead`, `absorb`, `showLine`, `endRead`; `OverviewModel.receive`), plans the pile's
// motion from where the blocks are at each change as `ScenePlayer` does, steps the Map's animator as `MapNSView` does,
// and rolls the headline as the app does. Draws only; it reads and runs nothing.

import CoreGraphics
import OortCleanCore
import SwiftUI

@MainActor public final class ScanFilm {
    public let app: AppModel
    public let dark: Bool
    public let size: CGSize
    private var pileSize = CGSize.zero
    private var mapSize = CGSize.zero
    private var tracks: [SceneTrack<PileContent>] = []
    private var tracksAt = 0.0
    private var lastTarget: [SceneBlock<PileContent>] = []
    private let animator = MapAnimator()
    private var mapVersion = -1
    private var mapOrder: [MapID: [MapID]] = [:]
    private var mapClock = 0.0
    private var figure: String?
    private var rollFrom: String?
    private var rollAt = 0.0
    private var bar = ScanBarTrack()
    private var barAt = 0.0
    private var barState = ScanReading.idle

    /// The room the pile and the Map were found to have (`probe`), for a film of another version on the same room.
    public var probed: (pile: CGSize, map: CGSize) { (pileSize, mapSize) }

    public init(app: AppModel, dark: Bool, size: CGSize) {
        self.app = app; self.dark = dark; self.size = size
    }

    // MARK: what the read hands over

    /// The press: a read rule by rule begins. Returns its number.
    public func beginJunkRead() -> Int { app.junk.beginRead() }

    /// Groups the read matched since the last delivery, each with what its items free and how far the read was with
    /// it: the rules started, this one included, out of the rules it reads.
    public func deliver(_ found: [(group: JunkGroup, sizes: [String: PrivateSize.Reading?], done: Int, of: Int)], read: Int) {
        app.junk.absorb(found.map { JunkModel.Found(group: $0.group, sizes: $0.sizes, done: $0.done, of: $0.of) }, read: read)
    }

    /// The rule the line names now, as its title.
    public func line(_ title: String, read: Int) { app.junk.showLine(JunkModel.readingWords(title), read: read) }

    public func endJunkRead(_ read: Int, report: JunkReport, sizes: [String: PrivateSize.Reading?]) {
        app.junk.endRead(read, .success((report, sizes)))
    }

    /// The Overview's session hands over an update, as `OverviewModel.start` takes it.
    public func receive(_ u: OverviewUpdate) {
        app.overview.receive(OverviewModel.Received(u))
    }

    /// The Overview's session starts: the Map is updating.
    public func overviewStarts() { app.overview.filmStarts() }

    // MARK: motion

    /// The pile at rest where the page shows it now, for the film's first frame.
    public func settle() {
        guard pileSize != .zero else { return }
        let target = JunkScene.layout(model: app.junk, phase: JunkScenePhase(app.junk), meter: nil, size: pileSize).blocks
        tracks = target.map { b in
            SceneTrack(block: b, from: b.rect, to: b.rect, fromOpacity: 1, toOpacity: 1, delay: 0, leaving: false, fadeOnly: false)
        }
        lastTarget = target
        tracksAt = 0
        figure = shownFigure()
    }

    /// Learns the room the pile and the Map have in the window, from one drawing of it.
    public func probe() {
        let v = window(t: 0).environment(\.sceneSizeProbe) { [weak self] s in
            guard let self else { return }
            if self.app.tab == .junk { self.pileSize = s } else { self.mapSize = s }
        }
        let r = ImageRenderer(content: v.frame(width: size.width, height: size.height))
        r.proposedSize = ProposedViewSize(size)
        _ = r.cgImage
    }

    /// After the models changed at film time `t`: the pile and the Map head for their new targets from where they are,
    /// and the headline rolls from what it showed.
    public func changed(at t: Double) async {
        // The pile.
        if pileSize != .zero {
            let target = JunkScene.layout(model: app.junk, phase: JunkScenePhase(app.junk), meter: nil, size: pileSize).blocks
            if target != lastTarget {
                tracks = ScenePlan.tracks(from: tracks, at: t - tracksAt, to: target, reduceMotion: false, stagger: true)
                tracksAt = t
                lastTarget = target
            }
        }
        // The Map, as the window's `.task(id: mapInputs)` builds it and `MapNSView.install` takes it.
        await app.refreshMap()
        if mapSize != .zero, let tree = app.map.tree, app.map.version != mapVersion {
            step(to: t)
            let first = animator.layout == nil
            let l = MapLayoutEngine.layout(root: tree, focus: tree.id, bounds: CGRect(origin: .zero, size: mapSize), previousOrder: mapOrder)
            mapOrder = l.order
            let instant = first && app.map.arrival != .biggestFirst
            animator.apply(l, snap: instant, arrival: first && app.map.arrival == .biggestFirst ? .biggestFirst : .together)
            mapVersion = app.map.version
        }
        // The scan's indicator, as `ScanBar` retargets it.
        let s = shownScan()
        if s != barState {
            bar = bar.toward(s, at: t - barAt, reduceMotion: false)
            barAt = t
            barState = s
        }
        // The headline.
        let now = shownFigure()
        if now != figure {
            if let figure, now != nil { rollFrom = figure; rollAt = t }
            figure = now
        }
    }

    private func step(to t: Double) {
        guard animator.layout != nil else { mapClock = t; return }
        while mapClock + 1.0 / 120 <= t {
            _ = animator.step(1.0 / 120)
            mapClock += 1.0 / 120
        }
    }

    /// What the shown page's indicator shows now, as its stage asks it.
    private func shownScan() -> ScanReading {
        app.tab == .junk ? ScanReading.junk(app.junk) : app.overviewScan
    }

    /// The text of the headline the page shows now.
    private func shownFigure() -> String? {
        if app.tab == .junk {
            return JunkScenePhase(app.junk) == .reading ? "Looking…" : CanGo.figure(app.junk).text
        }
        return CanGo.overviewFigure(app)?.text
    }

    /// The window at film time `t`.
    public func frame(at t: Double) -> AnyView {
        step(to: t)
        if animator.layout != nil { app.map.still = animator.blocks }
        return AnyView(window(t: t))
    }

    private func window(t: Double) -> some View {
        let roll = rollFrom.map { StageRoll(from: $0, rolled: Self.ease(min(1, (t - rollAt) / Motion.roll))) }
        return RootView(model: app)
            .environment(\.junkStill, JunkStill(from: nil, t: t - tracksAt, tracks: tracks))
            .environment(\.stageRoll, roll.flatMap { $0.rolled < 1 ? $0 : nil })
            .environment(\.scanBarStill, ScanBarStill(track: bar, t: t - barAt))
            .environment(\.colorScheme, dark ? .dark : .light)
            .drawnOffscreen()
    }

    /// The app's one ease-out curve, cubic-bezier(.16, 1, .3, 1) (`Motion.curve`), at `x` from 0 to 1.
    nonisolated static func ease(_ x: Double) -> Double {
        guard x > 0 else { return 0 }
        guard x < 1 else { return 1 }
        let (x1, y1, x2, y2) = (0.16, 1.0, 0.3, 1.0)
        func bx(_ s: Double) -> Double { 3 * (1 - s) * (1 - s) * s * x1 + 3 * (1 - s) * s * s * x2 + s * s * s }
        func by(_ s: Double) -> Double { 3 * (1 - s) * (1 - s) * s * y1 + 3 * (1 - s) * s * s * y2 + s * s * s }
        var lo = 0.0, hi = 1.0
        for _ in 0..<40 { let mid = (lo + hi) / 2; if bx(mid) < x { lo = mid } else { hi = mid } }
        return by((lo + hi) / 2)
    }
}
