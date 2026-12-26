// swift-tools-version: 5.9
// Package.swift — Pure-Swift core library + unprivileged XCTest suite for KeepWorking.
// Note: KeepWorking.app itself is still built directly via ./build.sh (swiftc, no Xcode project).

import PackageDescription

let package = Package(
    name: "KeepWorking",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .library(
            name: "KeepWorkingCore",
            targets: ["KeepWorkingCore"]
        ),
    ],
    targets: [
        .target(
            name: "KeepWorkingCore",
            path: "Sources/KeepWorkingCore"
        ),
        .testTarget(
            name: "KeepWorkingCoreTests",
            dependencies: ["KeepWorkingCore"],
            path: "Tests/KeepWorkingCoreTests"
        ),
    ]
)
