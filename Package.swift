// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SkyCore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "SkyCore", targets: ["SkyCore"]),
        .executable(name: "build-ed-map", targets: ["BuildEDMap"]),
    ],
    targets: [
        .target(name: "SkyCore", resources: [.copy("Resources/stars.json"), .copy("Resources/ed_systems.json")]),
        .executableTarget(name: "BuildEDMap", dependencies: ["SkyCore"]),
        .testTarget(name: "SkyCoreTests", dependencies: ["SkyCore"]),
    ]
)
