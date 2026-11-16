// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Pulau",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Pulau",
            exclude: ["Resources/SettingsIcons", "Resources/SettingsPreviews"],
            resources: [.copy("Resources/ProviderIcons")]
        ),
        .testTarget(name: "PulauTests", dependencies: ["Pulau"]),
    ]
)
