// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "HotbarDrive",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "hotbar-drive",
            swiftSettings: [
                .defaultIsolation(MainActor.self),
                .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
            ]
        ),
    ]
)
