// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import OortCleanCore
import SwiftUI

struct OverviewView: View {
    var model: OverviewModel
    @State private var showAll = false

    var body: some View {
        Page(title: "Overview") {
            QuietButton(title: "Scan again", enabled: !model.isScanning) { Task { await model.scan() } }
        } content: {
            switch model.phase {
            case .idle, .scanning:
                Box {
                    Text("Reading the disk").font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                        .frame(minHeight: Size.textRow)
                }
            case .failed(let why):
                Box {
                    Text("The disk could not be read. \(why)").font(TypeStyle.body)
                        .frame(minHeight: Size.textRow)
                }
            case .ready(let o):
                volumeBox(o)
                ForEach(o.bands, id: \.kind) { b in bandSection(b, o) }
            }
        }
    }

    private func tone(_ k: OverviewModel.BarPart.Kind) -> Tone? {
        switch k {
        case .named: Palette.blue
        case .remainder: Palette.graphite
        case .otherVolumes: Palette.lightGraphite
        case .free: nil
        }
    }

    private func volumeBox(_ o: Overview) -> some View {
        let parts = model.barParts
        return VStack(alignment: .leading, spacing: Space.s) {
            SectionHeading(title: "This Mac's disk")
            Box {
                VStack(alignment: .leading, spacing: Space.s) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                        Text("\(Format.bytes(o.used)) used").font(TypeStyle.figure)
                        Text("of \(Format.bytes(o.volume.totalCapacity))").font(TypeStyle.amount)
                            .foregroundStyle(Palette.secondaryText)
                    }
                    PillBar(parts: parts.compactMap { p in tone(p.kind).map { BarSegment(id: p.id, tone: $0, bytes: p.bytes) } },
                            total: o.volume.totalCapacity)
                    VStack(spacing: Space.xxs) {
                        ForEach(parts) { p in LegendRow(tone: tone(p.kind), title: p.title, amount: Format.bytes(p.bytes)) }
                    }
                    Text(o.remainderLabel).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(o.storageSettingsNote).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func bandSection(_ b: OverviewBand, _ o: Overview) -> some View {
        let unreadable: String
        switch b.kind {
        case .namedWithFullDiskAccess: unreadable = "Needs Full Disk Access"
        case .namedWithAdministrator: unreadable = "Needs an administrator"
        default: unreadable = "Not visible"
        }
        let limit = 8
        let parts = b.kind == .namedWithoutPermission && !showAll ? Array(b.parts.prefix(limit)) : b.parts
        return VStack(alignment: .leading, spacing: Space.s) {
            SectionHeading(title: b.title) {
                Text(b.bytes.map(Format.bytes) ?? "In the remainder").font(TypeStyle.amount)
                    .foregroundStyle(b.bytes == nil ? Palette.secondaryText : Palette.text)
            }
            Box {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    if b.kind != .namedWithoutPermission {
                        Text(bandNote(b)).font(TypeStyle.body).foregroundStyle(Palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, Space.xxs)
                    }
                    ForEach(Array(parts.enumerated()), id: \.offset) { _, p in
                        let readable = p.bytes != nil && !(b.kind != .namedWithoutPermission && p.partlyRefused)
                        ItemRow(title: Format.path(p.path, home: model.home),
                                detail: b.kind == .namedWithoutPermission ? p.dealtWith : nil) {
                            Image(systemName: "folder.fill").foregroundStyle(Palette.graphite)
                                .frame(width: Size.icon, height: Size.icon)
                        } trailing: {
                            Text(readable ? Format.bytes(p.bytes ?? 0) + (p.partlyRefused ? " or more" : "") : unreadable)
                                .font(TypeStyle.amount)
                                .foregroundStyle(readable ? Palette.text : Palette.secondaryText)
                        }
                    }
                    if b.kind == .namedWithoutPermission && b.parts.count > limit {
                        HStack {
                            QuietButton(title: showAll ? "Show fewer" : "Show all \(b.parts.count)") { showAll.toggle() }
                            Spacer()
                        }
                        .padding(.top, Space.xxs)
                    }
                    if b.kind == .namedWithFullDiskAccess && model.fullDiskAccessWouldHelp {
                        HStack {
                            QuietButton(title: "Open Full Disk Access settings") { model.openFullDiskAccessSettings() }
                            Spacer()
                        }
                        .padding(.top, Space.xxs)
                    }
                    if b.kind == .notVisibleToAnyApp {
                        Text(snapshotLine(o.snapshots)).font(TypeStyle.body).foregroundStyle(Palette.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func snapshotLine(_ s: SnapshotList) -> String {
        guard s.readable else { return "Local snapshots cannot be listed." }
        if s.names.isEmpty { return "No local snapshots." }
        return "\(Format.count(s.names.count, "local snapshot", "local snapshots")). \(s.note)"
    }

    private func bandNote(_ b: OverviewBand) -> String {
        switch b.kind {
        case .namedWithFullDiskAccess:
            return "Without Full Disk Access these sizes cannot be read, so they are inside the remainder. Leftovers of removed apps can then be reviewed in Apps."
        case .namedWithAdministrator:
            return "Only an administrator can read these, so they are inside the remainder. macOS manages them. oort clean does not remove them."
        default:
            return b.note
        }
    }
}
