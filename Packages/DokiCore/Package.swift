// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DokiCore",
    platforms: [
        .tvOS(.v26),
        .iOS(.v26),
        .macOS(.v15)
    ],
    products: [
        .library(name: "DokiCore", targets: ["DokiCore"])
    ],
    dependencies: [.package(url: "https://github.com/scinfu/SwiftSoup.git", exact: "2.14.3")],
    targets: [
        .target(
            name: "DokiCore",
            dependencies: ["SwiftSoup"],
            resources: [.process("Resources")],
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny")
            ]
        ),
        .testTarget(
            name: "DokiCoreTests",
            dependencies: ["DokiCore"]
        )
    ]
)
