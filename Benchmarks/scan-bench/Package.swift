// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "scanbench",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "scanbench", path: "Sources/scanbench")
    ]
)
