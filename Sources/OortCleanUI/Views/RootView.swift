// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import AppKit
import Observation
import OortCleanCore
import SwiftUI

public enum Tab: String, CaseIterable, Identifiable, Sendable {
    case overview, junk, files, apps
    public var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: "Overview"
        case .junk: "Junk"
        case .files: "Files"
        case .apps: "Apps"
        }
    }
    var symbol: String {
        switch self {
        case .overview: "internaldrive"
        case .junk: "archivebox"
        case .files: "doc.on.doc"
        case .apps: "square.grid.2x2"
        }
    }
}

@MainActor @Observable
public final class AppModel {
    public var tab: Tab = .overview
    public let overview: OverviewModel
    public let junk: JunkModel
    public let map: MapModel
    public let files: FilesModel
    public let apps: AppsModel
    /// What the app may see, and the first-launch choice (SPEC section 8).
    public let access: AccessModel
    /// Cleans an agent proposed, waiting for the person (SPEC section 5; ProposalsModel.swift).
    public let proposals: ProposalsModel

    public init(services: Services) {
        access = AccessModel(services: services)
        overview = OverviewModel(services: services)
        junk = JunkModel(services: services)
        map = MapModel(services: services)
        files = FilesModel(services: services)
        apps = AppsModel(services: services)
        proposals = ProposalsModel(services: services)
        wireProposals()
        let map = map
        overview.onSavedTree = { t in if map.tree == nil { map.set(t, arrival: .instant) } }
        access.onGained = { [weak self] in await self?.readAgain() }
    }

    public init(overview: OverviewModel, junk: JunkModel, tab: Tab = .overview) {
        self.overview = overview; self.junk = junk; self.tab = tab
        access = AccessModel(services: overview.services)
        map = MapModel(services: overview.services)
        files = FilesModel(services: overview.services)
        apps = AppsModel(services: overview.services)
        proposals = ProposalsModel(services: overview.services)
        wireProposals()
    }

    private func wireProposals() {
        let p = proposals
        junk.onProposal = { id, s in p.record(id, s) }
        files.onProposal = { id, s in p.record(id, s) }
    }

    /// What the Map is built from. When it changes, the Map is built again and the free space read again.
    struct MapInputs: Hashable {
        var revision: Int
        var scannedAt: Date?
        var ticked: Set<String>
        var junkReady: Bool
        var held: [String]
        var freed: Int
    }

    var mapInputs: MapInputs {
        MapInputs(revision: overview.revision, scannedAt: overview.scannedAt, ticked: junk.ticked, junkReady: junk.phase == .ready,
                  held: junk.held.map { $0.folder + "/\($0.entries.count)" }, freed: junk.freedThisSession.count)
    }

    /// Builds the Map from what the Overview and Junk know now.
    public func refreshMap() async {
        await map.rebuild(overview: overview, junk: junk)
        await map.readFree()
    }

    /// Before the window: starts reading the saved Map, unless the first-launch choice comes first.
    public func begin() {
        if access.screen == .none { overview.begin() }
    }

    /// At launch: the first-launch choice when there is one, then free what the receipts say is past its 7 days and
    /// read the disk. With the folder-by-folder choice, macOS's questions for Desktop, Documents and Downloads come
    /// now, one after another, while the Map draws what it can; an allowed folder is read when they are done.
    public func start() async {
        await access.waitUntilChosen()
        await access.refresh()
        // The Overview first and at once: the saved Map does not wait for expired cleans or Junk's rules.
        async let b: Void = overview.start()
        async let a: Void = { await self.junk.freeExpired(); await self.junk.scan() }()
        async let c: Void = { if await self.access.askRemaining() { await self.readAgain() } }()
        _ = await (a, b, c)
    }

    /// The app may see more than before: the Map and Junk read again.
    public func readAgain() async {
        let overview = overview
        Task { await overview.start(forceFullScan: true) }
        // A Junk read still running started before the change; the next one reads with the new access.
        while junk.phase == .scanning { try? await Task.sleep(for: .milliseconds(100)) }
        await junk.scan()
    }
}

/// The window's content: the floating sidebar and the page.
public struct RootView: View {
    @Bindable var model: AppModel
    @Environment(\.live) private var live
    @Namespace private var selection

    public init(model: AppModel) { self.model = model }

    public var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: Size.pane)
                .padding(Space.xs)
            // A clean's steps are states of the page itself; nothing is put on top of it.
            page
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(Palette.windowGround)
        .foregroundStyle(Palette.text)
        // The pane floats from the window's top edge, with the traffic lights inside it.
        .ignoresSafeArea()
        // Controls draw no focus ring; the pointer and the default button are how they are used.
        .focusEffectDisabled()
        .task(id: model.mapInputs) { await model.refreshMap() }
        .task { await model.proposals.start() }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            ForEach(Tab.allCases) { t in
                Button { withAnimation(Motion.curve(Motion.glide)) { model.tab = t } } label: {
                    HStack(spacing: Space.xs) {
                        Image(systemName: t.symbol)
                            .font(.system(size: TypeStyle.bodySize + 1))
                            .frame(width: Size.icon, height: Size.icon)
                        Text(t.title).font(TypeStyle.medium)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Palette.text)
                    .padding(.horizontal, Space.xs)
                    .frame(height: Size.sidebarRow)
                    .background {
                        if model.tab == t {
                            RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
                                .fill(Palette.sidebarSelected)
                                .matchedGeometryEffect(id: "selection", in: selection)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
            ProposalLine(app: model)
        }
        .padding(.horizontal, Space.xs)
        .padding(.top, Size.titleBar)
        .frame(maxHeight: .infinity, alignment: .top)
        .background {
            if live {
                SidebarMaterial().clipShape(RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: Radius.small, style: .continuous).fill(Palette.sidebarMaterial)
            }
        }
    }

    @ViewBuilder private var page: some View {
        switch model.tab {
        case .overview: OverviewView(app: model)
        case .junk: JunkView(model: model.junk)
        case .files: FilesView(model: model.files)
        case .apps: AppsView(model: model.apps)
        }
    }
}

/// The system's sidebar material behind the window.
struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .sidebar
        v.blendingMode = .behindWindow
        v.state = .followsWindowActiveState
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct NotBuiltView: View {
    var title: String
    var sentence: String

    var body: some View {
        Page(title: title) { EmptyView() } content: {
            Box {
                Text(sentence).font(TypeStyle.body).foregroundStyle(Palette.text)
                    .frame(minHeight: Size.textRow)
            }
        }
    }
}
