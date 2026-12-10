// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "WillpowerKit",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "WillpowerKit",
            targets: ["WillpowerKit"]
        ),
    ],
    targets: [
        .target(
            name: "WillpowerKit"
        ),
        .testTarget(
            name: "WillpowerKitTests",
            dependencies: ["WillpowerKit"]
        ),
    ]
)
