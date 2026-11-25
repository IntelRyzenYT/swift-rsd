// swift-tools-version: 6.4
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "RSD",
    platforms: [
        .iOS(.v18), .macOS(.v15),
    ],
    products: [
        .library(
            name: "RSD",
            targets: ["RSD"]
        )
    ],
    targets: [
        .target(
            name: "RSD",
            dependencies: [
                "TLV"
            ],
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency")
            ],
        ),
        .target(
            name: "TLV"
        ),

    ]
)
