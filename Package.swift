// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Bumpbar",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "BumpbarCore", targets: ["BumpbarCore"]),
        .library(name: "BumpbarUI", targets: ["BumpbarUI"]),
        .executable(name: "Bumpbar", targets: ["Bumpbar"]),
        .executable(name: "bumpbar-askpass", targets: ["bumpbar-askpass"]),
        .executable(name: "bumpbar-sudo-manual", targets: ["bumpbar-sudo-manual"]),
    ],
    targets: [
        .target(name: "BumpbarCore"),
        .target(name: "BumpbarUI", dependencies: ["BumpbarCore"]),
        .executableTarget(name: "Bumpbar", dependencies: ["BumpbarCore", "BumpbarUI"]),
        .executableTarget(name: "bumpbar-askpass"),
        .executableTarget(name: "bumpbar-sudo-manual", dependencies: ["BumpbarCore"]),
        .testTarget(
            name: "BumpbarCoreTests",
            dependencies: ["BumpbarCore"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(name: "BumpbarUITests", dependencies: ["BumpbarUI", "BumpbarCore"]),
    ]
)
