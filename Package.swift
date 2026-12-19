// swift-tools-version: 6.0
// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import PackageDescription

let mutex: Target.Dependency = .product(name: "Mutex", package: "MutexBackport")
let sock: Target.Dependency = .product(name: "Sock", package: "swift-sock")
let swiftyJSON: Target.Dependency = .product(name: "SwiftyJSON", package: "SwiftyJSON")
let srpKit: Target.Dependency = .product(name: "SRPKit", package: "SRPkit")

let approachableConcurrency: [SwiftSetting] = [
    .enableUpcomingFeature("ApproachableConcurrency")
]

let package = Package(
    name: "RSD",
    platforms: [
        .iOS("17.4"),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "RSD",
            targets: ["RSD"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/IntelRyzenYT/MutexBackport", from: "1.0.0"),
        .package(url: "https://github.com/IntelRyzenYT/swift-sock", from: "0.5.2"),
        .package(url: "https://github.com/SwiftyJSON/SwiftyJSON", from: "4.0.0"),
        .package(url: "https://github.com/PlayLoader/SRPkit", from: "0.1.0"),
    ],
    targets: [
        .target(
            name: "RSD",
            dependencies: [
                "RSDCore",
                "RSDServices",
            ]
        ),
        .target(
            name: "RSDCore",
            dependencies: [
                "RSDShared",
                "RSDCDTunnel",
                "RSDRemoteXPC",
                "TLV",
                mutex,
                sock,
                swiftyJSON,
                srpKit,
            ],
            swiftSettings: approachableConcurrency
        ),
        .target(
            name: "RSDServices",
            dependencies: [
                "RSDCore",
                "RSDShared",
            ]
        ),
        .target(
            name: "RSDCDTunnel",
            dependencies: [
                "RSDShared",
                "RSDRemoteXPC",
                "TLV",
                mutex,
                sock,
            ],
            swiftSettings: approachableConcurrency
        ),
        .target(
            name: "RSDRemoteXPC",
            dependencies: [
                "RSDShared",
                sock,
            ]
        ),
        
        .target(
            name: "RSDShared",
            dependencies: [
                "TLV",
                mutex,
                sock,
                swiftyJSON,
            ]
        ),
        .target(
            name: "TLV"
        ),
        
        .testTarget(
            name: "RSDCoreTests",
            dependencies: [
                "RSDCore",
                "RSDServices",
                "RSDShared",
                "TLV",
                srpKit,
            ]
        ),
    ],
    swiftLanguageModes: [.v5]
)