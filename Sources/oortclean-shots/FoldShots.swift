// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The used space no scan could add up, drawn off screen (`oortclean-shots <folder> --fold-only`): the Overview on
// dummy Macs with Full Disk Access (a large part only macOS can read, and a small one) and without it, Details
// (Everything, with the legend), the block's hover line, and "What is in System Data" with that block pressed. At the
// window's least size and its default, light and dark. Nothing is read from this Mac and nothing is written outside
// the output folder.

import AppKit
import OortCleanCore
import OortCleanDev
import OortCleanUI
import SwiftUI

@MainActor enum FoldShots {
    typealias Draw = (AnyView, String, CGSize, Bool) -> Void

    static let cases: [(DummyScenario.Kind, String)] = [
        (.systemSnapshots, "access-large"), (.typical256, "access-typical"), (.big2TB, "access-big"),
        (.systemUpdate, "access-update"), (.systemUnexplained, "no-access"),
    ]

    static func run(_ draw: Draw) async throws {
        for dark in [false, true] {
            for size in [Size.window, Size.windowMin] {
                let sfx = "\(Int(size.width))-\(dark ? "dark" : "light")"
                for (k, name) in cases {
                    let disk = DummyDisk(DummyScenario.make(k), clock: DummyClock(.instant))
                    let s = disk.services()
                    let (o, f) = try s.overviewWithFolders!()
                    let m = AppModel(overview: OverviewModel(services: s, overview: o, folders: f), junk: JunkModel(services: s), tab: .overview)
                    m.overview.detail = false
                    await m.junk.scan()
                    await m.refreshMap()
                    if dark == false && size == Size.window, let t = m.map.tree {
                        let groups = t.children.map { g in "\(g.name) \(Format.bytes(g.bytes))" + (g.children.contains { $0.id == MapAdapter.remainderID } ? " (folded)" : "") }
                        print("\(name): used \(Format.bytes(o.used)), remainder \(Format.bytes(o.remainder)), Map \(Format.bytes(t.bytes)): \(groups.joined(separator: ", "))")
                    }
                    draw(AnyView(RootView(model: m).drawnOffscreen()), "overview-\(name)-\(sfx)", size, dark)
                    // The block's hover line: the block as the Map lays it out at this size, or inside its group.
                    if let tree = m.map.tree {
                        let room = CGSize(width: size.width - 2 * Space.l, height: size.height * 0.62)
                        var l = MapLayoutEngine.layout(root: tree, focus: tree.id, bounds: CGRect(origin: .zero, size: room))
                        if !l.blocks.contains(where: { $0.id == MapAdapter.remainderID }),
                           let g = tree.children.first(where: { $0.children.contains { $0.id == MapAdapter.remainderID } }) {
                            m.map.zoom(to: g.id)
                            l = MapLayoutEngine.layout(root: tree, focus: g.id, bounds: CGRect(origin: .zero, size: room))
                        }
                        if let b = l.blocks.first(where: { $0.id == MapAdapter.remainderID }) {
                            m.map.hover = MapHover(b)
                            draw(AnyView(RootView(model: m).drawnOffscreen()), "hover-\(name)-\(sfx)", size, dark)
                            m.map.hover = nil
                        }
                        m.map.zoom(to: tree.id)
                    }
                    if k == .systemSnapshots || k == .systemUnexplained {
                        m.overview.detail = true
                        draw(AnyView(RootView(model: m).drawnOffscreen()), "details-\(name)-\(sfx)", size, dark)
                        m.overview.detail = false
                        m.systemData.open()
                        m.systemData.press(SystemDataModel.unexplainedID)
                        draw(AnyView(RootView(model: m).drawnOffscreen()), "system-data-\(name)-\(sfx)", size, dark)
                        m.systemData.close()
                    }
                }
            }
        }
    }
}
