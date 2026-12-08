// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The Apps tab's states that a scan only passes through or that only a refusal reaches, made from dummy Macs for
// the offscreen renders (`oortclean-shots <folder> --apps-fill-only`) and checked by `AppsPageTests`: since scans
// run on request (2026-12-07) a model made for a render shows "Not scanned yet" unless its scan is asked for, so each
// state here asks for it as the person's Scan does. Nothing real is read or moved.

import Foundation
import OortCleanCore
import OortCleanUI

/// One Apps state, ready to draw. `release` lets a read held open for the render finish; call it once drawn.
@MainActor public struct AppsStillState {
    public var name: String
    public var model: AppModel
    public var release: @Sendable () -> Void = {}
}

@MainActor public enum AppsStillStates {
    struct Failed: Error, CustomStringConvertible { var description: String { "The folder could not be listed." } }

    static func dummy() -> Services { DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant)).services() }

    /// A model on the Apps tab whose scan was asked for, as after the person's Scan.
    static func asked(_ s: Services) -> AppModel {
        let m = AppModel(services: s)
        m.tab = .apps
        m.apps.readsWhenShown = true
        return m
    }

    /// The grid with `n` synthetic apps.
    public static func filled(_ n: Int) async -> AppsStillState {
        let m = asked(dummy())
        await m.apps.appear()
        m.apps.apply(AppsBench.report(n, home: m.apps.home))
        return AppsStillState(name: "apps-fill-\(n)", model: m)
    }

    /// The grid with the 36 apps of `AppsBench.mixedNames`: names of one word to four, as on a Mac.
    public static func mixed() async -> AppsStillState {
        let m = asked(dummy())
        await m.apps.appear()
        m.apps.apply(AppsBench.report(AppsBench.mixedNames.count, home: m.apps.home, names: AppsBench.mixedNames))
        return AppsStillState(name: "apps-mixed", model: m)
    }

    /// The first read of a run, caught while it reads: its read waits until `release`.
    public static func reading() async -> AppsStillState {
        let gate = DispatchSemaphore(value: 0)
        var s = dummy()
        s.appsReading = nil
        s.appsReport = { [read = s.appsReport] in gate.wait(); return try read() }
        let m = asked(s)
        Task { await m.apps.appear() }
        // The read marks the model as reading as soon as it starts, on the main actor.
        for _ in 0..<1000 where m.apps.phase != .scanning { await Task.yield() }
        return AppsStillState(name: "apps-reading", model: m, release: { gate.signal() })
    }

    /// A read that failed.
    public static func failed() async -> AppsStillState {
        var s = dummy()
        s.appsReading = nil
        s.appsReport = { throw Failed() }
        let m = asked(s)
        await m.apps.appear()
        return AppsStillState(name: "apps-failed", model: m)
    }

    /// Details with a search that matches no app.
    public static func searchNone() async -> AppsStillState {
        let m = asked(dummy())
        await m.apps.appear()
        m.apps.detail = true
        m.apps.search = "Spreadsheet"
        return AppsStillState(name: "apps-search-none", model: m)
    }

    /// Details after an app was removed and kept: Recently removed, with what was not looked at.
    public static func detailsHeld() async -> AppsStillState {
        var s = dummy()
        s.appsReport = { [read = s.appsReport] in var r = try read(); r.unseen = ["~/Library/Containers"]; return r }
        s.appsReading = nil
        let m = asked(s)
        m.keepsRemoved = true
        await m.apps.appear()
        if let a = m.apps.apps.first { await m.apps.openPage(a); m.apps.askToRemoveApp(); await m.apps.confirmClean(); await m.apps.done() }
        m.apps.detail = true
        return AppsStillState(name: "apps-details-held", model: m)
    }

    /// Every state the fill pass draws, in its order.
    public static func all() async -> [AppsStillState] {
        var out: [AppsStillState] = []
        for n in [0, 1, 4, 12, 60] { out.append(await filled(n)) }
        out.append(await reading())
        out.append(await failed())
        out.append(await searchNone())
        out.append(await detailsHeld())
        return out
    }
}
