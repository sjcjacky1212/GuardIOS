// swift-tools-version:5.9
// GuardCore — 跨平台纯逻辑包（仅 import Foundation），可在 Windows 上 swift test。

import PackageDescription

let package = Package(
    name: "GuardCore",
    platforms: [.macOS(.v12), .iOS(.v16)],
    products: [
        .library(name: "GuardCore", targets: ["GuardCore"]),
    ],
    targets: [
        .target(
            name: "GuardCore",
            path: "Sources/GuardCore"
        ),
        .testTarget(
            name: "GuardCoreTests",
            dependencies: ["GuardCore"],
            path: "Tests/GuardCoreTests",
            resources: [.copy("Fixtures")]
        ),
    ]
)
