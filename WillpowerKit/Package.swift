// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "WillpowerKit",
    platforms: [
        .macOS(.v14),
        .iOS(.v18)
    ],
    products: [
        .library(
            name: "WillpowerKit",
            targets: ["WillpowerKit"]
        ),
        .library(
            name: "WillpowerSync",
            targets: ["WillpowerSync"]
        ),
    ],
    targets: [
        .target(
            name: "WillpowerKit"
        ),
        // Separate, so the daemon and the iPhone extensions do not load CloudKit.
        .target(
            name: "WillpowerSync",
            dependencies: ["WillpowerKit"]
        ),
        .testTarget(
            name: "WillpowerKitTests",
            dependencies: ["WillpowerKit"]
        ),
    ]
)
