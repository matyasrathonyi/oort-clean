// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// What the menu bar part's panel shows (docs/MENU-BAR.md), from the readings, as figures, words and shares. Kept apart
// from AppKit so the tests read the same rows the panel draws.

import Foundation

/// The readings the panel is drawn from. CPU and network are nil until two readings can be compared.
public struct PanelReadings: Equatable, Sendable {
    public var disk: DiskSpace?
    public var memory: MemoryUse?
    public var pressure: MemoryPressure?
    public var cpu: Double?
    public var heat: ProcessInfo.ThermalState
    public var battery: Battery?
    public var network: NetworkReader.Rate?

    public init(disk: DiskSpace?, memory: MemoryUse? = nil, pressure: MemoryPressure? = nil, cpu: Double? = nil,
                heat: ProcessInfo.ThermalState = .nominal, battery: Battery? = nil, network: NetworkReader.Rate? = nil) {
        self.disk = disk; self.memory = memory; self.pressure = pressure; self.cpu = cpu; self.heat = heat
        self.battery = battery; self.network = network
    }

    /// The menu's spoken lines (`MenuLines`), which VoiceOver reads as each reading's value.
    public var lines: MenuLines {
        MenuLines.make(disk: disk, memory: memory, pressure: pressure, cpu: cpu, heat: heat, battery: battery, network: network)
    }
}

/// The panel's content: the disk leads as the pie, then one row per reading, then the actions.
public struct PanelContent: Equatable, Sendable {
    /// The disk: its figure, the total it is a part of, and the share in use the pie draws.
    public struct Disk: Equatable, Sendable {
        /// "118 GB free", or "Not readable".
        public var figure: String
        /// "of 994 GB", or nil when the disk was not read.
        public var total: String?
        /// The share of the disk in use, 0 to 1, or nil when the disk was not read.
        public var used: Double?
        /// VoiceOver's value: the menu's line.
        public var spoken: String
    }

    /// One reading: its mark, its figure, the words at the row's end, and the share its ring draws.
    public struct Row: Equatable, Sendable {
        public enum Kind: String, CaseIterable, Sendable {
            case memory, cpu, battery, network

            /// VoiceOver's name, and the row's tooltip.
            public var name: String {
                switch self {
                case .memory: "Memory"
                case .cpu: "CPU"
                case .battery: "Battery"
                case .network: "Network"
                }
            }

            public var mark: MenuMark {
                switch self {
                case .memory: .memory
                case .cpu: .chip
                case .battery: .battery
                case .network: .network
                }
            }
        }

        public var kind: Kind
        /// The figure at the row's start: "21.3 GB of 32 GB", "8%", "84%", "In 1.2 MB/s".
        public var figure: String
        /// The words at the row's end: "pressure normal", "running hot", "on battery", "Out 40 KB/s". Nil: none.
        public var detail: String?
        /// True when `detail` is a figure too (the network's out), drawn as the figure is.
        public var detailIsFigure: Bool
        /// The share of a whole its ring draws, 0 to 1. Nil: no ring (the network), or nothing read yet.
        public var share: Double?
        /// Whether the row draws a ring at all, read or not, so a ring never appears or goes while the panel is open.
        public var hasRing: Bool
        /// VoiceOver's value: the menu's line.
        public var spoken: String
    }

    public var disk: Disk
    /// Memory, CPU, battery (only on a Mac with a battery) and network, in that order.
    public var rows: [Row]
    /// The Junk line (`MenuText.junk`, without its ellipsis): it opens the app at Junk.
    public var junk: String
    /// True when the app's last look found something that can go: the Junk line is the panel's one filled button.
    public var junkFilled: Bool
    /// The one quiet line of the offer of oort (`MenuText.offer`), or nil.
    public var offer: String?

    public static let reading = MenuLines.reading
    public static let notReadable = "Not readable"

    /// `scannedAgo`: seconds since the read behind `canGo`, said on the Junk line when known.
    public static func make(_ r: PanelReadings, canGo: Int64?, scannedAgo: TimeInterval? = nil, offer: String?) -> PanelContent {
        let lines = r.lines
        let disk: Disk
        if let d = r.disk, d.total > 0 {
            disk = Disk(figure: "\(MenuFormat.bytes(d.free)) free", total: "of \(MenuFormat.bytes(d.total))",
                        used: Self.share(Double(d.total - d.free), Double(d.total)), spoken: lines.disk)
        } else {
            disk = Disk(figure: notReadable, total: nil, used: nil, spoken: lines.disk)
        }
        var rows: [Row] = []
        rows.append(Row(kind: .memory, figure: r.memory.map { MenuFormat.of($0.used, $0.total) } ?? notReadable,
                        detail: r.pressure.map { "pressure \($0.words)" }, detailIsFigure: false,
                        share: r.memory.flatMap { Self.share(Double($0.used), Double($0.total)) }, hasRing: true,
                        spoken: lines.memory))
        rows.append(Row(kind: .cpu, figure: r.cpu.map(MenuFormat.percent) ?? reading, detail: Heat.words(r.heat),
                        detailIsFigure: false, share: r.cpu.flatMap { Self.share($0, 1) }, hasRing: true, spoken: lines.cpu))
        if let b = r.battery, let spoken = lines.battery {
            rows.append(Row(kind: .battery, figure: "\(b.percent)%", detail: Self.batteryState(b), detailIsFigure: false,
                            share: Self.share(Double(b.percent), 100), hasRing: true, spoken: spoken))
        }
        rows.append(Row(kind: .network, figure: r.network.map { "In \(MenuFormat.rate($0.inPerSecond))" } ?? reading,
                        detail: r.network.map { "Out \(MenuFormat.rate($0.outPerSecond))" }, detailIsFigure: true,
                        share: nil, hasRing: false, spoken: lines.network))
        return PanelContent(disk: disk, rows: rows, junk: plain(MenuText.junk(canGo, scannedAgo: scannedAgo)), junkFilled: (canGo ?? 0) > 0,
                            offer: offer.map(plain))
    }

    /// A menu item's words as a button's: the button's arrow says that it opens something, so no ellipsis.
    public static func plain(_ s: String) -> String { s.hasSuffix("…") ? String(s.dropLast()) : s }

    /// The battery's state in words, as the menu says it.
    public static func batteryState(_ b: Battery) -> String {
        b.charging ? "charging" : b.onPower ? (b.charged || b.percent >= 100 ? "charged" : "on power") : "on battery"
    }

    /// A share between 0 and 1, or nil when the whole is not above zero or a figure is not finite.
    static func share(_ part: Double, _ whole: Double) -> Double? {
        guard whole > 0, part.isFinite, whole.isFinite else { return nil }
        return min(1, max(0, part / whole))
    }
}

/// The panel's actions, in the order the keyboard walks them. Each brings the app forward at a place through its link
/// (`MenuOwner.link`), or quits the menu bar part. None cleans.
public enum PanelAction: String, CaseIterable, Sendable {
    case junk, offer, open, settings, quit

    /// The place in the app the action opens (`AppLink`), or nil for Quit.
    public var place: String? {
        switch self {
        case .junk: "junk"
        case .offer: "files"
        case .open: "overview"
        case .settings: "settings"
        case .quit: nil
        }
    }

    /// The words on the button, where they do not come from the content.
    public var title: String {
        switch self {
        case .junk, .offer: ""
        case .open: "Open oort clean"
        case .settings: "Settings"
        case .quit: "Quit"
        }
    }
}
