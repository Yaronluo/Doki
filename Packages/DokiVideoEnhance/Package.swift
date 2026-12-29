// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DokiVideoEnhance",
    platforms: [
        .tvOS(.v26),
        .iOS(.v26),
        .macOS(.v26)
    ],
    products: [
        .library(name: "DokiVideoEnhance", targets: ["DokiVideoEnhance"])
    ],
    targets: [
        .target(
            name: "DokiVideoEnhance",
            resources: [
                .copy("Shaders/DokiVideoEnhanceShaders.metal")
            ],
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny")
            ]
        ),
        .testTarget(
            name: "DokiVideoEnhanceTests",
            dependencies: ["DokiVideoEnhance"]
        )
    ]
)
