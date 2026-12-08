// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// The Apps page's grid on a dummy Mac, with invented app names from short to very long (`AppsBench.names`): 12, 40
// and 120 apps, the grid while the first read fills it, and the grid of an earlier run's read at launch. At 800 x 520
// and 960 x 640, light and dark, at the `--scale` given. Reads nothing of this Mac and removes nothing.
//
//   oortclean-shots <folder> --apps-page-only --scale 2

import AppKit
import OortCleanCore
import OortCleanDev
import OortCleanUI
import SwiftUI

@MainActor enum AppsPageShots {
    static let sizes: [CGSize] = [CGSize(width: 960, height: 640), CGSize(width: 800, height: 520)]

    static func dummy() -> Services { DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant)).services() }

    static func grid(_ n: Int) async -> AppModel {
        let m = AppModel(services: dummy())
        m.tab = .apps
        await m.apps.appear()
        m.apps.apply(AppsBench.report(n, home: m.apps.home))
        return m
    }

    static func run(scale: CGFloat, write: (CGImage, String) -> Void) async {
        for dark in [false, true] {
            for size in sizes {
                let tag = "\(Int(size.width))x\(Int(size.height))-\(dark ? "dark" : "light")"
                var cases: [(String, AppModel, (() -> Void)?)] = []
                for n in [12, 40, 120] { cases.append(("apps-grid-\(n)", await grid(n), nil)) }
                for n in [12, 40, 120] {
                    let (filling, release) = await AppsPageBench.fillingModel(n, services: dummy())
                    cases.append(("apps-filling-\(n)", filling, release))
                }
                cases.append(("apps-kept-40", await AppsPageBench.keptModel(40, services: dummy()), nil))
                for (name, m, done) in cases {
                    let view = AppRoot(model: m).drawnOffscreen().environment(\.appIcons, SampleAppIcons.source)
                        .environment(\.colorScheme, dark ? .dark : .light).frame(width: size.width, height: size.height)
                    let r = ImageRenderer(content: view)
                    r.scale = scale
                    r.proposedSize = ProposedViewSize(width: size.width, height: size.height)
                    if let cg = r.cgImage { write(cg, "\(name)-\(tag)") } else { print("could not draw \(name) \(tag)") }
                    done?()
                }
            }
        }
    }
}
