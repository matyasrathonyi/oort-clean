// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// What removed apps left, drawn off screen (`oortclean-shots <folder> --leftovers-only`): a dummy Mac whose leftovers
// are replaced by sample ones, so the page is seen with one removed app, with eight tiny ones, with eight from Zero KB
// to tens of GB, and with sixty. The Apps stage that offers them, the list closed, one row open, and ticked, at the window's least size, its default and a large
// one, light and dark. Nothing is read from this Mac and nothing is written outside the output folder.

import AppKit
import OortCleanCore
import OortCleanDev
import OortCleanUI
import SwiftUI

@MainActor enum LeftoverShots {
    static let kb: Int64 = 1_024, mb: Int64 = 1_048_576, gb: Int64 = 1_073_741_824

    /// A sample leftover: its parts by the place's id in `app-rules.json` and their sizes.
    static func leftover(_ id: String, _ parts: [(String, Int64)], home: String, rules: AppRuleSet) -> Leftover {
        var out: [AppPart] = []
        for (n, (place, bytes)) in parts.enumerated() {
            guard let p = rules.places.first(where: { $0.id == place }), let base = p.base else { continue }
            let suffix: String
            switch place {
            case "app-preferences", "app-leftover-agent": suffix = ".plist"
            case "app-saved-state": suffix = ".savedState"
            case "app-preferences-byhost": suffix = ".0F3A61C2-5B7E-4D2A-9C11-7E2B8D4A9F60.plist"
            default: suffix = ""
            }
            let agent = place == "app-leftover-agent"
            let path = home + "/" + base + "/" + id + (agent ? ".updater" : "") + suffix
            let identity = ItemIdentity(device: 1, inode: UInt64(abs(id.hashValue % 1_000_000) * 100 + n), type: .directory, size: 0, mtimeNanos: 0)
            out.append(AppPart(placeId: p.id, title: p.title, path: path, evidence: p.evidence, evidenceId: id,
                               because: agent ? "The program it starts is no longer on this Mac, and no installed app names it." : p.because,
                               identity: identity, allocated: bytes, privateBytes: nil, removable: p.tickable, tickedByDefault: false,
                               note: nil, sharedWith: []))
        }
        let places = Set(parts.map(\.0))
        let why = places.contains("app-saved-state") ? "No app with this identifier is on this Mac, and it once saved its windows."
            : places.contains("app-container") ? "No app with this identifier is on this Mac, and macOS made a container for it."
            : places.contains("app-preferences") ? "No app with this identifier is on this Mac, and its settings hold window positions."
            : "The program it starts is no longer on this Mac, and no installed app names it."
        return Leftover(bundleId: id, parts: out.sorted { $0.allocated > $1.allocated }, why: why)
    }

    static func scenarios(home: String, rules: AppRuleSet) -> [(String, [Leftover])] {
        func l(_ id: String, _ parts: [(String, Int64)]) -> Leftover { leftover(id, parts, home: home, rules: rules) }
        let one = [l("dev.spike.masprobe.client", [("app-container", 33 * kb), ("app-scripts", 0)])]
        // Eight tiny ones, as on the owner's Mac: 242 KB in all.
        let tiny = [
            l("dev.spike.masprobe.client", [("app-container", 33 * kb), ("app-scripts", 0)]),
            l("dev.spike.maskeep.client", [("app-container", 33 * kb)]),
            l("dev.spike.maskeep.nv", [("app-container", 33 * kb)]),
            l("dev.spike.masinapp", [("app-container", 29 * kb), ("app-scripts", 0)]),
            l("dev.spike.masprobe.extension", [("app-container", 29 * kb)]),
            l("dev.spike.masreceipt", [("app-container", 29 * kb), ("app-scripts", 0)]),
            l("dev.spike.masstore.helper", [("app-container", 28 * kb)]),
            l("dev.spike.mastest.runner", [("app-container", 24 * kb), ("app-preferences", 4 * kb)]),
        ]
        // Eight from tens of GB to Zero KB, with the longest identifiers.
        let wide = [
            l("com.northwind-software.PhotoRestorationStudioProfessional", [("app-support", 31 * gb + 214 * mb), ("app-caches", 6 * gb + 911 * mb),
                                                                         ("app-container", 412 * mb), ("app-saved-state", 12 * kb), ("app-preferences", 4 * kb)]),
            l("io.bluefin.transcoder.pro", [("app-caches", 11 * gb + 604 * mb), ("app-support", 1 * gb + 98 * mb), ("app-logs", 220 * mb),
                                            ("app-preferences", 8 * kb)]),
            l("org.paperkite.notes-desktop", [("app-container", 784 * mb), ("app-webkit", 51 * mb), ("app-http-storage", 8 * mb)]),
            l("net.oldgames.quest", [("app-support", 7 * mb + 307 * kb), ("app-caches", 3 * mb + 102 * kb), ("app-saved-state", 12 * kb),
                                     ("app-leftover-agent", 4 * kb)]),
            l("com.sample.browser.app.kjbdgfilnfhdoflbpgamdcdgpehopbep", [("app-support", 2 * mb + 140 * kb), ("app-saved-state", 8 * kb)]),
            l("dev.spike.masprobe.client", [("app-container", 33 * kb), ("app-scripts", 0)]),
            l("org.trialsoft.editor", [("app-preferences", 4 * kb), ("app-preferences-byhost", 4 * kb)]),
            l("com.sample.emptyshell.viewer", [("app-container", 0), ("app-scripts", 0)]),
        ]
        let vendors = ["northwind", "bluefin", "paperkite", "riverstone", "oldgames", "trialsoft", "lumenhaus", "cobalt-labs", "fernhill", "quillworks"]
        let products = ["PhotoKiln", "notes", "transcoder", "MailClient", "sync.helper", "viewer", "Recorder", "weather.widget", "VectorSketchPro",
                        "budget-planner", "client", "TerminalPlus"]
        let places = ["app-support", "app-caches", "app-container", "app-saved-state", "app-preferences", "app-logs", "app-webkit"]
        var sixty: [Leftover] = []
        var size = Double(20 * gb)
        for i in 0..<60 {
            let id = "com.\(vendors[i % vendors.count]).\(products[(i * 7) % products.count])"
            let n = 1 + (i * 5) % 4
            let bytes = i >= 56 ? Int64(0) : Int64(size)
            var parts: [(String, Int64)] = []
            for k in 0..<n { parts.append((places[(i + k) % places.count], k == 0 ? bytes * 7 / 10 : bytes * 3 / 10 / Int64(n - 1 == 0 ? 1 : n - 1))) }
            if !parts.contains(where: { ["app-container", "app-saved-state", "app-preferences"].contains($0.0) }) { parts.append(("app-preferences", bytes > 0 ? 4 * kb : 0)) }
            sixty.append(l(id, parts))
            size *= 0.79
        }
        return [("one", one), ("eight-tiny", tiny), ("eight", wide), ("sixty", sixty)]
    }

    /// The states drawn for each Mac: what is set up before the render.
    enum Look: String, CaseIterable { case stage, closed, open, ticked }

    static func run(draw: (AnyView, String, CGSize, Bool) -> Void) async {
        let rules = try! AppRuleLoader.loadBundled()
        let sizes: [CGSize] = [Size.windowMin, Size.window, CGSize(width: 1440, height: 900)]
        for dark in [false, true] {
            for size in sizes {
                for look in Look.allCases {
                    for k in 0..<4 {
                        let d = DummyDisk(DummyScenario.make(.typical256), clock: DummyClock(.instant))
                        let m = AppModel(services: d.services())
                        m.tab = .apps
                        await m.apps.scan()
                        let (name, list) = scenarios(home: m.apps.home, rules: rules)[k]
                        guard var r = m.apps.report else { print("no report for \(name)"); continue }
                        r.leftovers = list
                        m.apps.apply(r)
                        m.apps.leftoversOpen = look != .stage
                        if look == .open || look == .ticked { LeftoverShotsHooks.open(m.apps, list) }
                        if look == .ticked {
                            for p in list.first?.parts ?? [] { m.apps.toggleLeftover(p) }
                            if list.count > 3, let p = list[3].parts.first { m.apps.toggleLeftover(p) }
                        }
                        let tag = "\(Int(size.width))x\(Int(size.height))-\(dark ? "dark" : "light")"
                        draw(AnyView(RootView(model: m).drawnOffscreen().environment(\.appIcons, SampleAppIcons.source)),
                             "leftovers-\(name)-\(look.rawValue)-\(tag)", size, dark)
                    }
                }
            }
        }
    }
}

/// Opens rows for the renders: the first, and in the Macs with more, the fourth (a removed app with an agent).
@MainActor enum LeftoverShotsHooks {
    static func open(_ m: AppsModel, _ list: [Leftover]) {
        guard list.count > 1 else { return } // one removed app shows its parts already
        m.leftoversExpanded = Set([list.first?.id, list.count > 3 ? list[3].id : nil].compactMap { $0 })
    }
}
