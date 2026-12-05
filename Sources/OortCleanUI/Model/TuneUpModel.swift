// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// Tune up (docs/SPEC.md section 2, Overview): a state of the Overview's pane, opened from its Details. Opening it
// loads the words of maintenance.json and nothing else; nothing is read or run until a person presses a task's
// button in the window (`press`, called only by TuneUpView.swift). One task runs at a time. A task keeps running
// when the person leaves the page, and its row shows how it ended when they come back.

import Foundation
import OortCleanCore
import Observation

@MainActor @Observable
public final class TuneUpModel {
    /// True while the Overview's stage shows Tune up instead of the Map.
    public private(set) var isOpen = false
    /// The words, loaded at the first open. Nil before; a failure leaves `loadError` and offers nothing.
    public private(set) var list: MaintenanceList?
    public private(set) var loadError: String?

    /// A row's state: at rest, running, or how its last run ended.
    public enum RowState: Equatable, Sendable {
        case rest
        case running
        case done(String)
        case failed(String)
    }

    public private(set) var states: [TuneUpTask: RowState] = [:]
    /// The task running now. While one runs, no other starts.
    public private(set) var running: TuneUpTask?

    let services: Services

    public init(services: Services) { self.services = services }

    public func open() {
        if list == nil {
            do { list = try services.maintenance(); loadError = nil }
            catch { list = nil; loadError = "\(error)"; log.error("tune up: maintenance.json did not load: \(String(describing: error), privacy: .public)") }
        }
        isOpen = true
    }

    public func close() { isOpen = false }

    public func state(_ t: TuneUpTask) -> RowState { states[t] ?? .rest }

    /// Whether a task's button may be pressed now.
    public func canPress(_ t: TuneUpTask) -> Bool { t.kind == .guide || running == nil }

    /// A person's press on a task's button, in the window. A guide opens macOS's own place. A task runs off the main
    /// thread; Cancel in the password dialog puts the row back at rest.
    public func press(_ t: TuneUpTask) async {
        if t.kind == .guide {
            if let u = t.guide { services.openURL(u) }
            return
        }
        guard running == nil, let entry = list?.tasks.first(where: { $0.id == t }) else { return }
        guard let runner = services.tuneUp else {
            states[t] = .failed("Tune up runs only in the app itself, not in a test, a render or a dummy Mac.")
            return
        }
        running = t
        states[t] = .running
        log.info("tune up: \(t.rawValue, privacy: .public) started")
        let outcome = await Task.detached(priority: .userInitiated) { runner.run(t) }.value
        running = nil
        switch outcome {
        case .done(let said):
            states[t] = .done(said ?? entry.done ?? "Done.")
            log.info("tune up: \(t.rawValue, privacy: .public) done")
        case .cancelled:
            // A normal answer, not an error: the row goes back to rest.
            states[t] = .rest
            log.info("tune up: \(t.rawValue, privacy: .public) cancelled in the password dialog")
        case .failed(let why):
            states[t] = .failed(why)
            log.info("tune up: \(t.rawValue, privacy: .public) did not run: \(why, privacy: .public)")
        }
    }

    /// For the offscreen renders and tests: a row's state as given.
    public func show(_ t: TuneUpTask, _ s: RowState) {
        states[t] = s
        running = s == .running ? t : running == t ? nil : running
    }
}
