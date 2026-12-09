// swift-tools-version:6.0
// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import PackageDescription

let package = Package(
    name: "oort-clean",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "OortCleanCore", targets: ["OortCleanCore"]),
        .library(name: "OortCleanUI", targets: ["OortCleanUI"]),
        // The Dev build's dummy mode and dev window (docs/DEV.md). Only the Dev app target links it.
        .library(name: "OortCleanDev", targets: ["OortCleanDev"]),
        // The menu bar part's readings and what it shares with the app (docs/MENU-BAR.md). Foundation and IOKit only.
        // With its panel (AppKit), which only the menu bar part and the renders link: the app links the readings alone.
        .library(name: "OortCleanMenu", targets: ["OortCleanMenu", "OortCleanMenuPanel"]),
        .executable(name: "oortclean", targets: ["oortclean"]),
    ],
    targets: [
        .target(
            name: "OortCleanCore",
            path: "Sources/OortCleanCore",
            resources: [.copy("Resources/rules.json"), .copy("Resources/deny-list.json"), .copy("Resources/app-rules.json"),
                        .copy("Resources/maintenance.json")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // The menu bar part's readings, its schedule and the summary the app saves for it. No AppKit, no scan engine,
        // no rules: the agent app (Sources/OortCleanMenuApp, built by project.yml) links only this.
        .target(
            name: "OortCleanMenu",
            path: "Sources/OortCleanMenu",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // The menu bar part's panel: drawn with AppKit and Core Graphics, no view framework (docs/MENU-BAR.md).
        .target(
            name: "OortCleanMenuPanel",
            dependencies: ["OortCleanMenu"],
            path: "Sources/OortCleanMenuPanel",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "OortCleanMenuTests",
            dependencies: ["OortCleanMenu", "OortCleanMenuPanel", "OortCleanCore"],
            path: "Tests/OortCleanMenuTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // The MCP server of `oortclean mcp`: reads and proposes, never removes (docs/MCP.md).
        .target(
            name: "OortCleanMCP",
            dependencies: ["OortCleanCore"],
            path: "Sources/OortCleanMCP",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "OortCleanMCPTests",
            dependencies: ["OortCleanMCP", "OortCleanCore"],
            path: "Tests/OortCleanMCPTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "oortclean",
            dependencies: ["OortCleanCore", "OortCleanMCP"],
            path: "Sources/oortclean",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // The app's screens and their models. SwiftUI and AppKit; the core stays free of both.
        .target(
            name: "OortCleanUI",
            dependencies: ["OortCleanCore", "OortCleanMenu"],
            path: "Sources/OortCleanUI",
            resources: [.copy("Resources/FunnelDisplay.woff2"), .copy("Resources/OFL-FunnelDisplay.txt"),
                        .copy("Resources/LICENSE-Sparkle.txt")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "OortCleanDev",
            dependencies: ["OortCleanUI", "OortCleanCore"],
            path: "Sources/OortCleanDev",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "OortCleanDevTests",
            dependencies: ["OortCleanDev", "OortCleanUI", "OortCleanCore"],
            path: "Tests/OortCleanDevTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // Draws each screen off screen to PNG, for review. Reads this Mac; removes nothing.
        .executableTarget(
            name: "oortclean-shots",
            dependencies: ["OortCleanUI", "OortCleanCore", "OortCleanDev", "OortCleanMenuPanel"],
            path: "Sources/oortclean-shots",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "OortCleanUITests",
            dependencies: ["OortCleanUI", "OortCleanCore", "OortCleanMenu", "OortCleanMenuPanel"],
            path: "Tests/OortCleanUITests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "OortCleanCoreTests",
            // The MCP module for the journal's reader only (JournalTests).
            dependencies: ["OortCleanCore", "OortCleanMCP"],
            path: "Tests/OortCleanCoreTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
