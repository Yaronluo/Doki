// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DokiAI",
    platforms: [
        .tvOS(.v26),
        .iOS(.v26),
        .macOS(.v26)
    ],
    products: [
        .library(name: "DokiAI", targets: ["DokiAI"])
    ],
    targets: [
        .target(
            name: "DokiAI",
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny")
            ]
        ),
        .testTarget(
            name: "DokiAITests",
            dependencies: ["DokiAI"]
        )
    ]
)
