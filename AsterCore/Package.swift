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
            // Tests load reviewed fixtures by #filePath so Bundle.module keeps
            // resolving AsterCore's localization bundle rather than a second
            // test-resource bundle.
            exclude: ["Fixtures"]
        ),
    ]
)
