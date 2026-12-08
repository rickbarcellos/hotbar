// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "HotbarCore",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "HotbarCore", targets: ["HotbarCore"]),
    ],
    targets: [
        .target(name: "HotbarCore"),
        .testTarget(name: "HotbarCoreTests", dependencies: ["HotbarCore"]),
    ]
)
