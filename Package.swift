// swift-tools-version:6.0
// oort clean, a free Mac cleaner. Copyright (C) 2026 the oort clean authors.
// Licensed under the GNU General Public License version 3 or later. See LICENSE.

import PackageDescription

let package = Package(
    name: "oort-clean",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "OortCleanCore", targets: ["OortCleanCore"]),
        .executable(name: "oortclean", targets: ["oortclean"]),
    ],
    targets: [
        .target(
            name: "OortCleanCore",
            path: "Sources/OortCleanCore",
            resources: [.copy("Resources/rules.json"), .copy("Resources/deny-list.json")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "oortclean",
            dependencies: ["OortCleanCore"],
            path: "Sources/oortclean",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "OortCleanCoreTests",
            dependencies: ["OortCleanCore"],
            path: "Tests/OortCleanCoreTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
