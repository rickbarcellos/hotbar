// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "TrayHandoff",
  platforms: [.macOS(.v26)],
  dependencies: [.package(path: "../../HotbarCore")],
  targets: [
    .target(name: "TrayHandoff", dependencies: ["HotbarCore"]),
    .testTarget(name: "TrayHandoffTests", dependencies: ["TrayHandoff", "HotbarCore"]),
  ]
)
