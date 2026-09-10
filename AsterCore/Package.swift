// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "AsterCore",
    defaultLocalization: "zh-Hans",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "AsterCore", targets: ["AsterCore"]),
    ],
    targets: [
        .target(
            name: "AsterCore",
            resources: [
                .process("Resources/en.lproj"),
                .process("Resources/zh-Hans.lproj"),
                .copy("Resources/Skills"),
            ]
        ),
        .testTarget(
            name: "AsterCoreTests",
            dependencies: ["AsterCore"],
            exclude: ["Fixtures"]
        ),
    ]
)
