// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Bumpbar",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "BumpbarCore", targets: ["BumpbarCore"]),
        .executable(name: "Bumpbar", targets: ["Bumpbar"]),
        .executable(name: "bumpbar-askpass", targets: ["bumpbar-askpass"]),
    ],
    targets: [
        .target(name: "BumpbarCore"),
        .executableTarget(name: "Bumpbar", dependencies: ["BumpbarCore"]),
        .executableTarget(name: "bumpbar-askpass"),
        .testTarget(
            name: "BumpbarCoreTests",
            dependencies: ["BumpbarCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
