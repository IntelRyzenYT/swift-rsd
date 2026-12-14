// swift-tools-version: 6.0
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
            targets: ["RSDCore", "RSDCDTunnel", "RSDRemoteXPC", "RSDServices"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/KurishuTeam/MutexBackport", from: "1.0.0"),
        .package(url: "https://github.com/IntelRyzenYT/swift-sock", from: "0.5.2"),
        .package(url: "https://github.com/SwiftyJSON/SwiftyJSON", from: "4.0.0"),
        .package(url: "https://github.com/PlayLoader/SRPkit", from: "0.1.0")
    ],
    targets: [
        .target(
            name: "RSDCore",
            dependencies: [
                "TLV",
                .product(name: "Mutex", package: "MutexBackport"),
                .product(name: "Sock", package: "swift-sock"),
                "RSDShared",
                "RSDCDTunnel",
                "RSDRemoteXPC",
                .product(name: "SwiftyJSON", package: "swiftyjson"),
                .product(name: "SRPKit", package: "SRPkit")
            ],
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency")
            ]
        ),
        .target(
            name: "RSDCDTunnel",
            dependencies: [
                "TLV",
                "RSDShared",
                "RSDRemoteXPC",
                .product(name: "Sock", package: "swift-sock"),
                .product(name: "Mutex", package: "MutexBackport"),
            ],
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency")
            ]
        ),
        .target(
            name: "RSDShared",
            dependencies: [
                "TLV",
                .product(name: "Mutex", package: "MutexBackport"),
                .product(name: "Sock", package: "swift-sock"),
                .product(name: "SwiftyJSON", package: "swiftyjson")
            ]
        ),
        .target(
            name: "RSDRemoteXPC",
            dependencies: [
                "RSDShared",
                .product(name: "Sock", package: "swift-sock"),
            ]
        ),
        .target(
            name: "RSDServices",
            dependencies: [
                "RSDCore",
                "RSDShared",
            ]
        ),
        .target(
            name: "TLV"
        ),
        .testTarget(
            name: "RSDCoreTests",
            dependencies: [
                "RSDCore",
                "RSDShared",
                "TLV",
                "RSDServices",
                .product(name: "SRPKit", package: "SRPkit")
            ]
        )
    ]
)
