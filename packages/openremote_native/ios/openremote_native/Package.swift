// swift-tools-version: 5.9
// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "openremote_native",
    platforms: [
        .iOS("15.0")
    ],
    products: [
        .library(name: "openremote-native", targets: ["openremote_native"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework")
    ],
    targets: [
        .binaryTarget(
            name: "OpenRemoteViewerCore",
            path: "OpenRemoteViewerCore.xcframework"
        ),
        .target(
            name: "openremote_native",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework"),
                "OpenRemoteViewerCore",
            ],
            linkerSettings: [
                .linkedFramework("AudioToolbox"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("AVKit"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("Security"),
                .linkedFramework("VideoToolbox"),
                .linkedLibrary("resolv"),
            ]
        )
    ]
)
