// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// "What is in System Data" (docs/SPEC.md section 2, "System Data by cause"; docs/DESIGN.md section 7): a state of
// the Overview's stage. It reads only the report the Overview's scan made; it reads no folder itself. Each block
// pressed shows what it is and the one safe thing to do.

import AppKit
import Foundation
import OortCleanCore
import Observation

@MainActor @Observable
public final class SystemDataModel {
    /// True while the Overview's stage shows System Data instead of the Map.
    public private(set) var isOpen = false
    /// The block pressed: a cause's id, `otherID` or `unexplainedID` (the space the scan could not name). Nil: none.
    public var selected: String?
    /// The block under the pointer (or focused, or rested on), for the detail line under the picture. Set only when
    /// it changes, so the line is drawn again only then.
    public var hovered: String?
    /// Where a press of "Open Junk" or "Open Apps" goes.
    public var onTab: ((Tab) -> Void)?
    private let services: Services

    public static let otherID = "other"
    public static let unexplainedID = "unexplained"

    public init(services: Services) { self.services = services }

    public func open() { selected = nil; isOpen = true }
    public func close() { isOpen = false; selected = nil }

    /// A press on a block: selects it, or clears the selection when it was selected.
    public func press(_ id: String) { selected = selected == id ? nil : id }

    /// One block of the picture.
    public struct Block: Equatable, Identifiable, Sendable {
        /// `onlyMacOS` and `needsAccess` are the space the scan could not name (`UnaddedSpace`): a plain block in the
        /// system colour with access, hatched in the unseen grey while Full Disk Access would let the scan read part of it.
        public enum Kind: Equatable, Sendable { case cause, other, onlyMacOS, needsAccess }
        public var id: String
        public var title: String
        public var glyph: OortIcon
        public var bytes: Int64
        public var kind: Kind
        /// The detail line's sentence, when the block has one of its own.
        public var sentence: String? = nil
    }

    /// The blocks, largest first: each cause measured above zero, the other named files, and the space the scan could
    /// not name. Together they add up to the headline figure (`SystemDataModelTests`).
    public static func blocks(_ r: SystemDataReport) -> [Block] {
        var out = r.measured.map { Block(id: $0.id, title: $0.name, glyph: glyph($0.id), bytes: $0.bytes ?? 0, kind: .cause) }
        if r.other > 0 { out.append(Block(id: otherID, title: "Other system files", glyph: .more, bytes: r.other, kind: .other)) }
        if r.unexplained > 0 {
            let snapshots = (r.causes.first { $0.id == SystemDataCatalog.snapshotsId }?.count ?? 0) > 0
            out.append(r.needsFullDiskAccess
                ? Block(id: unexplainedID, title: UnaddedSpace.needsAccess, glyph: .privacy, bytes: r.unexplained, kind: .needsAccess,
                        sentence: UnaddedSpace.needsAccessSentence)
                : Block(id: unexplainedID, title: UnaddedSpace.onlyMacOS, glyph: .system, bytes: r.unexplained, kind: .onlyMacOS,
                        sentence: UnaddedSpace.onlyMacOSSentence(snapshots: snapshots)))
        }
        return out.sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.id < $1.id }
    }

    static func glyph(_ id: String) -> OortIcon {
        switch id {
        case "snapshots": .clock
        case "macosUpdates": .download
        case "sleepImage": .sleep
        case "cachesAndLogs": .caches
        case "developer": .code
        case "virtualMachines": .cube
        case "deviceBackups": .phone
        case "mail": .mail
        case "messages": .message
        case "spotlight": .search
        case "appContainers": .apps
        case "appSupport": .system
        case "hiddenFolders": .terminal
        default: .box
        }
    }

    /// The headline's qualifier.
    public static let qualifier = "not your files or apps"

    /// The one sentence under the figure: what the pressed block is, or nil while none is pressed (the blocks say
    /// they can be pressed by their hover and press, so no sentence explains the picture).
    public func sentence(_ r: SystemDataReport) -> String? {
        guard let s = selected else { return nil }
        switch s {
        case Self.otherID: return "Files of apps and macOS that oort clean names but that fit no cause above."
        case Self.unexplainedID:
            let folders = (r.yourFilesNotLookedAt ?? []).filter { $0.access == .fullDiskAccess }.map { Format.name($0.path) }
            let missing = folders + notMeasured(r, needing: .fullDiskAccess).filter { $0.bytes == nil }.map { Self.phrase($0) }
            if !r.fullDiskAccess, !missing.isEmpty {
                let named = missing.count > 3 ? Array(missing.prefix(3)) + ["more"] : missing
                return "Without Full Disk Access, oort clean could not look inside \(Self.list(named))."
            }
            let snapshots = (r.causes.first { $0.id == SystemDataCatalog.snapshotsId }?.count ?? 0) > 0
            return UnaddedSpace.onlyMacOSSentence(snapshots: snapshots)
        default: return r.causes.first { $0.id == s }?.what ?? ""
        }
    }

    /// The quiet note under the sentence: whether macOS gives the space back, or what is inside the space the scan
    /// could not name.
    public func note(_ r: SystemDataReport) -> String? {
        guard let s = selected else { return nil }
        switch s {
        case Self.otherID: return nil
        case Self.unexplainedID:
            let c = r.causes.first { $0.id == SystemDataCatalog.snapshotsId }
            let snaps = c?.count ?? 0
            if snaps > 0 {
                let line = "It holds \(Format.count(snaps, "local snapshot", "local snapshots")). macOS frees \(snaps == 1 ? "it" : "them") when it needs the space."
                // Large files whose blocks a snapshot also holds are counted by their own part only (SPEC section 4).
                return c?.yourFilesBlocksUpTo.map { line + " " + Self.snapshotShareLine($0) } ?? line
            }
            return nil
        default:
            guard let c = r.causes.first(where: { $0.id == s }) else { return nil }
            return c.action.kind == .none ? c.reclaims + " " + c.action.label : c.reclaims
        }
    }

    /// The snapshots' line about the person's files: an upper bound, never the snapshots' size.
    public static func snapshotShareLine(_ b: Int64) -> String {
        "Up to \(Format.bytes(b)) of it is blocks of your files that a snapshot also holds."
    }

    /// The pressed block's one safe action, when it has one to press.
    public func action(_ r: SystemDataReport) -> SystemDataAction? {
        guard let s = selected else { return nil }
        if s == Self.unexplainedID {
            guard !r.fullDiskAccess, !notMeasured(r, needing: .fullDiskAccess).isEmpty else { return nil }
            return SystemDataAction(kind: .settings, label: "Open Full Disk Access settings", target: Services.fullDiskAccessURL.absoluteString)
        }
        guard let a = r.causes.first(where: { $0.id == s })?.action, a.kind != .none else { return nil }
        return a
    }

    /// A cause's name inside a sentence.
    static func phrase(_ c: SystemDataCause) -> String {
        switch c.id {
        case "mail", "messages": c.name
        case "spotlight": "the Spotlight index"
        default: c.name.prefix(1).lowercased() + c.name.dropFirst()
        }
    }

    /// "a, b and c".
    static func list(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names.last!
    }

    /// Causes not measured, or measured only in part, for want of `access`.
    func notMeasured(_ r: SystemDataReport, needing access: SystemDataAccess) -> [SystemDataCause] {
        r.causes.filter { $0.needs.contains(access) && ($0.bytes == nil || $0.partly) }
    }

    /// Does the action. Settings and apps open in their own window; Junk and Apps are tabs of this window.
    public func perform(_ a: SystemDataAction) {
        switch a.kind {
        case .settings:
            if let t = a.target, t.hasPrefix("x-apple.systempreferences:"), let u = URL(string: t) { services.openSettings(u) }
        case .openApp:
            // The app's location, looked up by its bundle identifier. Nothing is opened when it is not installed.
            if let t = a.target, let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: t) { services.openURL(u) }
        case .junk: close(); onTab?(.junk)
        case .apps: close(); onTab?(.apps)
        case .none: break
        }
    }
}
