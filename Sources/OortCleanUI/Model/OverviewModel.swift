// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import Foundation
import Observation
import OortCleanCore

@MainActor @Observable
public final class OverviewModel {
    public enum Phase {
        case idle, scanning, ready(Overview), failed(String)
    }

    public private(set) var phase: Phase = .idle
    let services: Services
    public var home: String { services.home }

    public init(services: Services) { self.services = services }

    /// Sets a result directly. Used by tests and the offscreen renderer.
    public init(services: Services, overview: Overview) {
        self.services = services
        phase = .ready(overview)
    }

    public var overview: Overview? {
        if case .ready(let o) = phase { return o }
        return nil
    }

    public var isScanning: Bool {
        if case .scanning = phase { return true }
        return false
    }

    public func scan() async {
        if isScanning { return }
        phase = .scanning
        let read = services.overview
        let result = await Task.detached(priority: .userInitiated) { () -> Result<Overview, Error> in
            Result { try read() }
        }.value
        switch result {
        case .success(let o): phase = .ready(o)
        case .failure(let e): phase = .failed("\(e)")
        }
    }

    /// One bar for the whole volume: what was named, what was not, what other volumes use, and what is free.
    public struct BarPart: Identifiable, Equatable {
        public enum Kind: String { case named, remainder, otherVolumes, free }
        public var kind: Kind
        public var title: String
        public var bytes: Int64
        public var id: String { kind.rawValue }
    }

    public var barParts: [BarPart] {
        guard let o = overview else { return [] }
        let others = max(0, o.volume.containerUsed - o.used)
        return [
            BarPart(kind: .named, title: "Named by this scan", bytes: min(o.named, o.used)),
            BarPart(kind: .remainder, title: "Not named", bytes: o.remainder),
            BarPart(kind: .otherVolumes, title: "macOS and other volumes", bytes: others),
            BarPart(kind: .free, title: "Free", bytes: o.volume.available),
        ]
    }

    /// True when a part of the Full Disk Access band could not be read.
    public var fullDiskAccessWouldHelp: Bool {
        guard let band = overview?.bands.first(where: { $0.kind == .namedWithFullDiskAccess }) else { return false }
        return band.parts.contains { $0.bytes == nil }
    }

    public func openFullDiskAccessSettings() {
        services.openSettings(Services.fullDiskAccessURL)
    }
}
