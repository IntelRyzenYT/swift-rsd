// swift-tools-version: 6.4
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "RSD",
    platforms: [
        .iOS("17.4"), .macOS(.v14),
    ],
    products: [
        .library(
            name: "RSD",
            targets: ["RSD"]
        )
    ],
    dependencies: [
      .package(url: "https://github.com/KurishuTeam/MutexBackport", branch: "main")  
    ],
    targets: [
        .target(
            name: "RSD",
            dependencies: [
                "TLV",
                .product(name: "Mutex", package: "MutexBackport")
            ],
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency")
            ],
        ),
        .target(
            name: "TLV"
        )

    ]
)
