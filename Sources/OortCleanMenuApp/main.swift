// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

// oort clean's menu bar part: a login item in the app's Contents/Library/LoginItems, registered only when the person
// turns on "Show in the menu bar" in the app's Settings (docs/MENU-BAR.md). An accessory app: no Dock icon, no window.
//
//   --measure-usage <seconds>   show the item whatever the switches say, wait 10 s, then print this process's CPU,
//                               wakeups and footprint over the given seconds as JSON and quit (scripts/budgets.sh)
//   --icon-only                 with --measure-usage: no free space in the bar

import AppKit
import OortCleanMenu

// The executable as it is now, before anything else: the build this process runs (OwnBuild.swift).
let build = OwnBuild.current()
let args = CommandLine.arguments
let measureSeconds = args.firstIndex(of: "--measure-usage").flatMap { i in args.indices.contains(i + 1) ? Double(args[i + 1]) : nil }

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let controller = MainActor.assumeIsolated {
    MenuController(owner: MenuOwner.from(agentBundle: Bundle.main.bundleURL), build: build, measuring: measureSeconds != nil,
                   iconOnly: args.contains("--icon-only"))
}
MainActor.assumeIsolated { controller.start() }

if let measureSeconds {
    DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
        let start = SelfUsage.read()
        DispatchQueue.main.asyncAfter(deadline: .now() + measureSeconds) {
            if let start, let end = SelfUsage.read() {
                print(SelfUsage.window(from: start, to: end).json)
            } else {
                print(#"{"error":"proc_pid_rusage failed"}"#)
            }
            exit(0)
        }
    }
}
app.run()
