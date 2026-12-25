// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DokiAppCore",
    platforms: [
        .tvOS(.v26),
        .iOS(.v26),
        .macOS(.v26)
    ],
    products: [
        .library(name: "DokiAppCore", targets: ["DokiAppCore"])
    ],
    dependencies: [
        .package(path: "../DokiCore"),
        .package(path: "../DokiAI"),
        .package(path: "../DokiPlayback"),
        .package(path: "../DokiDanmaku")
    ],
    targets: [
        .target(
            name: "DokiAppCore",
            dependencies: ["DokiCore", "DokiAI", "DokiPlayback", "DokiDanmaku"],
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny")
            ]
        ),
        .testTarget(
            name: "DokiAppCoreTests",
            dependencies: ["DokiAppCore", "DokiCore", "DokiAI", "DokiPlayback", "DokiDanmaku"]
        )
    ]
)
